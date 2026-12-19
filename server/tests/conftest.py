"""Shared pytest fixtures, deterministic semantic embedder, and synthetic image helpers."""

from __future__ import annotations

import io
import re
from pathlib import Path

import cv2
import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image, ImageDraw, ImageFilter, ImageFont

from app.config import Settings
from app.main import create_app
from app.models import Teacher
from app.security import hash_passcode
from app.services.ocr import FakeOCRService


class ConceptFakeEmbedder:
    """Deterministic cosine-accurate embedder for fast unit & integration tests.

    Supports both concept-bag encoding (paraphrase/typo/direction aware) and
    explicit `overrides` mapping exact normalized text -> custom vector.
    """

    DIM = 8

    # (dimension_index, weight, regex_pattern)
    _FEATURES: list[tuple[int, float, re.Pattern[str]]] = [
        # 0: movement of water/solvent
        (0, 1.0, re.compile(r"\b(?:water|watr|wtr|solvent|solvnt|liquid|h2o)\b")),
        (0, 0.6, re.compile(r"\b(?:move|moves|movement|flow|flows|pass|passes|diffuse|diffuses|transport|travel)\b")),
        # 1: semi-permeable membrane
        (1, 1.0, re.compile(r"\b(?:membrane|membrain|membran|barrier)\b")),
        (1, 0.9, re.compile(r"\b(?:semi|semi-permeable|semipermeable|semipermiable|partially|selective|selectively|permeable)\b")),
        # 2: low-to-high solute concentration (diluted -> concentrated)
        (2, 1.4, re.compile(r"low\s+to\s+high")),
        (2, 1.4, re.compile(r"dilut\w*\s+(?:\w+\s+)?to\s+concentrat\w*")),
        (2, 1.3, re.compile(r"less\s+concentrat\w*\s+to\s+more\s+concentrat\w*")),
        (2, 0.4, re.compile(r"\b(?:solute|concentration|concentrated)\b")),
        # 3: high-to-low solute concentration (REVERSED / distractor!)
        (3, 1.6, re.compile(r"high\s+to\s+low")),
        (3, 1.6, re.compile(r"concentrat\w*\s+(?:\w+\s+)?to\s+dilut\w*")),
        (3, 1.5, re.compile(r"more\s+concentrat\w*\s+to\s+less\s+concentrat\w*")),
        # 4: unrelated topic A (mitochondria / cell)
        (4, 1.5, re.compile(r"\b(?:mitochondria|powerhouse|atp|cell|organelle)\b")),
        # 5: unrelated topic B (cats / weather / random)
        (5, 1.5, re.compile(r"\b(?:cat|cats|dog|sleep|sleeping|sun|rain|cricket|pizza)\b")),
        # 6: Newton / force / momentum
        (6, 1.2, re.compile(r"\b(?:force|momentum|acceleration|mass|newton|ma)\b")),
        # 7: weak generic osmosis filler (kept separate from actual concepts)
        (7, 1.0, re.compile(r"\b(?:xyzzy|unmatched|foo|bar)\b")),
    ]

    def __init__(self, overrides: dict[str, np.ndarray] | None = None) -> None:
        self._overrides: dict[str, np.ndarray] = {}
        if overrides:
            for k, v in overrides.items():
                self.set_override(k, v)
        self._loaded = True

    @property
    def model_name(self) -> str:
        return "concept-fake-embedder"

    @property
    def is_loaded(self) -> bool:
        return self._loaded

    def load(self) -> None:
        self._loaded = True

    def set_override(self, text: str, vector: np.ndarray) -> None:
        arr = np.asarray(vector, dtype=np.float32).reshape(-1)
        norm = float(np.linalg.norm(arr))
        if norm > 1e-12:
            arr = arr / norm
        self._overrides[" ".join(text.lower().split())] = arr

    def _encode_single(self, text: str) -> np.ndarray:
        norm_text = " ".join(text.lower().split())
        if norm_text in self._overrides:
            return self._overrides[norm_text].copy()

        # Infer vector length from any override so dimensions always align.
        dim = self.DIM
        if self._overrides:
            dim = max(dim, max(v.shape[0] for v in self._overrides.values()))

        vec = np.zeros(dim, dtype=np.float32)
        for dim_idx, weight, pattern in self._FEATURES:
            if pattern.search(norm_text):
                vec[dim_idx] += weight

        # For pure distractor text mentioning high-to-low, remove positive low-to-high solute overlap
        # so opposite-direction comparison cleanly mirrors a directional sentence embedder.
        if vec[3] > 0:
            vec[2] = 0.0

        norm = float(np.linalg.norm(vec))
        if norm > 1e-12:
            vec /= norm
        return vec

    def encode(self, texts: list[str]) -> np.ndarray:
        if not texts:
            return np.zeros((0, self.DIM), dtype=np.float32)
        rows = [self._encode_single(t) for t in texts]
        return np.vstack(rows).astype(np.float32)


def _load_test_font(size: int = 24) -> ImageFont.ImageFont | ImageFont.FreeTypeFont:
    for candidate in (
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    ):
        if Path(candidate).is_file():
            try:
                return ImageFont.truetype(candidate, size=size)
            except OSError:
                continue
    return ImageFont.load_default()


def make_text_image_bytes(
    lines: list[str],
    width: int = 900,
    line_height: int = 70,
    font_size: int = 26,
    blur_radius: float = 0.0,
    rotate_deg: float = 0.0,
    img_format: str = "PNG",
) -> bytes:
    """Create a synthetic crisp (or blurred/rotated) handwritten-style answer image."""
    padding_top = 40
    padding_bottom = 40
    height = max(200, padding_top + padding_bottom + line_height * max(1, len(lines)))
    img = Image.new("RGB", (width, height), color=(255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _load_test_font(size=font_size)

    for idx, text in enumerate(lines):
        y = padding_top + idx * line_height
        draw.text((40, y), text, fill=(15, 15, 15), font=font)

    if rotate_deg != 0.0:
        img = img.rotate(rotate_deg, resample=Image.BICUBIC, expand=True, fillcolor=(255, 255, 255))

    if blur_radius > 0.0:
        img = img.filter(ImageFilter.GaussianBlur(radius=blur_radius))

    buf = io.BytesIO()
    img.save(buf, format=img_format)
    return buf.getvalue()


def make_blank_image_bytes(width: int = 600, height: int = 300, img_format: str = "PNG") -> bytes:
    """Create a solid white blank answer image."""
    img = Image.new("RGB", (width, height), color=(255, 255, 255))
    buf = io.BytesIO()
    img.save(buf, format=img_format)
    return buf.getvalue()


def make_blurred_text_image_bytes() -> bytes:
    """Create a text image with heavy blur so Laplacian variance drops below 60 while keeping ink."""
    raw = make_text_image_bytes(
        [
            "Water moves across a semi permeable membrane",
            "from a region of low solute concentration",
            "to a region of high solute concentration",
        ],
        width=900,
        line_height=72,
        font_size=30,
        blur_radius=8.0,
    )
    arr = np.frombuffer(raw, dtype=np.uint8)
    bgr = cv2.imdecode(arr, cv2.IMREAD_COLOR)
    assert bgr is not None
    # Extra Gaussian blur guarantees Laplacian variance well below BLUR_LAPLACIAN_MIN (60.0)
    blurred = cv2.GaussianBlur(bgr, (25, 25), 9.0)
    ok, encoded = cv2.imencode(".png", blurred)
    assert ok
    return encoded.tobytes()


@pytest.fixture
def fake_embedder() -> ConceptFakeEmbedder:
    return ConceptFakeEmbedder()


@pytest.fixture
def fake_ocr() -> FakeOCRService:
    return FakeOCRService(
        text="water moves accross the membrain from low to high solute concentration",
        confidence=0.91,
    )


@pytest.fixture
def test_settings(tmp_path: Path) -> Settings:
    data_dir = tmp_path / "data"
    return Settings(
        data_dir=data_dir,
        db_path=data_dir / "test.db",
        image_dir=data_dir / "images",
        skip_model_load=True,
        lazy_load_models=True,
    )


@pytest.fixture
def test_app(test_settings: Settings, fake_ocr: FakeOCRService, fake_embedder: ConceptFakeEmbedder):
    app = create_app(
        app_settings=test_settings,
        ocr_service=fake_ocr,
        embedder=fake_embedder,
    )
    with app.state.session_factory() as db:
        db.add(Teacher(teacher_code="TEACHER01", passcode_hash=hash_passcode("smart1234")))
        db.add(Teacher(teacher_code="TEACHER02", passcode_hash=hash_passcode("other1234")))
        db.commit()
    yield app
    app.state.engine.dispose()


@pytest.fixture
def client(test_app) -> TestClient:
    with TestClient(test_app) as c:
        yield c


def auth_headers(client: TestClient, teacher_code: str = "TEACHER01", passcode: str = "smart1234") -> tuple[str, dict[str, str]]:
    resp = client.post("/api/v1/auth/login", json={"teacher_code": teacher_code, "passcode": passcode})
    assert resp.status_code == 200, resp.text
    token = resp.json()["token"]
    return token, {"Authorization": f"Bearer {token}"}
