# 01 — Requirements Traceability Matrix

Derived directly from `SmartEvaluator_ProjectPhaseI.docx` (Chapter 3, Tables 3–4 & Table 8) and `SmartEvaluator_ProjectPhaseI.pptx`.

## Functional Requirements (FR-1 to FR-11)

| ID | Requirement | Backend Module / Endpoint | Mobile Screen | Automated Test |
| --- | --- | --- | --- | --- |
| FR-1 | Authenticate teacher against stored code and salted bcrypt hash; issue persistent session | `security.py`, `routers/auth.py` (`POST /auth/login`, `POST /auth/logout`, `GET /auth/me`) | `LoginScreen` | `test_api_integration.py::test_auth_lifecycle` |
| FR-2 | Create/list exams, questions (with `max_marks`), and students | `routers/exams.py` | `ExamsScreen`, `QuestionsScreen`, `StudentsScreen` | `test_api_integration.py::test_exam_question_student_crud` |
| FR-3 | Add/edit/delete rubric points (`text`, `marks`, optional `keywords`, `is_distractor`, `parent_point_id`) with sum-exceeds-max warning | `routers/rubrics.py` | `RubricEditorScreen` | `test_api_integration.py::test_rubric_crud_and_warning` |
| FR-4 | Capture & manually crop a photograph of a single handwritten answer | Multipart upload `POST /answers` | `CaptureScreen` (`image_picker` + `image_cropper`) | Manual device + API upload test |
| FR-5 | Greyscale, deskew, Otsu binarise, blur/blank check, horizontal projection line split, TrOCR OCR + confidence | `services/preprocessing.py`, `services/ocr.py` | Displays transcript & flags | `test_preprocessing.py` |
| FR-6 | Split transcript into spans (+ full text), compute cosine similarity via `all-MiniLM-L6-v2`, award full (`>=0.65`), half (`>=0.45`), or zero | `services/evaluator.py` | `ReviewScreen` | `test_evaluator.py` |
| FR-7 | Reject point (`0`) when associated distractor beats raw semantic similarity; cap total at `max_marks` | `services/evaluator.py` | `ReviewScreen` (distractor badge) | `test_evaluator.py::test_distractor_*`, `test_over_max_cap` |
| FR-8 | Store similarity, matched span, distractor link, flag reason, and marks awarded per rubric point | `models.py::PointMatch` | `ReviewScreen` evidence list | `test_api_integration.py::test_answer_evaluation_and_evidence` |
| FR-9 | Show proposed mark + evidence, edit transcript (re-eval keeping `raw_transcript` untouched), override mark (keeping `proposed_mark`), confirm explicitly | `PATCH /answers/{id}`, `POST /answers/{id}/reevaluate` | `ReviewScreen` (`<=2` taps to confirm) | `test_api_integration.py::test_transcript_correction_and_override` |
| FR-10 | Total confirmed/overridden marks per student and export CSV | `services/exporter.py`, `GET /exams/{id}/results`, `GET /exams/{id}/export` | `ResultsScreen` (`share_plus`) | `test_api_integration.py::test_results_and_csv_export` |
| FR-11 | Queue submissions locally when server is unreachable and retry automatically/manually | `GET /health` reachability check | `OfflineQueueService` + `QueueScreen` | Flutter unit/widget tests + Airplane mode test |

## Non-Functional Requirements

| Attribute | Target | Implementation |
| --- | --- | --- |
| Performance | ~15s per 5-line answer (no GPU) | Cached rubric embeddings; model loaded once at startup; Apple MPS auto-accel with CPU fallback; `trocr-small-handwritten` default |
| Usability | `<=2` taps to confirm proposal | Prominent **Accept** button on `ReviewScreen` |
| Explainability | Every mark carries evidence | `point_matches` stores `matched_span`, `similarity`, `awarded`, `flag_reason` |
| Marking Policy | Zero penalty for spelling/grammar | Pure embedding comparison; no spellcheck or grammar parser |
| Reliability | Zero silent failures (Table 8) | All 8 conditions emit explicit flags opening the evidence panel expanded |
| Availability | Capture continues offline | Persistent session + SQLite/file-backed local queue (`FR-11`) |
| Security & Privacy | Salted bcrypt hashes; local storage | `bcrypt` rounds=12; opaque bearer token hashed (SHA-256) in `sessions` table |
| Maintainability | Pure, testable evaluation logic | `services/evaluator.py` runs with any injected `Embedder` protocol (zero device/network needed) |

## Failure Conditions Matrix (Phase-I Table 8)

| # | Condition | Detector | Flag Code | System Response |
| --- | --- | --- | --- | --- |
| 1 | Blurred or dark photo | Laplacian variance `< BLUR_LAPLACIAN_MIN` | `blur_rejected` | Reject with HTTP `422` & ask for fresh photo |
| 2 | Blank / nearly blank | Foreground pixel ratio `< BLANK_FG_RATIO_MIN` | `blank_answer` | Award `0`, flag for review |
| 3 | Line separation fails | Detected lines `== 0` or `> MAX_LINES` | `line_segmentation_fallback` | Run TrOCR on full crop, flag low confidence |
| 4 | OCR unreliable | Mean token score `< OCR_CONF_MIN` | `low_ocr_confidence` | Flag & open transcript panel expanded |
| 5 | Score near threshold | `|sim - 0.65| <= 0.05` or `|sim - 0.45| <= 0.05` | `near_threshold` | Mark for review instead of silently awarding |
| 6 | Distractor matched | `d_sim > best_raw_sim` | `distractor_matched` | Award `0` for that point & show reason |
| 7 | Rubric total exceeds max | Sum of awarded marks `> max_marks` | `over_max_capped` | Cap total at `max_marks` & warn |
| 8 | Server unreachable | Request timeout / socket error | (Mobile queue) | Queue locally & retry |
