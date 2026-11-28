"""Second offline inference path: YOLOv9 plate localization and PP-OCRv4 reading."""

from dataclasses import dataclass
import math

import cv2
import numpy as np

@dataclass
class SupplementalReading:
    text: str
    confidence: float
    scores: tuple
    margins: tuple
    alternatives: tuple

    def evidence(self):
        return self.scores, self.margins, self.alternatives


class SupplementalEngine:
    def __init__(self):
        # Imported here because the primary model also constructs this engine.
        from model import open_model, PLATE
        self.plate_pattern = PLATE
        self.detector, self.det_input = open_model("yolov9-t-plate.onnx")
        self.reader, self.read_input = open_model("ppocrv4-ch-rec.onnx")
        vocabulary = self.reader.get_modelmeta().custom_metadata_map["character"].splitlines()
        self.symbols = [""] + vocabulary + [" "]
        if len(self.symbols) != self.reader.get_outputs()[0].shape[-1]:
            raise ValueError("PP-OCRv4 character dictionary does not match the ONNX model")

    def detect(self, view):
        # The normal caller supplies a square orientation-corrected view. Also
        # support rectangular source images without stretching plate geometry.
        h, w = view.shape[:2]
        ratio = 640 / max(h, w)
        rw, rh = max(1, round(w * ratio)), max(1, round(h * ratio))
        left, top = (640 - rw) // 2, (640 - rh) // 2
        if (h, w) != (640, 640):
            resized = cv2.resize(view, (rw, rh), interpolation=cv2.INTER_LINEAR)
            view = cv2.copyMakeBorder(resized, top, 640-rh-top, left, 640-rw-left,
                                      cv2.BORDER_CONSTANT, value=(114, 114, 114))
        blob = cv2.dnn.blobFromImage(view, 1 / 255., swapRB=True)
        predictions = self.detector.run(None, {self.det_input: blob})[0].reshape(-1, 7)
        boxes = []
        for _, x1, y1, x2, y2, _, score in predictions:
            if score < .32:
                continue
            x1, x2 = np.clip((np.array((x1, x2))-left) * (w/rw), 0, w-1)
            y1, y2 = np.clip((np.array((y1, y2))-top) * (h/rh), 0, h-1)
            if x2 <= x1 or y2 <= y1:
                continue
            quad = np.float32([[x1, y1], [x2, y1], [x2, y2], [x1, y2]])
            boxes.append((quad, float(score)))
        return boxes

    def read_quad(self, image, quad, *, on_caption=None):
        quad = np.asarray(quad, dtype=np.float32)
        edges = np.linalg.norm(quad - np.roll(quad, -1, axis=0), axis=1)
        w, h = max(edges[0], edges[2]), max(edges[1], edges[3])
        if w < 17 or h < 5 or not 1.3 <= w/h <= 9:
            return None
        width = min(432, max(48, math.ceil(48 * w / h)))
        target = np.float32([[0, 0], [width-1, 0], [width-1, 47], [0, 47]])
        crop = cv2.warpPerspective(image, cv2.getPerspectiveTransform(quad, target),
                                   (width, 48), flags=cv2.INTER_CUBIC,
                                   borderMode=cv2.BORDER_REPLICATE)
        # BGR, line height, normalization and zero padding are specific to
        # PP-OCRv4. Use its embedded Chinese dictionary in exported class order.
        blob = np.zeros((1, 3, 48, max(320, width)), dtype=np.float32)
        blob[0, :, :, :width] = crop.transpose(2, 0, 1).astype(np.float32) / 127.5 - 1
        prob = self.reader.run(None, {self.read_input: blob})[0][0]
        indices = prob.argmax(axis=1)
        # Keep the strongest timestep of each contiguous CTC emission. Blanks
        # delimit repeat characters. Interpuncts and spaces can occur on plates.
        changes = np.flatnonzero(np.r_[True, indices[1:] != indices[:-1], True])
        rows = []
        chars = []
        for a, b in zip(changes, changes[1:]):
            index = int(indices[a])
            char = self.symbols[index]
            if index == 0 or char in (" ", "·", "•", "."):
                continue
            rows.append(prob[a + np.argmax(prob[a:b, index])])
            chars.append(char)
        number = "".join(chars)
        if not self.plate_pattern.fullmatch(number) or len(chars) != len(number):
            # Retain strong evidence of a line of Chinese prose before
            # discarding the generic OCR result. The same forward pass supplies
            # the probabilities. A province character alone is expected on plates.
            if on_caption is not None and len(chars) >= 3:
                han = sum(len(c) == 1 and "\u3400" <= c <= "\u9fff" and float(row.max()) >= .90
                          for c, row in zip(chars, rows))
                if han >= 3 and han >= .72 * len(chars):
                    on_caption()
            return None
        posteriors = np.array(rows)
        # Keep non-plate glyphs as possible alternatives so apparent province
        # certainty is never inflated by projecting into a smaller alphabet.
        best = posteriors.argmax(axis=1)
        positions = np.arange(len(rows))
        scores = posteriors[positions, best].copy()
        if scores.min() < .48 or scores.mean() < .86:
            return None
        posteriors[positions, best] = -1
        posteriors[:, 0] = -1
        rival = posteriors.argmax(axis=1)
        margins = scores - posteriors[positions, rival]
        return SupplementalReading(number, float(scores.mean()), tuple(map(float, scores)),
                                   tuple(map(float, margins)), tuple(self.symbols[i] for i in rival))
