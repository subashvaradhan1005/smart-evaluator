"""Exam results aggregation, class analytics, and RFC-4180 CSV export service."""

from __future__ import annotations

import csv
import io
import statistics

from sqlalchemy import select
from sqlalchemy.orm import Session as DBSession

from app.models import Answer, Exam
from app.schemas import (
    ExamAnalyticsOut,
    ExamResultsOut,
    MisconceptionAnalyticsOut,
    QuestionAnalyticsOut,
    ScoreBucketOut,
    StudentResultOut,
)


def _deduplicated_exam_answers(db: DBSession, exam: Exam) -> list[Answer]:
    """Fetch exam answers deduplicated by (student_id, question_id) keeping latest answer_id."""
    question_ids = [q.question_id for q in exam.questions]
    if not question_ids:
        return []
    rows = db.execute(
        select(Answer)
        .where(Answer.question_id.in_(question_ids))
        .order_by(Answer.answer_id.asc())
    ).scalars().all()
    latest: dict[tuple[int, int], Answer] = {}
    for ans in rows:
        latest[(ans.student_id, ans.question_id)] = ans
    return list(latest.values())


def compute_exam_results(db: DBSession, exam: Exam) -> ExamResultsOut:
    """Aggregate confirmed/overridden marks per student for an exam."""
    max_possible = round(sum(float(q.max_marks) for q in exam.questions), 2)
    answers = _deduplicated_exam_answers(db, exam)

    answers_by_student: dict[int, list[Answer]] = {}
    for ans in answers:
        answers_by_student.setdefault(ans.student_id, []).append(ans)

    student_rows: list[StudentResultOut] = []
    for student in sorted(exam.students, key=lambda s: (s.roll_no, s.student_id)):
        stu_answers = answers_by_student.get(student.student_id, [])
        confirmed_answers = [
            a for a in stu_answers if a.status in ("confirmed", "overridden") and a.final_mark is not None
        ]
        total_confirmed = round(
            min(
                max_possible,
                sum(float(a.final_mark) for a in confirmed_answers if a.final_mark is not None),
            ),
            2,
        )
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
    """Render exam summary results as an RFC-4180 CSV string matching the API contract."""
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


def render_detailed_matrix_csv(db: DBSession, exam: Exam) -> str:
    """Render a question-by-question marksheet matrix CSV (confirmed/overridden marks)."""
    ordered_questions = sorted(exam.questions, key=lambda q: q.number)
    max_possible = round(sum(float(q.max_marks) for q in ordered_questions), 2)
    answers = _deduplicated_exam_answers(db, exam)
    lookup: dict[tuple[int, int], Answer] = {
        (a.student_id, a.question_id): a for a in answers
    }

    buffer = io.StringIO(newline="")
    writer = csv.writer(buffer)
    q_headers = [f"Q{q.number} ({q.max_marks:g}m)" for q in ordered_questions]
    writer.writerow(
        [
            "roll_no",
            "name",
            *q_headers,
            "total_confirmed_marks",
            "max_marks",
            "answers_pending",
        ]
    )

    for student in sorted(exam.students, key=lambda s: (s.roll_no, s.student_id)):
        q_cells: list[str] = []
        total_confirmed = 0.0
        pending = 0
        for q in ordered_questions:
            ans = lookup.get((student.student_id, q.question_id))
            if ans is None:
                q_cells.append("")
            elif ans.status in ("confirmed", "overridden") and ans.final_mark is not None:
                mark = float(ans.final_mark)
                total_confirmed += mark
                q_cells.append(f"{mark:.2f}")
            else:
                pending += 1
                q_cells.append("PENDING")

        writer.writerow(
            [
                student.roll_no,
                student.name,
                *q_cells,
                f"{min(max_possible, total_confirmed):.2f}",
                f"{max_possible:.2f}",
                pending,
            ]
        )
    return buffer.getvalue()


def compute_exam_analytics(db: DBSession, exam: Exam) -> ExamAnalyticsOut:
    """Compute class score distribution, per-question difficulty, and misconception analytics."""
    exam_results = compute_exam_results(db, exam)
    answers = _deduplicated_exam_answers(db, exam)
    ordered_questions = sorted(exam.questions, key=lambda q: q.number)
    q_by_id = {q.question_id: q for q in ordered_questions}

    graded_totals = [
        r.total_confirmed_marks
        for r in exam_results.results
        if r.answers_confirmed > 0
    ]
    if graded_totals:
        mean_score = round(float(statistics.mean(graded_totals)), 2)
        median_score = round(float(statistics.median(graded_totals)), 2)
        highest_score = round(float(max(graded_totals)), 2)
        lowest_score = round(float(min(graded_totals)), 2)
    else:
        mean_score = 0.0
        median_score = 0.0
        highest_score = 0.0
        lowest_score = 0.0

    # Score buckets (percentage of max_marks)
    b0 = b1 = b2 = b3 = 0
    max_m = exam_results.max_marks
    if max_m > 0:
        for score in graded_totals:
            pct = (score / max_m) * 100.0
            if pct < 25.0:
                b0 += 1
            elif pct < 50.0:
                b1 += 1
            elif pct < 75.0:
                b2 += 1
            else:
                b3 += 1
    buckets = [
        ScoreBucketOut(label="0–24%", count=b0),
        ScoreBucketOut(label="25–49%", count=b1),
        ScoreBucketOut(label="50–74%", count=b2),
        ScoreBucketOut(label="75–100%", count=b3),
    ]

    # Per-question statistics
    answers_by_q: dict[int, list[Answer]] = {}
    for a in answers:
        answers_by_q.setdefault(a.question_id, []).append(a)

    q_stats: list[QuestionAnalyticsOut] = []
    for q in ordered_questions:
        q_ans = answers_by_q.get(q.question_id, [])
        confirmed_q = [
            a for a in q_ans if a.status in ("confirmed", "overridden") and a.final_mark is not None
        ]
        pending_q = sum(1 for a in q_ans if a.status == "pending_review")
        avg_mark = (
            round(float(statistics.mean(float(a.final_mark) for a in confirmed_q if a.final_mark is not None)), 2)
            if confirmed_q
            else 0.0
        )
        acc_ratio = round(avg_mark / float(q.max_marks), 4) if float(q.max_marks) > 0 else 0.0
        q_stats.append(
            QuestionAnalyticsOut(
                question_id=q.question_id,
                number=q.number,
                text=q.text,
                max_marks=float(q.max_marks),
                graded_count=len(confirmed_q),
                pending_count=pending_q,
                average_mark=avg_mark,
                accuracy_ratio=min(1.0, max(0.0, acc_ratio)),
            )
        )

    # Misconception radar: count distractor triggers and negation mismatches
    misconception_counts: dict[tuple[int, str, str], int] = {}
    for a in answers:
        q = q_by_id.get(a.question_id)
        if q is None:
            continue
        for pm in a.point_matches:
            if pm.matched_distractor is not None:
                key = (q.number, pm.matched_distractor.text, "distractor")
                misconception_counts[key] = misconception_counts.get(key, 0) + 1
            elif pm.flag_reason == "negation_mismatch":
                label = f"Negated concept: {pm.point.text}"
                key = (q.number, label, "negation")
                misconception_counts[key] = misconception_counts.get(key, 0) + 1

    top_misconceptions = [
        MisconceptionAnalyticsOut(
            question_number=q_num,
            label=label,
            kind=kind,
            trigger_count=cnt,
        )
        for (q_num, label, kind), cnt in sorted(
            misconception_counts.items(),
            key=lambda item: (-item[1], item[0][0], item[0][1]),
        )[:10]
    ]

    confirmed_all = [
        a for a in answers if a.status in ("confirmed", "overridden") and a.final_mark is not None
    ]
    overridden_all = [a for a in answers if a.status == "overridden" and a.final_mark is not None]
    pending_all = [a for a in answers if a.status == "pending_review"]
    deltas = [
        abs(float(a.final_mark) - float(a.proposed_mark))
        for a in confirmed_all
        if a.final_mark is not None
    ]
    mean_delta = round(float(statistics.mean(deltas)), 3) if deltas else 0.0

    return ExamAnalyticsOut(
        exam_id=exam.exam_id,
        exam_title=exam.title,
        subject=exam.subject,
        max_marks=exam_results.max_marks,
        student_count=len(exam.students),
        graded_student_count=len(graded_totals),
        mean_score=mean_score,
        median_score=median_score,
        highest_score=highest_score,
        lowest_score=lowest_score,
        total_answers=len(answers),
        confirmed_count=len(confirmed_all),
        pending_count=len(pending_all),
        overridden_count=len(overridden_all),
        mean_override_delta=mean_delta,
        score_buckets=buckets,
        question_stats=q_stats,
        top_misconceptions=top_misconceptions,
    )
