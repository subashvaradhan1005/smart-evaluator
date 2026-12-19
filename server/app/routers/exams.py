"""Exam, question, student, bulk roster, analytics, batch-confirm, and CSV export routes."""

from __future__ import annotations

import csv
import io
import re

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session as DBSession

from app.config import Settings
from app.db import get_db
from app.models import Answer, Exam, Question, Student, Teacher, utcnow
from app.schemas import (
    BatchConfirmOut,
    BatchConfirmRequest,
    BulkStudentImportOut,
    BulkStudentImportRequest,
    ExamAnalyticsOut,
    ExamCreate,
    ExamDetailOut,
    ExamOut,
    ExamResultsOut,
    ExamUpdate,
    QuestionCreate,
    QuestionOut,
    QuestionUpdate,
    StudentCreate,
    StudentOut,
    StudentUpdate,
)
from app.security import ensure_utc, get_current_teacher
from app.services.exporter import (
    compute_exam_analytics,
    compute_exam_results,
    render_detailed_matrix_csv,
    render_results_csv,
)

router = APIRouter(tags=["exams"])


def get_owned_exam(db: DBSession, exam_id: int, teacher: Teacher) -> Exam:
    exam = db.execute(
        select(Exam).where(Exam.exam_id == exam_id, Exam.teacher_id == teacher.teacher_id)
    ).scalar_one_or_none()
    if exam is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Exam not found")
    return exam


def build_question_out(question: Question) -> QuestionOut:
    non_distractors = [p for p in question.rubric_points if not p.is_distractor]
    distractors = [p for p in question.rubric_points if p.is_distractor]
    rubric_sum = round(sum(float(p.marks) for p in non_distractors), 2)
    return QuestionOut(
        question_id=question.question_id,
        exam_id=question.exam_id,
        number=question.number,
        text=question.text,
        max_marks=float(question.max_marks),
        rubric_sum=rubric_sum,
        rubric_exceeds_max=rubric_sum > float(question.max_marks),
        rubric_count=len(non_distractors),
        distractor_count=len(distractors),
    )


def _build_exam_out(db: DBSession, exam: Exam) -> ExamOut:
    question_ids = [q.question_id for q in exam.questions]
    answer_count = 0
    confirmed_count = 0
    if question_ids:
        answer_count = int(
            db.execute(
                select(func.count(Answer.answer_id)).where(Answer.question_id.in_(question_ids))
            ).scalar_one()
        )
        confirmed_count = int(
            db.execute(
                select(func.count(Answer.answer_id)).where(
                    Answer.question_id.in_(question_ids),
                    Answer.status.in_(("confirmed", "overridden")),
                )
            ).scalar_one()
        )

    return ExamOut(
        exam_id=exam.exam_id,
        subject=exam.subject,
        title=exam.title,
        exam_date=exam.exam_date,
        created_at=ensure_utc(exam.created_at),
        question_count=len(exam.questions),
        student_count=len(exam.students),
        answer_count=answer_count,
        confirmed_count=confirmed_count,
    )


@router.get("/exams", response_model=list[ExamOut])
def list_exams(
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> list[ExamOut]:
    exams = db.execute(
        select(Exam)
        .where(Exam.teacher_id == teacher.teacher_id)
        .order_by(Exam.created_at.desc(), Exam.exam_id.desc())
    ).scalars().all()
    return [_build_exam_out(db, exam) for exam in exams]


@router.post("/exams", response_model=ExamOut, status_code=status.HTTP_201_CREATED)
def create_exam(
    payload: ExamCreate,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> ExamOut:
    exam = Exam(
        teacher_id=teacher.teacher_id,
        subject=payload.subject.strip(),
        title=payload.title.strip(),
        exam_date=payload.exam_date.strip(),
    )
    db.add(exam)
    db.commit()
    db.refresh(exam)
    return _build_exam_out(db, exam)


@router.get("/exams/{exam_id}", response_model=ExamDetailOut)
def get_exam(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> ExamDetailOut:
    exam = get_owned_exam(db, exam_id, teacher)
    base = _build_exam_out(db, exam)
    return ExamDetailOut(
        **base.model_dump(),
        questions=[build_question_out(q) for q in sorted(exam.questions, key=lambda q: q.number)],
        students=[StudentOut.model_validate(s) for s in sorted(exam.students, key=lambda s: s.roll_no)],
    )


@router.patch("/exams/{exam_id}", response_model=ExamOut)
def update_exam(
    exam_id: int,
    payload: ExamUpdate,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> ExamOut:
    exam = get_owned_exam(db, exam_id, teacher)
    if payload.subject is not None:
        exam.subject = payload.subject.strip()
    if payload.title is not None:
        exam.title = payload.title.strip()
    if payload.exam_date is not None:
        exam.exam_date = payload.exam_date.strip()
    db.commit()
    db.refresh(exam)
    return _build_exam_out(db, exam)


@router.delete("/exams/{exam_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_exam(
    exam_id: int,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    from app.routers.answers import unlink_stored_images

    exam = get_owned_exam(db, exam_id, teacher)
    q_ids = [q.question_id for q in exam.questions]
    image_names: list[str] = []
    if q_ids:
        image_names = list(
            db.execute(select(Answer.image_path).where(Answer.question_id.in_(q_ids))).scalars().all()
        )
    db.delete(exam)
    db.commit()
    app_settings: Settings = request.app.state.settings
    unlink_stored_images(app_settings.image_dir, image_names)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/exams/{exam_id}/questions", response_model=list[QuestionOut])
def list_questions(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> list[QuestionOut]:
    exam = get_owned_exam(db, exam_id, teacher)
    return [build_question_out(q) for q in sorted(exam.questions, key=lambda q: q.number)]


@router.post(
    "/exams/{exam_id}/questions",
    response_model=QuestionOut,
    status_code=status.HTTP_201_CREATED,
)
def create_question(
    exam_id: int,
    payload: QuestionCreate,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> QuestionOut:
    exam = get_owned_exam(db, exam_id, teacher)
    question = Question(
        exam_id=exam.exam_id,
        number=payload.number,
        text=payload.text.strip(),
        max_marks=float(payload.max_marks),
    )
    db.add(question)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Question number {payload.number} already exists in this exam",
        )
    db.refresh(question)
    return build_question_out(question)


@router.patch("/questions/{question_id}", response_model=QuestionOut)
def update_question(
    question_id: int,
    payload: QuestionUpdate,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> QuestionOut:
    question = db.execute(
        select(Question).join(Exam).where(
            Question.question_id == question_id,
            Exam.teacher_id == teacher.teacher_id,
        )
    ).scalar_one_or_none()
    if question is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Question not found")

    if payload.number is not None:
        question.number = payload.number
    if payload.text is not None:
        question.text = payload.text.strip()
    if payload.max_marks is not None:
        new_max = float(payload.max_marks)
        question.max_marks = new_max
        # Cap any existing answer proposed/final marks that exceed lowered max_marks.
        for ans in question.answers:
            if float(ans.proposed_mark) > new_max:
                ans.proposed_mark = round(new_max, 2)
            if ans.final_mark is not None and float(ans.final_mark) > new_max:
                ans.final_mark = round(new_max, 2)

    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Question number {payload.number} already exists in this exam",
        )
    db.refresh(question)
    return build_question_out(question)


@router.delete("/questions/{question_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_question(
    question_id: int,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    from app.routers.answers import unlink_stored_images

    question = db.execute(
        select(Question).join(Exam).where(
            Question.question_id == question_id,
            Exam.teacher_id == teacher.teacher_id,
        )
    ).scalar_one_or_none()
    if question is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Question not found")
    image_names = [a.image_path for a in question.answers]
    db.delete(question)
    db.commit()
    app_settings: Settings = request.app.state.settings
    unlink_stored_images(app_settings.image_dir, image_names)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/exams/{exam_id}/students", response_model=list[StudentOut])
def list_students(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> list[StudentOut]:
    exam = get_owned_exam(db, exam_id, teacher)
    return [StudentOut.model_validate(s) for s in sorted(exam.students, key=lambda s: s.roll_no)]


@router.post(
    "/exams/{exam_id}/students",
    response_model=StudentOut,
    status_code=status.HTTP_201_CREATED,
)
def create_student(
    exam_id: int,
    payload: StudentCreate,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> StudentOut:
    exam = get_owned_exam(db, exam_id, teacher)
    student = Student(
        exam_id=exam.exam_id,
        roll_no=payload.roll_no.strip(),
        name=payload.name.strip(),
    )
    db.add(student)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Student roll number '{payload.roll_no.strip()}' already exists in this exam",
        )
    db.refresh(student)
    return StudentOut.model_validate(student)


def _parse_csv_roster_lines(csv_text: str) -> list[tuple[str, str]]:
    pairs: list[tuple[str, str]] = []
    for raw_line in csv_text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        delimiter = "\t" if ("\t" in line and "," not in line) else ","
        row = next(csv.reader(io.StringIO(line), delimiter=delimiter), [])
        if len(row) < 2:
            continue
        roll = row[0].strip()
        name = ",".join(part.strip() for part in row[1:] if part.strip())
        if not roll or not name:
            continue
        # Skip optional header row
        if roll.lower() in {"roll", "roll_no", "roll no", "rollno", "id"} and name.lower() in {
            "name",
            "student",
            "student_name",
            "student name",
        }:
            continue
        pairs.append((roll[:64], name[:200]))
    return pairs


@router.post(
    "/exams/{exam_id}/students/bulk",
    response_model=BulkStudentImportOut,
    status_code=status.HTTP_201_CREATED,
)
def bulk_import_students(
    exam_id: int,
    payload: BulkStudentImportRequest,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> BulkStudentImportOut:
    """Import multiple students via JSON array or pasted CSV/TSV lines (skipping duplicate rolls)."""
    exam = get_owned_exam(db, exam_id, teacher)
    candidates: list[tuple[str, str]] = [
        (item.roll_no.strip(), item.name.strip())
        for item in payload.students
        if item.roll_no.strip() and item.name.strip()
    ]
    if payload.csv_text:
        candidates.extend(_parse_csv_roster_lines(payload.csv_text))

    if not candidates:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Provide at least one valid 'roll_no, name' row to import.",
        )

    existing_rolls = {s.roll_no for s in exam.students}
    created_count = 0
    skipped_count = 0

    for roll_no, name in candidates:
        if roll_no in existing_rolls:
            skipped_count += 1
            continue
        existing_rolls.add(roll_no)
        db.add(Student(exam_id=exam.exam_id, roll_no=roll_no, name=name))
        created_count += 1

    db.commit()
    db.refresh(exam)
    return BulkStudentImportOut(
        created_count=created_count,
        skipped_count=skipped_count,
        students=[StudentOut.model_validate(s) for s in sorted(exam.students, key=lambda s: s.roll_no)],
    )


@router.patch("/students/{student_id}", response_model=StudentOut)
def update_student(
    student_id: int,
    payload: StudentUpdate,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> StudentOut:
    student = db.execute(
        select(Student).join(Exam).where(
            Student.student_id == student_id,
            Exam.teacher_id == teacher.teacher_id,
        )
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Student not found")

    if payload.roll_no is not None:
        student.roll_no = payload.roll_no.strip()
    if payload.name is not None:
        student.name = payload.name.strip()

    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"Student roll number '{payload.roll_no}' already exists in this exam",
        )
    db.refresh(student)
    return StudentOut.model_validate(student)


@router.delete("/students/{student_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_student(
    student_id: int,
    request: Request,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    from app.routers.answers import unlink_stored_images

    student = db.execute(
        select(Student).join(Exam).where(
            Student.student_id == student_id,
            Exam.teacher_id == teacher.teacher_id,
        )
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Student not found")
    image_names = [a.image_path for a in student.answers]
    db.delete(student)
    db.commit()
    app_settings: Settings = request.app.state.settings
    unlink_stored_images(app_settings.image_dir, image_names)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/exams/{exam_id}/results", response_model=ExamResultsOut)
def get_exam_results(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> ExamResultsOut:
    exam = get_owned_exam(db, exam_id, teacher)
    return compute_exam_results(db, exam)


@router.get("/exams/{exam_id}/analytics", response_model=ExamAnalyticsOut)
def get_exam_analytics(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> ExamAnalyticsOut:
    exam = get_owned_exam(db, exam_id, teacher)
    return compute_exam_analytics(db, exam)


@router.post("/exams/{exam_id}/batch-confirm", response_model=BatchConfirmOut)
def batch_confirm_unflagged_answers(
    exam_id: int,
    payload: BatchConfirmRequest | None = None,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> BatchConfirmOut:
    """Confirm all pending_review answers in an exam that have zero flags and high OCR confidence."""
    from app.routers.answers import parse_answer_flags

    exam = get_owned_exam(db, exam_id, teacher)
    min_conf = payload.min_ocr_confidence if payload is not None else 0.70
    q_ids = [q.question_id for q in exam.questions]
    if not q_ids:
        return BatchConfirmOut(confirmed_count=0, skipped_count=0)

    pending = db.execute(
        select(Answer).where(
            Answer.question_id.in_(q_ids),
            Answer.status == "pending_review",
        )
    ).scalars().all()

    confirmed_count = 0
    skipped_count = 0
    now = utcnow()
    for ans in pending:
        flags = parse_answer_flags(ans.flags_json)
        has_flagged_point = any(pm.is_flagged for pm in ans.point_matches)
        if flags or has_flagged_point or float(ans.ocr_confidence) < min_conf:
            skipped_count += 1
            continue
        ans.final_mark = ans.proposed_mark
        ans.status = "confirmed"
        ans.confirmed_at = now
        confirmed_count += 1

    db.commit()
    return BatchConfirmOut(confirmed_count=confirmed_count, skipped_count=skipped_count)


@router.get("/exams/{exam_id}/export")
def export_exam_csv(
    exam_id: int,
    export_format: str = Query(default="summary", alias="format"),
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    exam = get_owned_exam(db, exam_id, teacher)
    slug = re.sub(r"[^a-zA-Z0-9_-]+", "_", exam.title.strip()).strip("_") or f"exam_{exam.exam_id}"
    if export_format.lower() == "detailed":
        csv_text = render_detailed_matrix_csv(db, exam)
        filename = f"{slug}_detailed_matrix.csv"
    else:
        results = compute_exam_results(db, exam)
        csv_text = render_results_csv(results)
        filename = f"{slug}_results.csv"
    return Response(
        content=csv_text,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )
