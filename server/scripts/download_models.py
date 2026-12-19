"""Download and cache TrOCR + MiniLM weights inside server/models_cache/ for 100% offline use."""

from __future__ import annotations

import os
from pathlib import Path

SERVER_DIR = Path(__file__).resolve().parent.parent
MODELS_CACHE_DIR = Path(os.environ.get("HF_HOME", str(SERVER_DIR / "models_cache")))
MODELS_CACHE_DIR.mkdir(parents=True, exist_ok=True)
os.environ["HF_HOME"] = str(MODELS_CACHE_DIR)
os.environ.pop("HF_HUB_OFFLINE", None)
os.environ.pop("TRANSFORMERS_OFFLINE", None)


def main() -> None:
    trocr_model = os.environ.get("TROCR_MODEL", "microsoft/trocr-small-handwritten")
    embedder_model = os.environ.get("EMBEDDER_MODEL", "sentence-transformers/all-MiniLM-L6-v2")

    print(f"[models] Cache directory : {MODELS_CACHE_DIR}")
    print(f"[models] Downloading OCR : {trocr_model}")
    from transformers import TrOCRProcessor, VisionEncoderDecoderModel

    TrOCRProcessor.from_pretrained(trocr_model)
    VisionEncoderDecoderModel.from_pretrained(trocr_model)
    print("[models] TrOCR cached OK.")

    print(f"[models] Downloading SBERT: {embedder_model}")
    from sentence_transformers import SentenceTransformer

    SentenceTransformer(embedder_model)
    print("[models] MiniLM cached OK. Ready for 100% offline execution!")


if __name__ == "__main__":
    main()
