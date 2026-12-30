"""Idempotent 15-student classroom demo seed script for Smart Evaluator."""

from __future__ import annotations

import argparse
import json
import sys
import textwrap
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from sqlalchemy import select

SERVER_ROOT = Path(__file__).resolve().parent.parent
if str(SERVER_ROOT) not in sys.path:
    sys.path.insert(0, str(SERVER_ROOT))

from app.config import Settings, load_settings
from app.db import create_engine_and_session, init_db
from app.models import Answer, Exam, PointMatch, Question, RubricPoint, Student, Teacher, utcnow
from app.routers.rubrics import rubric_orm_to_items
from app.security import hash_passcode
from app.services.evaluator import MiniLMEmbedder, evaluate_answer, serialize_vector

DEMO_STUDENTS: list[tuple[str, str]] = [
    ("17", "Ananya R"),
    ("18", "Karthik S"),
    ("19", "Meera V"),
    ("20", "Rohan K"),
    ("21", "Divya P"),
    ("22", "Arjun M"),
    ("23", "Priya N"),
    ("24", "Siddharth B"),
    ("25", "Kavya T"),
    ("26", "Vikram D"),
    ("27", "Neha G"),
    ("28", "Harish L"),
    ("29", "Sneha C"),
    ("30", "Pranav J"),
    ("31", "Aishwarya K"),
]

# Pre-seeded scripts for Rolls 20..28 (leaving Rolls 17..19 and 29..31 ungraded for live camera capture).
# Tuple: (roll_no, question_number, raw_transcript, ocr_confidence, status, override_mark_or_none)
DEMO_ANSWERS: list[tuple[str, int, str, float, str, float | None]] = [
    # Roll 20 · Rohan K -> 5.0 / 5.0 (75-100% bucket)
    (
        "20",
        1,
        "Osmosis is the movement of water molecules through a semi-permeable membrane from low to high solute concentration.",
        0.95,
        "confirmed",
        None,
    ),
    (
        "20",
        2,
        "The rate of change of momentum is directly proportional to the net applied force, and takes place in the direction of the applied force inversely proportional to mass so F equals ma.",
        0.93,
        "confirmed",
        None,
    ),
    # Roll 21 · Divya P -> 4.0 / 5.0 (Osmosis reversed-direction distractor + full Q2)
    (
        "21",
        1,
        "Water or solvent moves through a semi-permeable membrane from high to low solute concentration.",
        0.91,
        "confirmed",
        None,
    ),
    (
        "21",
        2,
        "The rate of change of momentum is directly proportional to the net applied force, and takes place in the direction of the applied force inversely proportional to mass so F equals ma.",
        0.92,
        "confirmed",
        None,
    ),
    # Roll 22 · Arjun M -> 4.5 / 5.0 (Full Q1 + partial Q2)
    (
        "22",
        1,
        "Osmosis is the movement of water molecules through a semi-permeable membrane from low to high solute concentration.",
        0.89,
        "confirmed",
        None,
    ),
    (
        "22",
        2,
        "Acceleration or rate of change of momentum of a body is directly proportional to the net applied force acting on it.",
        0.90,
        "confirmed",
        None,
    ),
    # Roll 23 · Priya N -> 3.5 / 5.0 (Teacher override 2.0 -> 2.5 on Q1 + Newton 3rd-law distractor on Q2)
    (
        "23",
        1,
        "Osmosis is the movement of water or solvent molecules across a differentially permeable cell barrier from low to high solute concentration.",
        0.87,
        "overridden",
        2.5,
    ),
    (
        "23",
        2,
        "Every action has an equal and opposite reaction, and acceleration takes place in the direction of the applied force inversely proportional to mass.",
        0.88,
        "confirmed",
        None,
    ),
    # Roll 24 · Siddharth B -> 3.5 / 5.0 (50-74% bucket)
    (
        "24",
        1,
        "Osmosis is the movement of water or solvent molecules from low to high solute concentration.",
        0.86,
        "confirmed",
        None,
    ),
    (
        "24",
        2,
        "Acceleration or rate of change of momentum of a body is directly proportional to the net applied force acting on it.",
        0.91,
        "confirmed",
        None,
    ),
    # Roll 25 · Kavya T -> 2.5 / 5.0 (Negation mismatch on Q1 + distractor on Q2)
    (
        "25",
        1,
        "Water or solvent moves from low to high solute concentration. A semi-permeable membrane is not involved.",
        0.88,
        "confirmed",
        None,
    ),
    (
        "25",
        2,
        "Newton second law states that every action has an equal and opposite reaction between two bodies.",
        0.85,
        "confirmed",
        None,
    ),
    # Roll 26 · Vikram D -> 2.0 / 5.0 (25-49% bucket: distractor on Q1 + distractor on Q2)
    (
        "26",
        1,
        "Water or solvent moves through a semi-permeable membrane from high to low solute concentration.",
        0.84,
        "confirmed",
        None,
    ),
    (
        "26",
        2,
        "Every action has an equal and opposite reaction.",
        0.89,
        "confirmed",
        None,
    ),
    # Roll 27 · Neha G -> 1.0 / 5.0 (0-24% bucket: partial Q1 + 0 on Q2)
    (
        "27",
        1,
        "Osmosis is simply the movement of water or solvent in plant roots.",
        0.83,
        "confirmed",
        None,
    ),
    (
        "27",
        2,
        "Every action has an equal and opposite reaction.",
        0.87,
        "confirmed",
        None,
    ),
    # Roll 28 · Harish L -> Pending Review (Q1 unflagged high-conf ready for Batch Confirm; Q2 flagged distractor)
    (
        "28",
        1,
        "Osmosis is the movement of water molecules through a semi-permeable membrane from low to high solute concentration.",
        0.94,
        "pending_review",
        None,
    ),
    (
        "28",
        2,
        "Every action has an equal and opposite reaction, and acceleration takes place in the direction of the applied force inversely proportional to mass.",
        0.86,
        "pending_review",
        None,
    ),
]

_HANDWRITING_FONT_CANDIDATES = [
    "/System/Library/Fonts/Supplemental/Bradley Hand Bold.ttf",
    "/System/Library/Fonts/Noteworthy.ttc",
    "/System/Library/Fonts/Supplemental/ChalkboardSE.ttc",
    "/System/Library/Fonts/MarkerFelt.ttc",
]


def _load_handwriting_font(seed_index: int, size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    available = [p for p in _HANDWRITING_FONT_CANDIDATES if Path(p).exists()]
    if available:
        chosen = available[seed_index % len(available)]
        try:
            return ImageFont.truetype(chosen, size=size)
        except OSError:
            pass
    return ImageFont.load_default()


def _render_notebook_answer_png(
    target_path: Path,
    roll_no: str,
    student_name: str,
    question_number: int,
    question_text: str,
    transcript: str,
    seed_index: int,
) -> int:
    """Render a realistic lined-notebook answer sheet PNG and return wrapped line count."""
    target_path.parent.mkdir(parents=True, exist_ok=True)
    width, height = 1080, 620
    paper_bg = (250, 249, 245)
    rule_blue = (206, 222, 242)
    margin_red = (232, 176, 176)
    ink_Palette = [
        (24, 52, 122),   # classic royal blue ballpoint
        (19, 38, 86),    # navy gel pen
        (36, 42, 54),    # dark graphite / black pen
    ]
    ink_color = ink_Palette[seed_index % len(ink_Palette)]

    img = Image.new("RGB", (width, height), color=paper_bg)
    draw = ImageDraw.Draw(img)

    # Horizontal notebook rules + vertical left margin line
    top_header_y = 110
    line_spacing = 64
    for y in range(top_header_y, height - 30, line_spacing):
        draw.line([(0, y), (width, y)], fill=rule_blue, width=2)
    draw.line([(108, 0), (108, height)], fill=margin_red, width=2)
    draw.line([(114, 0), (114, height)], fill=margin_red, width=1)

    header_font = _load_handwriting_font(seed_index, size=24)
    body_font = _load_handwriting_font(seed_index, size=33)

    draw.text(
        (132, 34),
        f"Roll No: {roll_no}   Name: {student_name}   |   Q{question_number}. {question_text}",
        fill=(90, 102, 120),
        font=header_font,
    )

    wrapped_lines = textwrap.wrap(transcript, width=44) or [transcript]
    y_cursor = top_header_y + 14
    draw.text((42, y_cursor), f"Ans {question_number}:", fill=ink_color, font=header_font)

    for idx, line in enumerate(wrapped_lines[:7]):
        x_jitter = (idx * 3 + seed_index * 5) % 9
        draw.text((134 + x_jitter, y_cursor), line, fill=ink_color, font=body_font)
        y_cursor += line_spacing

    img.save(target_path, format="PNG")
    return len(wrapped_lines)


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


def _already_fully_seeded(db, cfg: Settings) -> bool:
    """Fast check (<50 ms) so server restarts skip loading PyTorch when demo data is already complete."""
    teacher = db.execute(
        select(Teacher).where(Teacher.teacher_code == "TEACHER01")
    ).scalar_one_or_none()
    if teacher is None:
        return False
    exam = db.execute(
        select(Exam).where(
            Exam.teacher_id == teacher.teacher_id,
            Exam.subject == "Biology",
            Exam.title == "Unit Test 1",
        )
    ).scalar_one_or_none()
    if exam is None:
        return False

    existing_rolls = {s.roll_no for s in exam.students}
    if not all(roll in existing_rolls for roll, _ in DEMO_STUDENTS):
        return False

    q_by_num = {q.number: q for q in exam.questions}
    if 1 not in q_by_num or 2 not in q_by_num:
        return False

    for q in (q_by_num[1], q_by_num[2]):
        if not q.rubric_points or any(rp.embedding_blob is None for rp in q.rubric_points):
            return False

    stu_by_roll = {s.roll_no: s for s in exam.students}
    existing_ans_pairs = {
        (a.student_id, a.question_id): a
        for q in (q_by_num[1], q_by_num[2])
        for a in q.answers
    }
    assert cfg.image_dir is not None
    for roll_no, q_num, *_ in DEMO_ANSWERS:
        ans = existing_ans_pairs.get((stu_by_roll[roll_no].student_id, q_by_num[q_num].question_id))
        if ans is None or not (cfg.image_dir / ans.image_path).is_file():
            return False

    return True


def seed_demo(*, reset_demo: bool = False) -> None:
    cfg = load_settings()
    cfg.ensure_dirs()
    assert cfg.db_path is not None
    assert cfg.image_dir is not None

    engine, session_factory = create_engine_and_session(cfg.db_path)
    init_db(engine)

    with session_factory() as db:
        if not reset_demo and _already_fully_seeded(db, cfg):
            print("[seed] 15-student classroom demo dataset already up to date.")
            engine.dispose()
            return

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
                exam_date="2026-12-30",
            )
            db.add(exam)
            db.flush()
            print("[seed] Created exam: Biology - Unit Test 1 (2026-12-30)")
        else:
            if reset_demo:
                exam.exam_date = "2026-12-30"
            print("[seed] Exam Biology - Unit Test 1 already exists")

        # 3. Students (15 students: Rolls 17..31)
        students_by_roll: dict[str, Student] = {}
        for roll_no, name in DEMO_STUDENTS:
            student = db.execute(
                select(Student).where(Student.exam_id == exam.exam_id, Student.roll_no == roll_no)
            ).scalar_one_or_none()
            if student is None:
                student = Student(exam_id=exam.exam_id, roll_no=roll_no, name=name)
                db.add(student)
                db.flush()
                print(f"[seed] Added student {roll_no} - {name}")
            elif reset_demo and student.name != name:
                student.name = name
            students_by_roll[roll_no] = student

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
        db.flush()
        db.refresh(q1)
        db.refresh(q2)

        if reset_demo:
            for q in (q1, q2):
                for existing_ans in list(q.answers):
                    db.delete(existing_ans)
            db.flush()
            print("[seed] Cleared previous answers in Biology - Unit Test 1 for pristine demo reset")

        # 6. Pre-seeded realistic evaluated scripts on Rolls 20..28 (when embedder is available)
        if embedder is not None:
            questions_by_num = {1: q1, 2: q2}
            rubric_items_by_num = {
                1: rubric_orm_to_items(list(q1.rubric_points)),
                2: rubric_orm_to_items(list(q2.rubric_points)),
            }
            now = utcnow()

            for idx, (roll_no, q_num, transcript, ocr_conf, ans_status, override_mark) in enumerate(
                DEMO_ANSWERS
            ):
                student = students_by_roll[roll_no]
                question = questions_by_num[q_num]
                img_filename = f"seed_q{q_num}_roll{roll_no}.png"
                img_path = cfg.image_dir / img_filename

                existing_ans = db.execute(
                    select(Answer).where(
                        Answer.question_id == question.question_id,
                        Answer.student_id == student.student_id,
                    )
                ).scalar_one_or_none()

                if not img_path.is_file() or reset_demo:
                    line_cnt = _render_notebook_answer_png(
                        target_path=img_path,
                        roll_no=student.roll_no,
                        student_name=student.name,
                        question_number=question.number,
                        question_text=question.text,
                        transcript=transcript,
                        seed_index=idx,
                    )
                else:
                    line_cnt = max(1, len(textwrap.wrap(transcript, width=44)))

                if existing_ans is not None:
                    continue

                eval_res = evaluate_answer(
                    transcript=transcript,
                    rubric_points=rubric_items_by_num[q_num],
                    max_marks=float(question.max_marks),
                    embedder=embedder,
                    config=cfg,
                )

                if ans_status == "overridden" and override_mark is not None:
                    final_mark: float | None = round(float(override_mark), 2)
                    confirmed_at = now
                elif ans_status == "confirmed":
                    final_mark = eval_res.proposed_mark
                    confirmed_at = now
                else:
                    final_mark = None
                    confirmed_at = None

                ans = Answer(
                    question_id=question.question_id,
                    student_id=student.student_id,
                    image_path=img_filename,
                    raw_transcript=transcript,
                    corrected_transcript=None,
                    ocr_confidence=ocr_conf,
                    line_count=line_cnt,
                    flags_json=json.dumps(eval_res.flags),
                    proposed_mark=eval_res.proposed_mark,
                    final_mark=final_mark,
                    status=ans_status,
                    created_at=now,
                    confirmed_at=confirmed_at,
                )
                db.add(ans)
                db.flush()

                for pe in eval_res.point_matches:
                    ans.point_matches.append(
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
                print(
                    f"[seed] Seeded Roll {roll_no} ({student.name}) Q{q_num}: "
                    f"proposed={eval_res.proposed_mark}, final={final_mark}, status={ans_status}"
                )

        db.commit()

    engine.dispose()
    print(f"[seed] Done. 15-student classroom demo database ready at: {cfg.db_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Seed Smart Evaluator 15-student classroom demo.")
    parser.add_argument(
        "--reset-demo",
        action="store_true",
        help="Reset Biology - Unit Test 1 answers back to the pristine 15-student demo state.",
    )
    args = parser.parse_args()
    seed_demo(reset_demo=args.reset_demo)
