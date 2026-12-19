# 04 — Test Plan, Verification Results & Empirical Findings

## 1. 4-Tier Testing Strategy (Aligned with Phase-I Section 5.5)

| Tier | Scope | Tool | Result |
| --- | --- | --- | --- |
| **1. Unit Tests (Backend)** | `evaluator.py` (13 tests) + `preprocessing.py` (6 tests) | `pytest` | **19 / 19 PASSED** |
| **2. Integration Tests (API)** | Full REST lifecycle (`health`, `auth`, CRUD, rubric warning, answer upload, blur 422, low OCR flag, transcript correction, override, CSV export, owner isolation) | `pytest` + `TestClient` | **9 / 9 PASSED** |
| **3. Unit Tests (Mobile)** | Dart JSON models, `ApiException` network vs `422 blur_rejected`, `OfflineQueueService` persistence & retry | `flutter test` | **10 / 10 PASSED** |
| **4. Static Analysis (Mobile)** | Full Dart/Flutter codebase | `flutter analyze` | **0 errors, 0 warnings** (26 Flutter 3.50 deprecation `info` notices) |
| **5. Live End-to-End ML Smoke Test** | Real offline `OpenCV -> TrOCR (trocr-small-handwritten) -> MiniLM (all-MiniLM-L6-v2)` on 3-line answer images (`HF_HUB_OFFLINE=1`) | Python CLI | **PASSED** (1.04s total CPU; faster with MPS outside sandbox) |

## 2. Live Offline End-to-End ML Results

Hardware: Apple Silicon `arm64`, 8 GB RAM (CPU fallback inside sandbox; Apple Metal `MPS` enabled on host Terminal).

| Stage | Measured Time | Output |
| --- | --- | --- |
| OpenCV Preprocess (`deskew + Otsu + projection`) | **5 ms** | 3 lines detected, blur variance `2953.7`, FG ratio `0.0463` |
| TrOCR Load (`microsoft/trocr-small-handwritten`) | **2.93 s** *(startup once)* | Ready in RAM |
| TrOCR Inference (3 lines) | **0.90 s** | Mean token confidence **`0.980`** |
| MiniLM Evaluation (`all-MiniLM-L6-v2`) | **134 ms** | Exact phrase matches |
| **Total per 3-line answer (excl. startup)** | **~1.04 s** | **~14× faster** than Phase-I's ~15 s target |

### Correct vs. Opposite Answer Images (Live TrOCR + MiniLM)
| Test Image | Proposed Mark | Flags | Matched Evidence |
| --- | --- | --- | --- |
| *"Water moves across a semi-permeable membrane from low to high solute concentration during osmosis."* | **`3.0 / 3.0`** | `[]` | P1 `0.718` (`'Water moves'`), P2 `0.935` (`'across a semi-permeable membrane'`), P3 `1.000` (`'from low to high solute concentration'`) |
| *"Water moves across a semi-permeable membrane from high to low solute concentration during osmosis."* | **`2.0 / 3.0`** | `['distractor_matched']` | P1 `0.718`, P2 `0.935`, P3 **`0.0` (Distractor caught: `'from high to low solute concentration'`)** |

## 3. Key Empirical Findings Discovered During Testing (Phase-II Viva Highlights)

1. **Line-wrap joining in OCR (`ocr.py`):** Joining TrOCR lines with `\n` broke wrapped phrases (e.g., `"from low to high solute\nconcentration"`), reducing similarity and causing a false distractor tie. Joining wrapped lines with `" "` restored full phrase integrity.
2. **Phrase-boundary splitting vs. sliding windows (`evaluator.py`):**
   - Naive whole-sentence embeddings diluted similarity when 3 concepts appeared in one unpunctuated sentence (`0.44 / 0.49 / 0.39`).
   - Naive word sliding windows amputated `"from high"` off `"from high to low solute concentration"`, yielding `"to low solute concentration"` and bypassing the distractor!
   - **Solution:** Clause splitting on sentence terminators, conjunctions (`and`, `but`, `which`, `because`), and leading prepositions/adverbs (`through`, `across`, `accross`, `from`, `via`, `into`, `during`, `while`, `when`, `where`) preserves directional phrases intact while isolating each concept cleanly in **~4 spans**.
3. **Narrow directional cosine margin on MiniLM:**
   - `"from low to high solute concentration"` vs `"from high to low solute concentration"` differ by only **`0.0029` cosine similarity** on `all-MiniLM-L6-v2` (`1.00000` vs `0.99712`). Trailing filler words like `"during osmosis"` can flip that tie if not split into separate phrases — validating Phase-I's caution about embedding limitations and motivating a lightweight NLI cross-encoder in Future Enhancements.

## 4. Human-in-the-Loop Validation (Pending Real Classroom Scripts)
To calibrate `SIM_HALF=0.45` and `SIM_FULL=0.65` for your final viva report:
1. Photograph 10–30 real handwritten student answer sheets.
2. Fill `docs/calibration/sample_dataset_template.csv` with expected transcripts and independent teacher marks.
3. Run:
   ```bash
   cd server
   HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 .venv/bin/python scripts/evaluate_folder.py --images /path/to/photos --csv ../docs/calibration/your_data.csv
   ```
   This reports OCR **CER**, **MAE**, **exact-match %**, and **within-0.5 accuracy** separately so OCR error and evaluation error are isolated per Phase-I Section 5.5.
