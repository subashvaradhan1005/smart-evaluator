"""Handwriting OCR service wrapping Hugging Face TrOCR with batched MPS/CPU inference."""

from __future__ import annotations

import re
import threading
from dataclasses import dataclass, field
from typing import Protocol

import numpy as np
from PIL import Image

_IAM_ARTIFACT_TOKEN_RE = re.compile(r'(?:^|\s)(?:#+|"+)(?=\s|$)')
_LEADING_NOISE_QUOTE_RE = re.compile(r'^[\s"\'`]+')
_TRAILING_NOISE_QUOTE_RE = re.compile(r'[\s"\'`]+$')


def clean_trocr_line_text(raw_text: str) -> str:
    """Strip IAM dataset strikethrough '#' tokens and unmatched outer margin quote artifacts."""
    text = _IAM_ARTIFACT_TOKEN_RE.sub(" ", raw_text)
    if text.count('"') % 2 == 1:
        text = text.replace('"', " ")
    text = _LEADING_NOISE_QUOTE_RE.sub("", text)
    text = _TRAILING_NOISE_QUOTE_RE.sub("", text)
    return " ".join(text.split()).strip()


@dataclass
class OCRResult:
    text: str
    confidence: float
    line_texts: list[str] = field(default_factory=list)
    line_confidences: list[float] = field(default_factory=list)


class OCRService(Protocol):
    @property
    def model_name(self) -> str: ...

    @property
    def device(self) -> str: ...

    @property
    def is_loaded(self) -> bool: ...

    def load(self) -> None: ...

    def transcribe_lines(self, lines: list[np.ndarray]) -> OCRResult: ...


def select_torch_device() -> str:
    """Auto-select Apple Silicon MPS when available, else CPU."""
    try:
        import torch

        if hasattr(torch.backends, "mps") and torch.backends.mps.is_available():
            return "mps"
    except Exception:
        pass
    return "cpu"


class TrOCROCRService:
    """Batched TrOCR handwritten line recognizer with thread-safe MPS/CPU execution."""

    def __init__(
        self,
        model_name: str = "microsoft/trocr-base-handwritten",
        device: str | None = None,
        batch_size: int = 8,
    ) -> None:
        self._model_name = model_name
        self._device = device or select_torch_device()
        self._batch_size = max(1, batch_size)
        self._processor = None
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
        return self._processor is not None and self._model is not None

    def load(self) -> None:
        if self.is_loaded:
            return
        with self._lock:
            if self.is_loaded:
                return
            from transformers import TrOCRProcessor, VisionEncoderDecoderModel

            processor = TrOCRProcessor.from_pretrained(self._model_name)
            model = VisionEncoderDecoderModel.from_pretrained(self._model_name)
            model.to(self._device)
            model.eval()
            self._processor = processor
            self._model = model

    def transcribe_lines(self, lines: list[np.ndarray]) -> OCRResult:
        valid_pil = [
            Image.fromarray(line).convert("RGB")
            for line in lines
            if line is not None and line.size > 0
        ]
        if not valid_pil:
            return OCRResult(text="", confidence=0.0, line_texts=[], line_confidences=[])

        if not self.is_loaded:
            self.load()

        import torch

        line_texts: list[str] = []
        line_confidences: list[float] = []

        with self._lock:
            assert self._processor is not None
            assert self._model is not None

            eos_id = getattr(self._model.config, "eos_token_id", None)
            pad_id = getattr(self._model.config, "pad_token_id", None)

            for start in range(0, len(valid_pil), self._batch_size):
                pil_batch = valid_pil[start : start + self._batch_size]
                inputs = self._processor(images=pil_batch, return_tensors="pt")
                pixel_values = inputs.pixel_values.to(self._device)

                with torch.no_grad():
                    outputs = self._model.generate(
                        pixel_values,
                        max_new_tokens=64,
                        output_scores=True,
                        return_dict_in_generate=True,
                    )

                decoded_list = self._processor.batch_decode(
                    outputs.sequences, skip_special_tokens=True
                )
                scores = getattr(outputs, "scores", None) or ()
                num_steps = len(scores)

                # Precompute softmax probabilities per generation step: list of (batch, vocab)
                step_probs = [torch.softmax(step_logits.float(), dim=-1) for step_logits in scores]

                for b_idx, raw_decoded in enumerate(decoded_list):
                    decoded = clean_trocr_line_text(raw_decoded)
                    token_probs: list[float] = []
                    if num_steps > 0:
                        gen_ids = outputs.sequences[b_idx, -num_steps:]
                        for t_idx, tok_tensor in enumerate(gen_ids):
                            tok_id = int(tok_tensor.item())
                            if pad_id is not None and tok_id == pad_id and eos_id != pad_id:
                                break
                            token_probs.append(float(step_probs[t_idx][b_idx, tok_id].item()))
                            if eos_id is not None and tok_id == eos_id:
                                break

                    line_conf = (
                        float(np.clip(np.mean(token_probs), 0.0, 1.0)) if token_probs else 0.0
                    )
                    if decoded:
                        line_texts.append(decoded)
                        line_confidences.append(line_conf)

        if not line_texts:
            return OCRResult(text="", confidence=0.0, line_texts=[], line_confidences=[])

        # Filter ultra-low-confidence (<0.22) edge-speckle hallucinations when real text lines (>=0.40) exist.
        if len(line_texts) >= 2 and sum(1 for c in line_confidences if c >= 0.40) >= 2:
            filtered = [
                (t, c) for t, c in zip(line_texts, line_confidences) if c >= 0.22
            ]
            if filtered:
                line_texts = [t for t, _ in filtered]
                line_confidences = [c for _, c in filtered]

        full_text = " ".join(line_texts)
        mean_conf = float(np.clip(np.mean(line_confidences), 0.0, 1.0))
        return OCRResult(
            text=full_text,
            confidence=mean_conf,
            line_texts=line_texts,
            line_confidences=line_confidences,
        )


class FakeOCRService:
    """Deterministic OCR implementation for unit and API integration tests."""

    def __init__(
        self,
        text: str = "water moves accross the membrain from low to high solute concentration",
        confidence: float = 0.91,
        model_name: str = "fake-trocr",
    ) -> None:
        self.text = text
        self.confidence = confidence
        self._model_name = model_name
        self._device = "cpu"
        self._loaded = True

    @property
    def model_name(self) -> str:
        return self._model_name

    @property
    def device(self) -> str:
        return self._device

    @property
    def is_loaded(self) -> bool:
        return self._loaded

    def load(self) -> None:
        self._loaded = True

    def transcribe_lines(self, lines: list[np.ndarray]) -> OCRResult:
        if not lines or not self.text.strip():
            return OCRResult(text="", confidence=0.0, line_texts=[], line_confidences=[])
        parts = [p.strip() for p in self.text.splitlines() if p.strip()]
        if not parts:
            return OCRResult(text="", confidence=0.0, line_texts=[], line_confidences=[])
        return OCRResult(
            text="\n".join(parts),
            confidence=float(np.clip(self.confidence, 0.0, 1.0)),
            line_texts=parts,
            line_confidences=[float(np.clip(self.confidence, 0.0, 1.0))] * len(parts),
        )
