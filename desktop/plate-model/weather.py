"""Local contrast recovery for low-visibility footage. No synthesized frames."""

import cv2
import numpy as np


def visibility_profile(thumbnail):
    # Ignore the outer edge and letterboxing. A fog veil lifts dark objects
    # across a sizeable part of the field and reduces their local contrast.
    h, w = thumbnail.shape[:2]
    y, x = h // 8, w // 10
    core = thumbnail[y:h-y, x:w-x]
    gray = cv2.cvtColor(core, cv2.COLOR_BGR2GRAY)
    dark = core.min(axis=2)
    p10, p90 = np.percentile(gray, [10, 90])
    if p90 - p10 < 3:
        return False, False, False, False
    tiles = cv2.resize(gray, (48, 32), interpolation=cv2.INTER_AREA).astype(np.float32)
    blocks = tiles.reshape(4, 8, 6, 8).transpose(0, 2, 1, 3)
    block_spread = np.std(blocks, axis=(2, 3))
    local_spread = np.median(block_spread)
    haze = np.percentile(dark, 15) > 62 and p90-p10 < 148 and local_spread < 24
    # A bank of fog may obscure just the road while the sky or verge remains
    # clear. Require several flat tiles, rather than one untextured surface.
    flat_fog = haze and np.count_nonzero(block_spread < 10) >= 6
    # At thumbnail scale a shower can leave many short, narrow bright strokes.
    # Require a common near-vertical orientation spread across the scene.
    residue = cv2.morphologyEx(gray, cv2.MORPH_TOPHAT, np.ones((3, 3), np.uint8))
    mask = np.uint8(residue > max(13., np.percentile(residue, 97)))
    contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    cells, count = set(), 0
    for contour in contours:
        left, top, width, height = cv2.boundingRect(contour)
        if 4 <= height <= 15 and 1 <= width <= .55 * height:
            count += 1
            cells.add((4 * left // gray.shape[1], 4 * top // gray.shape[0]))
    return True, bool(haze), count >= 10 and len(cells) >= 5, bool(flat_fog)


def local_fog_view(image):
    # Use local per-channel statistics to recover residual plate strokes when
    # the veiling light is uneven. Bound the gain to limit compression noise.
    filtered = cv2.medianBlur(image, 3)
    h, w = image.shape[:2]
    reduced = cv2.resize(filtered, (max(1, w//4), max(1, h//4)),
                         interpolation=cv2.INTER_AREA).astype(np.float32)
    side = max(7, min(21, round(max(w, h) / 90))) | 1
    mean = cv2.boxFilter(reduced, -1, (side, side))
    variance = cv2.boxFilter(reduced * reduced, -1, (side, side)) - mean * mean
    gains = np.clip(35 / np.sqrt(np.maximum(variance, 4)), 1., 8.)
    out = np.empty_like(image)
    for channel in range(3):
        background = cv2.resize(mean[:, :, channel], (w, h))
        gain = cv2.resize(gains[:, :, channel], (w, h))
        detail = filtered[:, :, channel] - background
        out[:, :, channel] = np.clip(126 + .38 * (background - 130) + gain * detail, 0, 255)
    return out


def suppress_streaks(image):
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    top = cv2.morphologyEx(gray, cv2.MORPH_TOPHAT, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (9, 9)))
    streaks = np.zeros_like(gray)
    for shift in (-4, -2, 0, 2, 4):
        line = np.zeros((13, 9), np.uint8)
        cv2.line(line, (4-shift, 0), (4+shift, 12), 1, 1)
        streaks = cv2.max(streaks, cv2.morphologyEx(top, cv2.MORPH_OPEN, line))
    mask = cv2.dilate(np.uint8(streaks > 3), np.ones((3, 3), np.uint8))
    if np.mean(mask) < .008:
        return image
    # Only bright, elongated outliers are eligible for removal in this view.
    return np.where(mask[:, :, None], np.minimum(image, cv2.medianBlur(image, 7)), image)


def weather_view(image, thumb, haze):
    image = suppress_streaks(image)
    if haze:
        # Estimate a smooth transmission map on a thumbnail. A bright,
        # reasonably neutral patch supplies the atmospheric light estimate.
        small = thumb.astype(np.float32)
        kernel = np.ones((5, 5), np.uint8)
        dark = cv2.erode(small.min(axis=2), kernel)
        air_pixels = small[dark >= np.percentile(dark, 98)]
        air = np.maximum(100., np.percentile(air_pixels, 85, axis=0)).astype(np.float32)
        density = cv2.erode((small / air).min(axis=2), kernel)
        transmission = np.clip(1. - .90 * density, .22, 1.)
        transmission = cv2.GaussianBlur(transmission, (0, 0), 2)
        t = cv2.resize(transmission, (image.shape[1], image.shape[0]), interpolation=cv2.INTER_LINEAR)
        restored = np.clip((image.astype(np.float32) - air) / t[:, :, None] + air, 0, 255).astype(np.uint8)
    else:
        restored = image
    ycc = cv2.cvtColor(restored, cv2.COLOR_BGR2YCrCb)
    luma = ycc[:, :, 0]
    if not haze:
        # Suppress isolated bright streaks for the alternate detector view.
        # Keep the original image and its strokes available to the reader.
        middle = cv2.medianBlur(luma, 3)
        excess = cv2.subtract(luma, middle)
        luma = cv2.subtract(luma, (np.maximum(excess.astype(np.int16) - 12, 0) // 2).astype(np.uint8))
    local = cv2.createCLAHE(clipLimit=2.6, tileGridSize=(8, 8)).apply(luma)
    ycc[:, :, 0] = cv2.addWeighted(local, .72, luma, .28, 0)
    return cv2.cvtColor(ycc, cv2.COLOR_YCrCb2BGR)
