# 02 — Architecture & Decision Records (ADRs)

## ADR-001: Mobile Stack — Flutter (Dart) with Standalone CLI Android SDK
- **Decision:** Keep **Flutter + Dart** (matching Phase-I `Table 5`, Slides 8 & 13 verbatim) built using standalone `temurin@17` + `android-commandlinetools` — **no Android Studio GUI** and **no Android Emulator**.
- **Rationale:** Saves ~4–6 GB idle RAM on the 8 GB Apple Silicon Mac, produces a 100% local standalone offline `.apk` with zero cloud build dependency, and avoids deviating from the Phase-I report. Gradle heap is capped at `org.gradle.jvmargs=-Xmx2g`.

## ADR-002: Local Server Architecture (Not On-Device TrOCR)
- **Decision:** Keep the Phase-I 3-layer architecture: Flutter phone (UI, camera, crop, offline queue) + Mac FastAPI server (OpenCV, TrOCR, MiniLM, SQLite) connected over private local Wi-Fi hotspot or USB (`adb reverse`).
- **Rationale:** "Offline" means *no internet, no cloud, zero paid APIs*. Running TrOCR directly on budget Android phones requires unstable conversion and long latency; keeping it on the laptop matches Phase-I Section 4.1.

## ADR-003: Configurable TrOCR Model Size & Apple MPS Acceleration
- **Decision:** Default `TROCR_MODEL=microsoft/trocr-small-handwritten` (~240 MB, fast on 8 GB RAM) with env override to `microsoft/trocr-base-handwritten` (~1.3 GB) for higher OCR accuracy. Auto-select Apple Silicon `mps` device when available with graceful `cpu` fallback.

## ADR-004: Phase-I Schema & Algorithm Gap Fixes
1. **Added `rubric_points.parent_point_id` (nullable self-FK):** Enables exact per-point distractor association referenced in Section 5.3 (`NULL` falls back to checking all non-distractor points of that question).
2. **Added `rubric_points.embedding_blob`:** Caches `all-MiniLM-L6-v2` embeddings at rubric save time so evaluation only encodes student spans.
3. **Added `sessions` table (`token_hash` PK):** Persistent opaque bearer sessions survive server restarts while storing only SHA-256 token hashes.
4. **Expanded `answers` & `point_matches`:** Added `ocr_confidence`, `line_count`, `flags_json`, `matched_span`, `matched_distractor_id`, `is_flagged`, `flag_reason` to satisfy Table 6 and Table 8 completely.
5. **Fixed keyword-boost vs distractor bias:** Distractor comparison uses **raw semantic similarity** (`best_raw_sim`) before the `+0.02` keyword hint is applied, preventing a keyword hint from shielding a reversed answer. Display scores are clamped to `[0.0, 1.0]`.
6. **Replaced `passlib` with `bcrypt` directly:** Avoids known `passlib` incompatibilities with `bcrypt >= 4.1`.

## ADR-005: Local Transport Security
- **Decision:** Default to HTTP on trusted local Wi-Fi hotspot / USB `adb reverse` (no CA certs exist offline). Support optional TLS termination (e.g., Caddy/mkcert) when deploying on shared institutional networks.
