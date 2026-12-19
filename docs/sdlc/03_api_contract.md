# 03 — REST API Contract

**Base URL:** `http://<laptop-lan-ip>:8000/api/v1` (or `http://127.0.0.1:8000/api/v1` via `adb reverse tcp:8000 tcp:8000`).
**Auth:** Bearer token header `Authorization: Bearer <token>` on all endpoints except `/health` and `/auth/login`.

## 1. Health & Auth
- `GET /health` *(public)*
  - Returns `{ "status": "ok", "ocr_model": "...", "ocr_loaded": true, "embedder_model": "...", "embedder_loaded": true, "device": "mps|cpu" }`
- `POST /auth/login` *(public)*
  - Body: `{ "teacher_code": "TEACHER01", "passcode": "smart1234" }`
  - Returns `200`: `{ "token": "...", "teacher_id": 1, "teacher_code": "TEACHER01", "expires_at": "ISO-8601" }`
  - Returns `401` on invalid credentials.
- `POST /auth/logout` → `204`
- `GET /auth/me` → `{ "teacher_id": 1, "teacher_code": "TEACHER01" }`

## 2. Exams, Questions & Students
- `GET /exams` → list of exams with counts (`question_count`, `student_count`, `answer_count`, `confirmed_count`).
- `POST /exams` → Body: `{ "subject": "Biology", "title": "Unit Test 1", "exam_date": "2026-12-20" }`
- `GET /exams/{exam_id}` → exam detail incl. questions & students.
- `PATCH /exams/{exam_id}` → update `subject`, `title`, or `exam_date`.
- `DELETE /exams/{exam_id}` → `204` (cascades DB rows & unlinks stored answer images from disk).
- `GET /exams/{exam_id}/questions` → list of questions with `rubric_sum`, `rubric_exceeds_max`, `rubric_count`, `distractor_count`.
- `POST /exams/{exam_id}/questions` → Body: `{ "number": 1, "text": "Define osmosis", "max_marks": 3.0 }`
- `PATCH /questions/{question_id}` → update `number`, `text`, or `max_marks` (caps existing answer marks if lowered).
- `DELETE /questions/{question_id}` → `204` (unlinks stored answer images).
- `GET /exams/{exam_id}/students` → list of students.
- `POST /exams/{exam_id}/students` → Body: `{ "roll_no": "17", "name": "Ananya R" }`
- `POST /exams/{exam_id}/students/bulk` → Body: `{ "csv_text": "17, Ananya R\n18, Karthik S" }` (or `students` array); skips duplicate roll numbers and returns `{ "created_count", "skipped_count", "students" }`.
- `PATCH /students/{student_id}` → update `roll_no` or `name`.
- `DELETE /students/{student_id}` → `204` (unlinks stored answer images).

## 3. Rubric Points & Distractors
- `GET /questions/{question_id}/rubric` → `{ "question": {...}, "rubric_points": [...], "non_distractor_sum": 3.0, "exceeds_max": false, "warning": null }`
- `POST /questions/{question_id}/rubric`
  - Body: `{ "text": "Movement of water or solvent", "marks": 1.0, "keywords": ["water", "solvent"], "is_distractor": false, "parent_point_id": null }`
  - Computes & caches MiniLM embedding server-side; returns updated point + `warning` if non-distractor sum `> max_marks`.
- `PATCH /rubric/{point_id}` → update fields, recompute cached embedding, and auto-refresh `pending_review` answers on that question.
- `DELETE /rubric/{point_id}` → `204` (auto-refreshes `pending_review` answers).
- `POST /questions/{question_id}/rubric/dry-run` → Body: `{ "transcript": "..." }` — previews `proposed_mark`, `flags` (incl. `distractor_matched` & `negation_mismatch`), and `point_matches` without saving an answer row.

## 4. Answer Capture, Evaluation, Review & Override
- `POST /answers` *(multipart/form-data)*
  - Fields: `question_id` (int), `student_id` (int), `image` (file PNG/JPG/JPEG/WEBP)
  - Pipeline: blur check (HTTP `422` with `{"code": "blur_rejected", "detail": "...", "laplacian_variance": ...}`) → blank check → deskew & Otsu → line split → TrOCR → semantic evaluation → persist `answers` + `point_matches`.
  - Returns `201`: full `AnswerDetail` object (see below).
- `GET /answers?exam_id=&question_id=&student_id=&status=` → list of `AnswerSummary`.
- `GET /answers/{answer_id}` → full `AnswerDetail`:
  ```json
  {
    "answer_id": 1,
    "question_id": 1,
    "question_text": "Define osmosis",
    "max_marks": 3.0,
    "student_id": 1,
    "student_roll_no": "17",
    "student_name": "Ananya R",
    "image_url": "/api/v1/answers/1/image",
    "raw_transcript": "water moves accross the membrain...",
    "corrected_transcript": null,
    "ocr_confidence": 0.91,
    "line_count": 3,
    "flags": [],
    "proposed_mark": 3.0,
    "final_mark": null,
    "status": "pending_review",
    "point_matches": [
      {
        "match_id": 1,
        "point_id": 1,
        "point_text": "Movement of water or solvent",
        "point_max_marks": 1.0,
        "matched_span": "water moves accross the membrain",
        "similarity": 0.79,
        "awarded": 1.0,
        "matched_distractor_id": null,
        "matched_distractor_text": null,
        "is_flagged": false,
        "flag_reason": null
      }
    ],
    "created_at": "...",
    "confirmed_at": null
  }
  ```
- `GET /answers/{answer_id}/image` → returns raw answer image bytes (requires Bearer auth or `?token=` query param for `Image.network`).
- `PATCH /answers/{answer_id}`
  - Body (all optional):
    - `corrected_transcript`: string — updates `corrected_transcript` (never modifies `raw_transcript`), re-runs evaluation, updates `proposed_mark` & `point_matches`, and resets status to `pending_review` unless `final_mark` or `accept` is also supplied.
    - `reset_transcript`: bool — clears `corrected_transcript` back to `null` (reverting to `raw_transcript`) and re-evaluates.
    - `final_mark`: float — overrides mark (keeps `proposed_mark` untouched), sets `status = "overridden"`, sets `confirmed_at`.
    - `accept`: bool — sets `final_mark = proposed_mark`, `status = "confirmed"`, sets `confirmed_at`.
- `POST /answers/{answer_id}/reevaluate` → re-runs evaluation against `corrected_transcript or raw_transcript` using latest rubric points.
- `DELETE /answers/{answer_id}` → `204` (deletes answer row and unlinks stored image file).

## 5. Results, Batch Confirm, Analytics & CSV Export
- `GET /exams/{exam_id}/results`
  - Returns per-student confirmed/overridden totals, `max_possible`, `pending_count`, `override_count`.
- `POST /exams/{exam_id}/batch-confirm`
  - Body: `{ "min_ocr_confidence": 0.70 }` — confirms all unflagged `pending_review` answers meeting the OCR confidence floor; returns `{ "confirmed_count", "skipped_count" }`.
- `GET /exams/{exam_id}/analytics`
  - Returns class mean, median, highest/lowest score, score-band buckets, per-question average mark & accuracy ratio, AI-vs-teacher MAE (`mean_override_delta`), and `top_misconceptions` (most frequent distractor & negation triggers).
- `GET /exams/{exam_id}/export?format=summary|detailed`
  - `summary` (default): `roll_no,name,total_confirmed_marks,max_marks,answers_confirmed,answers_pending,overridden_count`
  - `detailed`: question-by-question matrix CSV (`roll_no,name,Q1 (...),...,total_confirmed_marks,max_marks,answers_pending`).
