"""Pure OpenCV preprocessing pipeline for handwritten answer photographs.

Includes paper-sheet ROI isolation (when non-paper desk borders are visible),
IAM-domain illumination & contrast normalization, unbroken-stroke strikethrough
word erasure (preserving superscript corrections), ruled-line/crease suppression,
projection-profile deskewing, blur/blank quality gates, and dynamic-programming
minimum-ink seam line segmentation.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import io
import math
from typing import Protocol

import cv2
import numpy as np
from PIL import Image, ImageOps


class PreprocessingConfig(Protocol):
    blur_laplacian_min: float
    blank_fg_ratio_min: float
    max_lines: int


@dataclass
class PreprocessResult:
    lines: list[np.ndarray]
    full_crop_rgb: np.ndarray
    blur_score: float
    fg_ratio: float
    deskew_angle: float
    line_count: int
    is_blurred: bool
    is_blank: bool
    line_fallback: bool
    flags: list[str] = field(default_factory=list)


def load_image_bytes(raw: bytes) -> np.ndarray:
    """Decode raw image bytes into an EXIF-oriented RGB uint8 numpy array. Raises ValueError if corrupt."""
    if not raw:
        raise ValueError("Empty image payload")
    try:
        with Image.open(io.BytesIO(raw)) as pil_img:
            oriented = ImageOps.exif_transpose(pil_img).convert("RGB")
            arr = np.array(oriented, dtype=np.uint8, copy=True)
            if arr.size > 0:
                return np.ascontiguousarray(arr)
    except Exception:
        pass
    buf = np.frombuffer(raw, dtype=np.uint8)
    bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
    if bgr is None or bgr.size == 0:
        raise ValueError("Unable to decode image bytes")
    return cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)


def compute_laplacian_variance(gray: np.ndarray) -> float:
    """Estimate image sharpness via variance of the Laplacian operator."""
    if gray.size == 0:
        return 0.0
    return float(cv2.Laplacian(gray, cv2.CV_64F).var())


def normalize_illumination(gray: np.ndarray) -> np.ndarray:
    """Remove uneven desk/phone lighting and cast shadows via scale-adaptive background division."""
    if gray.size == 0:
        return gray
    if int(gray.max()) - int(gray.min()) < 15:
        return gray
    h, w = gray.shape[:2]
    scale = min(1.0, 720.0 / max(h, w))
    if scale < 1.0:
        sw = max(8, int(round(w * scale)))
        sh = max(8, int(round(h * scale)))
        small = cv2.resize(gray, (sw, sh), interpolation=cv2.INTER_AREA)
        dil = cv2.dilate(small, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (15, 15)))
        bg_small = cv2.GaussianBlur(dil, (0, 0), sigmaX=12.0, sigmaY=12.0)
        bg = cv2.resize(bg_small, (w, h), interpolation=cv2.INTER_CUBIC)
    else:
        sigma = max(18.0, min(h, w) / 8.0)
        dilated = cv2.dilate(gray, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (11, 11)))
        bg = cv2.GaussianBlur(dilated, (0, 0), sigmaX=sigma, sigmaY=sigma)
    return cv2.divide(gray, np.maximum(bg, 1), scale=255)


def otsu_binarise(gray: np.ndarray) -> np.ndarray:
    """Binarise greyscale page with illumination normalization + Otsu threshold.

    Returns binary_inv (ink=255, bg=0).
    """
    if gray.size == 0:
        return np.zeros((0, 0), dtype=np.uint8)
    norm_gray = normalize_illumination(gray)
    # Guard uniform / near-blank images where Otsu thresholding produces arbitrary splits.
    if int(norm_gray.max()) - int(norm_gray.min()) < 22:
        return np.zeros_like(gray, dtype=np.uint8)
    _, binary_inv = cv2.threshold(norm_gray, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)
    return binary_inv


def suppress_ruled_lines(binary_inv: np.ndarray) -> np.ndarray:
    """Remove thin long horizontal notebook rules or paper creases from a binary mask."""
    if binary_inv.size == 0:
        return binary_inv
    height, width = binary_inv.shape[:2]
    if width < 60 or height < 20:
        return binary_inv

    kernel_len = max(45, int(width * 0.34))
    horiz_kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (kernel_len, 1))
    detected_rules = cv2.morphologyEx(binary_inv, cv2.MORPH_OPEN, horiz_kernel)
    if int(np.count_nonzero(detected_rules)) == 0:
        return binary_inv

    # Only subtract thin rule/crease bands (<= 5 px tall) so thick horizontal letter strokes remain.
    vert_check = cv2.morphologyEx(
        detected_rules,
        cv2.MORPH_OPEN,
        cv2.getStructuringElement(cv2.MORPH_RECT, (1, 6)),
    )
    thin_rules = cv2.subtract(detected_rules, vert_check)
    thin_rules = cv2.dilate(thin_rules, cv2.getStructuringElement(cv2.MORPH_RECT, (1, 3)))
    return cv2.subtract(binary_inv, thin_rules)


def isolate_paper_roi(rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray | None]:
    """Isolate bright low-saturation paper sheet when outer borders contain non-paper desk/background."""
    h, w = rgb.shape[:2]
    if h < 80 or w < 80:
        return rgb, None

    hsv = cv2.cvtColor(rgb, cv2.COLOR_RGB2HSV)
    s = hsv[:, :, 1]
    v = hsv[:, :, 2]

    bh = max(4, int(h * 0.04))
    bw = max(4, int(w * 0.04))
    border_mask = np.zeros((h, w), dtype=bool)
    border_mask[:bh, :] = True
    border_mask[-bh:, :] = True
    border_mask[:, :bw] = True
    border_mask[:, -bw:] = True

    # Skip ROI clipping when outer borders are already predominantly white/grey paper.
    non_paper_border = float(np.mean((s[border_mask] >= 68) | (v[border_mask] < 90)))
    if non_paper_border < 0.18:
        return rgb, None

    v_hi = float(np.percentile(v, 85.0))
    v_thresh = max(108, int(v_hi * 0.62))
    paper_mask = ((s < 66) & (v >= v_thresh)).astype(np.uint8) * 255

    k_close = max(17, int(min(h, w) * 0.022) | 1)
    k_open = max(25, int(min(h, w) * 0.040) | 1)
    closed = cv2.morphologyEx(
        paper_mask,
        cv2.MORPH_CLOSE,
        cv2.getStructuringElement(cv2.MORPH_RECT, (k_close, k_close)),
    )
    opened = cv2.morphologyEx(
        closed,
        cv2.MORPH_OPEN,
        cv2.getStructuringElement(cv2.MORPH_RECT, (k_open, k_open)),
    )

    num_labels, labels, stats, _ = cv2.connectedComponentsWithStats(opened)
    if num_labels <= 1:
        return rgb, None

    img_area = h * w
    best_idx = 1 + int(np.argmax(stats[1:, cv2.CC_STAT_AREA]))
    area = int(stats[best_idx, cv2.CC_STAT_AREA])
    if area < 0.15 * img_area or area > 0.95 * img_area:
        return rgb, None

    # Fill 100% of interior contours so dark ink inside the paper sheet is never treated as non-paper.
    comp_u8 = (labels == best_idx).astype(np.uint8) * 255
    contours, _ = cv2.findContours(comp_u8, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    filled_paper = np.zeros_like(comp_u8)
    cv2.drawContours(filled_paper, contours, -1, 255, thickness=cv2.FILLED)

    rim = max(10, int(min(h, w) * 0.028))
    inner_mask = (
        cv2.erode(
            filled_paper,
            cv2.getStructuringElement(cv2.MORPH_RECT, (rim, rim)),
        )
        > 0
    )
    if int(np.count_nonzero(inner_mask)) < 0.10 * img_area:
        inner_mask = filled_paper > 0

    ys, xs = np.where(inner_mask)
    y0, y1 = int(ys.min()), int(ys.max()) + 1
    x0, x1 = int(xs.min()), int(xs.max()) + 1

    cropped = rgb[y0:y1, x0:x1].copy()
    sub_mask = inner_mask[y0:y1, x0:x1]
    paper_color = np.median(cropped[sub_mask], axis=0).astype(np.uint8)
    cropped[~sub_mask] = paper_color
    return np.ascontiguousarray(cropped), sub_mask


def to_iam_ink_and_mask(
    rgb: np.ndarray,
    valid_mask: np.ndarray | None = None,
) -> tuple[np.ndarray, np.ndarray]:
    """Normalize shaded/blue-tinted camera paper to IAM crisp dark-ink-on-255-white + layout mask.

    Preserves faint blue ballpoint strokes in `iam_gray` via gamma absorption boost while returning
    a clean Otsu-anchored `layout_bin` free of soft border shading for exact line/column cropping.
    """
    if rgb.size == 0:
        return np.zeros((0, 0), dtype=np.uint8), np.zeros((0, 0), dtype=np.uint8)

    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
    min_ch = np.min(rgb, axis=2)
    ink_src = cv2.addWeighted(gray, 0.5, min_ch, 0.5, 0)

    norm = normalize_illumination(ink_src)
    if valid_mask is not None and valid_mask.shape == norm.shape:
        norm = norm.copy()
        norm[~valid_mask] = 255

    if int(norm.max()) - int(norm.min()) < 22:
        return np.full_like(gray, 255), np.zeros_like(gray)

    bg_med = float(np.percentile(norm, 75.0))
    bg_band = norm[norm >= bg_med - 12]
    mad = float(np.median(np.abs(bg_band.astype(np.float32) - bg_med))) if bg_band.size else 2.0
    white_cut = min(246.0, bg_med - max(5.5, 3.3 * mad))
    dark_ref = float(np.percentile(norm, 1.5))
    denom = max(20.0, white_cut - dark_ref)

    absorption = np.clip((white_cut - norm.astype(np.float32)) / denom, 0.0, 1.0)
    boosted = np.power(absorption, 0.83)
    iam_gray = np.clip(255.0 - boosted * 239.0, 14.0, 255.0).astype(np.uint8)
    iam_gray[norm >= white_cut] = 255
    if valid_mask is not None and valid_mask.shape == iam_gray.shape:
        iam_gray[~valid_mask] = 255

    # Keep faint blue ballpoint strokes (< 218) so light line endings ('of', 'molecules') are never clipped,
    # while stripping narrow shadow smudges that touch the outer image boundary.
    layout_bin = (iam_gray < 218).astype(np.uint8) * 255
    h, w = layout_bin.shape[:2]
    edge_band = max(4, int(min(h, w) * 0.018))
    n_cc, cc_lbl, cc_st, _ = cv2.connectedComponentsWithStats(layout_bin)
    for c_i in range(1, n_cc):
        x0 = int(cc_st[c_i, cv2.CC_STAT_LEFT])
        y0 = int(cc_st[c_i, cv2.CC_STAT_TOP])
        cw = int(cc_st[c_i, cv2.CC_STAT_WIDTH])
        ch = int(cc_st[c_i, cv2.CC_STAT_HEIGHT])
        touches_edge = (x0 <= 2) or (y0 <= 2) or (x0 + cw >= w - 2) or (y0 + ch >= h - 2)
        if touches_edge and (cw <= edge_band * 2 or ch <= edge_band * 2):
            comp = cc_lbl == c_i
            iam_gray[comp] = 255
            layout_bin[comp] = 0
    return iam_gray, layout_bin


def estimate_line_spacing(binary_inv: np.ndarray) -> float:
    """Estimate median vertical line spacing from smoothed horizontal ink projection peaks."""
    h, _ = binary_inv.shape[:2]
    if h == 0:
        return 60.0
    proj = np.count_nonzero(binary_inv > 0, axis=1).astype(np.float32)
    if proj.max() == 0:
        return max(50.0, h / 8.0)
    ksize = max(9, int(round(h / 35)) | 1)
    smooth = cv2.GaussianBlur(proj.reshape(-1, 1), (1, ksize), 0, sigmaY=ksize / 3.0).reshape(-1)
    peak_val = float(smooth.max())
    min_dist = max(20, int(h / 18))
    peaks: list[int] = []
    for y in range(2, max(2, h - 2)):
        if smooth[y] < 0.12 * peak_val:
            continue
        w0 = max(0, y - min_dist // 2)
        w1 = min(h, y + min_dist // 2 + 1)
        if smooth[y] >= float(smooth[w0:w1].max()) - 1e-6:
            if not peaks or (y - peaks[-1]) >= min_dist:
                peaks.append(y)
            elif smooth[y] > smooth[peaks[-1]]:
                peaks[-1] = y
    if len(peaks) >= 2:
        return float(np.median(np.diff(peaks)))
    return max(50.0, h / 5.0)


def _find_min_ink_seam(
    binary_inv: np.ndarray,
    y_low: int,
    y_high: int,
    y_target: int | np.ndarray,
    dist_weight: float = 0.35,
) -> np.ndarray:
    """Dynamic-programming minimum-cost horizontal seam y(x) in [y_low, y_high) avoiding ink."""
    h, w = binary_inv.shape[:2]
    y_low = max(0, min(h - 1, y_low))
    y_high = max(y_low + 1, min(h, y_high))
    band_h = y_high - y_low
    if band_h <= 2 or w <= 2:
        return np.full(w, y_low, dtype=np.int32)

    step_x = max(1, min(4, w // 32))
    small_w = max(2, (w + step_x - 1) // step_x)
    band = binary_inv[y_low:y_high, ::step_x][:, :small_w]
    near_ink = cv2.dilate(band, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))

    ys = np.arange(y_low, y_high, dtype=np.float32)[:, None]
    if isinstance(y_target, np.ndarray):
        tgt = y_target[::step_x][:small_w].astype(np.float32)[None, :]
    else:
        tgt = float(y_target)
    dist_cost = dist_weight * np.abs(ys - tgt)
    cost = (band > 0).astype(np.float32) * 1200.0 + (near_ink > 0).astype(np.float32) * 45.0 + dist_cost

    dp = np.zeros_like(cost)
    back = np.zeros((band_h, small_w), dtype=np.int32)
    dp[:, 0] = cost[:, 0]

    for x in range(1, small_w):
        prev = dp[:, x - 1]
        padded = np.pad(prev, (2, 2), mode="edge")
        candidates = np.vstack([
            padded[0:band_h] + 2.0,
            padded[1 : band_h + 1] + 0.6,
            padded[2 : band_h + 2],
            padded[3 : band_h + 3] + 0.6,
            padded[4 : band_h + 4] + 2.0,
        ])
        best_shift = np.argmin(candidates, axis=0)
        dp[:, x] = cost[:, x] + candidates[best_shift, np.arange(band_h)]
        back[:, x] = np.clip(np.arange(band_h) + (best_shift - 2), 0, band_h - 1)

    seam_small = np.zeros(small_w, dtype=np.int32)
    seam_small[-1] = int(np.argmin(dp[:, -1]))
    for x in range(small_w - 1, 0, -1):
        seam_small[x - 1] = back[seam_small[x], x]

    seam_full = np.interp(
        np.arange(w, dtype=np.float32),
        np.arange(small_w, dtype=np.float32) * step_x,
        (seam_small + y_low).astype(np.float32),
    ).astype(np.int32)
    return np.clip(seam_full, 0, h - 1)


def erase_strikethrough_words(
    iam_gray: np.ndarray,
    binary_inv: np.ndarray,
    valid_mask: np.ndarray | None = None,
) -> tuple[np.ndarray, np.ndarray, int]:
    """Detect unbroken straight pen strike lines across words and erase struck words cleanly.

    Uses a column-adaptive minimum-ink upper guard seam so superscript replacement words
    written right above crossed-out words (e.g. `lower` above `~~higher~~`) remain 100% intact.
    """
    h, w = binary_inv.shape[:2]
    if h < 40 or w < 80:
        return iam_gray, binary_inv, 0

    core_bin = suppress_ruled_lines((iam_gray < 190).astype(np.uint8) * 255)
    line_sp = estimate_line_spacing(core_bin)

    min_len = max(48, int(round(line_sp * 0.72)))
    max_len = int(round(w * 0.34))
    thin_r = max(2, int(round(line_sp * 0.024)))
    max_gap = max(3, int(round(line_sp * 0.032)))

    proposals = cv2.HoughLinesP(
        core_bin,
        rho=1.0,
        theta=np.pi / 360.0,
        threshold=max(25, int(round(min_len * 0.50))),
        minLineLength=int(round(min_len * 0.70)),
        maxLineGap=max(6, int(round(line_sp * 0.10))),
    )
    if proposals is None:
        return iam_gray, binary_inv, 0

    safe_paper = None
    if valid_mask is not None and valid_mask.shape == (h, w):
        margin_px = max(12, int(round(line_sp * 0.18)))
        safe_paper = (
            cv2.erode(
                valid_mask.astype(np.uint8) * 255,
                cv2.getStructuringElement(cv2.MORPH_RECT, (margin_px, margin_px)),
            )
            > 0
        )

    valid_segments: list[tuple[int, int, int, int, float]] = []
    margin_y = max(12, int(round(h * 0.025)))

    for x1_raw, y1_raw, x2_raw, y2_raw in proposals[:, 0, :]:
        if x2_raw < x1_raw:
            x1_raw, y1_raw, x2_raw, y2_raw = x2_raw, y2_raw, x1_raw, y1_raw
        dx_raw = x2_raw - x1_raw
        if dx_raw < int(min_len * 0.65):
            continue
        slope = (y2_raw - y1_raw) / max(1, dx_raw)
        if abs(math.degrees(math.atan(slope))) > 18.0:
            continue
        if min(y1_raw, y2_raw) < margin_y or max(y1_raw, y2_raw) > h - margin_y:
            continue

        ext_left = max(0, x1_raw - int(line_sp * 0.5))
        ext_right = min(w - 1, x2_raw + int(line_sp * 0.5))
        xs_ext = np.arange(ext_left, ext_right + 1)
        ys_ext = np.round(y1_raw + slope * (xs_ext - x1_raw)).astype(np.int32)

        col_hit = np.zeros(len(xs_ext), dtype=np.uint8)
        for i_x, (cx, cy) in enumerate(zip(xs_ext, ys_ext)):
            if 0 <= cy < h and np.any(core_bin[max(0, cy - thin_r) : min(h, cy + thin_r + 1), cx] > 0):
                col_hit[i_x] = 1

        bridged = cv2.morphologyEx(
            col_hit.reshape(1, -1),
            cv2.MORPH_CLOSE,
            np.ones((1, max_gap + 1), np.uint8),
        ).reshape(-1)

        best_s = best_e = cur_s = -1
        for idx_b, val in enumerate(bridged):
            if val and cur_s == -1:
                cur_s = idx_b
            elif not val and cur_s != -1:
                if (idx_b - cur_s) > (best_e - best_s):
                    best_s, best_e = cur_s, idx_b
                cur_s = -1
        if cur_s != -1 and (len(bridged) - cur_s) > (best_e - best_s):
            best_s, best_e = cur_s, len(bridged)

        run_w = best_e - best_s
        if run_w < min_len or run_w > max_len:
            continue

        x1 = int(xs_ext[best_s])
        x2 = int(xs_ext[best_e - 1])
        y1 = int(ys_ext[best_s])
        y2 = int(ys_ext[best_e - 1])

        if safe_paper is not None:
            mid_x, mid_y = (x1 + x2) // 2, (y1 + y2) // 2
            if not (
                safe_paper[np.clip(y1, 0, h - 1), x1]
                and safe_paper[np.clip(y2, 0, h - 1), x2]
                and safe_paper[np.clip(mid_y, 0, h - 1), mid_x]
            ):
                continue

        raw_occ = float(np.mean(col_hit[best_s:best_e]))
        if raw_occ < 0.915:
            continue

        xs = xs_ext[best_s:best_e]
        ys = ys_ext[best_s:best_e]
        off = thin_r + max(4, int(round(line_sp * 0.06)))
        thk = max(6, int(round(line_sp * 0.17)))
        ab = np.zeros(run_w, dtype=np.uint8)
        bl = np.zeros(run_w, dtype=np.uint8)
        for i_x, (cx, cy) in enumerate(zip(xs, ys)):
            ay0, ay1 = max(0, cy - off - thk), max(0, cy - off)
            by0, by1 = min(h, cy + off), min(h, cy + off + thk)
            if ay1 > ay0 and np.any(core_bin[ay0:ay1, cx] > 0):
                ab[i_x] = 1
            if by1 > by0 and np.any(core_bin[by0:by1, cx] > 0):
                bl[i_x] = 1

        min_stem = max(2, int(round(line_sp * 0.018)))
        ab = cv2.morphologyEx(ab.reshape(1, -1), cv2.MORPH_OPEN, np.ones((1, min_stem), np.uint8)).reshape(-1)
        bl = cv2.morphologyEx(bl.reshape(1, -1), cv2.MORPH_OPEN, np.ones((1, min_stem), np.uint8)).reshape(-1)
        ab_runs = int(np.sum((ab[1:] == 1) & (ab[:-1] == 0))) + int(ab[0])
        bl_runs = int(np.sum((bl[1:] == 1) & (bl[:-1] == 0))) + int(bl[0])

        if ab_runs < 3 or bl_runs < 2 or float(ab.mean()) < 0.18 or float(bl.mean()) < 0.16:
            continue

        valid_segments.append((x1, y1, x2, y2, raw_occ))

    if not valid_segments:
        return iam_gray, binary_inv, 0

    valid_segments.sort(key=lambda s: (-(s[2] - s[0]) * s[4]))
    kept: list[tuple[int, int, int, int]] = []
    for x1, y1, x2, y2, _ in valid_segments:
        cy_mid = 0.5 * (y1 + y2)
        duplicate = False
        for kx1, ky1, kx2, ky2 in kept:
            k_mid = 0.5 * (ky1 + ky2)
            overlap_x = min(x2, kx2) - max(x1, kx1)
            if overlap_x > 0.4 * min(x2 - x1, kx2 - kx1) and abs(cy_mid - k_mid) < 0.35 * line_sp:
                duplicate = True
                break
        if not duplicate:
            kept.append((x1, y1, x2, y2))

    cleaned_gray = iam_gray.copy()
    cleaned_bin = suppress_ruled_lines(binary_inv.copy())
    conn_bin = suppress_ruled_lines((iam_gray < 195).astype(np.uint8) * 255)

    for x1, y1, x2, y2 in kept:
        sw = max(1, x2 - x1)
        slope = (y2 - y1) / sw
        pad_x = max(3, int(round(line_sp * 0.03)))
        rx0 = max(0, x1 - pad_x)
        rx1 = min(w, x2 + pad_x + 1)

        xs_box = np.arange(rx0, rx1)
        ys_box = np.round(y1 + slope * (xs_box - x1)).astype(np.int32)

        seam_y_low = max(0, int(ys_box.min() - round(0.62 * line_sp)))
        seam_y_high = max(seam_y_low + 3, int(ys_box.max() - round(0.10 * line_sp)))

        sup_ink = np.zeros(rx1 - rx0, dtype=np.uint8)
        for lx, ly_global in enumerate(ys_box):
            sy0 = max(0, int(ly_global - round(0.95 * line_sp)))
            sy1 = max(sy0 + 1, int(ly_global - round(0.36 * line_sp)))
            if np.any(conn_bin[sy0:sy1, rx0 + lx] > 0):
                sup_ink[lx] = 1
        sup_ink = cv2.dilate(
            sup_ink.reshape(1, -1),
            np.ones((1, max(5, int(round(line_sp * 0.14)))), np.uint8),
        ).reshape(-1)
        col_targets = np.where(
            sup_ink > 0,
            ys_box - int(round(0.22 * line_sp)),
            ys_box - int(round(0.56 * line_sp)),
        )

        upper_guard_seam = _find_min_ink_seam(
            conn_bin[:, rx0:rx1],
            y_low=seam_y_low,
            y_high=seam_y_high,
            y_target=col_targets,
            dist_weight=0.28,
        )
        lower_bound = np.clip(ys_box + int(round(0.58 * line_sp)), 0, h - 1)

        box_y0 = seam_y_low
        box_y1 = min(h, int(lower_bound.max()) + 4)
        sub_conn = conn_bin[box_y0:box_y1, rx0:rx1].copy()
        sub_h, sub_w = sub_conn.shape[:2]
        rows = np.arange(box_y0, box_y1)[:, None]
        inside_poly = (rows >= upper_guard_seam[None, :]) & (rows <= lower_bound[None, :])

        seed_r = thin_r + 2
        strike_seed = np.zeros_like(sub_conn)
        for lx in range(sub_w):
            gx = rx0 + lx
            if x1 - 1 <= gx <= x2 + 1:
                ly = int(ys_box[lx]) - box_y0
                strike_seed[max(0, ly - seed_r) : min(sub_h, ly + seed_r + 1), lx] = 255

        masked_sub = np.where(inside_poly, sub_conn, 0).astype(np.uint8)
        n_sub, sub_lbl, _, _ = cv2.connectedComponentsWithStats(masked_sub)
        erase_local = (strike_seed & (inside_poly.astype(np.uint8) * 255)).copy()
        for c_i in range(1, n_sub):
            comp_c = sub_lbl == c_i
            if np.any(comp_c & (strike_seed > 0)):
                erase_local[comp_c] = 255

        erase_local = cv2.dilate(erase_local, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))
        erase_local = np.where(inside_poly, erase_local, 0).astype(np.uint8)

        cleaned_gray[box_y0:box_y1, rx0:rx1][erase_local > 0] = 255
        cleaned_bin[box_y0:box_y1, rx0:rx1][erase_local > 0] = 0
        conn_bin[box_y0:box_y1, rx0:rx1][erase_local > 0] = 0

        # Superscript Drop-In Baseline Alignment:
        # If the student wrote a superscript replacement word right above the erased struck word,
        # drop that superscript patch down onto the vacated baseline so TrOCR sees a single flat text line!
        if np.any(sup_ink > 0):
            sup_top = max(0, int(ys_box.min() - round(1.08 * line_sp)))
            sup_sub_gray = cleaned_gray[sup_top:box_y1, rx0:rx1]
            sup_sub_bin = cleaned_bin[sup_top:box_y1, rx0:rx1]
            local_guard = upper_guard_seam - sup_top
            s_rows = np.arange(sup_sub_gray.shape[0])[:, None]
            above_guard = s_rows < local_guard[None, :]
            sup_pixels = above_guard & (sup_sub_gray < 226)
            if int(np.count_nonzero(sup_pixels)) >= 25:
                sys_y, sxs_x = np.where(sup_pixels)
                sup_bot_p90 = float(np.percentile(sys_y, 88.0)) + sup_top
                target_base = float(np.mean(ys_box) + 0.16 * line_sp)
                drop_dy = int(round(target_base - sup_bot_p90))
                if int(round(0.12 * line_sp)) <= drop_dy <= int(round(0.75 * line_sp)):
                    patch_gray = np.where(sup_pixels, sup_sub_gray, 255).astype(np.uint8)
                    patch_bin = np.where(sup_pixels, sup_sub_bin, 0).astype(np.uint8)
                    # Clear original elevated superscript pixels
                    sup_sub_gray[sup_pixels] = 255
                    sup_sub_bin[sup_pixels] = 0
                    conn_bin[sup_top:box_y1, rx0:rx1][sup_pixels] = 0
                    # Paste shifted down onto the vacated baseline
                    sh_h = sup_sub_gray.shape[0]
                    src_y0 = 0
                    src_y1 = sh_h - drop_dy
                    if src_y1 > src_y0:
                        dst_slice_g = sup_sub_gray[drop_dy:sh_h, :]
                        src_slice_g = patch_gray[src_y0:src_y1, :]
                        np.minimum(dst_slice_g, src_slice_g, out=dst_slice_g)
                        dst_slice_b = sup_sub_bin[drop_dy:sh_h, :]
                        dst_slice_b |= patch_bin[src_y0:src_y1, :]
                        conn_bin[sup_top + drop_dy : box_y1, rx0:rx1] |= patch_bin[src_y0:src_y1, :]

    return cleaned_gray, cleaned_bin, len(kept)


def rotate_image(
    image: np.ndarray,
    angle: float,
    border_value: int | tuple[int, int, int] = 255,
    interp: int = cv2.INTER_CUBIC,
) -> np.ndarray:
    """Rotate an image counter-clockwise by `angle` degrees, expanding bounds to avoid clipping."""
    height, width = image.shape[:2]
    center = (width / 2.0, height / 2.0)
    matrix = cv2.getRotationMatrix2D(center, angle, 1.0)
    cos_val = abs(matrix[0, 0])
    sin_val = abs(matrix[0, 1])
    new_w = int(round((height * sin_val) + (width * cos_val)))
    new_h = int(round((height * cos_val) + (width * sin_val)))
    matrix[0, 2] += (new_w / 2.0) - center[0]
    matrix[1, 2] += (new_h / 2.0) - center[1]
    return cv2.warpAffine(
        image,
        matrix,
        (new_w, new_h),
        flags=interp,
        borderMode=cv2.BORDER_CONSTANT,
        borderValue=border_value,
    )


def _projection_score(mask: np.ndarray, angle: float) -> float:
    rotated = mask if angle == 0.0 else rotate_image(mask, angle, border_value=0, interp=cv2.INTER_NEAREST)
    row_sums = np.sum(rotated > 0, axis=1, dtype=np.float32)
    diffs = np.diff(row_sums)
    return float(np.var(row_sums) + 0.5 * np.mean(diffs * diffs))


def deskew_image(binary_inv: np.ndarray, gray: np.ndarray) -> tuple[np.ndarray, float]:
    """Estimate dominant text baseline skew via projection-profile variance maximization."""
    if binary_inv.size == 0 or int(np.count_nonzero(binary_inv)) < 50:
        return gray, 0.0

    h, w = binary_inv.shape[:2]
    max_dim = max(h, w)
    if max_dim > 500:
        scale = 500.0 / max_dim
        small = cv2.resize(
            binary_inv,
            (max(1, int(round(w * scale))), max(1, int(round(h * scale)))),
            interpolation=cv2.INTER_NEAREST,
        )
    else:
        small = binary_inv

    base_score = _projection_score(small, 0.0)
    best_angle = 0.0
    best_score = base_score

    for coarse in range(-15, 16, 1):
        if coarse == 0:
            continue
        score = _projection_score(small, float(coarse))
        if score > best_score:
            best_score = score
            best_angle = float(coarse)

    for step in (-0.75, -0.5, -0.25, 0.25, 0.5, 0.75):
        cand = best_angle + step
        if abs(cand) > 15.0:
            continue
        score = _projection_score(small, cand)
        if score > best_score:
            best_score = score
            best_angle = cand

    # Skip micro-rotations (< 2.0 deg) caused by natural cursive baseline wobble to avoid resampling blur.
    if abs(best_angle) < 2.0 or best_score <= base_score * 1.06:
        return gray, 0.0

    border_fill = int(np.median(gray)) if gray.size > 0 else 255
    rotated = rotate_image(gray, best_angle, border_value=border_fill)
    return rotated, round(best_angle, 2)


def segment_lines_seam(binary_inv: np.ndarray, iam_gray: np.ndarray) -> list[np.ndarray]:
    """Segment handwritten text lines via smoothed projection peaks + DP minimum-ink seams.

    Handles overlapping cursive ascenders/descenders and superscript word insertions without
    fusing multi-line paragraphs or slicing through superscript letters.
    """
    if binary_inv.size == 0 or iam_gray.size == 0:
        return []

    h, w = binary_inv.shape[:2]
    clean_input = suppress_ruled_lines(binary_inv)

    # Filter tiny single-pixel sensor noise before computing projection peaks
    min_speck = 6 if max(h, w) < 1000 else 22
    num_cc, cc_labels, cc_stats, _ = cv2.connectedComponentsWithStats(clean_input)
    clean_bin = np.zeros_like(clean_input)
    for idx in range(1, num_cc):
        area = int(cc_stats[idx, cv2.CC_STAT_AREA])
        cw = int(cc_stats[idx, cv2.CC_STAT_WIDTH])
        ch = int(cc_stats[idx, cv2.CC_STAT_HEIGHT])
        if area >= min_speck or (cw >= 5 and ch >= 5):
            clean_bin[cc_labels == idx] = 255

    proj = np.count_nonzero(clean_bin > 0, axis=1).astype(np.float32)
    if proj.max() == 0:
        return []

    ksize = max(7, int(round(h / 35)) | 1)
    smooth = cv2.GaussianBlur(proj.reshape(-1, 1), (1, ksize), 0, sigmaY=ksize / 3.0).reshape(-1)
    peak_val = float(smooth.max())
    if peak_val <= 0:
        return []

    min_dist = max(18, int(h / 18))
    peaks: list[int] = []
    for y in range(1, max(1, h - 1)):
        if smooth[y] < 0.08 * peak_val:
            continue
        w0 = max(0, y - min_dist // 2)
        w1 = min(h, y + min_dist // 2 + 1)
        if smooth[y] >= float(smooth[w0:w1].max()) - 1e-6:
            if not peaks or (y - peaks[-1]) >= min_dist:
                peaks.append(y)
            elif smooth[y] > smooth[peaks[-1]]:
                peaks[-1] = y

    if not peaks:
        return []

    active_rows = np.where(smooth >= 0.015 * peak_val)[0]
    pad_outer = max(8, int(h * 0.015))
    top_y = max(0, int(active_rows[0]) - pad_outer)
    bot_y = min(h - 1, int(active_rows[-1]) + pad_outer)

    seams: list[np.ndarray] = [np.full(w, top_y, dtype=np.int32)]
    for i in range(len(peaks) - 1):
        p0, p1 = peaks[i], peaks[i + 1]
        s0 = p0 + max(2, int((p1 - p0) * 0.10))
        s1 = p1 - max(2, int((p1 - p0) * 0.10))
        valley = (p0 + p1) // 2 if s1 <= s0 else s0 + int(np.argmin(smooth[s0:s1]))
        seams.append(_find_min_ink_seam(clean_bin, s0, s1, valley))
    seams.append(np.full(w, bot_y, dtype=np.int32))

    row_grid = np.arange(h, dtype=np.int32)[:, None]
    candidate_bands: list[tuple[int, np.ndarray, np.ndarray]] = []
    for i in range(len(seams) - 1):
        upper = seams[i][None, :]
        lower = seams[i + 1][None, :]
        region_mask = (row_grid >= upper) & (row_grid <= lower)
        band_ink = clean_bin & (region_mask.astype(np.uint8) * 255)
        ink_count = int(np.count_nonzero(band_ink))
        if ink_count >= 12:
            candidate_bands.append((ink_count, region_mask, band_ink))

    if not candidate_bands:
        return []

    max_band_ink = max(c[0] for c in candidate_bands)
    min_line_ink = max(12, int(round(0.05 * max_band_ink)))
    band_widths: list[int] = []
    for _, _, b_ink in candidate_bands:
        _, bxs = np.where(b_ink > 0)
        band_widths.append(int(bxs.max() - bxs.min()) if bxs.size else 0)
    max_band_w = max(band_widths) if band_widths else w

    gray_2d = iam_gray if iam_gray.ndim == 2 else cv2.cvtColor(iam_gray, cv2.COLOR_RGB2GRAY)
    pad_y = max(6, int(round(h * 0.010)))
    pad_x = max(10, int(round(w * 0.012)))

    lines: list[np.ndarray] = []
    for (ink_count, region_mask, band_ink), bw_span in zip(candidate_bands, band_widths):
        if ink_count < min_line_ink:
            continue
        ys, xs = np.where(band_ink > 0)
        if ys.size == 0:
            continue
        # Drop narrow outer-border shadow slivers on multi-line pages while keeping centered formulas (e.g. F_net=ma)
        is_outer_sliver = (int(ys.min()) <= int(h * 0.025)) or (int(ys.max()) >= int(h * 0.965))
        if len(candidate_bands) >= 4 and is_outer_sliver and bw_span < int(0.25 * max_band_w):
            continue
        cy0 = max(0, int(ys.min()) - pad_y)
        cy1 = min(h, int(ys.max()) + pad_y + 1)
        cx0 = max(0, int(xs.min()) - pad_x)
        cx1 = min(w, int(xs.max()) + pad_x + 1)
        if (cy1 - cy0) < 8 or (cx1 - cx0) < 14:
            continue

        sub_gray = gray_2d[cy0:cy1, cx0:cx1].copy()
        sub_mask = region_mask[cy0:cy1, cx0:cx1]
        sub_mask_dil = cv2.dilate(sub_mask.astype(np.uint8) * 255, np.ones((7, 7), np.uint8)) > 0
        sub_gray[~sub_mask_dil] = 255

        lines.append(np.ascontiguousarray(cv2.cvtColor(sub_gray, cv2.COLOR_GRAY2RGB)))

    return lines


def segment_lines_projection(binary_inv: np.ndarray, original_rgb: np.ndarray) -> list[np.ndarray]:
    """Backwards-compatible line segmentation entry point backed by minimum-ink seam carving."""
    if binary_inv.size == 0 or original_rgb.size == 0:
        return []
    iam_gray, _ = (
        to_iam_ink_and_mask(original_rgb)
        if original_rgb.ndim == 3
        else (original_rgb, binary_inv)
    )
    return segment_lines_seam(binary_inv, iam_gray)


def preprocess_answer_image(raw: bytes, config: PreprocessingConfig) -> PreprocessResult:
    """Run the full preprocessing pipeline on raw uploaded answer image bytes."""
    raw_rgb = load_image_bytes(raw)
    rgb, valid_mask = isolate_paper_roi(raw_rgb)
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)

    raw_binary_inv = otsu_binarise(gray)
    if valid_mask is not None and valid_mask.shape == raw_binary_inv.shape:
        raw_binary_inv = raw_binary_inv.copy()
        raw_binary_inv[~valid_mask] = 0
    clean_binary_inv = suppress_ruled_lines(raw_binary_inv)

    denom_area = int(np.count_nonzero(valid_mask)) if valid_mask is not None else clean_binary_inv.size
    fg_ratio = (
        float(np.count_nonzero(clean_binary_inv) / max(1, denom_area))
        if clean_binary_inv.size > 0
        else 0.0
    )
    blur_score = compute_laplacian_variance(gray)

    # Check blank BEFORE blur because a uniform white/ruled page has low ink or low variance.
    is_blank = fg_ratio < config.blank_fg_ratio_min
    if is_blank:
        return PreprocessResult(
            lines=[],
            full_crop_rgb=rgb,
            blur_score=blur_score,
            fg_ratio=fg_ratio,
            deskew_angle=0.0,
            line_count=0,
            is_blurred=False,
            is_blank=True,
            line_fallback=False,
            flags=["blank_answer"],
        )

    is_blurred = blur_score < config.blur_laplacian_min
    if is_blurred:
        return PreprocessResult(
            lines=[],
            full_crop_rgb=rgb,
            blur_score=blur_score,
            fg_ratio=fg_ratio,
            deskew_angle=0.0,
            line_count=0,
            is_blurred=True,
            is_blank=False,
            line_fallback=False,
            flags=["blur_rejected"],
        )

    deskewed_gray, angle = deskew_image(clean_binary_inv, gray)
    if angle != 0.0:
        border_rgb = tuple(int(v) for v in np.median(rgb.reshape(-1, 3), axis=0))
        deskewed_rgb = rotate_image(rgb, angle, border_value=border_rgb)
        deskewed_mask = (
            rotate_image(
                valid_mask.astype(np.uint8) * 255,
                angle,
                border_value=0,
                interp=cv2.INTER_NEAREST,
            )
            > 0
            if valid_mask is not None
            else None
        )
    else:
        deskewed_rgb = rgb
        deskewed_mask = valid_mask

    iam_gray, layout_bin = to_iam_ink_and_mask(deskewed_rgb, deskewed_mask)
    cleaned_gray, cleaned_bin, _ = erase_strikethrough_words(iam_gray, layout_bin, deskewed_mask)
    lines = segment_lines_seam(cleaned_bin, cleaned_gray)

    flags: list[str] = []
    line_fallback = False

    if len(lines) == 0 or len(lines) > config.max_lines:
        line_fallback = True
        flags.append("line_segmentation_fallback")
        iam_rgb = cv2.cvtColor(cleaned_gray, cv2.COLOR_GRAY2RGB)
        lines = [np.ascontiguousarray(iam_rgb)]

    return PreprocessResult(
        lines=lines,
        full_crop_rgb=np.ascontiguousarray(deskewed_rgb),
        blur_score=blur_score,
        fg_ratio=fg_ratio,
        deskew_angle=angle,
        line_count=len(lines),
        is_blurred=False,
        is_blank=False,
        line_fallback=line_fallback,
        flags=flags,
    )
