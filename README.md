# Smart Evaluator

**A Rubric-Based Offline AI System for Automated Evaluation of Handwritten Descriptive Answer Sheets Using a Mobile Application**

- **Authors:** Subash Varadhan (`231061201008`) & Sarath Kumar M (`231061201007`)
- **Institution:** Dr. M.G.R. Educational and Research Institute — B.Tech Computer Science and Engineering
- **Cost, Licensing & Privacy:** ₹0 licence/cloud cost · **MIT** (`microsoft/trocr-base-handwritten`) & **Apache-2.0** (`sentence-transformers/all-MiniLM-L6-v2`) permissive open-source licenses · 100% offline local inference on Apple Silicon Metal (`mps`)
- **Visual Presentation Deck (100% Offline HTML):** [`docs/presentation/SmartEvaluator_Presentation.html`](docs/presentation/SmartEvaluator_Presentation.html) *(open in Safari/Chrome — includes Slide Mode `▶` + interactive 10-screen Phone UI Explorer)*

---

## 1. Self-Contained Repository Structure

Everything required to understand, bootstrap, run offline, test, present, and deploy **Smart Evaluator** lives inside this single `smart-evaluator/` directory:

```text
smart-evaluator/
├── README.md                                     # Master setup, architecture, server, app & GitHub guide
├── .gitignore                                    # Excludes >100 MB model/APK binaries so GitHub push succeeds
├── scripts/
│   ├── bootstrap_macos.sh                        # 1-command full setup on any fresh Mac after `git clone`
│   ├── build_android_apk.sh                      # 1-command Android analyze + test + release APK build (--install)
│   ├── install_to_phone.sh                       # 1-command USB APK install + port 8000 tunnel + sample push
│   └── run_all_checks.sh                         # 1-command backend pytest (46) + Flutter analyze & test (25)
├── releases/                                     # Local compiled standalone APK (git-ignored; attach to GitHub Release)
│   └── SmartEvaluator-v1.0-release.apk           # 52 MB Android 8+ / Android 15 release build
├── docs/
│   ├── presentation/
│   │   └── SmartEvaluator_Presentation.html      # Interactive offline HTML slide deck & 10-screen UI simulator
│   ├── phase1_reference/                         # Original Phase-I DOCX report & PPTX slides
│   ├── calibration/
│   │   └── sample_dataset_template.csv           # Teacher ground-truth template for CER & threshold calibration
│   └── sdlc/
│       ├── 00_implementation_plan.md             # Approved Phase-II implementation plan
│       ├── 01_requirements_traceability.md       # FR-1..FR-11, NFRs, and Table 8 failure matrix
│       ├── 02_architecture_and_adrs.md           # ADRs & Phase-I schema/algorithm gap fixes
│       ├── 03_api_contract.md                    # Complete REST API specification
│       ├── 04_test_plan_and_results.md           # 58/58 automated test results & empirical NLP/OCR findings
│       └── 05_deployment_runbook.md              # Live classroom / viva presentation runbook
├── server/                                       # Local Mac FastAPI + OpenCV + TrOCR + MiniLM + SQLite backend
│   ├── requirements.txt                          # Python 3.11 dependencies
│   ├── models_cache/                             # Self-contained offline Hugging Face cache (git-ignored)
│   ├── data/                                     # smart_evaluator.db + answer images/ (git-ignored runtime data)
│   ├── demo_samples/                             # Ready-to-test 3/3 correct & 2/3 opposite answer PNGs
│   ├── app/
│   │   ├── main.py                               # FastAPI app factory, CORS, model warm-up lifespan, /health
│   │   ├── config.py                             # Thresholds, model IDs, and paths via env vars
│   │   ├── db.py                                 # SQLAlchemy 2.0 SQLite WAL engine & session management
│   │   ├── models.py                             # 8 relational tables (teachers, sessions, exams, rubrics, etc.)
│   │   ├── schemas.py                            # Pydantic v2 request/response schemas
│   │   ├── security.py                           # Salted bcrypt passcode hashing + SHA-256 opaque bearer tokens
│   │   ├── routers/
│   │   │   ├── auth.py                           # Login, logout, current teacher session
│   │   │   ├── exams.py                          # Exams, questions, students CRUD + results & CSV export
│   │   │   ├── rubrics.py                        # Concept & distractor CRUD + cached MiniLM vector compute
│   │   │   └── answers.py                        # Multipart photo upload, re-evaluation, accept & override
│   │   └── services/
│   │       ├── preprocessing.py                  # OpenCV ROI, IAM contrast, strikethrough eraser, DP seam line split
│   │       ├── ocr.py                            # TrOCR-base wrapper (Apple MPS GPU / CPU) + mean token confidence
│   │       ├── evaluator.py                      # Semantic engine: phrase spans, directional guard, distractors, flags
│   │       └── exporter.py                       # RFC-4180 consolidated & question-matrix marks CSV generator
│   ├── scripts/
│   │   ├── start_server.sh                       # Offline server launcher (prints LAN IP & USB tunnel hint)
│   │   ├── download_models.py                    # Downloads TrOCR-base + MiniLM into server/models_cache/
│   │   ├── seed_demo.py                          # Seeds TEACHER01 + Biology Osmosis & Physics Newton demos
│   │   └── evaluate_folder.py                    # Batch CLI calibration runner (CER, MAE, exact/within-0.5 %)
│   └── tests/                                    # 46 pytest unit, REST integration & offline ML golden tests
└── mobile/                                       # Flutter Android Mobile Application (no Android Studio needed)
    ├── pubspec.yaml                              # Dart/Flutter dependencies
    ├── ANDROID_SETUP_NOTES.md                    # Android 15 theme, permissions & -Xmx2G Gradle notes
    ├── android/                                  # Android Gradle project (minSdk 21, targetSdk 35+)
    ├── lib/
    │   ├── main.dart                             # App entrypoint, Material 3 theme, persistent auth routing
    │   ├── theme/app_theme.dart                  # Classroom high-contrast Navy / Teal / Amber / Red palette
    │   ├── models/models.dart                    # Immutable Dart JSON models
    │   ├── services/
    │   │   ├── api_client.dart                   # REST client distinguishing 422 blur from network timeouts
    │   │   ├── storage_service.dart              # Keystore token + SharedPreferences server URL & roster cache
    │   │   └── offline_queue_service.dart        # Durable local photo queue (`FR-11`) + auto-retry
    │   ├── state/app_state.dart                  # Central ChangeNotifier + health polling + queue sync
    │   ├── widgets/common_widgets.dart           # Reusable status banners, flag chips, mark badges
    │   └── screens/                              # All 13 teacher workflow, cropper & analytics screens (see Section 4)
    └── test/                                     # 25 Dart unit & Flutter widget tests
```

---

## 2. One-Command Fresh Setup (After Cloning From GitHub)

On any Apple Silicon / Intel Mac with [Homebrew](https://brew.sh) installed, clone the repository and run **one command**:

```bash
git clone https://github.com/subashvaradhan1005/smart-evaluator.git
cd smart-evaluator
./scripts/bootstrap_macos.sh
```

**What `bootstrap_macos.sh` sets up automatically (zero Android Studio GUI, zero Emulator):**
1. Installs `python@3.11`, `openjdk@17`, `flutter`, and `android-commandlinetools` via Homebrew.
2. Accepts Android SDK licenses and installs `platform-tools` (`adb`), Android SDK `34/35/36`, `build-tools`, and `cmake`.
3. Creates `server/.venv` and installs all Python backend, OpenCV, PyTorch, Transformers, and SBERT packages.
4. Downloads and caches `microsoft/trocr-base-handwritten` (**MIT License**) and `sentence-transformers/all-MiniLM-L6-v2` (**Apache-2.0 License**) directly inside `server/models_cache/` for **100% offline use**.
5. Seeds `server/data/smart_evaluator.db` (`TEACHER01` / `smart1234`, Osmosis & Newton rubrics).
6. Runs all `46` backend tests and `25` Flutter unit & widget tests.
7. Compiles the standalone Android APK to `releases/SmartEvaluator-v1.0-release.apk`.

---

## 3. Starting the Evaluation Server & What It Does Internally

### Start Command
```bash
cd server
./scripts/start_server.sh
```

### Step-by-Step: What the Server Does
1. **Offline Isolation:** Points `HF_HOME` to `server/models_cache` and sets `HF_HUB_OFFLINE=1` & `TRANSFORMERS_OFFLINE=1` so zero internet requests are ever attempted at runtime.
2. **Database & Demo Seed:** Initializes `server/data/smart_evaluator.db` (SQLite WAL mode, 8 tables with foreign-key cascades) and runs `seed_demo.py` on first launch.
3. **One-Time Model Warm-Up (~2.9 s):** Loads `TrOCR` and `all-MiniLM-L6-v2` onto Apple Silicon Metal GPU (`mps`, falling back automatically to `cpu` on non-Apple hardware).
4. **Rubric Vector Caching:** Whenever a teacher creates or edits a rubric point (`POST /questions/{id}/rubric`), the server immediately encodes and stores its 384-d float32 vector (`1536` bytes) in `rubric_points.embedding_blob` and validates whether non-distractor marks exceed `max_marks`.
5. **10-Stage Answer Grading (`POST /api/v1/answers`):**
   - Decodes EXIF-oriented uploaded image, isolates the bright paper sheet ROI when non-paper desk borders are visible, and checks **Laplacian variance** (`< 60.0` → rejects with HTTP `422 blur_rejected` asking for a retake).
   - Normalizes uneven desk lighting & blue-grey smartphone tint into crisp **IAM white-paper absorption contrast**, suppresses ruled-notebook lines/creases, estimates baseline skew (`>= 2.0°`) via **projection-profile variance maximization**, and **deskews**.
   - Checks **foreground ink ratio** (`< 0.008` → awards `0` and flags `blank_answer`).
   - Detects unbroken straight pen **strikethrough lines** across words, carves an upper guard seam to preserve superscript corrections (`lower` above `~~higher~~`), erases struck words, and drops superscripts onto the vacated baseline.
   - Splits cursive lines via **dynamic-programming minimum-ink seam carving** (falling back to whole-crop OCR + `line_segmentation_fallback` flag if `0` or `> 25` lines).
   - Runs **batched `microsoft/trocr-base-handwritten`** across detected lines in a worker threadpool (keeping `/health` responsive), cleans IAM `#`/quote tokens, filters sub-`22%` border-speckle noise lines, and computes **mean token confidence** (`< 0.55` → flags `low_ocr_confidence`).
   - Splits transcript on sentence, sliding 2-clause joins (healing stray mid-sentence OCR periods), copula, conjunction, and leading preposition boundaries (`across`, `through`, `from`, `during`, etc.) + full text `T`.
   - Computes cosine similarity against cached rubric embeddings, rejects any concept whose **associated distractor** matches more strongly or triggers the **directional/comparative token-order guard** (`distractor_matched`) or whose clause contains an **explicit negation contradiction** (`negation_mismatch`), applies `+0.02` keyword hint only after passing distractor/polarity checks, awards full (`>= 0.65`), half (`>= 0.45`), or zero marks, flags scores within `±0.05` of thresholds (`near_threshold`), and caps at `max_marks`.
   - Upserts `(question_id, student_id)` cleanly (unlinking replaced image files) + persists per-point `point_matches` evidence.
6. **Teacher Authority & CSV Export:** Stores `raw_transcript` (immutable) alongside `corrected_transcript`, and `proposed_mark` alongside `final_mark`. `GET /exams/{id}/export` totals **only confirmed/overridden marks** into an RFC-4180 CSV register.

---

## 4. Installing & Running the Mobile App & What It Does Internally

### Build & Install Standalone Android Release APK
*(See [`mobile/ANDROID_SETUP_NOTES.md`](mobile/ANDROID_SETUP_NOTES.md) for complete JDK 17, Android CLI SDK, Gradle `-Xmx2G`, and manifest details.)*
```bash
# Compile release APK (auto-detects Homebrew OpenJDK 17 + Android CLI SDK, runs analyze + 25 tests, outputs to releases/):
./scripts/build_android_apk.sh

# Or compile AND immediately install + set up USB tunnel + launch on connected phone:
./scripts/build_android_apk.sh --install
```

### One-Command USB Install & Launch (Without Rebuilding)
Connect your Android 8+ phone via USB (with **Developer Options → USB Debugging** enabled) and run:
```bash
./scripts/install_to_phone.sh
```
This installs `app-release.apk`, sets up `adb reverse tcp:8000 tcp:8000` (so `http://127.0.0.1:8000` tunnels straight over the USB cable with zero Wi-Fi issues!), copies the two demo sample images into `Pictures/SmartEvaluator/`, and opens the app.

*(To run untethered over a **private local Wi-Fi hotspot** with mobile data OFF: connect Mac to the phone's hotspot, run `./server/scripts/start_server.sh`, and enter the printed `http://<Mac-LAN-IP>:8000` under **Server Settings** on the Login screen.)*

### Step-by-Step: What the Flutter Mobile App Does (12 Screens)
1. **`LoginScreen`:** Checks `/api/v1/health`, shows live green/red connection badge, authenticates teacher (`TEACHER01` / `smart1234`), stores bearer token in encrypted Android Keystore.
2. **`ExamsScreen`:** Lists exams with progress bars, creates & edits exams, displays amber badge for queued offline photos.
3. **`ExamHubScreen`:** Synchronized 4-tab bottom-navigation workspace (`Capture`, `Questions`, `Students`, `Results`) + instant Class Analytics shortcut.
4. **`StudentsScreen`:** Roll number & student name CRUD + **Bulk CSV Roster Import** + instant search + offline cache + tap-to-open student booklet.
5. **`QuestionsScreen`:** Question list with `max_marks`, inline edit, and rubric readiness / over-max badges.
6. **`RubricEditorScreen`:** Authors concept rubric rows with marks, optional keyword hints, indented 0-mark **Distractor** rows, and an interactive **Test Rubric Dry-Run Sandbox** to preview scoring on sample sentences.
7. **`CaptureScreen` & `AnswerCropperScreen`:** Searchable student picker with graded checkmarks + auto-advance to next ungraded student → Camera/Gallery acquisition → native Flutter **`AnswerCropperScreen`** (`-90°/+90°` portrait/landscape rotation, **`-30°..+30°` fine-angle straighten slider**, `1.0×–6.0×` 2-finger pinch-to-zoom & 1-handed zoom slider, non-destructive re-crop) → upload (`422 blur_rejected` retake dialog; local `OfflineQueueService` fallback on timeout).
8. **`ReviewScreen`:** Displays proposed mark, Table 8 warning banner (auto-expands evidence & transcript on any flag), per-point matched span + cosine similarity bar + distractor/negation reason, editable OCR transcript with unsaved-edits guard & reset-to-raw, **pinch-to-zoom photo viewer**, **1-tap Accept**, and **Override** with `±0.5` quick chips.
9. **`QueueScreen`:** Displays offline queued submissions with thumbnails, attempt counts, and manual/automatic retry.
10. **`ResultsScreen`:** Displays confirmed student totals, **Batch Confirm Unflagged** action, and exports either **Summary CSV** or **Question-wise Matrix CSV** via Android's native share sheet.
11. **`StudentScriptScreen`:** Complete `Q1..Qn` student answer booklet allowing teachers to inspect, re-grade, retake, or delete already confirmed/overridden answers or capture missing questions in 1 tap.
12. **`AnalyticsScreen`:** Class mean/median/range KPIs, score-band histogram, per-question accuracy breakdown, AI-vs-Teacher MAE, and **Misconception Radar** highlighting top triggered distractors & negated concepts.

---

## 5. Running Automated Tests & Opening the Presentation

```bash
# Run all 46 backend unit, OpenCV, REST integration & offline ML golden tests:
cd server && HF_HOME=models_cache HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 .venv/bin/pytest -v

# Run all 25 Flutter unit & widget tests + static analyzer:
cd mobile && flutter analyze --no-fatal-infos && flutter test

# Open the offline interactive HTML presentation in your browser:
open docs/presentation/SmartEvaluator_Presentation.html
```

---

## 6. Pushing to Your GitHub Account

> **Why `.venv/`, `models_cache/` (558 MB), and `*.apk` (52 MB) are in `.gitignore`:**
> GitHub rejects any single file over **100 MB** during `git push`. By keeping source code, tests, scripts, and docs in Git and using `./scripts/bootstrap_macos.sh` to recreate the SDKs, virtual environment, cached Hugging Face models, and APK automatically, your repository pushes cleanly in seconds and stays portable forever!

### Push Source Repository to GitHub
1. Create a new empty repository named `smart-evaluator` on [github.com/new](https://github.com/new) *(do not check "Add README")*.
2. Run:
   ```bash
   cd /Users/subash/Documents/Projeccts/smart-evaluator
   git remote add origin https://github.com/subashvaradhan1005/smart-evaluator.git
   git branch -M main
   git push -u origin main
   ```
3. *(Optional)* Upload `releases/SmartEvaluator-v1.0-release.apk` under your GitHub repo's **Releases → Draft a new release** tab so anyone can download the ready-to-install Android APK directly!
