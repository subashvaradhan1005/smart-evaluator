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
