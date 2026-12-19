"""Authentication routes: login, logout, and current teacher profile."""

from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session as DBSession

from app.config import Settings
from app.db import get_db
from app.models import Session as SessionModel
from app.models import Teacher
from app.schemas import LoginRequest, LoginResponse, TeacherOut
from app.security import (
    create_session_token,
    ensure_utc,
    extract_bearer_token,
    get_current_teacher,
    hash_token,
    verify_passcode,
)

router = APIRouter(prefix="/auth", tags=["auth"])


@router.post("/login", response_model=LoginResponse)
def login(
    payload: LoginRequest,
    request: Request,
    db: DBSession = Depends(get_db),
) -> LoginResponse:
    teacher = db.execute(
        select(Teacher).where(Teacher.teacher_code == payload.teacher_code.strip())
    ).scalar_one_or_none()
    if teacher is None or not verify_passcode(payload.passcode, teacher.passcode_hash):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid teacher code or passcode",
        )

    app_settings: Settings = request.app.state.settings
    raw_token, session_row = create_session_token(
        db, teacher_id=teacher.teacher_id, ttl_days=app_settings.session_ttl_days
    )
    return LoginResponse(
        token=raw_token,
        teacher_id=teacher.teacher_id,
        teacher_code=teacher.teacher_code,
        expires_at=ensure_utc(session_row.expires_at),
    )


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
def logout(
    request: Request,
    _teacher: Teacher = Depends(get_current_teacher),
    db: DBSession = Depends(get_db),
) -> Response:
    token = extract_bearer_token(request)
    if token:
        digest = hash_token(token)
        session_row = db.execute(
            select(SessionModel).where(SessionModel.token_hash == digest)
        ).scalar_one_or_none()
        if session_row is not None:
            db.delete(session_row)
            db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/me", response_model=TeacherOut)
def get_me(teacher: Teacher = Depends(get_current_teacher)) -> TeacherOut:
    return TeacherOut.model_validate(teacher)
