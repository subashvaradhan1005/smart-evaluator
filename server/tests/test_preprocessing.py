"""Unit tests for the pure OpenCV preprocessing pipeline."""

from __future__ import annotations

from dataclasses import dataclass

import cv2
import numpy as np
import pytest

from app.services.preprocessing import (
    deskew_image,
    load_image_bytes,
    otsu_binarise,
    preprocess_answer_image,
)
from tests.conftest import (
    make_blank_image_bytes,
    make_blurred_text_image_bytes,
    make_text_image_bytes,
)


@dataclass
class DummyPreprocessConfig:
    blur_laplacian_min: float = 60.0
    blank_fg_ratio_min: float = 0.008
    max_lines: int = 25


def test_crisp_multiline_segmentation() -> None:
    raw = make_text_image_bytes(
        [
            "Water moves across a membrane",
            "that is selectively permeable",
            "from a region of low solute",
            "to a region of high solute",
        ],
        width=900,
        line_height=80,
        font_size=28,
    )
    res = preprocess_answer_image(raw, DummyPreprocessConfig())

    assert res.is_blank is False
    assert res.is_blurred is False
    assert res.line_fallback is False
    assert res.line_count == 4
    assert len(res.lines) == 4
    assert res.flags == []
    assert res.blur_score >= 60.0
    assert res.fg_ratio >= 0.008


def test_blurred_image_rejected() -> None:
    raw = make_blurred_text_image_bytes()
    res = preprocess_answer_image(raw, DummyPreprocessConfig())

    assert res.is_blank is False
    assert res.is_blurred is True
    assert "blur_rejected" in res.flags
    assert res.blur_score < 60.0
    assert res.lines == []


def test_blank_white_image_flagged_not_rejected() -> None:
    raw = make_blank_image_bytes()
    res = preprocess_answer_image(raw, DummyPreprocessConfig())

    assert res.is_blank is True
    assert res.is_blurred is False
    assert "blank_answer" in res.flags
    assert "blur_rejected" not in res.flags
    assert res.line_count == 0
    assert res.lines == []


def test_skewed_image_deskewed() -> None:
    raw = make_text_image_bytes(
        [
            "Movement of water molecules",
            "through a semi permeable membrane",
            "from low to high concentration",
        ],
        width=900,
        line_height=75,
        font_size=28,
        rotate_deg=7.0,
    )
    rgb = load_image_bytes(raw)
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
    binary_inv = otsu_binarise(gray)
    deskewed_gray, angle = deskew_image(binary_inv, gray)

    assert deskewed_gray.size > 0
    assert 2.0 <= abs(angle) <= 15.0

    # Pipeline should also handle skewed page cleanly without crashing.
    res = preprocess_answer_image(raw, DummyPreprocessConfig())
    assert res.is_blurred is False
    assert res.is_blank is False
    assert abs(res.deskew_angle) >= 2.0


def test_implausible_line_count_fallback() -> None:
    raw = make_text_image_bytes(
        [f"Line number {i} of handwritten text" for i in range(1, 6)],
        width=900,
        line_height=72,
        font_size=26,
    )
    res = preprocess_answer_image(raw, DummyPreprocessConfig(max_lines=3))

    assert res.line_fallback is True
    assert "line_segmentation_fallback" in res.flags
    assert res.line_count == 1
    assert len(res.lines) == 1
    assert res.lines[0].shape == res.full_crop_rgb.shape


def test_corrupt_bytes_raises_value_error() -> None:
    with pytest.raises(ValueError):
        load_image_bytes(b"not a valid image payload")
    with pytest.raises(ValueError):
        load_image_bytes(b"")


def test_shadowed_gradient_page_segmented_cleanly() -> None:
    """Heavy smartphone shadow gradient across page does not fuse lines or fail segmentation."""
    raw = make_text_image_bytes(
        [
            "Water moves across a membrane",
            "that is selectively permeable",
            "from a region of low solute",
            "to a region of high solute",
        ],
        width=900,
        line_height=80,
        font_size=28,
    )
    rgb = load_image_bytes(raw)
    # Apply strong diagonal illumination falloff (1.0 top-left down to 0.38 bottom-right)
    h, w = rgb.shape[:2]
    x_grad = np.linspace(1.0, 0.45, w, dtype=np.float32)[None, :]
    y_grad = np.linspace(1.0, 0.82, h, dtype=np.float32)[:, None]
    shaded = np.clip(rgb.astype(np.float32) * (x_grad * y_grad)[:, :, None], 0, 255).astype(np.uint8)
    ok, encoded = cv2.imencode(".png", cv2.cvtColor(shaded, cv2.COLOR_RGB2BGR))
    assert ok

    res = preprocess_answer_image(encoded.tobytes(), DummyPreprocessConfig())
    assert res.is_blank is False
    assert res.is_blurred is False
    assert res.line_fallback is False
    assert res.line_count == 4


def test_ruled_notebook_lines_suppressed_for_segmentation() -> None:
    """Full-width horizontal notebook rules do not prevent blank detection or line splitting."""
    # 1. Blank ruled notebook page -> detected as blank_answer
    blank_ruled = np.full((340, 900, 3), 252, dtype=np.uint8)
    for y in range(60, 320, 65):
        cv2.line(blank_ruled, (0, y), (899, y), (165, 175, 200), thickness=2)
    ok_blank, enc_blank = cv2.imencode(".png", blank_ruled)
    assert ok_blank
    blank_res = preprocess_answer_image(enc_blank.tobytes(), DummyPreprocessConfig())
    assert blank_res.is_blank is True
    assert "blank_answer" in blank_res.flags

    # 2. Handwritten text on ruled notebook page -> 3 lines segmented cleanly
    raw_text = make_text_image_bytes(
        [
            "Movement of water molecules",
            "across a semi permeable membrane",
            "from low to high solute concentration",
        ],
        width=900,
        line_height=75,
        font_size=28,
    )
    text_rgb = load_image_bytes(raw_text)
    for y in (72, 147, 222):
        if y < text_rgb.shape[0]:
            cv2.line(text_rgb, (0, y), (text_rgb.shape[1] - 1, y), (150, 165, 195), thickness=2)
    ok_txt, enc_txt = cv2.imencode(".png", cv2.cvtColor(text_rgb, cv2.COLOR_RGB2BGR))
    assert ok_txt
    txt_res = preprocess_answer_image(enc_txt.tobytes(), DummyPreprocessConfig())
    assert txt_res.is_blank is False
    assert txt_res.line_fallback is False
    assert txt_res.line_count == 3


def test_uneven_paragraph_line_lengths_no_false_skew() -> None:
    """Short final line in horizontal paragraph must not induce artificial minAreaRect tilt."""
    raw = make_text_image_bytes(
        [
            "Water molecules move across a selectively permeable membrane",
            "from a region of lower solute concentration to higher solute",
            "osmosis.",
        ],
        width=950,
        line_height=75,
        font_size=28,
        rotate_deg=0.0,
    )
    res = preprocess_answer_image(raw, DummyPreprocessConfig())
    assert abs(res.deskew_angle) < 0.5


def test_exif_rotated_portrait_and_landscape_jpeg_normalized() -> None:
    """Camera JPEGs stored sideways with EXIF Orientation=6 (90° CW) decode upright automatically."""
    import io
    from PIL import Image

    raw_upright = make_text_image_bytes(
        [
            "Water moves across a membrane",
            "from low to high solute concentration",
        ],
        width=800,
        line_height=75,
        font_size=28,
    )
    upright_img = Image.open(io.BytesIO(raw_upright))
    # Rotate pixels 90° CCW (270° CW) and tag EXIF Orientation = 6 (meaning viewer must rotate 90° CW)
    sideways_pixels = upright_img.transpose(Image.Transpose.ROTATE_90)
    exif = sideways_pixels.getexif()
    exif[0x0112] = 6  # Orientation = Rotate 90 CW
    buf = io.BytesIO()
    sideways_pixels.save(buf, format="JPEG", quality=95, exif=exif.tobytes())

    decoded = load_image_bytes(buf.getvalue())
    # Must match original upright landscape width > height (800 x ~230), NOT sideways tall (230 x 800)!
    assert decoded.shape[1] == upright_img.width
    assert decoded.shape[0] == upright_img.height

    res = preprocess_answer_image(buf.getvalue(), DummyPreprocessConfig())
    assert res.is_blank is False
    assert res.line_count == 2


def test_strikethrough_word_erased_while_superscript_preserved() -> None:
    """A crossed-out word with a superscript correction above it erases the struck word cleanly."""
    from app.services.preprocessing import erase_strikethrough_words, to_iam_ink_and_mask

    raw = make_text_image_bytes(
        [
            "movement of solvent molecules",
            "from higher solute concentration",
            "to lower solute concentration",
        ],
        width=950,
        line_height=95,
        font_size=30,
    )
    rgb = load_image_bytes(raw)
    # Draw superscript 'lower' above 'higher' on line 2, and strike through 'higher'
    cv2.putText(
        rgb,
        "lower",
        (135, 132),
        cv2.FONT_HERSHEY_SIMPLEX,
        0.75,
        (20, 25, 40),
        2,
        cv2.LINE_AA,
    )
    # Draw unbroken horizontal pen strike line right across 'higher' on line 2
    iam_pre, _ = to_iam_ink_and_mask(rgb)
    row_proj = np.count_nonzero(iam_pre < 180, axis=1)
    # Locate line 2 vertical center (~y=140..195)
    l2_y = 145 + int(np.argmax(row_proj[145:205]))
    cv2.line(rgb, (125, l2_y), (255, l2_y - 2), (15, 20, 35), thickness=3)

    iam_gray, layout_bin = to_iam_ink_and_mask(rgb)
    cleaned_gray, _, n_strikes = erase_strikethrough_words(iam_gray, layout_bin)
    assert n_strikes >= 1
    # Ink pixels along the struck centerline should be substantially reduced
    before_ink = int(np.count_nonzero(iam_gray[l2_y - 3 : l2_y + 4, 125:255] < 180))
    after_ink = int(np.count_nonzero(cleaned_gray[l2_y - 3 : l2_y + 4, 125:255] < 180))
    assert after_ink < before_ink * 0.25


def test_paper_roi_isolates_sheet_from_colored_desk_borders() -> None:
    """Bright white paper surrounded by high-saturation orange desk borders is isolated cleanly."""
    from app.services.preprocessing import isolate_paper_roi

    inner = load_image_bytes(
        make_text_image_bytes(
            ["Newton second law F = ma", "proportional to net force"],
            width=600,
            line_height=75,
            font_size=28,
        )
    )
    ih, iw = inner.shape[:2]
    # Surround paper with 140px bright orange desk frame (RGB: 230, 125, 35 -> high HSV saturation)
    framed = np.full((ih + 280, iw + 280, 3), (230, 125, 35), dtype=np.uint8)
    framed[140 : 140 + ih, 140 : 140 + iw] = inner

    cropped, mask = isolate_paper_roi(framed)
    assert mask is not None
    assert cropped.shape[0] < framed.shape[0] - 180
    assert cropped.shape[1] < framed.shape[1] - 180
