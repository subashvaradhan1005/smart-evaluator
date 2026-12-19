"""Handwriting OCR service wrapping Hugging Face TrOCR with MPS/CPU auto-selection."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol

import numpy as np
from PIL import Image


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
    """TrOCR handwritten line recognizer with per-line mean token probability confidence."""

    def __init__(self, model_name: str = "microsoft/trocr-small-handwritten", device: str | None = None) -> None:
        self._model_name = model_name
        self._device = device or select_torch_device()
        self._processor = None
        self._model = None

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
        from transformers import TrOCRProcessor, VisionEncoderDecoderModel

        self._processor = TrOCRProcessor.from_pretrained(self._model_name)
        model = VisionEncoderDecoderModel.from_pretrained(self._model_name)
        model.to(self._device)
        model.eval()
        self._model = model

    def transcribe_lines(self, lines: list[np.ndarray]) -> OCRResult:
        if not lines:
            return OCRResult(text="", confidence=0.0, line_texts=[], line_confidences=[])

        if not self.is_loaded:
            self.load()

        import torch

        assert self._processor is not None
        assert self._model is not None

        line_texts: list[str] = []
        line_confidences: list[float] = []

        for line in lines:
            if line is None or line.size == 0:
                continue
            pil_image = Image.fromarray(line).convert("RGB")
            inputs = self._processor(images=pil_image, return_tensors="pt")
            pixel_values = inputs.pixel_values.to(self._device)

            with torch.no_grad():
                outputs = self._model.generate(
                    pixel_values,
                    max_new_tokens=64,
                    output_scores=True,
                    return_dict_in_generate=True,
                )

            decoded = self._processor.batch_decode(outputs.sequences, skip_special_tokens=True)[0].strip()

            scores = getattr(outputs, "scores", None) or ()
            token_probs: list[float] = []
            if scores:
                generated_ids = outputs.sequences[0, -len(scores) :]
                for step_logits, tok_id in zip(scores, generated_ids):
                    probs = torch.softmax(step_logits[0].float(), dim=-1)
                    token_probs.append(float(probs[int(tok_id.item())].item()))

            line_conf = float(np.clip(np.mean(token_probs), 0.0, 1.0)) if token_probs else 0.0
            if decoded:
                line_texts.append(decoded)
                line_confidences.append(line_conf)

        if not line_texts:
            return OCRResult(text="", confidence=0.0, line_texts=[], line_confidences=[])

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
