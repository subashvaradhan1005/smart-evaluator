"""Rubric point, distractor CRUD, and dry-run sandbox routes with cached MiniLM embeddings."""

from __future__ import annotations

import json

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session as DBSession

from app.config import Settings
from app.db import get_db
from app.models import Answer, Exam, Question, RubricPoint, Teacher
from app.routers.exams import build_question_out
from app.schemas import (
    PointMatchOut,
    RubricDryRunOut,
    RubricDryRunRequest,
    RubricListOut,
    RubricPointCreate,
    RubricPointMutationOut,
    RubricPointOut,
    RubricPointUpdate,
)
from app.security import get_current_teacher
from app.services.evaluator import (
    Embedder,
    RubricItem,
    deserialize_vector,
    evaluate_answer,
    serialize_vector,
)

router = APIRouter(tags=["rubrics"])


def parse_keywords(keywords_json: str | None) -> list[str]:
    if not keywords_json:
        return []
    try:
        parsed = json.loads(keywords_json)
        if isinstance(parsed, list):
            return [str(k) for k in parsed if str(k).strip()]
    except (json.JSONDecodeError, TypeError):
        pass
    return []


def build_rubric_point_out(point: RubricPoint) -> RubricPointOut:
    return RubricPointOut(
        point_id=point.point_id,
        question_id=point.question_id,
        parent_point_id=point.parent_point_id,
        text=point.text,
        marks=float(point.marks),
        keywords=parse_keywords(point.keywords_json),
        is_distractor=bool(point.is_distractor),
    )


def rubric_orm_to_items(points: list[RubricPoint]) -> list[RubricItem]:
    items: list[RubricItem] = []
    for p in points:
        emb = deserialize_vector(p.embedding_blob) if p.embedding_blob else None
        items.append(
            RubricItem(
                point_id=p.point_id,
                text=p.text,
                marks=float(p.marks),
                keywords=parse_keywords(p.keywords_json),
                is_distractor=bool(p.is_distractor),
                parent_point_id=p.parent_point_id,
                embedding=emb,
            )
        )
    return items


def _compute_rubric_warning(question: Question) -> tuple[float, bool, str | None]:
    non_distractor_sum = round(
        sum(float(p.marks) for p in question.rubric_points if not p.is_distractor),
        2,
    )
    exceeds_max = non_distractor_sum > float(question.max_marks)
    warning = (
        f"Rubric points total ({non_distractor_sum:g}) exceeds question max marks ({float(question.max_marks):g})."
        if exceeds_max
        else None
    )
    return non_distractor_sum, exceeds_max, warning


def _get_owned_question(db: DBSession, question_id: int, teacher: Teacher) -> Question:
    question = db.execute(
        select(Question)
        .join(Exam)
        .where(Question.question_id == question_id, Exam.teacher_id == teacher.teacher_id)
    ).scalar_one_or_none()
    if question is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Question not found")
    return question


def _get_owned_rubric_point(db: DBSession, point_id: int, teacher: Teacher) -> RubricPoint:
    point = db.execute(
        select(RubricPoint)
        .join(Question)
        .join(Exam)
        .where(RubricPoint.point_id == point_id, Exam.teacher_id == teacher.teacher_id)
    ).scalar_one_or_none()
    if point is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Rubric point not found")
    return point


def _compute_embedding_blob(request: Request, text: str) -> bytes | None:
    embedder: Embedder | None = getattr(request.app.state, "embedder", None)
    app_settings: Settings = request.app.state.settings
    if embedder is None:
        return None
    if not embedder.is_loaded and app_settings.skip_model_load:
        return None
    if not embedder.is_loaded:
        embedder.load()
    vecs = embedder.encode([text])
    if vecs.size == 0:
        return None
    return serialize_vector(vecs[0])


def _refresh_pending_answers(db: DBSession, question_id: int, request: Request) -> None:
    """Re-evaluate pending_review answers on a question when its rubric changes."""
    embedder: Embedder | None = getattr(request.app.state, "embedder", None)
    app_settings: Settings = request.app.state.settings
    if embedder is None or (not embedder.is_loaded and app_settings.skip_model_load):
        return

    pending = db.execute(
        select(Answer).where(
            Answer.question_id == question_id,
            Answer.status == "pending_review",
        )
    ).scalars().all()
    if not pending:
        return

    if not embedder.is_loaded:
        embedder.load()

    from app.routers.answers import run_answer_reevaluation

    for ans in pending:
        run_answer_reevaluation(db, ans, embedder, app_settings)
    db.commit()


def _validate_parent_point(
    db: DBSession,
    question_id: int,
    parent_point_id: int | None,
    self_point_id: int | None = None,
) -> None:
    if parent_point_id is None:
        return
    if self_point_id is not None and parent_point_id == self_point_id:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="A rubric point cannot reference itself as parent_point_id",
        )
    parent = db.execute(
        select(RubricPoint).where(
            RubricPoint.point_id == parent_point_id,
            RubricPoint.question_id == question_id,
        )
    ).scalar_one_or_none()
    if parent is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="parent_point_id must refer to a rubric point in the same question",
        )
    if parent.is_distractor:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="parent_point_id cannot refer to a distractor point",
        )


@router.get("/questions/{question_id}/rubric", response_model=RubricListOut)
def get_rubric(
    question_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> RubricListOut:
    question = _get_owned_question(db, question_id, teacher)
    non_distractor_sum, exceeds_max, warning = _compute_rubric_warning(question)
    return RubricListOut(
        question=build_question_out(question),
        rubric_points=[build_rubric_point_out(p) for p in question.rubric_points],
        non_distractor_sum=non_distractor_sum,
        exceeds_max=exceeds_max,
        warning=warning,
    )


@router.post(
    "/questions/{question_id}/rubric",
    response_model=RubricPointMutationOut,
    status_code=status.HTTP_201_CREATED,
)
def create_rubric_point(
    question_id: int,
    payload: RubricPointCreate,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> RubricPointMutationOut:
    question = _get_owned_question(db, question_id, teacher)
    _validate_parent_point(db, question.question_id, payload.parent_point_id)

    clean_text = payload.text.strip()
    clean_keywords = [kw.strip() for kw in payload.keywords if kw.strip()]
    marks = 0.0 if payload.is_distractor else float(payload.marks)
    embedding_blob = _compute_embedding_blob(request, clean_text)

    point = RubricPoint(
        question_id=question.question_id,
        parent_point_id=payload.parent_point_id if payload.is_distractor else None,
        text=clean_text,
        marks=marks,
        keywords_json=json.dumps(clean_keywords),
        is_distractor=payload.is_distractor,
        embedding_blob=embedding_blob,
    )
    db.add(point)
    db.commit()
    db.refresh(point)
    db.refresh(question)
    _refresh_pending_answers(db, question.question_id, request)

    non_distractor_sum, exceeds_max, warning = _compute_rubric_warning(question)
    return RubricPointMutationOut(
        **build_rubric_point_out(point).model_dump(),
        non_distractor_sum=non_distractor_sum,
        exceeds_max=exceeds_max,
        warning=warning,
    )


@router.post("/questions/{question_id}/rubric/dry-run", response_model=RubricDryRunOut)
def dry_run_rubric(
    question_id: int,
    payload: RubricDryRunRequest,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> RubricDryRunOut:
    """Evaluate sample student text against a question's live rubric without persisting an answer."""
    question = _get_owned_question(db, question_id, teacher)
    embedder: Embedder | None = getattr(request.app.state, "embedder", None)
    if embedder is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Semantic embedder service is not configured",
        )
    if not embedder.is_loaded:
        embedder.load()

    app_settings: Settings = request.app.state.settings
    points = list(question.rubric_points)
    points_by_id = {p.point_id: p for p in points}
    rubric_items = rubric_orm_to_items(points)

    eval_result = evaluate_answer(
        transcript=payload.transcript,
        rubric_points=rubric_items,
        max_marks=float(question.max_marks),
        embedder=embedder,
        config=app_settings,
    )

    matches_out: list[PointMatchOut] = []
    for idx, pe in enumerate(eval_result.point_matches, start=1):
        pt = points_by_id[pe.point_id]
        dist_pt = points_by_id.get(pe.matched_distractor_id) if pe.matched_distractor_id else None
        matches_out.append(
            PointMatchOut(
                match_id=idx,
                point_id=pe.point_id,
                point_text=pt.text,
                point_max_marks=float(pt.marks),
                matched_span=pe.matched_span,
                similarity=pe.similarity,
                awarded=pe.awarded,
                matched_distractor_id=pe.matched_distractor_id,
                matched_distractor_text=dist_pt.text if dist_pt else None,
                is_flagged=pe.is_flagged,
                flag_reason=pe.flag_reason,
            )
        )

    return RubricDryRunOut(
        question_id=question.question_id,
        max_marks=float(question.max_marks),
        proposed_mark=eval_result.proposed_mark,
        raw_total=eval_result.raw_total,
        flags=eval_result.flags,
        point_matches=matches_out,
    )


@router.patch("/rubric/{point_id}", response_model=RubricPointMutationOut)
def update_rubric_point(
    point_id: int,
    payload: RubricPointUpdate,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> RubricPointMutationOut:
    point = _get_owned_rubric_point(db, point_id, teacher)
    fields = payload.model_fields_set

    if "is_distractor" in fields and payload.is_distractor is not None:
        point.is_distractor = payload.is_distractor
    if "parent_point_id" in fields:
        _validate_parent_point(db, point.question_id, payload.parent_point_id, self_point_id=point.point_id)
        point.parent_point_id = payload.parent_point_id if point.is_distractor else None
    elif not point.is_distractor:
        point.parent_point_id = None

    if "text" in fields and payload.text is not None:
        clean_text = payload.text.strip()
        point.text = clean_text
        point.embedding_blob = _compute_embedding_blob(request, clean_text)

    if "marks" in fields and payload.marks is not None:
        point.marks = 0.0 if point.is_distractor else float(payload.marks)
    elif point.is_distractor:
        point.marks = 0.0

    if "keywords" in fields and payload.keywords is not None:
        clean_keywords = [kw.strip() for kw in payload.keywords if kw.strip()]
        point.keywords_json = json.dumps(clean_keywords)

    db.commit()
    db.refresh(point)
    question = db.get(Question, point.question_id)
    assert question is not None
    db.refresh(question)
    _refresh_pending_answers(db, question.question_id, request)

    non_distractor_sum, exceeds_max, warning = _compute_rubric_warning(question)
    return RubricPointMutationOut(
        **build_rubric_point_out(point).model_dump(),
        non_distractor_sum=non_distractor_sum,
        exceeds_max=exceeds_max,
        warning=warning,
    )


@router.delete("/rubric/{point_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_rubric_point(
    point_id: int,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    point = _get_owned_rubric_point(db, point_id, teacher)
    q_id = point.question_id
    db.delete(point)
    db.commit()
    _refresh_pending_answers(db, q_id, request)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
