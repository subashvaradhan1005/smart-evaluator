"""Exam, question, student, results, and CSV export routes."""

from __future__ import annotations

import re

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session as DBSession

from app.db import get_db
from app.models import Answer, Exam, Question, Student, Teacher
from app.schemas import (
    ExamCreate,
    ExamDetailOut,
    ExamOut,
    ExamResultsOut,
    QuestionCreate,
    QuestionOut,
    StudentCreate,
    StudentOut,
)
from app.security import ensure_utc, get_current_teacher
from app.services.exporter import compute_exam_results, render_results_csv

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


@router.delete("/exams/{exam_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_exam(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    exam = get_owned_exam(db, exam_id, teacher)
    db.delete(exam)
    db.commit()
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


@router.delete("/questions/{question_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_question(
    question_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    question = db.execute(
        select(Question).join(Exam).where(
            Question.question_id == question_id,
            Exam.teacher_id == teacher.teacher_id,
        )
    ).scalar_one_or_none()
    if question is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Question not found")
    db.delete(question)
    db.commit()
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


@router.delete("/students/{student_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_student(
    student_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    student = db.execute(
        select(Student).join(Exam).where(
            Student.student_id == student_id,
            Exam.teacher_id == teacher.teacher_id,
        )
    ).scalar_one_or_none()
    if student is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Student not found")
    db.delete(student)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/exams/{exam_id}/results", response_model=ExamResultsOut)
def get_exam_results(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> ExamResultsOut:
    exam = get_owned_exam(db, exam_id, teacher)
    return compute_exam_results(db, exam)


@router.get("/exams/{exam_id}/export")
def export_exam_csv(
    exam_id: int,
    teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    exam = get_owned_exam(db, exam_id, teacher)
    results = compute_exam_results(db, exam)
    csv_text = render_results_csv(results)
    slug = re.sub(r"[^a-zA-Z0-9_-]+", "_", exam.title.strip()).strip("_") or f"exam_{exam.exam_id}"
    filename = f"{slug}_results.csv"
    return Response(
        content=csv_text,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )
