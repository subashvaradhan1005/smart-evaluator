"""Environment-driven application configuration."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

SERVER_ROOT = Path(__file__).resolve().parent.parent


def _env_bool(name: str, default: bool) -> bool:
    raw = os.getenv(name)
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


def _env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    return float(raw)


def _env_int(name: str, default: int) -> int:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    return int(raw)


@dataclass
class Settings:
    data_dir: Path = field(default_factory=lambda: Path(os.getenv("DATA_DIR", str(SERVER_ROOT / "data"))))
    db_path: Path | None = None
    image_dir: Path | None = None

    trocr_model: str = field(
        default_factory=lambda: os.getenv("TROCR_MODEL", "microsoft/trocr-small-handwritten")
    )
    embedder_model: str = field(
        default_factory=lambda: os.getenv("EMBEDDER_MODEL", "sentence-transformers/all-MiniLM-L6-v2")
    )

    sim_full: float = field(default_factory=lambda: _env_float("SIM_FULL", 0.65))
    sim_half: float = field(default_factory=lambda: _env_float("SIM_HALF", 0.45))
    keyword_boost: float = field(default_factory=lambda: _env_float("KEYWORD_BOOST", 0.02))
    boundary_margin: float = field(default_factory=lambda: _env_float("BOUNDARY_MARGIN", 0.05))

    blur_laplacian_min: float = field(default_factory=lambda: _env_float("BLUR_LAPLACIAN_MIN", 60.0))
    blank_fg_ratio_min: float = field(default_factory=lambda: _env_float("BLANK_FG_RATIO_MIN", 0.008))
    max_lines: int = field(default_factory=lambda: _env_int("MAX_LINES", 25))
    ocr_conf_min: float = field(default_factory=lambda: _env_float("OCR_CONF_MIN", 0.55))

    lazy_load_models: bool = field(default_factory=lambda: _env_bool("LAZY_LOAD_MODELS", False))
    skip_model_load: bool = field(default_factory=lambda: _env_bool("SKIP_MODEL_LOAD", False))
    session_ttl_days: int = field(default_factory=lambda: _env_int("SESSION_TTL_DAYS", 30))

    max_upload_bytes: int = field(default_factory=lambda: _env_int("MAX_UPLOAD_BYTES", 20 * 1024 * 1024))

    def __post_init__(self) -> None:
        self.data_dir = Path(self.data_dir).expanduser().resolve()
        if self.db_path is None:
            env_db = os.getenv("DB_PATH")
            self.db_path = Path(env_db).expanduser().resolve() if env_db else self.data_dir / "smart_evaluator.db"
        else:
            self.db_path = Path(self.db_path).expanduser().resolve()

        if self.image_dir is None:
            env_img = os.getenv("IMAGE_DIR")
            self.image_dir = Path(env_img).expanduser().resolve() if env_img else self.data_dir / "images"
        else:
            self.image_dir = Path(self.image_dir).expanduser().resolve()

        self.ensure_dirs()

    def ensure_dirs(self) -> None:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        assert self.db_path is not None
        assert self.image_dir is not None
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self.image_dir.mkdir(parents=True, exist_ok=True)

    @property
    def database_url(self) -> str:
        assert self.db_path is not None
        return f"sqlite:///{self.db_path}"


def load_settings() -> Settings:
    """Create a fresh Settings instance from the current environment."""
    return Settings()


settings = load_settings()
