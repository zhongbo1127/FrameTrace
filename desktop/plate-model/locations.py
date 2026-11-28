"""Track physical plate detections, including plates with no verified reading."""

from dataclasses import dataclass


def report_box(seconds, box):
    return dict(t=round(seconds, 4), x=box[0], y=box[1], w=box[2], h=box[3])


def overlap(a, b):
    """Intersection over the smaller box, with a separate relative size check."""
    x = max(0., min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0]))
    y = max(0., min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]))
    return x * y / max(1e-12, min(a[2] * a[3], b[2] * b[3]))


def match_cost(a, b, same_frame=False):
    if min(a[2], b[2]) < .50 * max(a[2], b[2]) or min(a[3], b[3]) < .44 * max(a[3], b[3]):
        return None
    dx = abs(a[0] + a[2]/2 - b[0] - b[2]/2) / max(a[2], b[2])
    dy = abs(a[1] + a[3]/2 - b[1] - b[3]/2) / max(a[3], b[3])
    shared = overlap(a, b)
    if same_frame:
        if shared < .43 or dx > .40 or dy > .48:
            return None
    elif dx > 1.35 or dy > 1.45:
        return None
    return dx + .7*dy + .4*(1-shared)


@dataclass
class Location:
    identifier: int
    start: float
    last: float
    box: tuple
    best_time: float
    best_box: tuple
    best_score: float
    hits: int = 1
    confident_hits: int = 0
    caption_frames: int = 0
    velocity: tuple = (0., 0.)

    def update(self, box, score, seconds):
        dt = seconds - self.last
        dx = box[0] + box[2]/2 - self.box[0] - self.box[2]/2
        dy = box[1] + box[3]/2 - self.box[1] - self.box[3]/2
        self.velocity = (dx/dt, dy/dt)
        self.box, self.last = box, seconds
        self.hits += 1
        self.confident_hits += int(score >= .55)
        if score > self.best_score:
            self.best_box, self.best_score, self.best_time = box, score, seconds

    def cost(self, box, seconds):
        dt = seconds - self.last
        x, y, w, h = self.box
        vx, vy = self.velocity
        predicted = (x + max(-w, min(w, vx*dt)), y + max(-h, min(h, vy*dt)), w, h)
        return match_cost(predicted, box)

    def reviewable(self):
        # A single exceptionally strong physical detection is useful for brief
        # drive-bys. More moderate geometry must repeat in independent frames.
        if self.caption_frames and self.caption_frames >= .25 * self.hits:
            return False
        return self.best_score >= .88 or (self.confident_hits >= 2 and self.best_score >= .67)

    def report(self):
        return {"start":round(self.start,4), "end":round(self.last,4), "best":round(self.best_time,4),
                "hits":self.hits, "boxes":[report_box(self.best_time, self.best_box)]}


class Locations:
    def __init__(self, step):
        self.gap = max(.60, min(2.5*step, 2.5))
        self.next_id = 1
        self.live = []
        self.completed = []

    def update(self, detections, observations, seconds, captions=()):
        active = []
        for loc in self.live:
            if seconds - loc.last <= self.gap:
                active.append(loc)
            elif loc.reviewable():
                self.completed.append(loc)
        self.live = active
        distinct = []
        for box, score in sorted(detections, key=lambda item: -item[1]):
            if box and not any(match_cost(box, other, True) is not None for other, _ in distinct):
                distinct.append((box, score))
        edges = []
        for i, (box, _) in enumerate(distinct):
            for j, loc in enumerate(self.live):
                cost = loc.cost(box, seconds)
                if cost is not None:
                    edges.append((cost, i, j))
        assigned, used = {}, set()
        for _, i, j in sorted(edges):
            if i not in assigned and j not in used:
                loc = self.live[j]
                loc.update(*distinct[i], seconds)
                assigned[i] = loc.identifier
                used.add(j)
        for i, (box, score) in enumerate(distinct):
            if i not in assigned:
                loc = Location(self.next_id, seconds, seconds, box, seconds, box, score,
                               confident_hits=int(score >= .55))
                self.next_id += 1
                self.live.append(loc)
                assigned[i] = loc.identifier
        if captions:
            caption_ids = {assigned[i] for i, (box, _) in enumerate(distinct)
                           if any(match_cost(box, caption, True) is not None for caption in captions)}
            for loc in self.live:
                if loc.identifier in caption_ids:
                    loc.caption_frames += 1
        for obs in observations:
            if not obs.box:
                continue
            nearest = [(cost, assigned[i]) for i, (box, _) in enumerate(distinct)
                       if (cost := match_cost(obs.box, box, True)) is not None]
            if nearest:
                obs.location_id = min(nearest)[1]

    def unresolved(self, confirmed_ids):
        locations = (loc for group in (self.completed, self.live) for loc in group
                     if loc.identifier not in confirmed_ids and loc.reviewable())
        return sorted((loc.report() for loc in locations), key=lambda event: event["best"])
