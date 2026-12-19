"""Idempotent demo seed script for Smart Evaluator."""

from __future__ import annotations

import json
import sys
from pathlib import Path

from sqlalchemy import select

SERVER_ROOT = Path(__file__).resolve().parent.parent
if str(SERVER_ROOT) not in sys.path:
    sys.path.insert(0, str(SERVER_ROOT))

from app.config import load_settings
from app.db import create_engine_and_session, init_db
from app.models import Exam, Question, RubricPoint, Student, Teacher
from app.security import hash_passcode
from app.services.evaluator import MiniLMEmbedder, serialize_vector


def _try_load_embedder(model_name: str, skip_load: bool) -> MiniLMEmbedder | None:
    if skip_load:
        return None
    try:
        embedder = MiniLMEmbedder(model_name=model_name)
        embedder.load()
        return embedder
    except Exception as exc:
        print(f"[seed] Skipping embedding cache precomputation ({exc}). Embeddings will compute on demand.")
        return None


def _get_or_create_rubric(
    db,
    question: Question,
    text: str,
    marks: float,
    keywords: list[str],
    is_distractor: bool,
    parent_point_id: int | None,
    embedder: MiniLMEmbedder | None,
) -> RubricPoint:
    existing = db.execute(
        select(RubricPoint).where(
            RubricPoint.question_id == question.question_id,
            RubricPoint.text == text,
            RubricPoint.is_distractor == is_distractor,
        )
    ).scalar_one_or_none()
    if existing is not None:
        if existing.embedding_blob is None and embedder is not None:
            vec = embedder.encode([text])[0]
            existing.embedding_blob = serialize_vector(vec)
            db.flush()
        return existing

    emb_blob = serialize_vector(embedder.encode([text])[0]) if embedder is not None else None
    point = RubricPoint(
        question_id=question.question_id,
        parent_point_id=parent_point_id,
        text=text,
        marks=0.0 if is_distractor else marks,
        keywords_json=json.dumps(keywords),
        is_distractor=is_distractor,
        embedding_blob=emb_blob,
    )
    db.add(point)
    db.flush()
    return point


def seed_demo() -> None:
    cfg = load_settings()
    cfg.ensure_dirs()
    assert cfg.db_path is not None

    engine, session_factory = create_engine_and_session(cfg.db_path)
    init_db(engine)
    embedder = _try_load_embedder(cfg.embedder_model, skip_load=cfg.skip_model_load)

    with session_factory() as db:
        # 1. Teacher
        teacher = db.execute(
            select(Teacher).where(Teacher.teacher_code == "TEACHER01")
        ).scalar_one_or_none()
        if teacher is None:
            teacher = Teacher(
                teacher_code="TEACHER01",
                passcode_hash=hash_passcode("smart1234"),
            )
            db.add(teacher)
            db.flush()
            print("[seed] Created teacher TEACHER01 (passcode: smart1234)")
        else:
            print("[seed] Teacher TEACHER01 already exists")

        # 2. Exam
        exam = db.execute(
            select(Exam).where(
                Exam.teacher_id == teacher.teacher_id,
                Exam.subject == "Biology",
                Exam.title == "Unit Test 1",
            )
        ).scalar_one_or_none()
        if exam is None:
            exam = Exam(
                teacher_id=teacher.teacher_id,
                subject="Biology",
                title="Unit Test 1",
                exam_date="2026-12-20",
            )
            db.add(exam)
            db.flush()
            print("[seed] Created exam: Biology - Unit Test 1")
        else:
            print("[seed] Exam Biology - Unit Test 1 already exists")

        # 3. Students
        demo_students = [
            ("17", "Ananya R"),
            ("18", "Karthik S"),
            ("19", "Meera V"),
        ]
        for roll_no, name in demo_students:
            student = db.execute(
                select(Student).where(Student.exam_id == exam.exam_id, Student.roll_no == roll_no)
            ).scalar_one_or_none()
            if student is None:
                db.add(Student(exam_id=exam.exam_id, roll_no=roll_no, name=name))
                print(f"[seed] Added student {roll_no} - {name}")

        # 4. Question 1: Define osmosis (3 marks)
        q1 = db.execute(
            select(Question).where(Question.exam_id == exam.exam_id, Question.number == 1)
        ).scalar_one_or_none()
        if q1 is None:
            q1 = Question(
                exam_id=exam.exam_id,
                number=1,
                text="Define osmosis",
                max_marks=3.0,
            )
            db.add(q1)
            db.flush()
            print("[seed] Added Q1: Define osmosis (3.0 marks)")

        _get_or_create_rubric(
            db,
            q1,
            text="Movement of water or solvent",
            marks=1.0,
            keywords=["water", "solvent"],
            is_distractor=False,
            parent_point_id=None,
            embedder=embedder,
        )
        _get_or_create_rubric(
            db,
            q1,
            text="Through a semi-permeable membrane",
            marks=1.0,
            keywords=["membrane", "semi-permeable"],
            is_distractor=False,
            parent_point_id=None,
            embedder=embedder,
        )
        q1_p3 = _get_or_create_rubric(
            db,
            q1,
            text="From low to high solute concentration",
            marks=1.0,
            keywords=["low", "high", "concentration"],
            is_distractor=False,
            parent_point_id=None,
            embedder=embedder,
        )
        _get_or_create_rubric(
            db,
            q1,
            text="From high to low solute concentration",
            marks=0.0,
            keywords=["high", "low", "concentration"],
            is_distractor=True,
            parent_point_id=q1_p3.point_id,
            embedder=embedder,
        )

        # 5. Question 2: State Newton's second law of motion (2 marks)
        q2 = db.execute(
            select(Question).where(Question.exam_id == exam.exam_id, Question.number == 2)
        ).scalar_one_or_none()
        if q2 is None:
            q2 = Question(
                exam_id=exam.exam_id,
                number=2,
                text="State Newton's second law of motion",
                max_marks=2.0,
            )
            db.add(q2)
            db.flush()
            print("[seed] Added Q2: State Newton's second law of motion (2.0 marks)")

        q2_p1 = _get_or_create_rubric(
            db,
            q2,
            text="Acceleration or rate of change of momentum is directly proportional to net applied force",
            marks=1.0,
            keywords=["momentum", "force", "proportional", "acceleration"],
            is_distractor=False,
            parent_point_id=None,
            embedder=embedder,
        )
        _get_or_create_rubric(
            db,
            q2,
            text="Takes place in the direction of the applied force and inversely proportional to mass or F equals ma",
            marks=1.0,
            keywords=["direction", "acceleration", "mass"],
            is_distractor=False,
            parent_point_id=None,
            embedder=embedder,
        )
        _get_or_create_rubric(
            db,
            q2,
            text="Every action has an equal and opposite reaction",
            marks=0.0,
            keywords=["action", "reaction", "opposite"],
            is_distractor=True,
            parent_point_id=q2_p1.point_id,
            embedder=embedder,
        )

        db.commit()

    engine.dispose()
    print(f"[seed] Done. Database ready at: {cfg.db_path}")


if __name__ == "__main__":
    seed_demo()
