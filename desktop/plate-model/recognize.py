"""FrameTrace local license plate worker. No network or model download at runtime."""

import collections
import heapq
import json
import os
import queue
import subprocess
import sys
import threading
import time
from dataclasses import dataclass, field
from fractions import Fraction
from pathlib import Path

import cv2
import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))  # Required by the private interpreter's isolated mode.
from model import PLATE, PlateModel
from locations import Locations, match_cost, report_box

TOOLS = HERE.parent / "media-tools"


class DecodeError(Exception):
    def __init__(self, message, english, detail=""):
        super().__init__(message + detail)
        self.english = english + detail


class Cancelled(Exception):
    pass


def write_json(path, data):
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False), encoding="utf-8")
    # Windows readers may hold the previous snapshot briefly.
    for attempt in range(10):
        try:
            os.replace(tmp, path)
            return
        except PermissionError:
            if attempt == 9:
                raise
            time.sleep(.03)


def video_info(video):
    args = [TOOLS/"ffprobe.exe", "-v", "error", "-protocol_whitelist", "file,pipe",
            "-select_streams", "V:0", "-show_entries", "stream=index,pix_fmt,color_range:format=duration", "-of", "json", video]
    result = subprocess.run(args, capture_output=True, creationflags=subprocess.CREATE_NO_WINDOW, timeout=30)
    if result.returncode:
        raise DecodeError("无法读取视频信息，请检查文件或生成兼容预览。", "Could not read video metadata. Check the file or create a compatible preview.")
    data = json.loads(result.stdout)
    if not data.get("streams"):
        raise DecodeError("文件中没有可用的视频轨道。", "This file has no usable video track.")
    try:
        duration = float(data["format"]["duration"])
    except (KeyError, TypeError, ValueError):
        duration = 0.
    return duration, data["streams"][0]


def has_subblack_detail(video, duration, stream, cancel):
    # Honour explicitly signalled TV/PC levels. An untagged YUV stream defaults
    # to TV range, but some encoders store meaningful dark detail below code 16.
    if stream.get("color_range") in ("tv", "pc") or not stream.get("pix_fmt", "").startswith(("yuv", "nv", "p01")):
        return False
    positions = [min(.4, duration * .1)]
    if duration >= 5:
        positions.extend([duration * .5, duration * .9])
    for pos in positions:
        if cancel.exists():
            raise Cancelled()
        args = [TOOLS/"ffmpeg.exe", "-v", "error", "-nostdin", "-protocol_whitelist", "file,pipe",
                "-ss", f"{pos:.4f}", "-threads", "2", "-i", video, "-map", "0:V:0",
                "-frames:v", "1", "-an", "-filter_threads", "1", "-vf",
                "crop=w='min(iw,1280)':h='min(ih,960)',scale=in_range=full:out_range=full,format=gray",
                "-threads", "1", "-c:v", "rawvideo", "-f", "rawvideo", "pipe:1"]
        try:
            result = subprocess.run(args, capture_output=True, timeout=4, creationflags=subprocess.CREATE_NO_WINDOW)
        except subprocess.TimeoutExpired:
            continue
        if result.returncode == 0 and result.stdout:
            field = np.frombuffer(result.stdout, np.uint8)[::17]
            low, lower_mid, middle, high = np.percentile(field, (2, 35, 55, 98))
            if lower_mid < 13 and middle < 60 and high - low >= 7:
                return True
    return False


def frames(video, step, cancel, preserve_levels=False):
    # FFmpeg automatically applies the file's display matrix. Sample without
    # guessing source frame timestamps from its nominal frame rate. Its packet
    # statistics carry the ORIGINAL frame index, ticks, and time base through
    # the fps filter (including when that filter repeats a low-frame-rate frame).
    rate = Fraction(1. / step).limit_denominator(10000)
    vf = f"fps={rate.numerator}/{rate.denominator}"
    if preserve_levels:
        vf += ",scale=in_range=full:out_range=full"
    args = [TOOLS/"ffmpeg.exe", "-hide_banner", "-loglevel", "error", "-nostdin",
            "-protocol_whitelist", "file,pipe", "-threads", "2", "-i", video, "-map", "0:V:0",
            "-an", "-sn", "-dn", "-filter_threads", "2", "-vf", vf, "-threads", "2",
            "-c:v", "mjpeg", "-q:v", "2", "-stats_mux_pre", "pipe:2",
            "-stats_mux_pre_fmt", "FT {ni} {ptsi} {tbi} {size}", "-f", "image2pipe", "pipe:1"]
    proc = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=subprocess.CREATE_NO_WINDOW)
    packets = queue.Queue()
    errors = collections.deque(maxlen=3)
    finish = threading.Event()

    def read_statistics():
        try:
            for line in proc.stderr:
                if line.startswith(b"FT "):
                    packets.put(line.split())
                else:
                    errors.append(line.decode("utf-8", "replace").strip())
        finally:
            packets.put(None)

    def watch_cancel():
        while not finish.wait(.15):
            if cancel.exists():
                proc.kill()
                return

    monitor = threading.Thread(target=watch_cancel, daemon=True)
    stderr_reader = threading.Thread(target=read_statistics, daemon=True)
    monitor.start()
    stderr_reader.start()
    previous_index = -1
    previous_time = -1.
    try:
        while True:
            parts = packets.get()
            if cancel.exists():
                raise Cancelled()
            if parts is None:
                break
            _, index, ticks, base, size = parts
            length = int(size)
            if not 0 < length < 64 * 1024 * 1024:
                raise DecodeError("视频帧大小异常。", "The video contains a frame with an invalid size.")
            raw = proc.stdout.read(length)
            if len(raw) != length:
                if cancel.exists():
                    raise Cancelled()
                raise DecodeError("读取视频帧时中断。", "Video frame reading was interrupted.")
            index = int(index)
            if ticks in (b"NOPTS", b"N/A") or base in (b"0/0", b"N/A"):
                raise DecodeError("视频缺少可用于定位的帧时间戳。", "The video lacks frame timestamps needed for seeking.")
            seconds = max(0., float(int(ticks) * Fraction(base.decode("ascii"))))
            if index == previous_index or seconds <= previous_time:
                continue
            image = cv2.imdecode(np.frombuffer(raw, np.uint8), cv2.IMREAD_COLOR)
            if image is None:
                raise DecodeError("无法解码当前视频帧。", "Could not decode this video frame.")
            # Resize AFTER decoding. Resampling nonstandard portrait rasters via
            # our Windows decoder's scale filter can yield corrupt chroma strides.
            height, width = image.shape[:2]
            if max(width,height)>1920:
                ratio=1920/max(width,height)
                image=cv2.resize(image,(max(1,round(width*ratio)),max(1,round(height*ratio))),interpolation=cv2.INTER_AREA)
            previous_index, previous_time = index, seconds
            yield seconds, image
        if proc.wait() != 0:
            raise DecodeError("视频解码失败。 ", "Video decoding failed. ", " ".join(errors)[-350:])
    finally:
        finish.set()
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        stderr_reader.join()
        monitor.join()
        proc.stdout.close()
        proc.stderr.close()


def supported_plate(number):
    if not PLATE.fullmatch(number):
        return False
    serial = number[2:]
    letters = sum(c.isalpha() for c in serial)
    if len(serial) == 5:
        return letters <= 2
    # Cover common mainland small/large new-energy serials, including codes
    # introduced after D and F. Do not infer a missing province or letter.
    return 1 <= letters <= 2 and (serial[0].isalpha() or serial[-1].isalpha())


def nearby_spelling(first, second):
    if len(first) == len(second):
        return sum(a != b for a, b in zip(first, second)) <= 1
    short, long = sorted((first, second), key=len)
    return len(long) == len(short) + 1 and any(long[:i] + long[i+1:] == short for i in range(len(long)))


@dataclass
class CharacterVotes:
    support: collections.Counter = field(default_factory=collections.Counter)
    clear: collections.Counter = field(default_factory=collections.Counter)

    def add(self, letter, score, margin, alternate):
        self.support[letter] += score
        if alternate and alternate != letter:
            self.support[alternate] += max(0., score - margin)
        if score >= .70 and margin >= .26:
            self.clear[letter] += 1

    def passes(self, letter, frame_count):
        rival = max((mass for char, mass in self.support.items() if char != letter), default=0.)
        return self.clear[letter] >= 2 and self.support[letter] - rival >= .22 * frame_count


@dataclass
class PlateEvidence:
    by_length: dict = field(default_factory=dict)
    numbers: collections.Counter = field(default_factory=collections.Counter)
    lengths: collections.Counter = field(default_factory=collections.Counter)

    def add(self, obs):
        size = len(obs.text)
        if size not in self.by_length:
            self.by_length[size] = [CharacterVotes() for _ in obs.text]
        self.numbers[obs.text] += 1
        self.lengths[size] += 1
        for pos, letter, score, margin, alternate in zip(self.by_length[size], obs.text, obs.char_scores, obs.char_margins, obs.char_alternatives):
            pos.add(letter, score, margin, alternate)

    def verdict(self):
        name, count = self.numbers.most_common(1)[0]
        if count < 3 or count < .62 * sum(self.lengths.values()) or not supported_plate(name):
            return None
        positions = self.by_length[len(name)]
        if not all(pos.passes(char, self.lengths[len(name)]) for pos, char in zip(positions, name)):
            return None
        return name, min(pos.clear[char] for pos, char in zip(positions, name))


@dataclass
class Track:
    center: np.ndarray
    scale: float
    last: float
    votes: dict = field(default_factory=dict)
    evidence: PlateEvidence = field(default_factory=PlateEvidence)
    best_views: list = field(default_factory=list)
    smallest_scale: float = float("inf")
    velocity: np.ndarray = None

    def add(self, obs, sec):
        if self.votes:
            if sec <= self.last:
                return
            self.velocity = (obs.center - self.center) / (sec - self.last)
        self.center, self.scale, self.last = obs.center, obs.scale, sec
        self.votes.setdefault(obs.text, []).append((sec, obs.quality, obs.color, obs.box, obs.location_id))
        self.evidence.add(obs)
        self.smallest_scale = min(self.smallest_scale, obs.scale)
        # A large but blurry crop is less useful than a well-localized crop.
        # Keep a bounded set even when a parked car is visible for hours.
        view = (obs.scale * float(np.sqrt(max(0., obs.quality))), sec, obs)
        if len(self.best_views) < 24:
            heapq.heappush(self.best_views, view)
        else:
            heapq.heappushpop(self.best_views, view)

    def association_cost(self, obs, sec):
        width = max(self.scale, obs.scale, 1.)
        if min(self.scale, obs.scale) < width * .35:
            return None
        distance = np.linalg.norm(obs.center - self.center) / width
        if self.velocity is not None:
            advance = self.velocity * (sec - self.last)
            advance *= min(1., 1.5 * width / max(1., np.linalg.norm(advance)))
            predicted = self.center + advance
            distance = .35 * distance + .65 * np.linalg.norm(obs.center - predicted) / width
        if distance <= 4. and obs.text in self.votes:
            return float(distance)
        if distance <= 1.55 and any(nearby_spelling(obs.text, prior) for prior in self.votes):
            return 4. + float(distance)
        if distance <= .65 and min(self.scale, obs.scale) >= .7 * width and any(
            len(obs.text) == len(prior) and sum(a != b for a, b in zip(prior, obs.text)) == 2 for prior in self.votes
        ):
            return 8. + float(distance)
        return None

    def confirmed(self):
        verdict = self.evidence.verdict()
        if len(self.votes) > 1 and len(self.best_views) >= 3:
            best = sorted(self.best_views, reverse=True)
            # An approaching or receding car may be unreadable at one end of
            # its track. Independently validate its substantially larger views.
            top_three_width = min(obs.scale for _, _, obs in best[:3])
            if top_three_width >= 1.25 * self.smallest_scale:
                resolved = PlateEvidence()
                cutoff = .90 * best[2][0]
                for score, _, obs in best:
                    if score < cutoff:
                        break
                    resolved.add(obs)
                near = resolved.verdict()
                if near:
                    verdict = near
        if not verdict:
            return None
        name, min_clear = verdict
        hits = self.votes[name]
        count = len(hits)
        colors = collections.Counter(hit[2] for hit in hits if hit[2])
        color = ""
        if colors:
            candidate, freq = colors.most_common(1)[0]
            if freq >= max(3, .75*count):
                color = candidate
        times = [round(hit[0], 4) for hit in hits]
        best = max(hits, key=lambda h: h[1])
        boxes = [report_box(hit[0], hit[3]) for hit in hits if hit[3]]
        locations = {hit[4] for hit in hits if hit[4]}
        return name, {"start":times[0], "end":times[-1], "best":round(best[0],4), "hits":count,
                      "times":times, "boxes":boxes, "color":color, "brand":"", "model":"",
                      "minClearFrames":min_clear}, locations


class Tracks:
    def __init__(self, step):
        self.gap = max(.9, 2.5*step)
        self.live = []
        self.completed = []
        self.last_time = -float("inf")
        self.locations = Locations(step)

    def update(self, observations, sec, regions=(), captions=()):
        if sec <= self.last_time:
            return
        self.last_time = sec
        self.locations.update(regions, observations, sec, captions)
        retained = []
        for tr in self.live:
            if sec - tr.last <= self.gap:
                retained.append(tr)
            else:
                event = tr.confirmed()
                if event:
                    self.completed.append(event)
        self.live = retained
        # The detector may return overlapping views of one physical plate.
        # Keep one vote per location and timestamp before associating vehicles.
        unique = []
        for obs in sorted(observations, key=lambda o: -o.quality):
            if not any((obs.box and other.box and match_cost(obs.box, other.box, True) is not None) or
                       (np.linalg.norm(obs.center - other.center) < .20 * min(obs.scale, other.scale)
                        and nearby_spelling(obs.text, other.text)) for other in unique):
                unique.append(obs)
        # Allocate all exact/nearby matches together so an early uncertain read
        # cannot steal the track belonging to a second car in this same frame.
        edges = []
        for i, obs in enumerate(unique):
            for j, track in enumerate(self.live):
                cost = track.association_cost(obs, sec)
                if cost is not None:
                    edges.append((cost, i, j))
        used_obs, used_tracks = set(), set()
        candidates_per_obs = collections.Counter(i for _, i, _ in edges)
        candidates_per_track = collections.Counter(j for _, _, j in edges)
        for cost, i, j in sorted(edges):
            if cost >= 8. and (candidates_per_obs[i] > 1 or candidates_per_track[j] > 1):
                continue
            if i not in used_obs and j not in used_tracks:
                self.live[j].add(unique[i], sec)
                used_obs.add(i)
                used_tracks.add(j)
        for i, obs in enumerate(unique):
            if i not in used_obs:
                track = Track(obs.center, obs.scale, sec)
                track.add(obs, sec)
                self.live.append(track)

    def result(self):
        grouped = {}
        confirmed_ids = set()
        for event in self.completed + [tr.confirmed() for tr in self.live]:
            if event:
                name, data, location_ids = event
                grouped.setdefault(name, []).append(data)
                confirmed_ids.update(location_ids)
        plates = [{"number": name, "events":sorted(events,key=lambda e:e["start"])} for name,events in grouped.items()]
        return {"plates":plates, "suspects":self.locations.unresolved(confirmed_ids)}

    def snapshot(self):
        return self.result()["plates"]


def main():
    source, result, progress, cancel = map(Path, sys.argv[1:5])
    step = min(2., max(.08, float(sys.argv[5]) if len(sys.argv)>5 else .30))
    weather_review = len(sys.argv) > 6 and sys.argv[6] == "weather"
    snapshot_file = progress.parent/"partial.json"
    duration, sec, scanned, version = 0., 0., 0, 0
    base = {"engine":"ensemble-geometry-v6", "interval":step, "nightEnhancedFrames":0,
            "weatherReview":weather_review, "weatherEnhancedFrames":0}

    def update(message, english, status="running"):
        pct = min(99, int(sec*100/duration)) if duration>0 else 0
        write_json(progress, {"status":status,"message":message,"messageEn":english,"frames":scanned,"seconds":sec,
                              "duration":duration,"progress":100 if status=="complete" else pct,"partialVersion":version,
                              "nightEnhancedFrames":base["nightEnhancedFrames"],
                              "weatherEnhancedFrames":base["weatherEnhancedFrames"]})

    try:
        if cancel.exists():
            raise Cancelled()
        update("正在加载本机多引擎车牌检测与识读模型", "Loading local plate detection and recognition models")
        duration, stream = video_info(source)
        preserve_levels = has_subblack_detail(source, duration, stream, cancel)
        engine = PlateModel(weather_review=weather_review)
        base["engineCalls"] = engine.calls
        tracks = Tracks(step)
        last_partial = 0.
        last_progress = 0.
        # Decode a denser cadence so a new candidate can be corroborated quickly.
        interval = min(step, max(.10,step/2))
        next_due = 0.
        partial_signature = ()
        for sec, image in frames(source, interval, cancel, preserve_levels):
            if cancel.exists():
                raise Cancelled()
            if sec+.035 < next_due:
                continue
            obs = engine.recognize(image,sec)
            if engine.enhanced_this_frame:
                base["nightEnhancedFrames"] += 1
            if engine.weather_this_frame:
                base["weatherEnhancedFrames"] += 1
            scanned += 1
            tracks.update(obs,sec,engine.regions,engine.caption_regions)
            # Until 3 votes, sample the next original frame on the denser grid.
            pending = any(tr.last==sec and max(map(len,tr.votes.values()))<3 for tr in tracks.live)
            # Temporary obscuration by droplets or a wiper can last for just
            # one sample. Inspect intervening original frames in poor visibility.
            possible = any(loc.last == sec and loc.hits < 3 and loc.best_score >= .55 for loc in tracks.locations.live)
            next_due = sec + (interval if pending or possible or engine.weather_this_frame or weather_review else step)
            now = time.monotonic()
            if now - last_partial >= max(2., min(24., len(tracks.completed)/12.)) or (not version and (obs or possible)):
                snapshot = tracks.result()
                last_partial = now
                signature = (tuple((plate["number"], tuple((e["start"],e["end"],e["hits"]) for e in plate["events"])) for plate in snapshot["plates"]),
                             tuple((s["start"],s["end"],s["best"],s["boxes"][0]["x"],s["boxes"][0]["y"]) for s in snapshot["suspects"]))
                if signature != partial_signature:
                    version += 1
                    write_json(snapshot_file, dict(snapshot, partialVersion=version))
                    partial_signature = signature
            if now - last_progress > .4:
                if engine.weather_this_frame:
                    update("正在增强雨雾画面的局部对比度，并跨帧核对", "Enhancing local contrast in rain or fog and verifying plates across frames")
                elif engine.enhanced_this_frame:
                    update("正在以低光增强定位车牌并跨帧核对", "Enhancing low-light frames and verifying plates across frames")
                else:
                    update("正在定位实体车牌并跨帧核对号码", "Locating plates and verifying their numbers across frames")
                last_progress = now
        if not scanned:
            raise DecodeError("未读到带时间戳的有效视频帧。", "No usable video frames with timestamps were found.")
        final = tracks.result()
        version += 1
        write_json(snapshot_file, dict(final, partialVersion=version))
        doc = dict(base, status="complete", **final, message="分析完成", messageEn="Analysis complete")
        code = 0
    except Cancelled:
        doc = dict(base,status="cancelled",plates=[],message="已取消识别",messageEn="Recognition stopped")
        code = 2
    except (DecodeError, subprocess.TimeoutExpired) as exc:
        doc = dict(base,status="error",plates=[],errorCode="decode",message=str(exc),
                   messageEn=exc.english if isinstance(exc, DecodeError) else str(exc))
        code = 1
    except Exception as exc:
        doc = dict(base,status="error",plates=[],errorCode="processing",message="本地车牌识别失败。 "+str(exc),
                   messageEn="Local plate recognition failed. "+str(exc))
        code = 1
    doc.update(duration=duration,frames=scanned)
    write_json(result,doc)
    update(doc["message"],doc["messageEn"],doc["status"])
    return code


if __name__=="__main__":
    sys.exit(main())
