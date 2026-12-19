"""Offline end-to-end ML golden smoke tests using pre-cached TrOCR + MiniLM models."""

from __future__ import annotations

import os
from pathlib import Path

import pytest

from app.config import Settings
from app.services.evaluator import MiniLMEmbedder, RubricItem, evaluate_answer
from app.services.ocr import TrOCROCRService
from app.services.preprocessing import preprocess_answer_image

SERVER_ROOT = Path(__file__).resolve().parent.parent
MODELS_CACHE = SERVER_ROOT / "models_cache"
DEMO_SAMPLES = SERVER_ROOT / "demo_samples"


@pytest.mark.ml
@pytest.mark.skipif(
    not (MODELS_CACHE / "hub").is_dir(),
    reason="Offline Hugging Face models_cache not present (skipped in lightweight CI).",
)
def test_offline_batched_trocr_and_minilm_golden_samples(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HF_HOME", str(MODELS_CACHE))
    monkeypatch.setenv("HF_HUB_OFFLINE", "1")
    monkeypatch.setenv("TRANSFORMERS_OFFLINE", "1")
    os.environ["HF_HOME"] = str(MODELS_CACHE)
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["TRANSFORMERS_OFFLINE"] = "1"

    cfg = Settings(skip_model_load=True)
    ocr = TrOCROCRService(model_name=cfg.trocr_model, device="cpu", batch_size=8)
    embedder = MiniLMEmbedder(model_name=cfg.embedder_model, device="cpu")

    rubric = [
        RubricItem(
            point_id=1,
            text="Movement of water or solvent",
            marks=1.0,
            keywords=["water", "solvent"],
        ),
        RubricItem(
            point_id=2,
            text="Through a semi-permeable membrane",
            marks=1.0,
            keywords=["membrane", "semi-permeable"],
        ),
        RubricItem(
            point_id=3,
            text="From low to high solute concentration",
            marks=1.0,
            keywords=["low", "high", "concentration"],
        ),
        RubricItem(
            point_id=4,
            text="From high to low solute concentration",
            marks=0.0,
            keywords=["high", "low", "concentration"],
            is_distractor=True,
            parent_point_id=3,
        ),
    ]

    # 1. Correct 3/3 sample
    correct_bytes = (DEMO_SAMPLES / "osmosis_correct_3of3.png").read_bytes()
    prep_ok = preprocess_answer_image(correct_bytes, cfg)
    assert not prep_ok.is_blurred and not prep_ok.is_blank
    ocr_ok = ocr.transcribe_lines(prep_ok.lines)
    assert ocr_ok.confidence >= 0.70
    eval_ok = evaluate_answer(ocr_ok.text, rubric, 3.0, embedder, cfg)
    assert eval_ok.proposed_mark == 3.0
    assert "distractor_matched" not in eval_ok.flags

    # 2. Opposite direction 2/3 sample -> distractor catches P3
    opp_bytes = (DEMO_SAMPLES / "osmosis_opposite_2of3.png").read_bytes()
    prep_opp = preprocess_answer_image(opp_bytes, cfg)
    ocr_opp = ocr.transcribe_lines(prep_opp.lines)
    eval_opp = evaluate_answer(ocr_opp.text, rubric, 3.0, embedder, cfg)
    assert eval_opp.proposed_mark == 2.0
    assert "distractor_matched" in eval_opp.flags

    # 3. Negated answer -> negation_mismatch catches P1 even without a manual distractor for P1
    eval_neg = evaluate_answer(
        "Water does not move; across a semi-permeable membrane from low to high solute concentration.",
        rubric,
        3.0,
        embedder,
        cfg,
    )
    assert eval_neg.proposed_mark == 2.0
    assert "negation_mismatch" in eval_neg.flags
