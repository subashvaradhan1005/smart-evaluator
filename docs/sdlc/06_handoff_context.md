# 06 — Session Handoff Context & Complete Run Guide (For Future Conversations)

**Last Updated:** 2026-12-30 (v1.2 Real Cursive OCR, Strikethrough/Superscript Handling, Directional Grading & Fine-Angle Cropper)
**GitHub Repository:** `https://github.com/subashvaradhan1005/smart-evaluator` (`main` branch + `v1.0.0` Release APK)
**Local Root:** `/Users/subash/Documents/Projeccts/smart-evaluator/`

---

## 1. Current Project State (`71 / 71` Automated Tests Passing & Synced to Remote)

### A. Backend & 100% Offline AI Pipeline (`server/`)
- **Runtime & Storage:** Python `3.11.18` (`server/.venv`), `server/pyproject.toml`, FastAPI + SQLAlchemy 2.0 (8 SQLite WAL tables with `uq_answer_question_student` upsert constraint in `server/data/smart_evaluator.db`), `bcrypt` passcode auth, and SHA-256 opaque bearer sessions.
- **Permissively Licensed Offline Models (`server/models_cache/`, `HF_HUB_OFFLINE=1`):**
  - **Default Handwriting OCR:** `microsoft/trocr-base-handwritten` (**MIT License** — free for academic & commercial offline use), running batched (`batch_size=8`) on Apple Silicon Metal GPU (`mps`, auto-fallback to `cpu`) inside a threadpool with `threading.Lock` (`~2.7–5.0 s` per multi-line script; `microsoft/trocr-small-handwritten` also cached as an optional lightweight fallback).
  - **Semantic Grading Embedder:** `sentence-transformers/all-MiniLM-L6-v2` (**Apache-2.0 License**).
- **Real-Photo OpenCV Preprocessing (`server/app/services/preprocessing.py`):**
  1. **EXIF Orientation + Paper Sheet ROI Isolation (`isolate_paper_roi`):** Automatically isolates bright low-saturation paper sheets when colored desk/laptop borders are visible in uncropped photos, while leaving already-cropped paper photos untouched.
  2. **IAM White-Paper Absorption Contrast (`to_iam_ink_and_mask`):** Scale-adaptive illumination division + gamma (`0.83`) absorption boost maps shaded/blue-tinted smartphone photos onto pure `255` white background without bleaching faint blue ballpoint strokes.
  3. **Unbroken-Corridor Strikethrough Word Eraser + Superscript Drop-In Alignment (`erase_strikethrough_words`):** Detects unbroken straight pen strikes across crossed-out words (`~~that~~`, `~~higher~~`, `~~lower~~`), carves a column-adaptive minimum-ink upper guard seam underneath superscript replacement words (`lower` above `~~higher~~`, `higher` above `~~lower~~`), erases only the struck word, and translates the superscript down onto the vacated baseline.
  4. **Ruled-Line Suppression, Projection-Profile Deskewing (`>= 2.0°`) & DP Minimum-Ink Seam Line Segmentation (`segment_lines_seam`):** Carves smooth inter-line paths around overlapping cursive ascenders/descenders (`6–8` clean lines instead of fusing paragraphs into 1 block) and filters outer-border shadow slivers.
- **Semantic & Directional Evaluation Engine (`server/app/services/evaluator.py`):**
  - Splits transcripts on sentences, **sliding 2-clause joins** (healing stray mid-sentence OCR periods at line wraps), copula/reporting verbs, conjunctions, and leading prepositions.
  - **Directional & Comparative Order Guard (`_extract_swapped_pairs`, `_check_directional_order`):** Solves dense bi-encoder word-order invariance on swapped-order distractors (e.g., `"From low to high solute concentration"` vs `"From high to low solute concentration"`), deterministically flagging reversed answers (`higher -> lower` → `distractor_matched`) while awarding full credit to corrected answers (`lower -> higher`).
  - **Explicit Polarity / Negation Guard (`negation_mismatch`)**, `+0.02` post-distractor keyword boost, `±0.05` `near_threshold` review flag, and `max_marks` cap.
- **REST API Endpoints (`server/app/routers/`):** Full CRUD (`GET`/`POST`/`PATCH`/`DELETE`) for exams, questions, students, rubrics, and answers; disk image cleanup on cascade deletes; `POST /exams/{id}/students/bulk` (CSV import); `POST /questions/{id}/rubric/dry-run` (rubric sandbox); `POST /exams/{id}/batch-confirm`; `GET /exams/{id}/analytics`; and `?format=detailed` question-matrix CSV export.
- **Verified on Real Handwritten Classroom Photos:**
  - Newton's 2nd Law (correct with `~~that~~` struck out + $F_{\text{net}}=ma$) → **`81.8%` OCR conf · `2.0 / 2.0`**.
  - Osmosis (wrong reversed direction `higher -> lower`) → **`65.3%` OCR conf · `2.0 / 3.0` + `distractor_matched`**.
  - Osmosis (overwritten `~~higher~~` $\rightarrow$ `lower`, `~~lower~~` $\rightarrow$ `higher`) → **`64.0%` OCR conf · `3.0 / 3.0`**.
- **Backend Automated Tests:** **`46 / 46` `pytest` tests passing offline**.

### B. Flutter Android Mobile Application (`mobile/`)
- **Toolchain:** Flutter `3.50.1`, OpenJDK `17`, standalone `/opt/homebrew/share/android-commandlinetools` (`adb`), `-Xmx2G` Gradle memory cap (zero Android Studio GUI / zero Emulator required).
- **13 Screens (`mobile/lib/screens/`):**
  1. `LoginScreen` (live `/health` badge, server URL settings, `TEACHER01` / `smart1234`, encrypted Keystore token)
  2. `ExamsScreen` (create/edit/delete exams, progress bars, offline queue indicator)
  3. `ExamHubScreen` (synchronized 4-tab workspace + Class Analytics shortcut)
  4. `StudentsScreen` (add/edit/delete + **Bulk CSV Import** + tap-to-open student script booklet)
  5. `QuestionsScreen` (add/edit/delete + rubric readiness badges)
  6. `RubricEditorScreen` (concept points, linked 0-mark distractors, **Test Rubric Dry-Run Sandbox**)
  7. `CaptureScreen` (searchable student sheet with graded checkmarks, duplicate-answer guard, **Auto-next ungraded student** batch mode, non-destructive re-crop)
  8. `AnswerCropperScreen` (native `dart:ui` free-aspect cropper with **`-90°` / `+90°` portrait ↔ landscape rotation**, **`-30.0° .. +30.0°` fine-angle straighten slider** with live horizontal alignment guides & `0°` snap, **`1.0×–6.0×` 2-finger pinch-to-zoom & 1-handed zoom slider**, zoomed panning, and paper-white corner fill)
  9. `ReviewScreen` (proposed mark, Table 8 warning banner, per-point matched span & similarity bar, editable transcript with unsaved-edits guard & reset-to-raw, `InteractiveViewer` + fullscreen photo zoom, 1-tap **Accept**, **Override** with `±0.5` quick chips)
  10. `QueueScreen` (durable offline photo submission queue with thumbnails & auto-retry)
  11. `ResultsScreen` (confirmed student totals, **Batch Confirm Unflagged**, **Summary CSV** & **Question-Matrix CSV** share export)
  12. `StudentScriptScreen` (per-student `Q1..Qn` booklet to inspect, re-grade, retake, or delete any answer)
  13. `AnalyticsScreen` (mean/median/range KPIs, score distribution, per-question accuracy, AI-vs-Teacher MAE, **Misconception Radar**)
- **Mobile Automated Tests:** **`0` analyzer errors/warnings** and **`25 / 25` Flutter unit & widget tests passing**.

---

## 2. Step-by-Step Commands to Run Everything Anytime

### A. Fresh Machine Setup (After `git clone`)
```bash
git clone https://github.com/subashvaradhan1005/smart-evaluator.git
cd smart-evaluator
./scripts/bootstrap_macos.sh
```
*(Installs Homebrew dependencies, Android CLI SDK, `server/.venv`, caches `microsoft/trocr-base-handwritten` + `all-MiniLM-L6-v2` into `server/models_cache/`, seeds `smart_evaluator.db`, runs all tests, and builds `releases/SmartEvaluator-v1.0-release.apk`.)*

### B. Daily Start: Run the 100% Offline Evaluation Server
```bash
cd /Users/subash/Documents/Projeccts/smart-evaluator/server
./scripts/start_server.sh
```
- Verify health in another terminal:
  ```bash
  curl -s http://127.0.0.1:8000/api/v1/health
  # Expected: {"status":"ok","ocr_model":"microsoft/trocr-base-handwritten","ocr_loaded":true,"embedder_model":"sentence-transformers/all-MiniLM-L6-v2","embedder_loaded":true,"device":"mps"}
  ```
- Default Teacher Login: **`TEACHER01`** / **`smart1234`**

### C. Connect Physical Android Phone, Install APK & Launch App
1. Plug in your Android phone over USB with **USB Debugging** enabled (verified on **Motorola Edge 50 Neo**, serial `ZD222Q2386`).
2. Run:
   ```bash
   /Users/subash/Documents/Projeccts/smart-evaluator/scripts/install_to_phone.sh
   ```
   *(Installs the release APK, runs `adb reverse tcp:8000 tcp:8000` so `http://127.0.0.1:8000` tunnels over USB, pushes sample images to `/sdcard/Pictures/SmartEvaluator/`, and launches Smart Evaluator.)*
- **Wireless Local Hotspot Alternative (No USB, Mobile Data OFF):** Connect Mac to phone's Personal Hotspot, run `./server/scripts/start_server.sh`, and set the printed `http://<Mac-LAN-IP>:8000` under **Server Settings** on the app's Login screen.

### D. Run All `71` Automated Tests & Static Checks (1 Command)
```bash
/Users/subash/Documents/Projeccts/smart-evaluator/scripts/run_all_checks.sh
```
Or individually:
```bash
# Backend + offline ML golden tests (46 tests):
cd /Users/subash/Documents/Projeccts/smart-evaluator/server
HF_HOME=models_cache HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 .venv/bin/pytest -v

# Mobile analyzer + unit & widget tests (25 tests):
cd /Users/subash/Documents/Projeccts/smart-evaluator/mobile
flutter analyze --no-fatal-infos && flutter test
```

### E. Rebuild Standalone Android Release APK After Mobile Code Edits
*(Full Android SDK/JDK/Gradle notes live in `mobile/ANDROID_SETUP_NOTES.md`.)*
```bash
# 1-command self-contained build (auto-sets JAVA_HOME & ANDROID_HOME, runs analyze + 25 tests + release APK build):
./scripts/build_android_apk.sh

# Or build AND immediately install + open USB tunnel + launch on connected phone:
./scripts/build_android_apk.sh --install
```

### F. Open Offline Presentation & Interactive UI Simulator
```bash
open /Users/subash/Documents/Projeccts/smart-evaluator/docs/presentation/SmartEvaluator_Presentation.html
```

### G. Publish Code & Release APK to GitHub
```bash
cd /Users/subash/Documents/Projeccts/smart-evaluator
git push origin main
gh release upload v1.0.0 releases/SmartEvaluator-v1.0-release.apk --clobber
```

---

## 3. Optional Future Enhancement Note (LoRA Fine-Tuning)
- No model training is required for standard English handwritten definitions.
- Whenever a teacher edits a transcript in `ReviewScreen`, SQLite preserves `(image_path, raw_transcript, corrected_transcript)` in `answers`. Once `300–500` domain-specific lines (scientific terms, math formulas like $F_{\text{net}}=ma$, chemical equations) are collected, those pairs can be used to LoRA-fine-tune `microsoft/trocr-base-handwritten` offline under its MIT license.
