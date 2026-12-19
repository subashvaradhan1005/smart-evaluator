"""Answer capture, OCR + evaluation pipeline, evidence, review, and override routes."""

from __future__ import annotations

import json
import uuid
from pathlib import Path

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Request, UploadFile, status
from fastapi.responses import FileResponse, JSONResponse
from sqlalchemy import select
from sqlalchemy.orm import Session as DBSession

from app.config import Settings
from app.db import get_db
from app.models import Answer, Exam, PointMatch, Question, Student, Teacher, utcnow
from app.routers.rubrics import rubric_orm_to_items
from app.schemas import AnswerDetail, AnswerSummary, AnswerUpdateRequest, PointMatchOut
from app.security import ensure_utc, get_current_teacher, get_current_teacher_for_image
from app.services.evaluator import Embedder, evaluate_answer
from app.services.ocr import OCRService
from app.services.preprocessing import preprocess_answer_image

router = APIRouter(prefix="/answers", tags=["answers"])

_ALLOWED_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp"}
_EVAL_FLAGS = {"blank_answer", "near_threshold", "over_max_capped", "distractor_matched"}


def _parse_flags(flags_json: str | None) -> list[str]:
    if not flags_json:
        return []
    try:
        parsed = json.loads(flags_json)
        if isinstance(parsed, list):
            return [str(f) for f in parsed]
    except (json.JSONDecodeError, TypeError):
        pass
    return []


def _merge_flags(*flag_lists: list[str]) -> list[str]:
    merged: list[str] = []
    for lst in flag_lists:
        for item in lst:
            if item not in merged:
                merged.append(item)
    return merged


def _build_answer_summary(answer: Answer) -> AnswerSummary:
    return AnswerSummary(
        answer_id=answer.answer_id,
        exam_id=answer.question.exam_id,
        question_id=answer.question_id,
        question_number=answer.question.number,
        question_text=answer.question.text,
        max_marks=float(answer.question.max_marks),
        student_id=answer.student_id,
        student_roll_no=answer.student.roll_no,
        student_name=answer.student.name,
        image_url=f"/api/v1/answers/{answer.answer_id}/image",
        ocr_confidence=float(answer.ocr_confidence),
        line_count=int(answer.line_count),
        flags=_parse_flags(answer.flags_json),
        proposed_mark=float(answer.proposed_mark),
        final_mark=float(answer.final_mark) if answer.final_mark is not None else None,
        status=answer.status,
        created_at=ensure_utc(answer.created_at),
        confirmed_at=ensure_utc(answer.confirmed_at) if answer.confirmed_at is not None else None,
    )


def _build_answer_detail(answer: Answer) -> AnswerDetail:
    matches_out = [
        PointMatchOut(
            match_id=pm.match_id,
            point_id=pm.point_id,
            point_text=pm.point.text,
            point_max_marks=float(pm.point.marks),
            matched_span=pm.matched_span,
            similarity=float(pm.similarity),
            awarded=float(pm.awarded),
            matched_distractor_id=pm.matched_distractor_id,
            matched_distractor_text=pm.matched_distractor.text if pm.matched_distractor else None,
            is_flagged=bool(pm.is_flagged),
            flag_reason=pm.flag_reason,
        )
        for pm in answer.point_matches
    ]
    return AnswerDetail(
        answer_id=answer.answer_id,
        question_id=answer.question_id,
        question_text=answer.question.text,
        max_marks=float(answer.question.max_marks),
        student_id=answer.student_id,
        student_roll_no=answer.student.roll_no,
        student_name=answer.student.name,
        image_url=f"/api/v1/answers/{answer.answer_id}/image",
        raw_transcript=answer.raw_transcript,
        corrected_transcript=answer.corrected_transcript,
        ocr_confidence=float(answer.ocr_confidence),
        line_count=int(answer.line_count),
        flags=_parse_flags(answer.flags_json),
        proposed_mark=float(answer.proposed_mark),
        final_mark=float(answer.final_mark) if answer.final_mark is not None else None,
        status=answer.status,
        point_matches=matches_out,
        created_at=ensure_utc(answer.created_at),
        confirmed_at=ensure_utc(answer.confirmed_at) if answer.confirmed_at is not None else None,
    )


def _get_owned_answer(db: DBSession, answer_id: int, teacher: Teacher) -> Answer:
    answer = db.execute(
        select(Answer)
        .join(Question)
        .join(Exam)
        .where(Answer.answer_id == answer_id, Exam.teacher_id == teacher.teacher_id)
    ).scalar_one_or_none()
    if answer is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Answer not found")
    return answer


def _get_ready_embedder(request: Request) -> Embedder:
    embedder: Embedder | None = getattr(request.app.state, "embedder", None)
    if embedder is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Semantic embedder service is not configured",
        )
    if not embedder.is_loaded:
        embedder.load()
    return embedder


def _get_ready_ocr(request: Request) -> OCRService:
    ocr_service: OCRService | None = getattr(request.app.state, "ocr_service", None)
    if ocr_service is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="OCR service is not configured",
        )
    if not ocr_service.is_loaded:
        ocr_service.load()
    return ocr_service


def _run_reevaluation(db: DBSession, answer: Answer, embedder: Embedder, app_settings: Settings) -> None:
    transcript = (
        answer.corrected_transcript
        if answer.corrected_transcript is not None
        else answer.raw_transcript
    )
    rubric_items = rubric_orm_to_items(list(answer.question.rubric_points))
    eval_result = evaluate_answer(
        transcript=transcript,
        rubric_points=rubric_items,
        max_marks=float(answer.question.max_marks),
        embedder=embedder,
        config=app_settings,
    )

    existing_non_eval_flags = [f for f in _parse_flags(answer.flags_json) if f not in _EVAL_FLAGS]
    answer.flags_json = json.dumps(_merge_flags(existing_non_eval_flags, eval_result.flags))
    answer.proposed_mark = eval_result.proposed_mark

    answer.point_matches.clear()
    db.flush()
    for pe in eval_result.point_matches:
        answer.point_matches.append(
            PointMatch(
                point_id=pe.point_id,
                matched_distractor_id=pe.matched_distractor_id,
                matched_span=pe.matched_span,
                similarity=pe.similarity,
                awarded=pe.awarded,
                is_flagged=pe.is_flagged,
                flag_reason=pe.flag_reason,
            )
        )


def _safe_extension(upload: UploadFile) -> str:
    ext = Path(upload.filename or "").suffix.lower()
    if ext in _ALLOWED_EXTENSIONS:
        return ext
    content_type = (upload.content_type or "").lower()
    mime_map = {
        "image/png": ".png",
        "image/jpeg": ".jpg",
        "image/jpg": ".jpg",
        "image/webp": ".webp",
    }
    if content_type in mime_map:
        return mime_map[content_type]
    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail="Unsupported image format. Allowed: PNG, JPG, JPEG, WEBP.",
    )


@router.post("", response_model=AnswerDetail, status_code=status.HTTP_201_CREATED)
async def upload_and_evaluate_answer(
    request: Request,
    question_id: int = Form(...),
    student_id: int = Form(...),
    image: UploadFile = File(...),
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
):
    app_settings: Settings = request.app.state.settings

    question = db.execute(
        select(Question)
        .join(Exam)
        .where(Question.question_id == question_id, Exam.teacher_id == teacher.teacher_id)
    ).scalar_one_or_none()
    if question is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Question not found")

    student = db.execute(
        select(Student)
        .join(Exam)
        .where(Student.student_id == student_id, Exam.teacher_id == teacher.teacher_id)
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Student not found")

    if question.exam_id != student.exam_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Question and student must belong to the same exam",
        )

    ext = _safe_extension(image)
    raw_bytes = await image.read()
    if not raw_bytes:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Uploaded image is empty")
    if len(raw_bytes) > app_settings.max_upload_bytes:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="Uploaded image exceeds maximum allowed size",
        )

    try:
        prep = preprocess_answer_image(raw_bytes, app_settings)
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Invalid or corrupted image: {exc}",
        )

    if prep.is_blurred:
        return JSONResponse(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            content={
                "code": "blur_rejected",
                "detail": "Image is too blurry. Please retake the photo in steady focus and good lighting.",
                "laplacian_variance": round(prep.blur_score, 2),
            },
        )

    assert app_settings.image_dir is not None
    app_settings.image_dir.mkdir(parents=True, exist_ok=True)
    stored_filename = f"{uuid.uuid4().hex}{ext}"
    stored_path = app_settings.image_dir / stored_filename
    stored_path.write_bytes(raw_bytes)

    flags = list(prep.flags)
    if prep.is_blank:
        raw_transcript = ""
        ocr_confidence = 0.0
    else:
        ocr_service = _get_ready_ocr(request)
        ocr_result = ocr_service.transcribe_lines(prep.lines)
        raw_transcript = ocr_result.text
        ocr_confidence = round(float(ocr_result.confidence), 4)
        if not raw_transcript.strip():
            flags = _merge_flags(flags, ["blank_answer"])
        elif ocr_confidence < app_settings.ocr_conf_min:
            flags = _merge_flags(flags, ["low_ocr_confidence"])

    embedder = _get_ready_embedder(request)
    rubric_items = rubric_orm_to_items(list(question.rubric_points))
    eval_result = evaluate_answer(
        transcript=raw_transcript,
        rubric_points=rubric_items,
        max_marks=float(question.max_marks),
        embedder=embedder,
        config=app_settings,
    )
    all_flags = _merge_flags(flags, eval_result.flags)

    answer = Answer(
        question_id=question.question_id,
        student_id=student.student_id,
        image_path=stored_filename,
        raw_transcript=raw_transcript,
        corrected_transcript=None,
        ocr_confidence=ocr_confidence,
        line_count=prep.line_count,
        flags_json=json.dumps(all_flags),
        proposed_mark=eval_result.proposed_mark,
        final_mark=None,
        status="pending_review",
    )
    for pe in eval_result.point_matches:
        answer.point_matches.append(
            PointMatch(
                point_id=pe.point_id,
                matched_distractor_id=pe.matched_distractor_id,
                matched_span=pe.matched_span,
                similarity=pe.similarity,
                awarded=pe.awarded,
                is_flagged=pe.is_flagged,
                flag_reason=pe.flag_reason,
            )
        )

    db.add(answer)
    db.commit()
    db.refresh(answer)
    return _build_answer_detail(answer)


@router.get("", response_model=list[AnswerSummary])
def list_answers(
    exam_id: int | None = Query(default=None),
    question_id: int | None = Query(default=None),
    student_id: int | None = Query(default=None),
    answer_status: str | None = Query(default=None, alias="status"),
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> list[AnswerSummary]:
    stmt = (
        select(Answer)
        .join(Question)
        .join(Exam)
        .where(Exam.teacher_id == teacher.teacher_id)
        .order_by(Answer.created_at.desc(), Answer.answer_id.desc())
    )
    if exam_id is not None:
        stmt = stmt.where(Exam.exam_id == exam_id)
    if question_id is not None:
        stmt = stmt.where(Answer.question_id == question_id)
    if student_id is not None:
        stmt = stmt.where(Answer.student_id == student_id)
    if answer_status is not None:
        stmt = stmt.where(Answer.status == answer_status)

    answers = db.execute(stmt).scalars().all()
    return [_build_answer_summary(a) for a in answers]


@router.get("/{answer_id}", response_model=AnswerDetail)
def get_answer(
    answer_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> AnswerDetail:
    answer = _get_owned_answer(db, answer_id, teacher)
    return _build_answer_detail(answer)


@router.get("/{answer_id}/image")
def get_answer_image(
    answer_id: int,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher_for_image),
    db: DBSession = Depends(get_db),
) -> FileResponse:
    answer = _get_owned_answer(db, answer_id, teacher)
    app_settings: Settings = request.app.state.settings
    assert app_settings.image_dir is not None

    base_dir = app_settings.image_dir.resolve()
    candidate = (base_dir / answer.image_path).resolve()
    if not candidate.is_relative_to(base_dir):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Invalid image path")
    if not candidate.is_file():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Answer image not found")

    return FileResponse(candidate)


@router.patch("/{answer_id}", response_model=AnswerDetail)
def update_answer(
    answer_id: int,
    payload: AnswerUpdateRequest,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> AnswerDetail:
    answer = _get_owned_answer(db, answer_id, teacher)
    app_settings: Settings = request.app.state.settings

    if payload.corrected_transcript is not None:
        answer.corrected_transcript = payload.corrected_transcript
        embedder = _get_ready_embedder(request)
        _run_reevaluation(db, answer, embedder, app_settings)

    if payload.final_mark is not None:
        max_marks = float(answer.question.max_marks)
        if payload.final_mark > max_marks:
            raise HTTPException(
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                detail=f"final_mark ({payload.final_mark}) cannot exceed question max_marks ({max_marks})",
            )
        answer.final_mark = round(float(payload.final_mark), 2)
        answer.status = "overridden"
        answer.confirmed_at = utcnow()
    elif payload.accept is True:
        answer.final_mark = answer.proposed_mark
        answer.status = "confirmed"
        answer.confirmed_at = utcnow()

    db.commit()
    db.refresh(answer)
    return _build_answer_detail(answer)


@router.post("/{answer_id}/reevaluate", response_model=AnswerDetail)
def reevaluate_answer(
    answer_id: int,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> AnswerDetail:
    answer = _get_owned_answer(db, answer_id, teacher)
    app_settings: Settings = request.app.state.settings
    embedder = _get_ready_embedder(request)

    _run_reevaluation(db, answer, embedder, app_settings)
    db.commit()
    db.refresh(answer)
    return _build_answer_detail(answer)
