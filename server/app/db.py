"""SQLAlchemy 2.0 database engine, session management, and SQLite pragmas."""

from __future__ import annotations

from collections.abc import Generator
from pathlib import Path

from fastapi import Request
from sqlalchemy import Engine, create_engine, event, text
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from app.config import settings


class Base(DeclarativeBase):
    """Declarative base for all ORM models."""


def _configure_sqlite_pragmas(dbapi_connection, _connection_record) -> None:
    cursor = dbapi_connection.cursor()
    try:
        cursor.execute("PRAGMA foreign_keys=ON")
        cursor.execute("PRAGMA journal_mode=WAL")
        cursor.execute("PRAGMA synchronous=NORMAL")
    finally:
        cursor.close()


def create_engine_and_session(db_path: Path | str) -> tuple[Engine, sessionmaker[Session]]:
    """Build a SQLite SQLAlchemy engine and session factory with WAL + foreign keys."""
    resolved = Path(db_path).expanduser().resolve()
    resolved.parent.mkdir(parents=True, exist_ok=True)
    db_engine = create_engine(
        f"sqlite:///{resolved}",
        connect_args={"check_same_thread": False},
        future=True,
    )
    event.listen(db_engine, "connect", _configure_sqlite_pragmas)
    factory = sessionmaker(bind=db_engine, autoflush=False, autocommit=False, expire_on_commit=False)
    return db_engine, factory


assert settings.db_path is not None
engine, SessionLocal = create_engine_and_session(settings.db_path)


def init_db(target_engine: Engine | None = None) -> None:
    """Create all database tables and ensure idempotent SQLite indexes/migrations."""
    from app import models  # noqa: F401  (register ORM metadata)

    active_engine = target_engine or engine
    Base.metadata.create_all(bind=active_engine)

    # Ensure existing SQLite databases gain unique (question_id, student_id) enforcement cleanly.
    with active_engine.begin() as conn:
        conn.execute(
            text(
                """
                DELETE FROM answers
                WHERE answer_id NOT IN (
                    SELECT MAX(answer_id)
                    FROM answers
                    GROUP BY question_id, student_id
                )
                """
            )
        )
        conn.execute(
            text(
                """
                CREATE UNIQUE INDEX IF NOT EXISTS uq_answer_question_student
                ON answers (question_id, student_id)
                """
            )
        )


def get_db(request: Request) -> Generator[Session, None, None]:
    """FastAPI dependency yielding a scoped SQLAlchemy session from app state."""
    session_factory: sessionmaker[Session] = getattr(request.app.state, "session_factory", SessionLocal)
    db = session_factory()
    try:
        yield db
    finally:
        db.close()
