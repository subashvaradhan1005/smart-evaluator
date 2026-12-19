# 06 — Session Handoff Context (For Future Conversations)

**Last Updated:** 2026-12-20
**GitHub Repository:** `https://github.com/subashvaradhan1005/smart-evaluator` (`main` branch + Release `v1.0.0` APK)
**Local Root:** `/Users/subash/Documents/Projeccts/smart-evaluator/`

---

## 1. Current Project State (100% Complete & Live-Tested on Device)

- **Backend & Offline AI (`server/`):**
  - Python `3.11.18` venv at `server/.venv`
  - FastAPI + SQLAlchemy 2.0 (8 SQLite tables in `server/data/smart_evaluator.db`) + `bcrypt` auth + SHA-256 hashed persistent `sessions`
  - OpenCV preprocessing (`preprocessing.py`: Laplacian blur gate, foreground blank check, `minAreaRect` deskew, Otsu binarisation, horizontal projection line split + whole-crop fallback)
  - Handwriting OCR (`ocr.py`: `microsoft/trocr-small-handwritten` on Apple Silicon `mps` GPU, space-joined wrapped lines, mean token confidence)
  - Semantic Evaluator (`evaluator.py`: `sentence-transformers/all-MiniLM-L6-v2`, phrase-boundary span splitting, raw-similarity vs. distractor rejection via `parent_point_id`, `+0.02` keyword hint post-distractor, `±0.05` boundary flagging, `max_marks` cap)
  - Both models pre-cached inside `server/models_cache/` (`558 MB`, `HF_HUB_OFFLINE=1`) — **1.04 s** end-to-end latency
  - **`28 / 28` `pytest` tests passing**
- **Flutter Mobile App (`mobile/`):**
  - Flutter `3.50.1`, OpenJDK `17`, standalone `/opt/homebrew/share/android-commandlinetools` (zero Android Studio GUI, zero Emulator; Gradle capped at `-Xmx2G`)
  - All 10 screens implemented (`Login`, `Exams`, `ExamHub`, `Students`, `Questions`, `RubricEditor`, `Capture`, `Review`, `Queue`, `Results`) + Android 15 `UcropTheme` status-bar/cutout fix
  - **`0` analyzer errors/warnings**, **`10 / 10` Dart unit tests passing**
  - Standalone APK built at `releases/SmartEvaluator-v1.0-release.apk` (`52 MB`), installed & verified via USB (`adb reverse tcp:8000 tcp:8000`) on **Motorola Edge 50 Neo (`ZD222Q2386`)**
- **Documentation & Presentation (`docs/`):**
  - Offline interactive HTML deck & 10-screen UI simulator: `docs/presentation/SmartEvaluator_Presentation.html`
  - SDLC docs `00`–`06` in `docs/sdlc/`, Phase-I `.docx`/`.pptx` copies in `docs/phase1_reference/`, master `README.md`
- **Workspace Rules (`AGENTS.md`):**
  - Auto-push every finalized commit or commit sequence to `origin/main` (`https://github.com/subashvaradhan1005/smart-evaluator.git`).

---

## 2. Quick Resume Commands

```bash
# 1. Start the 100% offline evaluation server (default login: TEACHER01 / smart1234):
cd /Users/subash/Documents/Projeccts/smart-evaluator/server
./scripts/start_server.sh

# 2. Re-establish USB tunnel (or install APK) for Motorola Edge 50 Neo:
/Users/subash/Documents/Projeccts/smart-evaluator/scripts/install_to_phone.sh

# 3. Open the offline HTML presentation deck:
open /Users/subash/Documents/Projeccts/smart-evaluator/docs/presentation/SmartEvaluator_Presentation.html
```

---

## 3. Optional Next Steps (When Ready)
1. **Classroom Threshold Calibration & Viva Report Metrics:** Photograph 10–30 real handwritten student answers, record independent teacher marks in a copy of `docs/calibration/sample_dataset_template.csv`, and run `server/scripts/evaluate_folder.py` to generate OCR **CER**, **MAE**, and calibrated `SIM_HALF` / `SIM_FULL` charts for the final Phase-II report.
2. **Optional OCR Upgrade:** Pre-cache `microsoft/trocr-base-handwritten` and benchmark CER vs. latency against `trocr-small-handwritten` on messy handwriting.
3. **UI / Feature Polish:** Any additional viva feedback or teacher workflow refinements after classroom dry-runs.
