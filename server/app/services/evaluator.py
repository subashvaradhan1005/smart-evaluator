"""Pure, device-independent semantic evaluation engine (Phase-I + ADR-004 + Polarity Guard)."""

from __future__ import annotations

import re
import threading
from dataclasses import dataclass, field
from typing import Protocol

import numpy as np

from app.services.ocr import select_torch_device

_SENTENCE_SPLIT_RE = re.compile(r"[.!?\n;]+")
_CONJUNCTION_SPLIT_RE = re.compile(r"\b(?:and|but|which|because|whereas|while)\b", flags=re.IGNORECASE)
_COPULA_SPLIT_RE = re.compile(
    r"\b(?:is\s+the|is\s+a|is\s+an|are\s+the|says\s+that|says\s+to|says|states\s+that|states)\b",
    flags=re.IGNORECASE,
)
_PREPOSITION_SPLIT_RE = re.compile(
    r"(?=\b(?:through|across|accross|from|via|into|during|when|where)\b)",
    flags=re.IGNORECASE,
)
_ALNUM_RE = re.compile(r"[A-Za-z0-9]")
_WORD_TOK_RE = re.compile(r"[a-z0-9]+")
_DIRECTION_STOPWORDS = frozenset({
    "from",
    "to",
    "the",
    "and",
    "or",
    "of",
    "in",
    "on",
    "at",
    "by",
    "for",
    "with",
    "into",
    "onto",
    "across",
    "accross",
    "through",
    "between",
    "region",
    "area",
    "side",
    "zone",
    "part",
})
_NEGATION_RE = re.compile(
    r"\b(?:not|never|no|neither|nor|without|none|cannot|can't|dont|don't|doesnt|doesn't|"
    r"didnt|didn't|isnt|isn't|arent|aren't|wasnt|wasn't|werent|weren't|wont|won't|"
    r"shouldnt|shouldn't|wouldnt|wouldn't|couldnt|couldn't)\b",
    flags=re.IGNORECASE,
)


class EvaluatorConfig(Protocol):
    sim_full: float
    sim_half: float
    keyword_boost: float
    boundary_margin: float


class Embedder(Protocol):
    @property
    def model_name(self) -> str: ...

    @property
    def is_loaded(self) -> bool: ...

    def load(self) -> None: ...

    def encode(self, texts: list[str]) -> np.ndarray: ...


def serialize_vector(vec: np.ndarray) -> bytes:
    """Serialize a 1D float32 numpy vector into raw bytes for SQLite BLOB storage."""
    arr = np.asarray(vec, dtype=np.float32).reshape(-1)
    return arr.tobytes()


def deserialize_vector(blob: bytes) -> np.ndarray:
    """Deserialize raw SQLite BLOB bytes back into a 1D float32 numpy vector."""
    return np.frombuffer(blob, dtype=np.float32).copy()


def _l2_normalize_rows(matrix: np.ndarray) -> np.ndarray:
    arr = np.asarray(matrix, dtype=np.float32)
    if arr.ndim == 1:
        arr = arr.reshape(1, -1)
    norms = np.linalg.norm(arr, axis=1, keepdims=True)
    safe_norms = np.where(norms > 1e-12, norms, 1.0)
    return arr / safe_norms


class MiniLMEmbedder:
    """Thread-safe Sentence-Transformers wrapper for all-MiniLM-L6-v2 with L2-normalized outputs."""

    def __init__(
        self,
        model_name: str = "sentence-transformers/all-MiniLM-L6-v2",
        device: str | None = None,
    ) -> None:
        self._model_name = model_name
        self._device = device or select_torch_device()
        self._model = None
        self._lock = threading.Lock()

    @property
    def model_name(self) -> str:
        return self._model_name

    @property
    def device(self) -> str:
        return self._device

    @property
    def is_loaded(self) -> bool:
        return self._model is not None

    def load(self) -> None:
        if self.is_loaded:
            return
        with self._lock:
            if self.is_loaded:
                return
            from sentence_transformers import SentenceTransformer

            self._model = SentenceTransformer(self._model_name, device=self._device)

    def encode(self, texts: list[str]) -> np.ndarray:
        if not texts:
            return np.zeros((0, 0), dtype=np.float32)
        if not self.is_loaded:
            self.load()
        with self._lock:
            assert self._model is not None
            vectors = self._model.encode(
                texts,
                normalize_embeddings=True,
                convert_to_numpy=True,
                show_progress_bar=False,
            )
        return _l2_normalize_rows(vectors)


@dataclass
class RubricItem:
    point_id: int
    text: str
    marks: float
    keywords: list[str] = field(default_factory=list)
    is_distractor: bool = False
    parent_point_id: int | None = None
    embedding: np.ndarray | None = None


@dataclass
class PointEvaluation:
    point_id: int
    matched_span: str
    similarity: float
    awarded: float
    matched_distractor_id: int | None = None
    is_flagged: bool = False
    flag_reason: str | None = None


@dataclass
class EvaluationResult:
    proposed_mark: float
    raw_total: float
    over_max_capped: bool
    flags: list[str] = field(default_factory=list)
    point_matches: list[PointEvaluation] = field(default_factory=list)


def has_negation(text: str) -> bool:
    """Return True if a clause contains an explicit negation token."""
    return bool(_NEGATION_RE.search(text))


def split_into_spans(transcript: str, max_spans: int = 128) -> list[str]:
    """Split a student transcript on sentence, conjunction, and leading preposition boundaries.

    Preserves directional/negation phrases intact (e.g., "from high to low solute
    concentration", "does not move") while isolating each concept clause cleanly
    for MiniLM matching, and always appends the full transcript T.
    """
    normalized_full = " ".join(transcript.split()).strip()
    if not normalized_full or not _ALNUM_RE.search(normalized_full):
        return []

    spans: list[str] = []
    seen: set[str] = set()

    def _push(candidate: str) -> None:
        if len(spans) >= max_spans:
            return
        cleaned = " ".join(candidate.strip(" ,:-").split())
        if len(cleaned) < 2 or not _ALNUM_RE.search(cleaned):
            return
        if cleaned not in seen:
            seen.add(cleaned)
            spans.append(cleaned)

    raw_sentences = [
        s.strip()
        for s in _SENTENCE_SPLIT_RE.split(transcript)
        if len(s.strip()) >= 2 and _ALNUM_RE.search(s)
    ]

    # Include sliding 2-fragment joins so spurious mid-sentence OCR periods at line wraps
    # (e.g. "from a region . of lower solute concentration") never sever a single concept clause.
    candidate_sentences = list(raw_sentences)
    for idx in range(len(raw_sentences) - 1):
        candidate_sentences.append(f"{raw_sentences[idx]} {raw_sentences[idx + 1]}")

    for sentence_clean in candidate_sentences:
        _push(sentence_clean)
        for pred in _COPULA_SPLIT_RE.split(sentence_clean):
            _push(pred)
            for phrase in _PREPOSITION_SPLIT_RE.split(pred):
                _push(phrase)
        for clause in _CONJUNCTION_SPLIT_RE.split(sentence_clean):
            _push(clause)
            for pred in _COPULA_SPLIT_RE.split(clause):
                _push(pred)
                for phrase in _PREPOSITION_SPLIT_RE.split(pred):
                    _push(phrase)
            for phrase in _PREPOSITION_SPLIT_RE.split(clause):
                _push(phrase)

    # Always ensure `normalized_full` is the final element of `spans`.
    if normalized_full in seen:
        spans.remove(normalized_full)
        seen.remove(normalized_full)
    if len(spans) >= max_spans and spans:
        dropped = spans.pop()
        seen.discard(dropped)
    _push(normalized_full)
    return spans


def _tokens_match_comparative(word: str, target: str) -> bool:
    """Match base adjectives with their comparative/superlative forms (e.g. 'high' <-> 'higher')."""
    if word == target:
        return True
    if len(target) >= 3 and word in (
        f"{target}er",
        f"{target}est",
        f"{target}r",
        f"{target}st",
        f"{target}{target[-1]}er",
        f"{target}{target[-1]}est",
    ):
        return True
    if len(word) >= 3 and target in (
        f"{word}er",
        f"{word}est",
        f"{word}r",
        f"{word}st",
        f"{word}{word[-1]}er",
        f"{word}{word[-1]}est",
    ):
        return True
    return False


def _extract_swapped_pairs(point_text: str, distractor_text: str) -> list[tuple[str, str]]:
    """Detect token pairs (a, b) that appear as (a ... b) in `point_text` and (b ... a) in `distractor_text`."""
    p_toks = [
        t for t in _WORD_TOK_RE.findall(point_text.lower())
        if len(t) >= 3 and t not in _DIRECTION_STOPWORDS
    ]
    d_toks = [
        t for t in _WORD_TOK_RE.findall(distractor_text.lower())
        if len(t) >= 3 and t not in _DIRECTION_STOPWORDS
    ]
    if len(p_toks) < 2 or len(d_toks) < 2:
        return []

    pairs: list[tuple[str, str]] = []
    for i, tok_a in enumerate(p_toks):
        for tok_b in p_toks[i + 1 :]:
            if _tokens_match_comparative(tok_a, tok_b):
                continue
            d_idx_a = next((k for k, dt in enumerate(d_toks) if _tokens_match_comparative(dt, tok_a)), None)
            d_idx_b = next((k for k, dt in enumerate(d_toks) if _tokens_match_comparative(dt, tok_b)), None)
            if d_idx_a is not None and d_idx_b is not None and d_idx_b < d_idx_a:
                pairs.append((tok_a, tok_b))
    return pairs


def _check_directional_order(span: str, swapped_pairs: list[tuple[str, str]]) -> int:
    """Return +1 if `span` matches point order (a -> b), -1 if distractor order (b -> a), else 0."""
    if not swapped_pairs:
        return 0
    words = _WORD_TOK_RE.findall(span.lower())
    if len(words) < 2:
        return 0

    # Normalize passive "to <dest> ... from <source>" ordering so source always precedes destination.
    if "from" in words and "to" in words:
        from_idx = words.index("from")
        to_idx = words.index("to")
        if to_idx < from_idx:
            words = words[from_idx:] + words[:from_idx]

    to_pos = words.index("to") if "to" in words else -1
    from_pos = words.index("from") if "from" in words else -1

    for tok_a, tok_b in swapped_pairs:
        idx_a = next((i for i, w in enumerate(words) if _tokens_match_comparative(w, tok_a)), None)
        idx_b = next((i for i, w in enumerate(words) if _tokens_match_comparative(w, tok_b)), None)
        if idx_a is not None and idx_b is not None and idx_a != idx_b:
            return 1 if idx_a < idx_b else -1
        # Even if OCR garbled one of the two comparative endpoints, anchor via explicit 'from'/'to' clause!
        if to_pos >= 0:
            if idx_b is not None and idx_b > to_pos:
                return 1  # "... to <tok_b>" matches rubric destination (e.g. "to ... higher")
            if idx_a is not None and idx_a > to_pos:
                return -1  # "... to <tok_a>" matches reversed distractor destination (e.g. "to ... lower")
        if from_pos >= 0 and (to_pos < 0 or from_pos < to_pos):
            bound = to_pos if to_pos > from_pos else len(words)
            if idx_a is not None and from_pos < idx_a < bound:
                return 1  # "from <tok_a> ..."
            if idx_b is not None and from_pos < idx_b < bound:
                return -1  # "from <tok_b> ..."
    return 0


def _has_keyword_match(text: str, keywords: list[str]) -> bool:
    if not text or not keywords:
        return False
    lowered = text.lower()
    for kw in keywords:
        kw_clean = kw.strip().lower()
        if not kw_clean:
            continue
        pattern = r"\b" + re.escape(kw_clean) + r"\b"
        if re.search(pattern, lowered):
            return True
    return False


def _add_unique(target: list[str], item: str) -> None:
    if item not in target:
        target.append(item)


def evaluate_answer(
    transcript: str,
    rubric_points: list[RubricItem],
    max_marks: float,
    embedder: Embedder,
    config: EvaluatorConfig,
) -> EvaluationResult:
    """Evaluate a transcript against rubric points and distractors (zero spell/grammar penalty)."""
    core_points = [p for p in rubric_points if not p.is_distractor]
    distractors = [p for p in rubric_points if p.is_distractor]

    if not transcript or not transcript.strip():
        return EvaluationResult(
            proposed_mark=0.0,
            raw_total=0.0,
            over_max_capped=False,
            flags=["blank_answer"],
            point_matches=[
                PointEvaluation(
                    point_id=p.point_id,
                    matched_span="",
                    similarity=0.0,
                    awarded=0.0,
                )
                for p in core_points
            ],
        )

    if not core_points:
        return EvaluationResult(
            proposed_mark=0.0,
            raw_total=0.0,
            over_max_capped=False,
            flags=[],
            point_matches=[],
        )

    spans = split_into_spans(transcript)
    if not spans:
        return EvaluationResult(
            proposed_mark=0.0,
            raw_total=0.0,
            over_max_capped=False,
            flags=["blank_answer"],
            point_matches=[
                PointEvaluation(
                    point_id=p.point_id,
                    matched_span="",
                    similarity=0.0,
                    awarded=0.0,
                )
                for p in core_points
            ],
        )

    span_vecs = _l2_normalize_rows(embedder.encode(spans))
    embed_dim = span_vecs.shape[1]

    # Multi-sentence check so full-transcript fallback doesn't bleed negation across separate sentences.
    non_empty_sentences = [
        s.strip()
        for s in _SENTENCE_SPLIT_RE.split(transcript)
        if len(s.strip()) >= 2 and _ALNUM_RE.search(s)
    ]
    normalized_full = " ".join(transcript.split()).strip()
    is_multi_sentence = len(non_empty_sentences) > 1

    # Resolve embeddings using cache where present & dimension-compatible; batch-encode any missing ones.
    missing_items = [
        item
        for item in rubric_points
        if item.embedding is None or item.embedding.reshape(-1).shape[0] != embed_dim
    ]
    missing_map: dict[int, np.ndarray] = {}
    if missing_items:
        encoded = _l2_normalize_rows(embedder.encode([item.text for item in missing_items]))
        for idx, item in enumerate(missing_items):
            missing_map[item.point_id] = encoded[idx]

    def _vec_for(item: RubricItem) -> np.ndarray:
        if item.embedding is not None and item.embedding.reshape(-1).shape[0] == embed_dim:
            return _l2_normalize_rows(item.embedding)[0]
        return missing_map[item.point_id]

    answer_flags: list[str] = []
    evaluations: list[PointEvaluation] = []

    for point in core_points:
        p_vec = _vec_for(point)
        raw_sims = span_vecs @ p_vec
        point_neg = has_negation(point.text)

        # Partition spans into polarity-aligned vs polarity-contradicting (negated) candidates.
        affirm_indices: list[int] = []
        contra_indices: list[int] = []
        for idx, sp in enumerate(spans):
            if is_multi_sentence and sp == normalized_full:
                # Skip concatenated multi-sentence text during polarity partitioning
                # so individual clauses compete cleanly without cross-sentence bleed.
                continue
            sp_neg = has_negation(sp)
            if sp_neg != point_neg:
                contra_indices.append(idx)
            else:
                affirm_indices.append(idx)

        best_affirm_idx = (
            max(affirm_indices, key=lambda i: float(raw_sims[i])) if affirm_indices else -1
        )
        best_affirm_sim = float(raw_sims[best_affirm_idx]) if best_affirm_idx >= 0 else float("-inf")
        best_affirm_span = spans[best_affirm_idx] if best_affirm_idx >= 0 else ""

        best_contra_idx = (
            max(contra_indices, key=lambda i: float(raw_sims[i])) if contra_indices else -1
        )
        best_contra_sim = float(raw_sims[best_contra_idx]) if best_contra_idx >= 0 else float("-inf")
        best_contra_span = spans[best_contra_idx] if best_contra_idx >= 0 else ""

        best_overall_idx = int(np.argmax(raw_sims))
        best_raw_sim = float(raw_sims[best_overall_idx])

        # 1. Check associated distractors BEFORE applying any keyword boost (ADR-004),
        #    incorporating directional/comparative token order for swapped-order distractors
        #    (where mean-pooled bi-encoders like MiniLM assign near-identical bag-of-words vectors).
        associated = [
            d for d in distractors if d.parent_point_id == point.point_id or d.parent_point_id is None
        ]
        swapped_Order_contra_spans: set[int] = set()
        best_distractor: RubricItem | None = None
        best_d_raw_sim = float("-inf")
        best_d_span = ""
        forced_directional_distractor = False

        for distractor in associated:
            d_vec = _vec_for(distractor)
            d_sims = span_vecs @ d_vec
            swapped_pairs = _extract_swapped_pairs(point.text, distractor.text)

            if swapped_pairs:
                # Filter out spans that explicitly follow the CORRECT rubric direction (+1),
                # and detect spans that explicitly follow the REVERSED distractor direction (-1).
                for s_idx, sp in enumerate(spans):
                    if is_multi_sentence and sp == normalized_full:
                        continue
                    order_dir = _check_directional_order(sp, swapped_pairs)
                    d_val = float(d_sims[s_idx])
                    if order_dir == 1:
                        continue
                    if order_dir == -1:
                        swapped_Order_contra_spans.add(s_idx)
                        if d_val >= config.sim_half and d_val > best_d_raw_sim:
                            best_d_raw_sim = d_val
                            best_distractor = distractor
                            best_d_span = sp
                            forced_directional_distractor = True
                    elif d_val > best_d_raw_sim:
                        best_d_raw_sim = d_val
                        best_distractor = distractor
                        best_d_span = sp
            else:
                d_idx = int(np.argmax(d_sims))
                d_val = float(d_sims[d_idx])
                if d_val > best_d_raw_sim:
                    best_d_raw_sim = d_val
                    best_distractor = distractor
                    best_d_span = spans[d_idx]

        # Exclude reversed-direction spans from affirmative candidates for `point`.
        if swapped_Order_contra_spans:
            affirm_Without_rev = [i for i in affirm_indices if i not in swapped_Order_contra_spans]
            best_affirm_idx = (
                max(affirm_Without_rev, key=lambda i: float(raw_sims[i]))
                if affirm_Without_rev
                else -1
            )
            best_affirm_sim = (
                float(raw_sims[best_affirm_idx]) if best_affirm_idx >= 0 else float("-inf")
            )
            best_affirm_span = spans[best_affirm_idx] if best_affirm_idx >= 0 else ""

        if best_distractor is not None and best_d_raw_sim >= config.sim_half and (
            best_d_raw_sim > best_raw_sim
            or (forced_directional_distractor and best_d_raw_sim >= best_affirm_sim - 0.05)
        ):
            clamped_d_sim = float(np.clip(best_d_raw_sim, 0.0, 1.0))
            _add_unique(answer_flags, "distractor_matched")
            evaluations.append(
                PointEvaluation(
                    point_id=point.point_id,
                    matched_span=best_d_span,
                    similarity=round(clamped_d_sim, 4),
                    awarded=0.0,
                    matched_distractor_id=best_distractor.point_id,
                    is_flagged=True,
                    flag_reason="distractor_matched",
                )
            )
            continue

        # 2. Check explicit polarity/negation contradiction (e.g., "Water does NOT move").
        if best_contra_sim > best_affirm_sim and best_contra_sim >= config.sim_half:
            clamped_c_sim = float(np.clip(best_contra_sim, 0.0, 1.0))
            _add_unique(answer_flags, "negation_mismatch")
            evaluations.append(
                PointEvaluation(
                    point_id=point.point_id,
                    matched_span=best_contra_span,
                    similarity=round(clamped_c_sim, 4),
                    awarded=0.0,
                    matched_distractor_id=None,
                    is_flagged=True,
                    flag_reason="negation_mismatch",
                )
            )
            continue

        chosen_raw_sim = best_affirm_sim if best_affirm_idx >= 0 else best_raw_sim
        chosen_span = best_affirm_span if best_affirm_idx >= 0 else spans[best_overall_idx]

        clamped_raw_sim = float(np.clip(chosen_raw_sim, 0.0, 1.0))
        # Keyword hint only nudges an existing semantic match (never creates one alone).
        boost = 0.0
        if clamped_raw_sim > 0.0 and _has_keyword_match(chosen_span, point.keywords):
            boost = config.keyword_boost
        effective_sim = float(np.clip(clamped_raw_sim + boost, 0.0, 1.0))

        if effective_sim >= config.sim_full:
            awarded = round(float(point.marks), 2)
        elif effective_sim >= config.sim_half:
            awarded = round(float(point.marks) / 2.0, 2)
        else:
            awarded = 0.0

        is_near_full = abs(effective_sim - config.sim_full) <= config.boundary_margin
        is_near_half = abs(effective_sim - config.sim_half) <= config.boundary_margin
        is_flagged = is_near_full or is_near_half
        flag_reason = "near_threshold" if is_flagged else None
        if is_flagged:
            _add_unique(answer_flags, "near_threshold")

        evaluations.append(
            PointEvaluation(
                point_id=point.point_id,
                matched_span=chosen_span,
                similarity=round(effective_sim, 4),
                awarded=awarded,
                matched_distractor_id=None,
                is_flagged=is_flagged,
                flag_reason=flag_reason,
            )
        )

    raw_total = round(sum(ev.awarded for ev in evaluations), 2)
    cap = round(float(max_marks), 2)
    over_max_capped = raw_total > cap
    if over_max_capped:
        proposed_mark = cap
        _add_unique(answer_flags, "over_max_capped")
    else:
        proposed_mark = raw_total

    return EvaluationResult(
        proposed_mark=proposed_mark,
        raw_total=raw_total,
        over_max_capped=over_max_capped,
        flags=answer_flags,
        point_matches=evaluations,
    )
