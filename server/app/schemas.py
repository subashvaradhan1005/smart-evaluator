"""Pydantic v2 request and response schemas aligned with docs/sdlc/03_api_contract.md."""

from __future__ import annotations

from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


# ---------------------------------------------------------------------------
# Health & Auth
# ---------------------------------------------------------------------------


class HealthResponse(BaseModel):
    status: str
    ocr_model: str
    ocr_loaded: bool
    embedder_model: str
    embedder_loaded: bool
    device: str


class LoginRequest(BaseModel):
    teacher_code: str = Field(..., min_length=1, max_length=64)
    passcode: str = Field(..., min_length=1, max_length=256)


class LoginResponse(BaseModel):
    token: str
    teacher_id: int
    teacher_code: str
    expires_at: datetime


class TeacherOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    teacher_id: int
    teacher_code: str


# ---------------------------------------------------------------------------
# Exams, Questions & Students
# ---------------------------------------------------------------------------


class ExamCreate(BaseModel):
    subject: str = Field(..., min_length=1, max_length=120)
    title: str = Field(..., min_length=1, max_length=200)
    exam_date: str = Field(..., min_length=1, max_length=32)


class ExamUpdate(BaseModel):
    subject: str | None = Field(default=None, min_length=1, max_length=120)
    title: str | None = Field(default=None, min_length=1, max_length=200)
    exam_date: str | None = Field(default=None, min_length=1, max_length=32)


class ExamOut(BaseModel):
    exam_id: int
    subject: str
    title: str
    exam_date: str
    created_at: datetime
    question_count: int = 0
    student_count: int = 0
    answer_count: int = 0
    confirmed_count: int = 0


class QuestionCreate(BaseModel):
    number: int = Field(..., ge=1)
    text: str = Field(..., min_length=1)
    max_marks: float = Field(..., gt=0.0)


class QuestionUpdate(BaseModel):
    number: int | None = Field(default=None, ge=1)
    text: str | None = Field(default=None, min_length=1)
    max_marks: float | None = Field(default=None, gt=0.0)


class QuestionOut(BaseModel):
    question_id: int
    exam_id: int
    number: int
    text: str
    max_marks: float
    rubric_sum: float = 0.0
    rubric_exceeds_max: bool = False
    rubric_count: int = 0
    distractor_count: int = 0


class StudentCreate(BaseModel):
    roll_no: str = Field(..., min_length=1, max_length=64)
    name: str = Field(..., min_length=1, max_length=200)


class StudentUpdate(BaseModel):
    roll_no: str | None = Field(default=None, min_length=1, max_length=64)
    name: str | None = Field(default=None, min_length=1, max_length=200)


class BulkStudentImportRequest(BaseModel):
    students: list[StudentCreate] = Field(default_factory=list)
    csv_text: str | None = None


class BulkStudentImportOut(BaseModel):
    created_count: int
    skipped_count: int
    students: list[StudentOut] = Field(default_factory=list)


class StudentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    student_id: int
    exam_id: int
    roll_no: str
    name: str


class ExamDetailOut(ExamOut):
    questions: list[QuestionOut] = Field(default_factory=list)
    students: list[StudentOut] = Field(default_factory=list)


# ---------------------------------------------------------------------------
# Rubrics & Distractors
# ---------------------------------------------------------------------------


class RubricPointCreate(BaseModel):
    text: str = Field(..., min_length=1)
    marks: float = Field(default=1.0, ge=0.0)
    keywords: list[str] = Field(default_factory=list)
    is_distractor: bool = False
    parent_point_id: int | None = None


class RubricPointUpdate(BaseModel):
    text: str | None = Field(default=None, min_length=1)
    marks: float | None = Field(default=None, ge=0.0)
    keywords: list[str] | None = None
    is_distractor: bool | None = None
    parent_point_id: int | None = None


class RubricPointOut(BaseModel):
    point_id: int
    question_id: int
    parent_point_id: int | None = None
    text: str
    marks: float
    keywords: list[str] = Field(default_factory=list)
    is_distractor: bool


class RubricPointMutationOut(RubricPointOut):
    non_distractor_sum: float
    exceeds_max: bool
    warning: str | None = None


class RubricListOut(BaseModel):
    question: QuestionOut
    rubric_points: list[RubricPointOut]
    non_distractor_sum: float
    exceeds_max: bool
    warning: str | None = None


class RubricDryRunRequest(BaseModel):
    transcript: str = Field(..., max_length=10000)


class RubricDryRunOut(BaseModel):
    question_id: int
    max_marks: float
    proposed_mark: float
    raw_total: float
    flags: list[str] = Field(default_factory=list)
    point_matches: list[PointMatchOut] = Field(default_factory=list)


# ---------------------------------------------------------------------------
# Answers & Point Matches
# ---------------------------------------------------------------------------


class PointMatchOut(BaseModel):
    match_id: int
    point_id: int
    point_text: str
    point_max_marks: float
    matched_span: str
    similarity: float
    awarded: float
    matched_distractor_id: int | None = None
    matched_distractor_text: str | None = None
    is_flagged: bool
    flag_reason: str | None = None


class AnswerSummary(BaseModel):
    answer_id: int
    exam_id: int
    question_id: int
    question_number: int
    question_text: str
    max_marks: float
    student_id: int
    student_roll_no: str
    student_name: str
    image_url: str
    ocr_confidence: float
    line_count: int
    flags: list[str]
    proposed_mark: float
    final_mark: float | None = None
    status: str
    created_at: datetime
    confirmed_at: datetime | None = None


class AnswerDetail(BaseModel):
    answer_id: int
    question_id: int
    question_text: str
    max_marks: float
    student_id: int
    student_roll_no: str
    student_name: str
    image_url: str
    raw_transcript: str
    corrected_transcript: str | None = None
    ocr_confidence: float
    line_count: int
    flags: list[str]
    proposed_mark: float
    final_mark: float | None = None
    status: str
    point_matches: list[PointMatchOut]
    created_at: datetime
    confirmed_at: datetime | None = None


class AnswerUpdateRequest(BaseModel):
    corrected_transcript: str | None = None
    reset_transcript: bool | None = None
    final_mark: float | None = Field(default=None, ge=0.0)
    accept: bool | None = None


class BatchConfirmRequest(BaseModel):
    min_ocr_confidence: float = Field(default=0.70, ge=0.0, le=1.0)


class BatchConfirmOut(BaseModel):
    confirmed_count: int
    skipped_count: int


# ---------------------------------------------------------------------------
# Results & Export
# ---------------------------------------------------------------------------


class StudentResultOut(BaseModel):
    student_id: int
    roll_no: str
    name: str
    total_confirmed_marks: float
    max_possible: float
    answers_confirmed: int
    pending_count: int
    override_count: int


class ExamResultsOut(BaseModel):
    exam_id: int
    exam_title: str
    subject: str
    max_marks: float
    results: list[StudentResultOut]


class ScoreBucketOut(BaseModel):
    label: str
    count: int


class QuestionAnalyticsOut(BaseModel):
    question_id: int
    number: int
    text: str
    max_marks: float
    graded_count: int
    pending_count: int
    average_mark: float
    accuracy_ratio: float


class MisconceptionAnalyticsOut(BaseModel):
    question_number: int
    label: str
    kind: str
    trigger_count: int


class ExamAnalyticsOut(BaseModel):
    exam_id: int
    exam_title: str
    subject: str
    max_marks: float
    student_count: int
    graded_student_count: int
    mean_score: float
    median_score: float
    highest_score: float
    lowest_score: float
    total_answers: int
    confirmed_count: int
    pending_count: int
    overridden_count: int
    mean_override_delta: float
    score_buckets: list[ScoreBucketOut] = Field(default_factory=list)
    question_stats: list[QuestionAnalyticsOut] = Field(default_factory=list)
    top_misconceptions: list[MisconceptionAnalyticsOut] = Field(default_factory=list)
