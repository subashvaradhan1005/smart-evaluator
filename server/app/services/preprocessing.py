"""Pure OpenCV preprocessing pipeline for handwritten answer photographs.

Includes illumination normalization (shadow resistance), ruled-notebook line
suppression for segmentation, projection-profile deskewing, blur/blank gates,
and horizontal projection line splitting.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import io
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
    """Remove uneven desk/phone lighting and cast shadows via background division."""
    if gray.size == 0:
        return gray
    if int(gray.max()) - int(gray.min()) < 15:
        return gray
    h, w = gray.shape[:2]
    sigma = max(18.0, min(h, w) / 8.0)
    # Morphological dilation + Gaussian blur estimates local paper background without dark ink.
    dilated = cv2.dilate(gray, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7)))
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
    """Remove thin full-width horizontal notebook rules from a binary mask for segmentation."""
    if binary_inv.size == 0:
        return binary_inv
    height, width = binary_inv.shape[:2]
    if width < 60 or height < 20:
        return binary_inv

    kernel_len = max(45, int(width * 0.42))
    horiz_kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (kernel_len, 1))
    detected_rules = cv2.morphologyEx(binary_inv, cv2.MORPH_OPEN, horiz_kernel)
    if int(np.count_nonzero(detected_rules)) == 0:
        return binary_inv

    # Only subtract thin rule bands (<= 5 px tall) so thick horizontal letter strokes remain.
    vert_check = cv2.morphologyEx(
        detected_rules,
        cv2.MORPH_OPEN,
        cv2.getStructuringElement(cv2.MORPH_RECT, (1, 6)),
    )
    thin_rules = cv2.subtract(detected_rules, vert_check)
    thin_rules = cv2.dilate(thin_rules, cv2.getStructuringElement(cv2.MORPH_RECT, (1, 2)))
    return cv2.subtract(binary_inv, thin_rules)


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
    # Sum of squared differences between adjacent rows + global variance peaks sharply when lines are horizontal.
    diffs = np.diff(row_sums)
    return float(np.var(row_sums) + 0.5 * np.mean(diffs * diffs))


def deskew_image(binary_inv: np.ndarray, gray: np.ndarray) -> tuple[np.ndarray, float]:
    """Estimate dominant text baseline skew via projection-profile variance maximization.

    Immune to uneven paragraph line lengths that bias `cv2.minAreaRect`.
    Ignores tiny angles (<0.5 deg) and searches [-15, +15] degrees.
    Returns (deskewed_gray, applied_angle_degrees).
    """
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

    # Require meaningful projection improvement over 0° to avoid rotating crisp horizontal pages.
    if abs(best_angle) < 0.5 or best_score <= base_score * 1.03:
        return gray, 0.0

    border_fill = int(np.median(gray)) if gray.size > 0 else 255
    rotated = rotate_image(gray, best_angle, border_value=border_fill)
    return rotated, round(best_angle, 2)


def segment_lines_projection(binary_inv: np.ndarray, original_rgb: np.ndarray) -> list[np.ndarray]:
    """Segment handwritten text lines using horizontal ink projection profile."""
    if binary_inv.size == 0 or original_rgb.size == 0:
        return []

    clean_bin = suppress_ruled_lines(binary_inv)
    height, width = clean_bin.shape[:2]
    proj = np.count_nonzero(clean_bin > 0, axis=1)
    peak = int(proj.max())
    if peak == 0:
        return []

    # Adaptive trough threshold filters isolated speckles while keeping faint lines.
    row_thresh = max(1, int(0.02 * peak))
    active = proj >= row_thresh

    raw_bands: list[tuple[int, int]] = []
    start: int | None = None
    for y, is_ink in enumerate(active):
        if is_ink and start is None:
            start = y
        elif not is_ink and start is not None:
            raw_bands.append((start, y))
            start = None
    if start is not None:
        raw_bands.append((start, height))

    # Merge bands separated by tiny gaps (<=2 px) such as broken ascenders/dots.
    merged: list[tuple[int, int]] = []
    for y0, y1 in raw_bands:
        if merged and (y0 - merged[-1][1]) <= 2:
            merged[-1] = (merged[-1][0], y1)
        else:
            merged.append((y0, y1))

    lines: list[np.ndarray] = []
    for y0, y1 in merged:
        band_h = y1 - y0
        if band_h < 6:
            continue
        band_bin = clean_bin[y0:y1, :]
        ink_pixels = int(np.count_nonzero(band_bin > 0))
        if ink_pixels < 12:
            continue

        pad_y = max(4, int(0.15 * band_h))
        crop_y0 = max(0, y0 - pad_y)
        crop_y1 = min(height, y1 + pad_y)

        # Gently trim excess horizontal blank margins while keeping generous padding.
        col_proj = np.count_nonzero(band_bin > 0, axis=0)
        xs = np.where(col_proj > 0)[0]
        if xs.size == 0:
            continue
        pad_x = 8
        crop_x0 = max(0, int(xs[0]) - pad_x)
        crop_x1 = min(width, int(xs[-1]) + 1 + pad_x)

        crop = original_rgb[crop_y0:crop_y1, crop_x0:crop_x1]
        if crop.size > 0:
            lines.append(np.ascontiguousarray(crop))

    return lines


def preprocess_answer_image(raw: bytes, config: PreprocessingConfig) -> PreprocessResult:
    """Run the full preprocessing pipeline on raw uploaded answer image bytes."""
    rgb = load_image_bytes(raw)
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)

    raw_binary_inv = otsu_binarise(gray)
    clean_binary_inv = suppress_ruled_lines(raw_binary_inv)
    fg_ratio = (
        float(np.count_nonzero(clean_binary_inv) / clean_binary_inv.size)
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
        deskewed_bin = suppress_ruled_lines(otsu_binarise(deskewed_gray))
    else:
        deskewed_rgb = rgb
        deskewed_bin = clean_binary_inv

    lines = segment_lines_projection(deskewed_bin, deskewed_rgb)
    flags: list[str] = []
    line_fallback = False

    if len(lines) == 0 or len(lines) > config.max_lines:
        line_fallback = True
        flags.append("line_segmentation_fallback")
        lines = [np.ascontiguousarray(deskewed_rgb)]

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
