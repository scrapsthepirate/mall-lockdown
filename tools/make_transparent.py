#!/usr/bin/env python3
"""
Key the baked background out of the generated shop icons.

── THE TWO BUGS THIS SCRIPT EXISTS TO AVOID ──

1. FLOOD LEAK.
   cv2.floodFill WITHOUT FLOODFILL_FIXED_RANGE compares each pixel to its
   NEIGHBOUR rather than to the seed. On a smooth radial-gradient
   background that lets the fill walk one pixel at a time across the
   entire image, straight through the artwork - measured 97-99% of the
   image "background". FIXED_RANGE compares against the seed colour.

2. THE BIMODAL SEAM RING.
   Several icons are a dark navy rounded-rect sitting on white, so the
   background is TWO very different colours. Any single background
   estimate matches neither, and the antialiased seam where white meets
   navy reads as "far from background" - surviving as a bright rounded
   rectangle outline around the finished icon.

   Fixed by treating the background as a SET OF LINE SEGMENTS in colour
   space, not a set of points: a pixel that is a linear blend of two
   background colours IS background, because that is precisely what an
   antialiased seam between them is.

── PIPELINE ──
  1. FLOOD   - FIXED_RANGE, seeded from the border. Gives trustworthy
               samples of "definitely background".
  2. PALETTE - k-means those samples into a few colours (navy, white, and
               the stops along the radial gradient).
  3. SEGMENTS- distance to the nearest point on any palette-to-palette
               segment. Kills the seam ring.
  4. HOLES   - a transparent region that does NOT touch the image border
               is interior artwork (the thick dark cartoon outline), not
               background. Force it opaque. This is what lets us key out
               near-black background without chewing the outline.
  5. CLEAN   - un-blend edge pixels against the background colour behind
               them, or the icon keeps a dark fringe when composited onto
               anything lighter than the original background.
"""

import glob
import os

import cv2
import numpy as np
from PIL import Image

SRC_DIR = os.path.join(os.path.dirname(__file__), "..", "assets", "shop-icons")
OUT_DIR = os.path.join(SRC_DIR, "transparent")
UPLOAD_DIR = os.path.join(SRC_DIR, "upload-512")

FLOOD_TOL = 30       # per-channel, vs the SEED colour (fixed range)
N_BG_CLUSTERS = 6
SOFT_LO = 18.0       # <= this colour-distance from bg -> transparent
SOFT_HI = 60.0       # >= this colour-distance from bg -> opaque


def border_flood(bgr: np.ndarray) -> np.ndarray:
    """Background connected to the border, compared against seed colour."""
    h, w = bgr.shape[:2]
    ff = np.zeros((h + 2, w + 2), np.uint8)
    flags = (4 | (255 << 8) | cv2.FLOODFILL_MASK_ONLY
             | cv2.FLOODFILL_FIXED_RANGE)
    scratch = bgr.copy()

    seeds = []
    for x in range(0, w, 2):
        seeds += [(x, 0), (x, h - 1)]
    for y in range(0, h, 2):
        seeds += [(0, y), (w - 1, y)]

    for (x, y) in seeds:
        if ff[y + 1, x + 1] == 0:
            cv2.floodFill(scratch, ff, (x, y), 0,
                          (FLOOD_TOL,) * 3, (FLOOD_TOL,) * 3, flags)
    return ff[1:-1, 1:-1].copy()


def bg_palette(bgr: np.ndarray, bg_mask: np.ndarray) -> np.ndarray:
    px = bgr[bg_mask > 0].astype(np.float32)
    if len(px) < N_BG_CLUSTERS:
        return np.array([[20.0, 26.0, 39.0]], np.float32)
    if len(px) > 60000:
        idx = np.random.default_rng(0).choice(len(px), 60000, replace=False)
        px = px[idx]
    crit = (cv2.TERM_CRITERIA_EPS + cv2.TERM_CRITERIA_MAX_ITER, 30, 0.5)
    _, _, centers = cv2.kmeans(px, N_BG_CLUSTERS, None, crit, 4,
                               cv2.KMEANS_PP_CENTERS)
    return centers.astype(np.float32)


def dist_to_palette_segments(bgr: np.ndarray, palette: np.ndarray):
    """
    Distance from each pixel to the nearest point on the background colour
    set, where that set is every palette colour AND every straight segment
    between two palette colours.

    Including the segments is what handles antialiased seams between two
    different background colours (white frame meeting navy panel).
    """
    h, w = bgr.shape[:2]
    flat = bgr.reshape(-1, 3).astype(np.float32)

    d = np.linalg.norm(flat[:, None, :] - palette[None, :, :], axis=2)
    best = d.min(axis=1)
    closest = palette[d.argmin(axis=1)]

    k = len(palette)
    for i in range(k):
        for j in range(i + 1, k):
            a, b = palette[i], palette[j]
            ab = b - a
            denom = float(ab @ ab)
            if denom < 1e-6:
                continue
            t = np.clip(((flat - a) @ ab) / denom, 0.0, 1.0)
            proj = a + t[:, None] * ab
            dist = np.linalg.norm(flat - proj, axis=1)
            better = dist < best
            best = np.where(better, dist, best)
            closest = np.where(better[:, None], proj, closest)

    return best.reshape(h, w), closest.reshape(h, w, 3)


def fill_interior(alpha: np.ndarray) -> np.ndarray:
    """
    Any transparent region not touching the image border is interior
    artwork, not background - the thick near-black cartoon outline is the
    main victim otherwise. Force those regions fully opaque.
    """
    h, w = alpha.shape
    clear = (alpha < 0.5).astype(np.uint8)
    n, labels, stats, _ = cv2.connectedComponentsWithStats(clear, 4)
    if n <= 1:
        return alpha

    border_labels = set(np.unique(labels[0]))
    border_labels |= set(np.unique(labels[h - 1]))
    border_labels |= set(np.unique(labels[:, 0]))
    border_labels |= set(np.unique(labels[:, w - 1]))
    border_labels.discard(0)

    is_bg = np.zeros(n, bool)
    for lab in border_labels:
        is_bg[lab] = True

    interior_clear = (clear > 0) & (~is_bg[labels])
    out = alpha.copy()
    out[interior_clear] = 1.0
    return out


def despeckle(alpha: np.ndarray, min_area: int = 120) -> np.ndarray:
    """
    Drop tiny isolated visible specks.

    The keyer leaves a handful of 4-13 pixel crumbs in the corners (JPEG-ish
    noise in the source that sat just outside the background tolerance).
    They're invisible at 46px but they inflate the subject bounding box,
    which then defeats the auto-crop below.
    """
    solid = (alpha > 0.1).astype(np.uint8)
    n, labels, stats, _ = cv2.connectedComponentsWithStats(solid, 8)
    if n <= 1:
        return alpha
    out = alpha.copy()
    for i in range(1, n):
        if stats[i, cv2.CC_STAT_AREA] < min_area:
            out[labels == i] = 0.0
    return out


def autocrop_square(rgba: np.ndarray, margin: float = 0.04) -> np.ndarray:
    """
    Trim dead transparent padding, then re-pad to a square with a small even
    margin. Without this the icons render at inconsistent visual sizes in the
    shop rows - one crate filling its box, another floating small inside it.
    """
    alpha = rgba[..., 3]
    ys, xs = np.where(alpha > 25)
    if len(xs) == 0:
        return rgba
    y0, y1 = ys.min(), ys.max() + 1
    x0, x1 = xs.min(), xs.max() + 1
    crop = rgba[y0:y1, x0:x1]

    ch, cw = crop.shape[:2]
    side = int(max(ch, cw) * (1.0 + 2 * margin))
    out = np.zeros((side, side, 4), np.uint8)
    oy, ox = (side - ch) // 2, (side - cw) // 2
    out[oy:oy + ch, ox:ox + cw] = crop
    return out


def process(path: str, out_path: str) -> dict:
    bgr = cv2.imread(path, cv2.IMREAD_COLOR)

    flooded = border_flood(bgr)
    flooded = cv2.morphologyEx(flooded, cv2.MORPH_OPEN,
                               np.ones((3, 3), np.uint8), 1)

    palette = bg_palette(bgr, flooded)
    dist, bg_est = dist_to_palette_segments(bgr, palette)

    alpha = np.clip((dist - SOFT_LO) / (SOFT_HI - SOFT_LO), 0.0, 1.0)
    alpha = fill_interior(alpha)
    alpha = despeckle(alpha)
    alpha = cv2.GaussianBlur(alpha, (3, 3), 0)

    # --- edge decontamination ---
    a3 = alpha[..., None]
    obs = bgr.astype(np.float32)
    with np.errstate(divide="ignore", invalid="ignore"):
        true = (obs - bg_est * (1.0 - a3)) / np.maximum(a3, 1e-3)
    blend = (alpha > 0.02) & (alpha < 0.98)
    out_rgb = obs.copy()
    out_rgb[blend] = true[blend]
    out_rgb = np.clip(out_rgb, 0, 255)

    # Fully transparent pixels keep the subject's colour rather than the old
    # background colour, so mipmaps/bilinear filtering can't bleed navy in.
    out_rgb[alpha < 0.02] = 0

    rgba = np.dstack([out_rgb[..., ::-1], alpha * 255.0]).astype(np.uint8)
    rgba = autocrop_square(rgba)
    Image.fromarray(rgba, "RGBA").save(out_path)

    h, w = alpha.shape
    m = int(h * 0.06)
    ring = np.concatenate([alpha[:m].ravel(), alpha[-m:].ravel(),
                           alpha[:, :m].ravel(), alpha[:, -m:].ravel()])
    return {
        "solid": float((alpha > 0.98).mean()) * 100,
        "clear": float((alpha < 0.02).mean()) * 100,
        "ring": float(ring.mean()) * 255,
    }


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    os.makedirs(UPLOAD_DIR, exist_ok=True)

    files = sorted(f for f in glob.glob(os.path.join(SRC_DIR, "*.png"))
                   if not os.path.basename(f).startswith("_"))
    worst = 0.0
    for src in files:
        name = os.path.basename(src)
        out = os.path.join(OUT_DIR, name)
        st = process(src, out)
        worst = max(worst, st["ring"])

        Image.open(out).resize((512, 512), Image.LANCZOS).save(
            os.path.join(UPLOAD_DIR, name), optimize=True)

        flag = "  <-- CHECK" if st["ring"] > 3 else ""
        kb = round(os.path.getsize(os.path.join(UPLOAD_DIR, name)) / 1024)
        print(f"{name:30s} solid {st['solid']:5.1f}%  clear {st['clear']:5.1f}%  "
              f"edge-ring {st['ring']:6.2f}  -> {kb}KB{flag}")
    print(f"\nworst edge-ring alpha: {worst:.2f} (want < 3)")


if __name__ == "__main__":
    main()
