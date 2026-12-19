# 06 — Session Handoff Context (For Future Conversations)

**Last Updated:** 2026-12-20 (v1.1 Quality, Screens, ML & Testing Enhancements)
**GitHub Repository:** `https://github.com/subashvaradhan1005/smart-evaluator` (`main` branch + Release APK)
**Local Root:** `/Users/subash/Documents/Projeccts/smart-evaluator/`

---

## 1. Current Project State (65/65 Automated Tests Passing & APK Rebuilt)

- **Backend & Offline AI (`server/`):**
  - Python `3.11.18` venv at `server/.venv` + `server/pyproject.toml` (`pytest` & markers configured)
  - FastAPI + SQLAlchemy 2.0 (8 SQLite tables with `uq_answer_question_student` unique constraint/auto-migration in `server/data/smart_evaluator.db`) + `bcrypt` auth + SHA-256 hashed persistent `sessions` (with automatic expired-token eviction)
  - **Upgraded OpenCV Preprocessing (`preprocessing.py`):** Illumination background division (removes uneven smartphone/hand shadows), horizontal ruled-notebook line suppression, projection-profile variance deskewing (immune to uneven line lengths), Laplacian blur gate, foreground blank check, Otsu binarisation, horizontal projection line split + whole-crop fallback
  - **Batched Thread-Safe Handwriting OCR (`ocr.py`):** `microsoft/trocr-small-handwritten` running batched (`batch_size=8`) on Apple Silicon `mps` / `cpu` inside a worker threadpool with `threading.Lock` (so `/api/v1/health` never blocks during grading)
  - **Upgraded Semantic Evaluator (`evaluator.py`):** `sentence-transformers/all-MiniLM-L6-v2` with phrase-boundary span splitting, raw-similarity distractor rejection (`parent_point_id`), **explicit polarity/negation contradiction detection (`negation_mismatch`)**, `+0.02` keyword hint post-distractor, `±0.05` boundary flagging, `max_marks` cap, and cached-embedding dimension safety
  - **Expanded REST API (`routers/`):** Added `PATCH` for exams/questions/students, `DELETE /answers/{id}`, disk image cleanup on all cascade deletes, duplicate `(question_id, student_id)` upsert, transcript reset-to-raw & stale-confirmation reset, `POST /exams/{id}/students/bulk` (CSV roster import), `POST /questions/{id}/rubric/dry-run` (interactive rubric sandbox), `POST /exams/{id}/batch-confirm`, `GET /exams/{id}/analytics`, and `?format=detailed` question-wise matrix CSV export
  - **`42 / 42` `pytest` tests passing** (incl. EXIF orientation normalization & real offline TrOCR + MiniLM golden smoke test on `server/demo_samples/`)
- **Flutter Mobile App (`mobile/`):**
  - Flutter `3.50.1`, OpenJDK `17`, standalone `/opt/homebrew/share/android-commandlinetools` (`-Xmx2G` Gradle cap, zero Android Studio / Emulator)
  - **13 Teacher Workflow, Cropping & Analytics Screens:**
    - **New `AnswerCropperScreen`:** Native Flutter `dart:ui` 4-corner/4-edge free-aspect cropper with **`1.0×–6.0×` focal-point 2-finger pinch-to-zoom scaling, 1-handed zoom slider, zoomed-photo panning**, and `-90°` / `+90°` rotation that swaps portrait ↔ landscape bounds cleanly (`BoxFit.contain` 0% clipping) while preserving the original uncropped photo across repeated **Rotate / Crop** edits
    - Upgraded `ExamsScreen`, `ExamHubScreen` (live cross-tab workspace sync), `StudentsScreen` (edit + **Bulk CSV Import**), `QuestionsScreen` (edit), `RubricEditorScreen` (**Test Rubric Dry-Run Sandbox**), `CaptureScreen` (searchable student sheet with graded badges, duplicate-answer guard, temp-file cleanup, **Auto-next ungraded student** batch mode), `ReviewScreen` (**pinch-to-zoom `InteractiveViewer` + full-screen zoom**, unsaved-transcript guard, reset-to-raw, `±0.5` override chips, `Authorization` header image loading with zero `?token=` URL leakage), `QueueScreen`, `ResultsScreen` (**Batch Confirm Unflagged** + Summary & Question-Matrix CSV export)
    - **New `StudentScriptScreen`:** Per-student `Q1..Qn` answer booklet allowing inspection, re-grading, retaking, or deleting confirmed/overridden answers and 1-tap capture of missing questions
    - **New `AnalyticsScreen`:** Class mean/median/range KPIs, score-band distribution, per-question accuracy, AI-vs-Teacher MAE, and **Misconception Radar**
  - **`0` analyzer errors/warnings** (all widget/color deprecations cleared) and **`23 / 23` Flutter unit, pixel-rotation, pinch-scale & widget tests passing**
  - Updated standalone APK compiled at `releases/SmartEvaluator-v1.0-release.apk`
- **CI/CD & Scripts:**
  - `scripts/run_all_checks.sh` runs all 58 local checks (`pytest` + `flutter analyze` + `flutter test`) in one command; GitHub Actions template saved at `docs/ci/github-actions-ci.yml` (enable anytime after `gh auth refresh -h github.com -s workflow` by copying to `.github/workflows/ci.yml`)
  - `server/scripts/evaluate_folder.py` supports both `--images DIR --csv FILE` and positional arguments
  - `scripts/bootstrap_macos.sh` auto-detects `$(brew --prefix)` for Apple Silicon & Intel Macs

---

## 2. Quick Resume Commands

```bash
# 1. Start the 100% offline evaluation server (default login: TEACHER01 / smart1234):
cd /Users/subash/Documents/Projeccts/smart-evaluator/server
./scripts/start_server.sh

# 2. Re-install updated APK & open USB tunnel for Motorola Edge 50 Neo:
/Users/subash/Documents/Projeccts/smart-evaluator/scripts/install_to_phone.sh

# 3. Run all 58 automated tests (41 backend/ML + 17 mobile):
cd /Users/subash/Documents/Projeccts/smart-evaluator/server && HF_HOME=models_cache HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 .venv/bin/pytest -v
cd /Users/subash/Documents/Projeccts/smart-evaluator/mobile && flutter test
```
