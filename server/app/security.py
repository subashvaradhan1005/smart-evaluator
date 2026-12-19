"""Password hashing (direct bcrypt) and persistent opaque bearer-token auth."""

from __future__ import annotations

import hashlib
import secrets
from datetime import datetime, timedelta, timezone

import bcrypt
from fastapi import Depends, HTTPException, Query, Request, status
from sqlalchemy import delete, select
from sqlalchemy.orm import Session as DBSession

from app.db import get_db
from app.models import Session as SessionModel
from app.models import Teacher, utcnow


def hash_passcode(passcode: str) -> str:
    """Hash a teacher passcode with bcrypt (12 rounds)."""
    salt = bcrypt.gensalt(rounds=12)
    return bcrypt.hashpw(passcode.encode("utf-8"), salt).decode("utf-8")


def verify_passcode(passcode: str, passcode_hash: str) -> bool:
    """Verify a plaintext passcode against its stored bcrypt hash."""
    try:
        return bcrypt.checkpw(passcode.encode("utf-8"), passcode_hash.encode("utf-8"))
    except ValueError:
        return False


def hash_token(token: str) -> str:
    """Return the SHA-256 hex digest of an opaque bearer token."""
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def ensure_utc(dt: datetime) -> datetime:
    """Normalize SQLite-returned naive datetimes to UTC."""
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def create_session_token(db: DBSession, teacher_id: int, ttl_days: int = 30) -> tuple[str, SessionModel]:
    """Create and persist a new opaque bearer session token (evicting expired tokens)."""
    now = utcnow()
    db.execute(delete(SessionModel).where(SessionModel.expires_at <= now))
    raw_token = secrets.token_urlsafe(32)
    expires_at = now + timedelta(days=ttl_days)
    session_row = SessionModel(
        token_hash=hash_token(raw_token),
        teacher_id=teacher_id,
        created_at=now,
        expires_at=expires_at,
    )
    db.add(session_row)
    db.commit()
    db.refresh(session_row)
    return raw_token, session_row


def extract_bearer_token(request: Request) -> str | None:
    """Extract token from an Authorization: Bearer <token> header."""
    auth_header = request.headers.get("Authorization")
    if not auth_header:
        return None
    parts = auth_header.strip().split(" ", 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        return None
    token = parts[1].strip()
    return token or None


def _resolve_teacher_from_token(db: DBSession, token: str | None) -> Teacher:
    if not token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing authentication token",
            headers={"WWW-Authenticate": "Bearer"},
        )
    digest = hash_token(token)
    session_row = db.execute(
        select(SessionModel).where(SessionModel.token_hash == digest)
    ).scalar_one_or_none()
    if session_row is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired session token",
            headers={"WWW-Authenticate": "Bearer"},
        )
    if ensure_utc(session_row.expires_at) <= utcnow():
        db.delete(session_row)
        db.commit()
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session expired",
            headers={"WWW-Authenticate": "Bearer"},
        )
    teacher = db.get(Teacher, session_row.teacher_id)
    if teacher is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Teacher account not found",
            headers={"WWW-Authenticate": "Bearer"},
        )
    return teacher


def get_current_teacher(request: Request, db: DBSession = Depends(get_db)) -> Teacher:
    """Authenticate teacher strictly via Authorization: Bearer <token> header."""
    token = extract_bearer_token(request)
    return _resolve_teacher_from_token(db, token)


def get_current_teacher_for_image(
    request: Request,
    token: str | None = Query(default=None),
    db: DBSession = Depends(get_db),
) -> Teacher:
    """Authenticate teacher via Bearer header or ?token= query param (for image endpoint only)."""
    bearer = extract_bearer_token(request)
    return _resolve_teacher_from_token(db, bearer or token)
