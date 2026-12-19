# Smart Evaluator — End-to-End SDLC Implementation Plan (Phase-II)

## 1. Goal & Full Phase-I Document Analysis

**Project:** *Smart Evaluator: A Rubric-Based AI Approach for Automated Evaluation of Handwritten Answer Sheets Using a Mobile Application*
**Authors:** Subash Varadhan (`231061201008`) & Sarath Kumar M (`231061201007`), B.Tech CSE, Dr. M.G.R. Educational and Research Institute.
**Source Documents Analysed:**
- `SmartEvaluator_ProjectPhaseI.docx` — all 36 rendered pages (Cover, Bonafide, Declaration, Acknowledgement, TOC, Abbreviations, Lists of Figures/Tables, Abstract, Chapters 1–6) **plus** trailing paragraphs retrieved from `word/document.xml` (rest of Section 6.2, Section 6.3 Future Enhancements, and all 11 References).
- `SmartEvaluator_ProjectPhaseI.pptx` — all 15 slides (problem framing, objectives, literature survey, 3-layer architecture, 10-step pipeline, worked osmosis example, distractor mechanism, 3 key wireframes, open-source stack, failure table, 4-tier testing strategy, roadmap).

### Core Product Principles (from Phase-I)
1. **Teacher is the authority** — AI only *proposes* a mark; nothing is final until confirmed (`proposed_mark` and `final_mark` stored separately).
2. **Every mark is explainable** — every rubric point stores the matched student span, similarity score, distractor flag, and awarded mark (`POINT_MATCH`).
3. **Content, not grammar** — semantic matching via sentence embeddings (`all-MiniLM-L6-v2`); spelling, grammar, and OCR errors are never penalised.
4. **Opposite-statement defence** — teacher-declared distractor rubric points (0 marks) reject negated/reversed answers when a distractor matches the student's best span more strongly than the rubric point.
5. **100% open source & offline-capable** — zero cloud dependency, zero API cost; student answer images remain local.

### Functional & Non-Functional Requirements Traceability

| ID | Requirement Summary | Phase-II Module / Layer |
| --- | --- | --- |
| FR-1 | Teacher login (code + salted bcrypt passcode) with persistent session | Backend `auth` + Mobile Login screen |
| FR-2 | Create/list exams, questions (with `max_marks`), and students | Backend `exams/questions/students` + Mobile Setup screens |
| FR-3 | Add rubric points (`text`, `marks`, optional `keywords` JSON, `is_distractor`) | Backend `rubrics` + Mobile Rubric Editor |
| FR-4 | Capture & manually crop a single handwritten answer photo | Mobile Camera + Crop screen |
| FR-5 | OpenCV greyscale, de-skew, Otsu binarise, horizontal projection line split + TrOCR | Backend `vision` & `ocr` pipeline |
| FR-6 | Semantic matching (spans + full transcript vs rubric points via `all-MiniLM-L6-v2`) with thresholds (`>=0.65` full, `>=0.45` half, else `0`) | Backend `evaluator` |
| FR-7 | Distractor rejection (`0` if distractor beats rubric point) + cap total at `max_marks` | Backend `evaluator` |
| FR-8 | Store similarity, matched span, and awarded marks per rubric point | Backend `point_matches` table |
| FR-9 | Show mark + evidence panel, edit transcript (re-eval keeping raw untouched), override mark, confirm | Mobile Review screen + `PATCH /answers/{id}` |
| FR-10 | Total confirmed marks per student and export CSV | Backend `GET /exams/{id}/export` + Mobile Results/Export screen |
| FR-11 | Local offline queue + retry when server is unreachable | Mobile offline queue store + background sync |

**Key NFRs:** ~15s per 5-line answer (no GPU required), `<=2` taps to confirm a proposal, zero silent failures (all 8 Table 8 flags visible), salted bcrypt hashes, evaluation logic pure & testable without a device/camera/network.

### Phase-I Design Gaps & Proactive Fixes Discovered During Analysis

> [!IMPORTANT]
> Thoroughly comparing `Fig 8`, `Table 6`, `Table 8`, and `Section 5.3` revealed 5 concrete gaps that we should fix upfront in Phase-II:

1. **Missing distractor link in DB schema (`Fig 8` / `Table 6` vs `Section 5.3`)**: Algorithm `EvaluateAnswer` checks *"each distractor `d` associated with `p`"*, but `RUBRIC_POINT` lacks `parent_point_id`. **Fix:** add nullable self-referencing `parent_point_id` FK (if `NULL`, distractor applies to all non-distractor points of that question).
2. **Incomplete `POINT_MATCH` & `ANSWER` audit fields (`Fig 8` vs `Table 6`/`Table 8`)**: Add `matched_span`, `matched_distractor_id`, `is_flagged`, `flag_reason` to `point_matches`; add `ocr_confidence`, `line_count`, `flags_json`, `status` (`pending_review | flagged | confirmed | overridden`) to `answers`.
3. **Keyword boost vs distractor bias (`Section 5.3`)**: Adding `+0.02` to `best_sim` before comparing against `d_sim` could allow a keyword hint to shield a reversed answer. **Fix:** compare raw semantic similarity `best_raw_sim` against `d_sim`, and apply `+0.02` boost only to threshold banding after the distractor check passes (and clamp display similarity to `[0.0, 1.0]`).
4. **DOCX `Table 8` exact detectors**: Specify deterministic thresholds via config (`BLUR_LAPLACIAN_MIN`, `BLANK_FG_RATIO_MIN`, `MAX_LINES=25`, `OCR_CONF_MIN`, `BOUNDARY_MARGIN=0.05`) so they can be unit-tested and calibrated cleanly.
5. **`passlib` + `bcrypt` compatibility & LAN TLS**: Use `bcrypt` directly (avoiding `passlib` breakages with `bcrypt>=4.1`). For local Wi-Fi offline mode without CA certs, support HTTP on trusted LAN/USB by default with optional HTTPS reverse-proxy instructions.

### Current Mac Environment Audit
- **Hardware:** Apple Silicon (`arm64`), **8 GB RAM**, **145 GiB free disk**.
- **Installed:** `Homebrew 7.0.21`, `Python 3.9.6`, `Git 2.39.5`, Xcode Command Line Tools.
- **Not installed yet:** Java/JDK, Node/npm, Flutter SDK, Android Studio / Android SDK, Python ML packages (`torch`, `transformers`, `sentence-transformers`, `opencv-python`).

> [!WARNING]
> **8 GB RAM constraint:** Running an Android **Emulator** + Android Studio + `TrOCR` + `MiniLM` simultaneously on 8 GB RAM will heavily swap and slow everything down.
> **Mitigation:**
> 1. Do all backend, OCR, and evaluation testing directly on the Mac via `pytest` / CLI / Swagger.
> 2. Test the mobile app on a **physical Android 8+ phone** over USB (`adb reverse`) or local Wi-Fi hotspot — matching your Phase-I runtime spec while saving ~3 GB of RAM.
> 3. Use PyTorch **MPS** (Apple Metal) auto-detection with CPU fallback, and make `TROCR_MODEL` configurable (`trocr-small-handwritten` ~240 MB for fast low-RAM testing vs `trocr-base-handwritten` ~1.3 GB for higher accuracy).

---

## 2. Mobile Stack Recommendation: Native vs React Native vs Flutter

You asked which is better for **quick implementation and faster testing**: **Native** or **React Native**. (Note: your Phase-I report and slides specify **Flutter & Dart**.)

| Criterion | React Native (Expo) | Native Android (Kotlin + Compose) | Flutter (Phase-I Doc Spec) |
| --- | --- | --- | --- |
| **Speed to implement all 8 screens** | **Fastest** — concise TS/JSX, built-in `expo-image-picker` manual crop, `expo-secure-store`, `expo-sharing` | Moderate — clean Compose UI, slightly more boilerplate (`Room`, `Retrofit`, `CameraX`) | Fast — matches Phase-I doc directly |
| **UI testing speed on 8 GB Mac** | **Fastest** — Instant Fast Refresh on a physical Android phone via **Expo Go** (no Android SDK needed during dev!) | Slower — Gradle incremental builds (~20–60s) + APK install per change | Fast hot reload once Flutter + Android SDK are installed |
| **Offline standalone APK for viva** | Requires 1 final build (`eas build` cloud free tier or local JDK + Android SDK Gradle build) | **Simplest** — pure Gradle APK, zero JS bundler/Metro layer | Clean local Gradle release APK |
| **RAM footprint on this Mac** | **Lowest** during dev (just Node + Metro, ~300 MB) | Medium (Gradle daemon ~1.5–2 GB with `-Xmx2g`) | Medium (Flutter + Gradle ~2 GB) |
| **Phase-I report alignment** | Requires brief ADR note in Phase-II report ("switched from Flutter to RN/Expo for rapid prototyping") | Requires brief ADR note | **100% aligned** with Phase-I Table 5 |

**Confirmed Plan Decisions (updating Recommendation):**
- **No Android Studio needed!** To run on a **physical Android 8+ phone**, we install only **standalone `android-commandlinetools` + `temurin@17` + Flutter SDK** (zero Android Studio GUI, zero Emulator). Idle RAM overhead is **0 MB** (saving ~4–6 GB RAM on this 8 GB Mac).
- **Recommended Choice: Flutter + Dart (matches Phase-I `Table 5`, Slide 8 & 13 verbatim!)** — compiles cleanly to a 100% local standalone offline `.apk` with no cloud build, fast USB hot reload on your physical phone, and zero deviation from your college Phase-I report.
  - *(Alternative if you prefer lowest dev RAM & JS/TS)*: **React Native (Expo)** needs only Node + Expo Go on your phone during development (zero SDK/JDK until final `.apk`), though it requires documenting a stack change from Phase-I's Flutter spec.
- Gradle heap capped at `org.gradle.jvmargs=-Xmx2g` so builds stay gentle on 8 GB RAM (avoid running TrOCR inference simultaneously during a release build).

---

## 3. Final Pre-Build Confirmation

Confirmed by you:
- **Item 2 (Offline Local Server):** Confirmed — *offline = no internet/no cloud*, NOT no local Wi-Fi. Phone connects to Mac over private local Wi-Fi hotspot (even with mobile data off) or USB (`adb reverse`). Phone handles camera/crop/review/offline queue (`FR-4`, `FR-11`); Mac handles OpenCV, TrOCR, MiniLM, SQLite, and CSV export (`FR-5`–`FR-10`).
- **Item 3 (Physical Android 8+ phone + USB):** Confirmed (`YES`).
- **Item 4 (Python 3.11+ via Homebrew + `trocr-small-handwritten` default):** Confirmed (`YES`).
- **Item 5 (Repo at `/Users/subash/Documents/Projeccts/smart-evaluator/`):** Confirmed (`YES`), leaving Phase-I `.docx` / `.pptx` untouched.

> [!IMPORTANT]
> One quick final pick before I begin installing & building:
> - **Flutter (Dart)** — recommended now that we confirmed **no Android Studio / no Emulator** is needed; matches Phase-I report 100% and builds a local standalone APK.
> - **React Native (Expo + TypeScript)** — slightly lighter during dev with Expo Go.

---

## 4. Proposed Architecture & Repository Layout

```mermaid
flowchart LR
    subgraph Mobile["Android App (Presentation Layer)"]
        UI["8 Screens: Login, Exams, Questions/Rubric, Students, Capture/Crop, Review/Override, Queue, Results/CSV"]
        Q["Offline Queue & Secure Token Store"]
    end

    subgraph Server["Mac Local Evaluation Server (FastAPI + Python 3.11)"]
        API["REST API + Auth (bcrypt + opaque tokens)"]
        CV["OpenCV Preprocess & Projection Line Split"]
        OCR["TrOCR Recogniser (MPS / CPU)"]
        EVAL["Semantic Evaluator (MiniLM + Distractor Check + Flags)"]
    end

    subgraph Data["Local Data Layer"]
        DB["SQLite (SQLAlchemy + Alembic)"]
        FS["Answer Image File Store"]
    end

    UI <-->|"HTTP/REST over Local Wi-Fi / USB"| API
    UI <--> Q
    API --> CV --> OCR --> EVAL
    API <--> DB
    CV <--> FS
```

### Target Directory Structure
```text
/Users/subash/Documents/Projeccts/smart-evaluator/
├── docs/
│   ├── sdlc/
│   │   ├── 01_requirements_traceability.md   # FR-1..FR-11, NFRs, Phase-I->II deltas
│   │   ├── 02_architecture_and_adrs.md       # Stack ADR, schema fixes, LAN security
│   │   ├── 03_api_contract.md                # REST endpoints + example payloads
│   │   ├── 04_test_plan_and_results.md       # 4-tier testing & calibration matrix
│   │   └── 05_deployment_runbook.md          # Offline Wi-Fi/USB launch & APK guide
│   └── calibration/
│       └── sample_dataset_template.csv       # Ground-truth template for teacher marks
├── server/
│   ├── app/
│   │   ├── main.py                           # FastAPI app, startup model warm-up, CORS
│   │   ├── config.py                         # Thresholds, model IDs, paths via env
│   │   ├── db.py                             # SQLAlchemy engine & session setup
│   │   ├── models.py                         # 7+1 tables incl. parent_point_id & sessions
│   │   ├── schemas.py                        # Pydantic v2 request/response schemas
│   │   ├── security.py                       # bcrypt hashing, session tokens, Auth dep
│   │   ├── routers/
│   │   │   ├── auth.py                       # POST /auth/login, /auth/logout, GET /health
│   │   │   ├── exams.py                      # CRUD exams, questions, students, CSV export
│   │   │   ├── rubrics.py                    # Rubric points + distractor validation + embed cache
│   │   │   └── answers.py                    # POST /answers (image), PATCH /answers/{id}, re-eval
│   │   └── services/
│   │       ├── preprocessing.py              # Greyscale, deskew, Otsu, blur/blank, projection split
│   │       ├── ocr.py                        # Lazy/warmed TrOCR wrapper + mean token confidence
│   │       ├── evaluator.py                  # Pure EvaluateAnswer + span split + distractor check
│   │       └── exporter.py                   # Confirmed totals CSV generator
│   ├── tests/
│   │   ├── test_evaluator.py                 # Paraphrase, spelling, opposite, empty, cap, boundary
│   │   ├── test_preprocessing.py             # Blur, blank, deskew, line split on synthetic imgs
│   │   ├── test_api_integration.py           # Full REST flow w/ mocked OCR for fast CI
│   │   └── test_calibration_harness.py       # CER & MAE/QWK reporting vs teacher marks
│   ├── scripts/
│   │   ├── seed_demo.py                      # Seeds teacher + "Define osmosis" 3-mark demo
│   │   ├── evaluate_folder.py                # CLI batch calibration runner
│   │   └── start_server.sh                   # One-command offline server launch + LAN IP print
│   └── requirements.txt
├── mobile/                                   # Scaffolded per your stack choice (RN/Expo or Kotlin or Flutter)
│   └── (8 screens: Login, Exams, ExamDetail/Students, Questions, RubricEditor, Capture/Crop, Review, Results/Export + OfflineQueue)
└── README.md
```

### Finalized Database Schema Additions (over Phase-I Table 6)
- `teachers`: `teacher_id`, `teacher_code` (unique), `passcode_hash`, `created_at`
- `sessions`: `token_hash` (PK), `teacher_id` (FK), `created_at`, `expires_at` (persistent across restarts)
- `exams`: `exam_id`, `teacher_id` (FK), `subject`, `title`, `exam_date`
- `questions`: `question_id`, `exam_id` (FK), `number`, `text`, `max_marks`
- `rubric_points`: `point_id`, `question_id` (FK), **`parent_point_id` (FK nullable)**, `text`, `marks`, `keywords_json`, `is_distractor`, **`embedding_blob` (cached MiniLM vector)**
- `students`: `student_id`, `exam_id` (FK), `roll_no`, `name`
- `answers`: `answer_id`, `question_id` (FK), `student_id` (FK), `image_path`, `raw_transcript` *(immutable)*, `corrected_transcript` *(nullable)*, **`ocr_confidence`**, **`line_count`**, **`flags_json`**, `proposed_mark`, `final_mark`, `status`, `created_at`, `confirmed_at`
- `point_matches`: `match_id`, `answer_id` (FK), `point_id` (FK), **`matched_distractor_id` (FK nullable)**, **`matched_span`**, `similarity`, `awarded`, **`is_flagged`**, **`flag_reason`**

### 8 Mobile Screens (Matching Phase-I Section 4.7 & Slide 12)
1. **Login** — teacher code, passcode, live server reachability indicator, server URL setting (for changing Wi-Fi hotspot IP offline).
2. **Exams List** — create/select exam, offline queue badge.
3. **Students Roster** — add/list roll numbers & names per exam.
4. **Questions List** — create/select question with `max_marks` and rubric readiness warning.
5. **Rubric & Distractor Editor** — concept rows with marks, optional keyword hints, toggle distractor linked to a parent concept, live warning if non-distractor sum `> max_marks`.
6. **Capture & Crop** — select student & question, take photo or pick from gallery, manual crop, submit (auto-queues locally on timeout/offline).
7. **Review & Evidence** — proposed mark headline, per-point matched span + similarity + flag badge, collapsible transcript (editable -> re-evaluate) & photo preview, **Accept (1 tap)** / **Override**.
8. **Results & Export** — confirmed student totals table + one-tap CSV export/share + offline queue retry screen.

---

## 5. End-to-End SDLC Phased Execution Plan

Once approved, I will execute Phases 0–7 autonomously using **git checkpoints after every phase** and **parallel subagents** (Backend/ML agent, Mobile agent, QA/Docs agent) so context stays tight and progress is verifiable:

| Phase | SDLC Stage | Deliverables | Parallelisable? |
| --- | --- | --- | --- |
| **Phase 0** | Setup & Planning | Install Python 3.11 + stack toolchain (Node/JDK as approved), create git repo, `.gitignore`, venv, baseline docs skeleton | Sequential (one-time) |
| **Phase 1** | Requirements & Design | Write `01_requirements_traceability.md`, `02_architecture_and_adrs.md`, `03_api_contract.md`, `sample_dataset_template.csv` | Parallel w/ Phase 2 start |
| **Phase 2** | Core Backend | SQLAlchemy models + `seed_demo.py` (with osmosis example), `bcrypt` auth + persistent sessions, exams/questions/students/rubric CRUD, CSV exporter | Backend Agent |
| **Phase 3** | Image Processing & OCR | `preprocessing.py` (greyscale, deskew, Otsu, Laplacian blur, FG ratio blank, horizontal projection split) + `ocr.py` (TrOCR MPS/CPU wrapper + confidence + fallback) | Backend/CV Agent |
| **Phase 4** | Evaluation Engine | Pure `evaluator.py` (span split, cached MiniLM encode, raw-vs-distractor check, `+0.02` hint, cap, `0.05` boundary flag) + full `/answers` & `PATCH` endpoints | Backend/ML Agent |
| **Phase 5** | Backend Verification | `test_evaluator.py`, `test_preprocessing.py`, `test_api_integration.py`, `test_calibration_harness.py`, smoke-test real TrOCR + MiniLM inference on generated handwritten sample images | QA Agent |
| **Phase 6** | Mobile App | Scaffold chosen stack, API client + secure token store + offline retry queue (`FR-11`), implement all 8 screens with clean teacher-friendly UI, typecheck/build verification | Mobile Agent (in parallel with Phase 3–5 once API contract is locked!) |
| **Phase 7** | Integration, Packaging & Closeout | End-to-end verification (live server + mock/physical Android checks), `start_server.sh`, `04_test_plan_and_results.md`, `05_deployment_runbook.md`, standalone APK build (if local SDK/EAS ready), `walkthrough.md` | Sequential final pass |

---

## 6. Realistic Token & Time Estimate (Autonomous Execution)

> [!NOTE]
> Estimates assume **uninterrupted autonomous execution after approval**, using focused subagents with git checkpoints per phase.

- **Build & verification time (automated phases 0–7):** roughly **1.5–3 hours** wall-clock on this Mac:
  - Toolchain & ML package/model downloads (`Python 3.11`, `PyTorch`, `OpenCV`, `all-MiniLM-L6-v2` ~90 MB, `TrOCR` ~240 MB–1.3 GB, plus `Node` or `JDK/Android SDK`): **~20–45 min** depending on internet speed.
  - Backend, CV/OCR, Evaluator, API, Tests & SDLC Docs (parallel subagents): **~30–60 min**.
  - Mobile app (all 8 screens + offline queue + typecheck/compile): **~30–60 min**.
  - Standalone APK build & final smoke verification: **~15–30 min**.
- **Estimated token usage:** roughly **250K–600K tokens** across coordinator + subagents combined (very manageable when decomposed into 3–4 focused subagents rather than one giant context). Each phase commits cleanly to git, so even if a rate/token ceiling occurs mid-run, work resumes cleanly from the exact checkpoint with almost zero re-work.
- **Human-in-the-loop steps (cannot be automated):**
  - Connecting your physical Android phone (scanning Expo Go QR / plugging USB for APK install).
  - Photographing 10–30 real handwritten student answer sheets and supplying independent teacher marks so we can calibrate the `0.45` / `0.65` thresholds and report real **CER vs Scoring Accuracy** for your Phase-II viva report.

---

## 7. Verification Plan

### Automated Tests (run autonomously before claiming completion)
- **Evaluator unit tests:** `cd server && .venv/bin/pytest tests/test_evaluator.py -v`
  - Covers: exact match, paraphrase (no shared keywords — osmosis worked example), spelling errors, opposite/distractor rejection, unrelated wrong sentence *not* cancelling a right sentence, empty answer, over-max capping, boundary margin `±0.05` flagging, keyword hint never creating a match alone.
- **Image preprocessing tests:** `cd server && .venv/bin/pytest tests/test_preprocessing.py -v`
  - Covers: blurred image rejected (Laplacian variance), blank page zero+flagged (FG ratio), skewed synthetic text corrected, horizontal projection splits 3–5 lines cleanly, implausible line count falls back to whole crop + flags.
- **API integration tests:** `cd server && .venv/bin/pytest tests/test_api_integration.py -v`
  - Covers: login/invalid passcode/session persistence, exam/question/student/rubric CRUD + rubric-exceeds-max warning, answer upload/re-evaluation keeping `raw_transcript` untouched, override keeping `proposed_mark` intact, CSV export totals only confirmed/overridden marks.
- **Live ML smoke test:** run `evaluate_folder.py` on synthetic handwritten PNGs to confirm end-to-end `OpenCV → TrOCR → MiniLM → SQLite → CSV` timing and RAM stay healthy on your 8 GB Mac.
- **Mobile checks:**
  - If RN/Expo: `npx tsc --noEmit` + Expo bundle check (`npx expo export --platform android`).
  - If Kotlin: `./gradlew testDebugUnitTest assembleDebug`.
  - If Flutter: `flutter analyze && flutter test && flutter build apk --debug`.

### Manual Verification (for you on device)
1. Start the server offline via `./server/scripts/start_server.sh` and confirm LAN IP prints cleanly.
2. Open the Android app on the same Wi-Fi hotspot, sign in with seeded teacher credentials, verify green "server connected" indicator.
3. Inspect the seeded *Define osmosis (3 marks)* question and distractor, photograph a handwritten answer, crop it, confirm evidence panel & mark, accept in `<=2` taps, and export CSV.
4. Enable Airplane Mode, capture a second answer, confirm it queues locally, reconnect Wi-Fi, confirm automatic retry evaluates it.
5. Collect 10–30 real handwritten samples + teacher marks and run `evaluate_folder.py` to generate final Phase-II accuracy & threshold-calibration figures.
