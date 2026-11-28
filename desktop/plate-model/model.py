"""Offline HyperLPR3 plate localization, rectification and CTC reading."""

import math
import os
import re
from dataclasses import dataclass
from pathlib import Path

import cv2
import numpy as np
import onnxruntime as ort

from weather import local_fog_view, visibility_profile, weather_view
from locations import match_cost

BASE = Path(__file__).resolve().parent
# Index ordering is part of the HyperLPR3 v20230229 recognizer model contract.
ALPHABET = [""] + list("'0123456789ABCDEFGHJKLMNOPQRSTUVWXYZ云京冀吉学宁川挂新晋桂民沪津浙渝港湘琼甘皖粤航苏蒙藏警豫贵赣辽鄂闽陕青鲁黑领使澳")
PROVINCES = "京津沪渝冀豫云辽黑湘皖鲁新苏浙赣鄂桂甘晋蒙陕吉闽贵粤青藏川宁琼"
PLATE = re.compile(f"[{PROVINCES}][A-HJ-NP-Z][A-HJ-NP-Z0-9]{{5,6}}")


@dataclass
class Observation:
    text: str
    quality: float
    center: np.ndarray
    scale: float
    color: str
    char_scores: tuple = ()
    char_margins: tuple = ()
    char_alternatives: tuple = ()
    box: tuple = ()  # x, y, width, height in the display-oriented source frame, all in [0, 1].
    location_id: int = 0


def source_box(quad, image_shape):
    height, width = image_shape[:2]
    low = np.clip(quad.min(axis=0) / (width, height), 0., 1.)
    high = np.clip(quad.max(axis=0) / (width, height), 0., 1.)
    size = high - low
    if min(size) <= 0:
        return ()
    return tuple(round(float(value), 6) for value in (*low, *size))


@dataclass
class Reading:
    text: str
    confidence: float
    posteriors: np.ndarray

    def evidence(self):
        labels = np.array([ALPHABET.index(c) for c in self.text])
        positions = np.arange(len(labels))
        scores = self.posteriors[positions, labels]
        other = self.posteriors[:, :len(ALPHABET)].copy()
        other[:, 0] = -1  # The CTC blank is not a competing character.
        other[positions, labels] = -1
        runner_up = other.argmax(axis=1)
        margins = scores - other[positions, runner_up]
        return tuple(map(float, scores)), tuple(map(float, margins)), tuple(ALPHABET[i] for i in runner_up)


def exposure_lut(thumbnail):
    # A percentile range resists isolated street lights and hot pixels. Measure
    # the central field to limit the effect of the black border on rotated clips.
    height, width = thumbnail.shape[:2]
    top, left = height // 12, width // 12
    gray = cv2.cvtColor(thumbnail[top:height-top, left:width-left], cv2.COLOR_BGR2GRAY)
    low, middle, high = np.percentile(gray, (2, 55, 98))
    span = high - low
    if span < 4 or (middle >= 64 and span >= 43):
        return None
    values = np.arange(256, dtype=np.float32)
    if middle < 64:
        # Expand shadow detail, retaining the bright end of the range when a
        # reflective plate, oncoming light, or lamp is already well exposed.
        pivot = max(13., middle)
        white = max(pivot + 12, min(242., high))
        target = max(155., min(241., white + 20.))
        curve = np.interp(values, [0, pivot, white, 255], [0, max(64., pivot + 18.), target, 255])
    else:
        # Veiling glare may leave a narrow but usable band at high luminance.
        center = .5 * (low + high)
        half_width = max(7., .65 * span)
        curve = (values - center) * (176. / (2 * half_width)) + 128.
    return np.round(np.clip(curve, 0, 255)).astype(np.uint8)


def open_model(name):
    opts = ort.SessionOptions()
    opts.log_severity_level = 3
    opts.intra_op_num_threads = min(4, max(1, (os.cpu_count() or 2) // 2))
    opts.inter_op_num_threads = 1
    # All four sessions take turns on one worker. Let idle sessions sleep so
    # their thread pools do not contend with the next model or the video player.
    opts.add_session_config_entry("session.intra_op.allow_spinning", "0")
    session = ort.InferenceSession(str(BASE / name), sess_options=opts, providers=["CPUExecutionProvider"])
    return session, session.get_inputs()[0].name


def estimate_body_color(image, quad):
    # Work in the plate's own coordinate system, including on rotated videos.
    left, top_right, bottom_right, bottom_left = quad
    u = top_right - left
    v = ((bottom_left - left) + (bottom_right - top_right)) * 0.5
    def sample(p):
        x, y = map(int, p)
        radius = min(12, max(3, int(np.linalg.norm(v) * .2)))
        if x < radius or y < radius or x + radius >= image.shape[1] or y + radius >= image.shape[0]:
            return ""
        hsv = cv2.cvtColor(image[y-radius:y+radius+1, x-radius:x+radius+1], cv2.COLOR_BGR2HSV)
        hue, saturation, value = cv2.split(hsv)
        saturated = (saturation >= 90) & (value >= 40)
        ranges = {"红色": (hue <= 10) | (hue >= 168), "蓝色": (hue >= 96) & (hue <= 129),
                  "绿色": (hue >= 42) & (hue <= 82), "黄色": (hue >= 18) & (hue <= 35)}
        for label, mask in ranges.items():
            if np.mean(mask & saturated) >= .8:
                return label
        return ""
    a = sample(left + .12*u - .65*v)
    b = sample(left + .88*u - .65*v)
    return a if a == b else ""


class PlateModel:
    def __init__(self, weather_review=False):
        cv2.setNumThreads(2)
        ort.set_default_logger_severity(3)
        ort.disable_telemetry_events()
        self.detector, self.det_input = open_model("y5fu_640x_sim.onnx")
        self.reader, self.rec_input = open_model("rpv3_mdict_160_r3.onnx")
        from ensemble import SupplementalEngine
        self.supplement = SupplementalEngine()
        self.calls = {"hyperDetector":0, "yolov9Detector":0, "hyperReader":0, "ppocrReader":0, "detailViews":0}
        self.regions = []
        self.caption_regions = []
        self.detail_until = -1.
        self.detail_center = None
        self.preferred = 0
        self.attempt = 0
        self.last_hit = -100.
        self.enhanced_this_frame = False
        self.weather_review = weather_review
        self.weather_this_frame = False
        self.streak_frames = 0

    def decode_crop(self, crop):
        blob = np.zeros((1, 3, 48, 160), np.float32)
        blob[0, :, :, :crop.shape[1]] = crop.transpose(2, 0, 1).astype(np.float32)/127.5 - 1.
        self.calls["hyperReader"] += 1
        probs = self.reader.run(None, {self.rec_input: blob})[0][0]
        indices = probs.argmax(axis=1)
        emit = (indices != 0) & np.r_[True, indices[1:] != indices[:-1]]
        chars = indices[emit]
        if not 7 <= len(chars) <= 8 or np.any(chars >= len(ALPHABET)):
            return None
        text = "".join(ALPHABET[i] for i in chars)
        scores = probs[np.flatnonzero(emit), chars]
        if not PLATE.fullmatch(text) or scores.min() < .38 or scores.mean() < .81:
            return None
        # Average the model's posterior over the contiguous CTC emission.
        # Repeated letters separated by a blank keep distinct positions.
        starts = np.flatnonzero(emit)
        ends = np.flatnonzero(np.r_[indices[1:] != indices[:-1], True])
        rows = [probs[start:ends[np.searchsorted(ends,start)]+1].mean(axis=0) for start in starts]
        return Reading(text, float(scores.mean()), np.array(rows))

    def read_double_row(self, image, quad, width, height):
        # Large mainland yellow plates can place the region above the serial.
        # Rectify first so that a tilted or rotated plate keeps its row order.
        if width < 32 or height < 18 or not 1.25 <= width/height <= 2.25:
            return None
        w, h = 150, round(150 * height/width)
        target = np.float32([[0, 0], [w-1, 0], [w-1, h-1], [0, h-1]])
        crop = cv2.warpPerspective(image, cv2.getPerspectiveTransform(quad.astype(np.float32), target),
                                   (w, h), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
        hsv = cv2.cvtColor(crop, cv2.COLOR_BGR2HSV)
        yellow = cv2.inRange(hsv, (12, 55, 48), (40, 255, 255))
        if np.count_nonzero(yellow) < .30 * w*h:
            return None
        region = crop[:round(.50*h), round(.12*w):round(.82*w)]
        serial = crop[round(.40*h):round(.98*h)]
        line = np.hstack((cv2.resize(region, (46,48)), cv2.resize(serial, (114,48))))
        primary = self.decode_crop(line)
        if primary is None:
            return None
        self.calls["ppocrReader"] += 1
        line_corners = np.float32([[0,0],[159,0],[159,47],[0,47]])
        second = self.supplement.read_quad(line, line_corners)
        if second is not None and second.text == primary.text:
            return primary
        return None

    def read_quad(self, image, quad, detection_confidence, enhanced=None, weather=False):
        widths = [np.linalg.norm(quad[1]-quad[0]), np.linalg.norm(quad[2]-quad[3])]
        heights = [np.linalg.norm(quad[3]-quad[0]), np.linalg.norm(quad[2]-quad[1])]
        w, h = max(widths), max(heights)
        if w < 10 or h < 3 or not 1.25 <= w/h <= 9:
            return None
        if not cv2.isContourConvex(quad.astype(np.float32)) or min(widths) < .38 * w or min(heights) < .30 * h:
            return None
        box = source_box(quad, image.shape)
        if not box:
            return None
        self.regions.append((box, detection_confidence))
        if w < 17 or h < 5 or w/h < 1.3:
            return None
        scaled_w = max(48, min(160, math.ceil(48*w/h)))
        target = np.float32([[0, 0], [scaled_w-1, 0], [scaled_w-1, 47], [0, 47]])
        matrix = cv2.getPerspectiveTransform(quad.astype(np.float32), target)
        crop = cv2.warpPerspective(image, matrix, (scaled_w, 48), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
        reading = self.decode_crop(crop)
        retry = enhanced is not None and (reading is None or reading.confidence < .94)
        if retry:
            alternate = cv2.warpPerspective(enhanced, matrix, (scaled_w, 48), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
            if weather and reading is None:
                reading = self.decode_crop(alternate)
            gray = cv2.cvtColor(alternate, cv2.COLOR_BGR2GRAY)
            low, high = np.percentile(gray, (3, 97))
            if high - low >= 8:
                stretched = np.clip((gray.astype(np.float32) - low) * (216. / (high - low)) + 18, 0, 255).astype(np.uint8)
                candidate = self.decode_crop(cv2.cvtColor(stretched, cv2.COLOR_GRAY2BGR))
                if candidate:
                    if reading is None:
                        reading = candidate
                    elif len(reading.text) == len(candidate.text):
                        if candidate.confidence > reading.confidence + .035:
                            reading, candidate = candidate, reading
                        # Repeated processing of one crop is one observation.
                        # Disagreement reduces the disputed character's margin.
                        reading.posteriors = .65 * reading.posteriors + .35 * candidate.posteriors
        if reading is None or reading.confidence < .90:
            self.calls["ppocrReader"] += 1
            independent = self.supplement.read_quad(image, quad, on_caption=lambda: self.caption_regions.append(box))
            if independent is not None and PLATE.fullmatch(independent.text):
                if reading is None or (independent.text == reading.text and independent.confidence > reading.confidence):
                    reading = independent
        if reading is None:
            reading = self.read_double_row(image, quad, w, h)
        if not reading:
            return None
        color = "" if enhanced is not None else estimate_body_color(image, quad)
        return Observation(reading.text, reading.confidence*detection_confidence, quad.mean(axis=0), float(w),
                           color, *reading.evidence(), box=box)

    @staticmethod
    def content_bounds(image, small=None):
        height,width=image.shape[:2]
        full=np.float32([[0,0],[width-1,0],[width-1,height-1],[0,height-1]])
        # Imported editors frequently bake a rolled frame into a black canvas.
        # Bound the visible polygon, not the second rotated canvas's black corners.
        scale=192/max(width,height)
        if small is None:
            small=cv2.resize(image,(max(1,round(width*scale)),max(1,round(height*scale))),interpolation=cv2.INTER_AREA)
        visible=np.uint8(np.max(small,axis=2)>22)
        coverage=visible.mean()
        if not .12<coverage<.96:
            return full,0.
        points=cv2.findNonZero(visible)
        hull=cv2.convexHull(points).astype(np.float32)
        box=cv2.minAreaRect(hull)
        area=box[1][0]*box[1][1]
        if area < 1 or np.count_nonzero(visible)/area < .93:
            return full,0.
        polygon=cv2.boxPoints(box)/scale
        edge=polygon[1]-polygon[0]
        roll=(math.degrees(math.atan2(edge[1],edge[0]))+45)%90-45
        return polygon,round(roll,1)

    def detect(self, image, angle, bounds=None, enhanced=None, dual=False, weather=False, second_detector=False,
               focus=None):
        if bounds is None:
            bounds,_=self.content_bounds(image)
        m=cv2.getRotationMatrix2D((0.,0.),angle,1.)
        rotated=cv2.transform(bounds.reshape(1,-1,2),m)[0]
        low,high=rotated.min(axis=0),rotated.max(axis=0)
        scale=640/max(1.,float(np.max(high-low))+1)
        m*=scale
        m[:,2]+=320-(high+low)*.5*scale
        if focus is not None:
            self.calls["detailViews"] += 1
            # Form the detail view directly from the source pixels, before the
            # 640px road view can discard the strokes on a distant plate.
            limit = cv2.transform(bounds.reshape(1,-1,2),m)[0]
            left, right = limit.min(axis=0), limit.max(axis=0)
            x, y, source_point = focus
            if source_point:
                center = m[:, :2] @ (x*image.shape[1], y*image.shape[0]) + m[:, 2]
            else:
                center = left + (right-left) * (x, y)
            zoom = 2.15
            margin = np.minimum(320/zoom, (right-left)*.5)
            center = np.clip(center, left+margin, right-margin)
            m *= zoom
            m[:,2] += 320 - zoom*center
        views = (image,) if enhanced is None else ((image, enhanced) if dual else (enhanced,))
        observations = []
        inverse = cv2.invertAffineTransform(m)
        for view_index, source in enumerate(views):
            view = cv2.warpAffine(source, m, (640, 640), flags=cv2.INTER_LINEAR)
            blob = cv2.dnn.blobFromImage(view, 1/255., swapRB=True)
            self.calls["hyperDetector"] += 1
            pred = self.detector.run(None, {self.det_input: blob})[0][0]
            raw = pred[pred[:,4] >= .30]
            scores = raw[:,4] * raw[:,13:15].max(axis=1)
            boxes = raw[:,:4].copy()
            boxes[:,:2] -= boxes[:,2:] / 2
            keep = cv2.dnn.NMSBoxes(boxes.tolist(), scores.tolist(), .30, .45) if len(boxes) else []
            detections = [(raw[i,5:13].reshape(4,2), float(scores[i])) for i in np.asarray(keep, dtype=int).reshape(-1)]
            if second_detector and view_index == 0:
                self.calls["yolov9Detector"] += 1
                detections.extend(self.supplement.detect(view))
            for corners, score in detections:
                quad = cv2.transform(np.asarray(corners, np.float32).reshape(1,4,2), inverse)[0]
                # Keep a successful reading from the original detector geometry.
                # A brighter detector box with a higher object score may cut off
                # part of a letter. An alternate box can recover an unread plate.
                box = source_box(quad, image.shape)
                if box and any(match_cost(box, obs.box, True) is not None for obs in observations):
                    continue
                result = self.read_quad(image, quad, float(score), enhanced, weather)
                if result:
                    observations.append(result)
        return observations

    def detail_focus(self, matches, timestamp):
        # First maintain a newly recovered small target long enough for independent
        # frames to corroborate it. Otherwise check the strongest unresolved box.
        if self.detail_center is not None and timestamp <= self.detail_until:
            return (*self.detail_center, True)
        for box, score in sorted(self.regions, key=lambda region: -region[1]):
            if score < .45:
                break
            if not any(match_cost(box, obs.box, True) is not None for obs in matches):
                x, y, w, h = box
                return (x + w/2, y + h/2, True)
        # Survey the road center and adjacent lanes even while a different,
        # easily read car is already visible in the full frame.
        if matches and self.attempt % 3 != 1:
            return None
        index = self.attempt - 1
        if matches:
            index //= 3
        return ((.5, .28, .72)[index % 3], .59, False)

    def recognize(self, image, timestamp):
        self.attempt += 1
        self.regions = []
        self.caption_regions = []
        height, width = image.shape[:2]
        ratio = 192 / max(width, height)
        thumb = cv2.resize(image, (max(1,round(width*ratio)),max(1,round(height*ratio))), interpolation=cv2.INTER_AREA)
        bounds,roll=self.content_bounds(image, thumb)
        lut = exposure_lut(thumb)
        self.enhanced_this_frame = lut is not None
        enhanced = None
        if self.enhanced_this_frame:
            # Mild denoising before resizing avoids amplifying isolated sensor
            # noise. The unmodified pixels remain available to both models.
            enhanced = cv2.LUT(cv2.GaussianBlur(image, (3,3), .8), lut)
        usable, haze, streaks, flat_fog = visibility_profile(thumb)
        self.streak_frames = self.streak_frames + 1 if streaks else 0
        self.weather_this_frame = usable and (haze or self.weather_review or self.streak_frames >= 2)
        alternate = weather_view(image, thumb, haze) if self.weather_this_frame else None
        angles = (self.preferred,)
        # Search the same physical frame without treating transformed views as corroboration.
        # Reacquire when the camera rolls or changes between clips/scenes.
        if timestamp - self.last_hit > .35:
            cardinals=(0,90,180,270)
            inferred=[(base+roll)%360 for base in cardinals] if abs(roll)>2 else []
            coarse=[(base+offset)%360 for offset in (22.5,-22.5,45) for base in cardinals]
            # On initial acquisition try the whole rotation range. During a
            # lengthy no-plate scene interleave the remaining angles between
            # source frames to keep background analysis bounded.
            options=list(dict.fromkeys([self.preferred]+inferred+list(cardinals)+coarse))
            if self.attempt==1 or timestamp-self.last_hit < 1.25 or inferred:
                angles=options
            else:
                offset=(self.attempt*3)%len(options)
                angles=list(dict.fromkeys([self.preferred]+[options[(offset+i)%len(options)] for i in range(4)]))
        # One additional search per frame for dense, nonuniform fog. If the
        # camera direction is unknown, cycle through the orientations tried.
        fog_angle = angles[self.attempt % len(angles)] if timestamp-self.last_hit > 1.25 else self.preferred
        if self.attempt == 1:
            fog_angle = self.preferred
        for angle_index, angle in enumerate(angles):
            # Both detectors run at the current orientation. During reacquisition
            # also try one alternate orientation on the independent detector.
            secondary_angle = 1 + (self.attempt % max(1, len(angles) - 1))
            matches = self.detect(image, angle, bounds, enhanced, dual=(angle == self.preferred),
                                  second_detector=angle_index in (0, secondary_angle))
            views = []
            if alternate is not None:
                views.append(alternate)
            if flat_fog and angle == fog_angle:
                views.append(local_fog_view(image))
            for view in views:
                recovered = self.detect(image, angle, bounds, view, weather=True)
                # A different rendition of this frame is not another vote.
                # Retain successful source reads and add missing plates only.
                for candidate in recovered:
                    if not any(match_cost(candidate.box, obs.box, True) is not None for obs in matches):
                        matches.append(candidate)
            if angle_index == 0 and max(height, width) >= 800:
                focus = self.detail_focus(matches, timestamp)
                if focus is not None:
                    recovered = self.detect(image, angle, bounds, alternate if alternate is not None else enhanced,
                                            second_detector=True, weather=alternate is not None, focus=focus)
                    for candidate in recovered:
                        if not any(match_cost(candidate.box, obs.box, True) is not None for obs in matches):
                            matches.append(candidate)
                            self.detail_center = (candidate.center[0]/width, candidate.center[1]/height)
                            self.detail_until = timestamp + .68
            if matches:
                self.preferred, self.last_hit = angle, timestamp
                return matches
        return []
