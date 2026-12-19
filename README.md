# Smart Evaluator

A rubric-based AI system for offline evaluation of handwritten descriptive answer sheets using a **Flutter Android app** and a **local FastAPI evaluation server** (OpenCV + TrOCR + `all-MiniLM-L6-v2` + SQLite).

- **Authors:** Subash Varadhan (`231061201008`) & Sarath Kumar M (`231061201007`)
- **Institution:** Dr. M.G.R. Educational and Research Institute (B.Tech CSE)
- **Licence Cost:** ₹0 (100% open-source, no cloud APIs)

## Architecture

- **Presentation Layer (`mobile/`):** Flutter Android app (8 screens: Login, Exams, Students, Questions, Rubric & Distractor Editor, Capture & Crop, Review & Evidence, Results/CSV + Offline Queue).
- **Application Layer (`server/`):** Python 3.11 + FastAPI + Uvicorn running locally on the teacher's laptop over private Wi-Fi hotspot or USB (`adb reverse`).
  - Image preprocessing: OpenCV (greyscale, deskew, Otsu thresholding, Laplacian blur check, foreground blank check, horizontal projection line split).
  - Handwriting OCR: `microsoft/trocr-small-handwritten` (default; configurable via `TROCR_MODEL=microsoft/trocr-base-handwritten`), with automatic Apple Silicon MPS / CPU fallback.
  - Semantic evaluation: `sentence-transformers/all-MiniLM-L6-v2` cosine similarity with teacher-declared **distractor rubric points** to reject opposite statements, plus `+0.02` keyword hint (never creates a match alone).
- **Data Layer (`server/data/`):** SQLite via SQLAlchemy + local answer image file store.

## Core Principles

1. **Teacher is the authority:** AI only proposes a mark; `proposed_mark` and `final_mark` are stored separately.
2. **Every mark is explainable:** Every rubric point stores its matched span, cosine similarity, distractor link, and flag reason.
3. **Content, not grammar:** Spelling, grammar, and OCR errors are never penalised.
4. **Zero silent failures:** Blur, blank pages, implausible line counts, low OCR confidence, near-threshold scores (`±0.05`), distractor matches, over-max totals, and offline timeouts all raise visible flags.

## Quick Start

### 1. Start the local server (Mac)
```bash
cd server
./scripts/start_server.sh
```
Default demo credentials (seeded by `scripts/seed_demo.py`):
- **Teacher Code:** `TEACHER01`
- **Passcode:** `smart1234`
- **Seeded Question:** *"Define osmosis"* (3 marks) with 3 rubric points + 1 opposite-direction distractor.

### 2. Run automated backend tests
```bash
cd server
.venv/bin/pytest -v
```

### 3. Build / run the Flutter Android app (no Android Studio required)
```bash
cd mobile
flutter run --release   # with Android phone connected via USB
# or build standalone APK:
flutter build apk --release
```

## Documentation

- [00_implementation_plan.md](docs/sdlc/00_implementation_plan.md) — Approved implementation plan
- [01_requirements_traceability.md](docs/sdlc/01_requirements_traceability.md) — FR-1..FR-11 & NFR traceability
- [02_architecture_and_adrs.md](docs/sdlc/02_architecture_and_adrs.md) — Architecture decisions & Phase-I design gap fixes
- [03_api_contract.md](docs/sdlc/03_api_contract.md) — Full REST API specification
- [04_test_plan_and_results.md](docs/sdlc/04_test_plan_and_results.md) — Test matrix & verification results
- [05_deployment_runbook.md](docs/sdlc/05_deployment_runbook.md) — Offline Wi-Fi / USB demo & APK guide
