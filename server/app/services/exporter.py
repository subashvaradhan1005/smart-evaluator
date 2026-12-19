"""Exam results aggregation and RFC-4180 CSV export service."""

from __future__ import annotations

import csv
import io

from sqlalchemy import select
from sqlalchemy.orm import Session as DBSession

from app.models import Answer, Exam
from app.schemas import ExamResultsOut, StudentResultOut


def compute_exam_results(db: DBSession, exam: Exam) -> ExamResultsOut:
    """Aggregate confirmed/overridden marks per student for an exam."""
    question_ids = [q.question_id for q in exam.questions]
    max_possible = round(sum(float(q.max_marks) for q in exam.questions), 2)

    answers_by_student: dict[int, list[Answer]] = {}
    if question_ids:
        answers = db.execute(
            select(Answer).where(Answer.question_id.in_(question_ids))
        ).scalars().all()
        for ans in answers:
            answers_by_student.setdefault(ans.student_id, []).append(ans)

    student_rows: list[StudentResultOut] = []
    for student in sorted(exam.students, key=lambda s: (s.roll_no, s.student_id)):
        stu_answers = answers_by_student.get(student.student_id, [])
        confirmed_answers = [
            a for a in stu_answers if a.status in ("confirmed", "overridden") and a.final_mark is not None
        ]
        total_confirmed = round(sum(float(a.final_mark) for a in confirmed_answers if a.final_mark is not None), 2)
        pending_count = sum(1 for a in stu_answers if a.status == "pending_review")
        override_count = sum(1 for a in stu_answers if a.status == "overridden")

        student_rows.append(
            StudentResultOut(
                student_id=student.student_id,
                roll_no=student.roll_no,
                name=student.name,
                total_confirmed_marks=total_confirmed,
                max_possible=max_possible,
                answers_confirmed=len(confirmed_answers),
                pending_count=pending_count,
                override_count=override_count,
            )
        )

    return ExamResultsOut(
        exam_id=exam.exam_id,
        exam_title=exam.title,
        subject=exam.subject,
        max_marks=max_possible,
        results=student_rows,
    )


def render_results_csv(exam_results: ExamResultsOut) -> str:
    """Render exam results as an RFC-4180 CSV string matching the API contract."""
    buffer = io.StringIO(newline="")
    writer = csv.writer(buffer)
    writer.writerow(
        [
            "roll_no",
            "name",
            "total_confirmed_marks",
            "max_marks",
            "answers_confirmed",
            "answers_pending",
            "overridden_count",
        ]
    )
    for row in exam_results.results:
        writer.writerow(
            [
                row.roll_no,
                row.name,
                f"{row.total_confirmed_marks:.2f}",
                f"{row.max_possible:.2f}",
                row.answers_confirmed,
                row.pending_count,
                row.override_count,
            ]
        )
    return buffer.getvalue()
