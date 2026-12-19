"""Unit tests for the pure semantic evaluation engine (Phase-I + ADR-004)."""

from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np

from app.services.evaluator import (
    RubricItem,
    deserialize_vector,
    evaluate_answer,
    serialize_vector,
    split_into_spans,
)
from tests.conftest import ConceptFakeEmbedder


@dataclass
class DummyConfig:
    sim_full: float = 0.65
    sim_half: float = 0.45
    keyword_boost: float = 0.02
    boundary_margin: float = 0.05


def _osmosis_rubric() -> list[RubricItem]:
    return [
        RubricItem(
            point_id=1,
            text="Movement of water or solvent",
            marks=1.0,
            keywords=["water", "solvent"],
            is_distractor=False,
        ),
        RubricItem(
            point_id=2,
            text="Through a semi-permeable membrane",
            marks=1.0,
            keywords=["membrane", "semi-permeable"],
            is_distractor=False,
        ),
        RubricItem(
            point_id=3,
            text="From low to high solute concentration",
            marks=1.0,
            keywords=["low", "high", "concentration"],
            is_distractor=False,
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


def test_osmosis_paraphrase_no_target_word(fake_embedder: ConceptFakeEmbedder) -> None:
    transcript = (
        "It is the flow of liquid across a selectively permeable barrier "
        "from diluted side to concentrated side"
    )
    assert "osmosis" not in transcript.lower()
    result = evaluate_answer(transcript, _osmosis_rubric(), 3.0, fake_embedder, DummyConfig())

    assert result.proposed_mark == 3.0
    assert len(result.point_matches) == 3
    assert all(pm.awarded == 1.0 for pm in result.point_matches)
    assert "blank_answer" not in result.flags


def test_spelling_errors_zero_penalty(fake_embedder: ConceptFakeEmbedder) -> None:
    transcript = (
        "watr moves accross a semipermiable membrain "
        "and goes from diluted side to concentrated side"
    )
    result = evaluate_answer(transcript, _osmosis_rubric(), 3.0, fake_embedder, DummyConfig())

    assert result.proposed_mark == 3.0
    assert all(pm.awarded == 1.0 for pm in result.point_matches)


def test_distractor_rejects_opposite_direction(fake_embedder: ConceptFakeEmbedder) -> None:
    transcript = (
        "water moves through a semi-permeable membrane "
        "from high to low solute concentration"
    )
    result = evaluate_answer(transcript, _osmosis_rubric(), 3.0, fake_embedder, DummyConfig())

    by_id = {pm.point_id: pm for pm in result.point_matches}
    assert by_id[1].awarded == 1.0
    assert by_id[2].awarded == 1.0
    assert by_id[3].awarded == 0.0
    assert by_id[3].is_flagged is True
    assert by_id[3].flag_reason == "distractor_matched"
    assert by_id[3].matched_distractor_id == 4
    assert result.proposed_mark == 2.0
    assert "distractor_matched" in result.flags


def test_unrelated_wrong_sentence_does_not_cancel_correct_sentence(
    fake_embedder: ConceptFakeEmbedder,
) -> None:
    transcript = (
        "water moves through a semi-permeable membrane from low to high solute concentration. "
        "the mitochondria is the powerhouse of the cell."
    )
    result = evaluate_answer(transcript, _osmosis_rubric(), 3.0, fake_embedder, DummyConfig())

    assert result.proposed_mark == 3.0
    assert "distractor_matched" not in result.flags


def test_keyword_hint_never_creates_match_alone() -> None:
    emb = ConceptFakeEmbedder(
        overrides={
            "Movement of water or solvent": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "water solvent random unrelated": np.array([0, 0, 0, 0, 1, 0, 0, 0], dtype=np.float32),
        }
    )
    rubric = [
        RubricItem(point_id=1, text="Movement of water or solvent", marks=1.0, keywords=["water", "solvent"])
    ]
    result = evaluate_answer("water solvent random unrelated", rubric, 1.0, emb, DummyConfig())

    assert result.proposed_mark == 0.0
    assert result.point_matches[0].similarity == 0.0


def test_keyword_hint_does_not_shield_reversed_distractor() -> None:
    """ADR-004 regression: distractor comparison uses raw similarity before +0.02 boost."""
    raw_p3 = 0.635
    raw_d3 = 0.640
    z = math.sqrt(1.0 - raw_p3**2 - raw_d3**2)
    emb = ConceptFakeEmbedder(
        overrides={
            "From low to high solute concentration": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "From high to low solute concentration": np.array([0, 1, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "concentration reversed statement": np.array([raw_p3, raw_d3, z, 0, 0, 0, 0, 0], dtype=np.float32),
        }
    )
    rubric = [
        RubricItem(
            point_id=3,
            text="From low to high solute concentration",
            marks=1.0,
            keywords=["concentration"],
            is_distractor=False,
        ),
        RubricItem(
            point_id=4,
            text="From high to low solute concentration",
            marks=0.0,
            keywords=[],
            is_distractor=True,
            parent_point_id=3,
        ),
    ]
    result = evaluate_answer("concentration reversed statement", rubric, 1.0, emb, DummyConfig())

    pm = result.point_matches[0]
    assert pm.awarded == 0.0
    assert pm.is_flagged is True
    assert pm.flag_reason == "distractor_matched"
    assert pm.matched_distractor_id == 4


def test_blank_and_whitespace_answer(fake_embedder: ConceptFakeEmbedder) -> None:
    for text in ("", "   \n\t  "):
        result = evaluate_answer(text, _osmosis_rubric(), 3.0, fake_embedder, DummyConfig())
        assert result.proposed_mark == 0.0
        assert result.raw_total == 0.0
        assert "blank_answer" in result.flags
        assert len(result.point_matches) == 3
        assert all(pm.awarded == 0.0 for pm in result.point_matches)


def test_over_max_cap(fake_embedder: ConceptFakeEmbedder) -> None:
    transcript = "water moves through a semi-permeable membrane from low to high solute concentration"
    # Rubric sums to 3.0 but max_marks is capped at 2.0
    result = evaluate_answer(transcript, _osmosis_rubric(), 2.0, fake_embedder, DummyConfig())

    assert result.raw_total == 3.0
    assert result.proposed_mark == 2.0
    assert result.over_max_capped is True
    assert "over_max_capped" in result.flags


def test_near_threshold_boundary_flagging() -> None:
    rubric = [
        RubricItem(point_id=1, text="p1", marks=2.0),
    ]

    # Exactly 0.63 -> within 0.05 of sim_full (0.65) -> half mark + near_threshold
    sim_near_full = 0.63
    emb_near_full = ConceptFakeEmbedder(
        overrides={
            "p1": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "ans": np.array([sim_near_full, math.sqrt(1 - sim_near_full**2), 0, 0, 0, 0, 0, 0], dtype=np.float32),
        }
    )
    res_full = evaluate_answer("ans", rubric, 2.0, emb_near_full, DummyConfig())
    assert res_full.point_matches[0].awarded == 1.0
    assert res_full.point_matches[0].is_flagged is True
    assert res_full.point_matches[0].flag_reason == "near_threshold"
    assert "near_threshold" in res_full.flags

    # Exactly 0.48 -> within 0.05 of sim_half (0.45) -> half mark + near_threshold
    sim_near_half = 0.48
    emb_near_half = ConceptFakeEmbedder(
        overrides={
            "p1": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "ans": np.array([sim_near_half, math.sqrt(1 - sim_near_half**2), 0, 0, 0, 0, 0, 0], dtype=np.float32),
        }
    )
    res_half = evaluate_answer("ans", rubric, 2.0, emb_near_half, DummyConfig())
    assert res_half.point_matches[0].awarded == 1.0
    assert res_half.point_matches[0].is_flagged is True
    assert "near_threshold" in res_half.flags

    # Exactly 0.85 -> clearly above threshold -> full mark, NOT flagged
    sim_clear = 0.85
    emb_clear = ConceptFakeEmbedder(
        overrides={
            "p1": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "ans": np.array([sim_clear, math.sqrt(1 - sim_clear**2), 0, 0, 0, 0, 0, 0], dtype=np.float32),
        }
    )
    res_clear = evaluate_answer("ans", rubric, 2.0, emb_clear, DummyConfig())
    assert res_clear.point_matches[0].awarded == 2.0
    assert res_clear.point_matches[0].is_flagged is False
    assert res_clear.point_matches[0].flag_reason is None
    assert "near_threshold" not in res_clear.flags


def test_half_mark_banding() -> None:
    rubric = [RubricItem(point_id=1, text="p1", marks=1.0)]
    sim = 0.55  # squarely between 0.45 and 0.65 (outside ±0.05 margin)
    emb = ConceptFakeEmbedder(
        overrides={
            "p1": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "ans": np.array([sim, math.sqrt(1 - sim**2), 0, 0, 0, 0, 0, 0], dtype=np.float32),
        }
    )
    res = evaluate_answer("ans", rubric, 1.0, emb, DummyConfig())
    assert res.proposed_mark == 0.5
    assert res.point_matches[0].is_flagged is False


def test_split_into_spans_edge_cases() -> None:
    assert split_into_spans("") == []
    assert split_into_spans("   \n ; . ") == []

    spans = split_into_spans("Water moves and passes through a membrane; a. Which stays stable!")
    assert "Water moves" in spans
    assert "passes through a membrane" in spans
    assert "stays stable" in spans
    # Tiny 1-char fragment "a" dropped
    assert "a" not in spans
    # Full transcript always appended last
    assert spans[-1] == "Water moves and passes through a membrane; a. Which stays stable!"
    # No duplicates
    assert len(spans) == len(set(spans))


def test_vector_serialization_roundtrip() -> None:
    vec = np.array([0.1, -0.2, 0.3, 0.4], dtype=np.float32)
    blob = serialize_vector(vec)
    restored = deserialize_vector(blob)
    assert restored.dtype == np.float32
    assert np.allclose(vec, restored)


def test_unlinked_global_distractor_fallback(fake_embedder: ConceptFakeEmbedder) -> None:
    """Distractor with parent_point_id=None applies across core points."""
    rubric = [
        RubricItem(
            point_id=10,
            text="From low to high solute concentration",
            marks=1.0,
            is_distractor=False,
        ),
        RubricItem(
            point_id=20,
            text="From high to low solute concentration",
            marks=0.0,
            is_distractor=True,
            parent_point_id=None,
        ),
    ]
    res = evaluate_answer(
        "from high to low solute concentration",
        rubric,
        1.0,
        fake_embedder,
        DummyConfig(),
    )
    assert res.proposed_mark == 0.0
    assert res.point_matches[0].matched_distractor_id == 20
    assert res.point_matches[0].flag_reason == "distractor_matched"


def test_negation_contradiction_rejected(fake_embedder: ConceptFakeEmbedder) -> None:
    """Explicit negation ('does not move') must not receive full marks even without a distractor."""
    transcript = (
        "water does not move; across a semi-permeable membrane "
        "from low to high solute concentration"
    )
    res = evaluate_answer(transcript, _osmosis_rubric(), 3.0, fake_embedder, DummyConfig())
    by_id = {pm.point_id: pm for pm in res.point_matches}
    assert by_id[1].awarded == 0.0
    assert by_id[1].is_flagged is True
    assert by_id[1].flag_reason == "negation_mismatch"
    assert by_id[2].awarded == 1.0
    assert by_id[3].awarded == 1.0
    assert res.proposed_mark == 2.0
    assert "negation_mismatch" in res.flags


def test_negated_rubric_point_matches_negated_student_span() -> None:
    """A rubric point that expects negation ('Does not require ATP') matches negated spans."""
    emb = ConceptFakeEmbedder(
        overrides={
            "does not require atp": np.array([1, 0, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "passive transport does not use atp": np.array([0.92, 0.39, 0, 0, 0, 0, 0, 0], dtype=np.float32),
            "active transport requires atp": np.array([0.88, 0.47, 0, 0, 0, 0, 0, 0], dtype=np.float32),
        }
    )
    rubric = [RubricItem(point_id=1, text="Does not require ATP", marks=1.0)]

    ok_res = evaluate_answer("passive transport does not use atp", rubric, 1.0, emb, DummyConfig())
    assert ok_res.proposed_mark == 1.0
    assert "negation_mismatch" not in ok_res.flags

    bad_res = evaluate_answer("active transport requires atp", rubric, 1.0, emb, DummyConfig())
    assert bad_res.proposed_mark == 0.0
    assert bad_res.point_matches[0].flag_reason == "negation_mismatch"
    assert "negation_mismatch" in bad_res.flags


def test_cached_embedding_dimension_mismatch_fallback(fake_embedder: ConceptFakeEmbedder) -> None:
    """Stale cached embedding_blob of different dimensionality falls back cleanly to live embedder."""
    stale_rubric = [
        RubricItem(
            point_id=1,
            text="Movement of water or solvent",
            marks=1.0,
            embedding=np.array([0.5, 0.5, 0.5], dtype=np.float32),  # 3-d vs fake_embedder 8-d
        )
    ]
    res = evaluate_answer("water moves", stale_rubric, 1.0, fake_embedder, DummyConfig())
    assert res.proposed_mark == 1.0


def test_swapped_directional_order_guard_catches_bag_of_words_tie() -> None:
    """Even when a dense bi-encoder assigns near-identical vectors to 'low->high' and 'high->low',
    the directional comparative order guard triggers distractor_matched on 'higher ... to ... lower'
    and awards full credit on 'lower ... to ... higher'.
    """
    # Simulate MiniLM bag-of-words behavior where P3 actually scores slightly HIGHER (0.74) than D4 (0.73)!
    same_vec_p = np.array([0.74, 0.6726, 0, 0, 0, 0, 0, 0], dtype=np.float32)
    same_vec_d = np.array([0.73, 0.6834, 0, 0, 0, 0, 0, 0], dtype=np.float32)
    span_vec = np.array([1.0, 0.0, 0, 0, 0, 0, 0, 0], dtype=np.float32)

    wrong_span = "from a region of higher solute concentration to a region of lower solute concentration"
    right_span = "from a region of lower solute concentration to a region of higher solute concentration"

    emb = ConceptFakeEmbedder(
        overrides={
            "From low to high solute concentration": same_vec_p,
            "From high to low solute concentration": same_vec_d,
            wrong_span: span_vec,
            right_span: span_vec,
        }
    )
    rubric = [
        RubricItem(point_id=3, text="From low to high solute concentration", marks=1.0),
        RubricItem(
            point_id=4,
            text="From high to low solute concentration",
            marks=0.0,
            is_distractor=True,
            parent_point_id=3,
        ),
    ]

    wrong_res = evaluate_answer(wrong_span, rubric, 1.0, emb, DummyConfig())
    assert wrong_res.proposed_mark == 0.0
    assert wrong_res.point_matches[0].flag_reason == "distractor_matched"
    assert wrong_res.point_matches[0].matched_distractor_id == 4

    right_res = evaluate_answer(right_span, rubric, 1.0, emb, DummyConfig())
    assert right_res.proposed_mark == 1.0
    assert "distractor_matched" not in right_res.flags


def test_spurious_mid_sentence_ocr_period_joined_cleanly() -> None:
    """Spurious OCR period at a line wrap ('from a region . of lower solute...') still forms intact clause."""
    spans = split_into_spans(
        "Osmosis moves across a membrane from a region . of lower solute to higher solute."
    )
    assert any("from a region of lower solute to higher solute" in s for s in spans)
