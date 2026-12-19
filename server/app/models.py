"""SQLAlchemy 2.0 ORM models matching the SDLC architecture and API contract."""

from __future__ import annotations

from datetime import datetime, timezone

from sqlalchemy import (
    Boolean,
    DateTime,
    Float,
    ForeignKey,
    Integer,
    LargeBinary,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db import Base


def utcnow() -> datetime:
    """Return a timezone-aware UTC timestamp."""
    return datetime.now(timezone.utc)


class Teacher(Base):
    __tablename__ = "teachers"

    teacher_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    teacher_code: Mapped[str] = mapped_column(String(64), unique=True, index=True, nullable=False)
    passcode_hash: Mapped[str] = mapped_column(String(255), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    sessions: Mapped[list[Session]] = relationship(
        back_populates="teacher", cascade="all, delete-orphan", passive_deletes=True
    )
    exams: Mapped[list[Exam]] = relationship(
        back_populates="teacher", cascade="all, delete-orphan", passive_deletes=True
    )


class Session(Base):
    __tablename__ = "sessions"

    token_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    teacher_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("teachers.teacher_id", ondelete="CASCADE"), index=True, nullable=False
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)

    teacher: Mapped[Teacher] = relationship(back_populates="sessions")


class Exam(Base):
    __tablename__ = "exams"

    exam_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    teacher_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("teachers.teacher_id", ondelete="CASCADE"), index=True, nullable=False
    )
    subject: Mapped[str] = mapped_column(String(120), nullable=False)
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    exam_date: Mapped[str] = mapped_column(String(32), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    teacher: Mapped[Teacher] = relationship(back_populates="exams")
    questions: Mapped[list[Question]] = relationship(
        back_populates="exam",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="Question.number",
    )
    students: Mapped[list[Student]] = relationship(
        back_populates="exam",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="Student.roll_no",
    )


class Question(Base):
    __tablename__ = "questions"
    __table_args__ = (UniqueConstraint("exam_id", "number", name="uq_question_exam_number"),)

    question_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    exam_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("exams.exam_id", ondelete="CASCADE"), index=True, nullable=False
    )
    number: Mapped[int] = mapped_column(Integer, nullable=False)
    text: Mapped[str] = mapped_column(Text, nullable=False)
    max_marks: Mapped[float] = mapped_column(Float, nullable=False)

    exam: Mapped[Exam] = relationship(back_populates="questions")
    rubric_points: Mapped[list[RubricPoint]] = relationship(
        back_populates="question",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="RubricPoint.point_id",
    )
    answers: Mapped[list[Answer]] = relationship(
        back_populates="question", cascade="all, delete-orphan", passive_deletes=True
    )


class RubricPoint(Base):
    __tablename__ = "rubric_points"

    point_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    question_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("questions.question_id", ondelete="CASCADE"), index=True, nullable=False
    )
    parent_point_id: Mapped[int | None] = mapped_column(
        Integer, ForeignKey("rubric_points.point_id", ondelete="SET NULL"), nullable=True
    )
    text: Mapped[str] = mapped_column(Text, nullable=False)
    marks: Mapped[float] = mapped_column(Float, nullable=False, default=1.0)
    keywords_json: Mapped[str] = mapped_column(Text, nullable=False, default="[]")
    is_distractor: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    embedding_blob: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)

    question: Mapped[Question] = relationship(back_populates="rubric_points")
    parent_point: Mapped[RubricPoint | None] = relationship(
        remote_side="RubricPoint.point_id", back_populates="child_distractors"
    )
    child_distractors: Mapped[list[RubricPoint]] = relationship(back_populates="parent_point")
    point_matches: Mapped[list[PointMatch]] = relationship(
        foreign_keys="PointMatch.point_id",
        back_populates="point",
        cascade="all, delete-orphan",
        passive_deletes=True,
    )


class Student(Base):
    __tablename__ = "students"
    __table_args__ = (UniqueConstraint("exam_id", "roll_no", name="uq_student_exam_roll"),)

    student_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    exam_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("exams.exam_id", ondelete="CASCADE"), index=True, nullable=False
    )
    roll_no: Mapped[str] = mapped_column(String(64), nullable=False)
    name: Mapped[str] = mapped_column(String(200), nullable=False)

    exam: Mapped[Exam] = relationship(back_populates="students")
    answers: Mapped[list[Answer]] = relationship(
        back_populates="student", cascade="all, delete-orphan", passive_deletes=True
    )


class Answer(Base):
    __tablename__ = "answers"
    __table_args__ = (UniqueConstraint("question_id", "student_id", name="uq_answer_question_student"),)

    answer_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    question_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("questions.question_id", ondelete="CASCADE"), index=True, nullable=False
    )
    student_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("students.student_id", ondelete="CASCADE"), index=True, nullable=False
    )
    image_path: Mapped[str] = mapped_column(String(512), nullable=False)
    raw_transcript: Mapped[str] = mapped_column(Text, nullable=False, default="")
    corrected_transcript: Mapped[str | None] = mapped_column(Text, nullable=True)
    ocr_confidence: Mapped[float] = mapped_column(Float, nullable=False, default=0.0)
    line_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    flags_json: Mapped[str] = mapped_column(Text, nullable=False, default="[]")
    proposed_mark: Mapped[float] = mapped_column(Float, nullable=False, default=0.0)
    final_mark: Mapped[float | None] = mapped_column(Float, nullable=True)
    status: Mapped[str] = mapped_column(String(32), nullable=False, default="pending_review", index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    confirmed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    question: Mapped[Question] = relationship(back_populates="answers")
    student: Mapped[Student] = relationship(back_populates="answers")
    point_matches: Mapped[list[PointMatch]] = relationship(
        back_populates="answer",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="PointMatch.match_id",
    )


class PointMatch(Base):
    __tablename__ = "point_matches"

    match_id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    answer_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("answers.answer_id", ondelete="CASCADE"), index=True, nullable=False
    )
    point_id: Mapped[int] = mapped_column(
        Integer, ForeignKey("rubric_points.point_id", ondelete="CASCADE"), index=True, nullable=False
    )
    matched_distractor_id: Mapped[int | None] = mapped_column(
        Integer, ForeignKey("rubric_points.point_id", ondelete="SET NULL"), nullable=True
    )
    matched_span: Mapped[str] = mapped_column(Text, nullable=False, default="")
    similarity: Mapped[float] = mapped_column(Float, nullable=False, default=0.0)
    awarded: Mapped[float] = mapped_column(Float, nullable=False, default=0.0)
    is_flagged: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    flag_reason: Mapped[str | None] = mapped_column(String(64), nullable=True)

    answer: Mapped[Answer] = relationship(back_populates="point_matches")
    point: Mapped[RubricPoint] = relationship(foreign_keys=[point_id], back_populates="point_matches")
    matched_distractor: Mapped[RubricPoint | None] = relationship(foreign_keys=[matched_distractor_id])
