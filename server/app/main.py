"""FastAPI application factory for the Smart Evaluator backend."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware

from app.config import Settings, load_settings
from app.db import create_engine_and_session, init_db
from app.routers import answers, auth, exams, rubrics
from app.schemas import HealthResponse
from app.services.evaluator import Embedder, MiniLMEmbedder
from app.services.ocr import OCRService, TrOCROCRService, select_torch_device

logger = logging.getLogger(__name__)


def create_app(
    app_settings: Settings | None = None,
    ocr_service: OCRService | None = None,
    embedder: Embedder | None = None,
) -> FastAPI:
    """Create and configure a FastAPI app instance with optional dependency overrides."""
    resolved_settings = app_settings or load_settings()
    resolved_settings.ensure_dirs()
    assert resolved_settings.db_path is not None

    db_engine, session_factory = create_engine_and_session(resolved_settings.db_path)
    init_db(db_engine)

    resolved_ocr: OCRService = ocr_service or TrOCROCRService(model_name=resolved_settings.trocr_model)
    resolved_embedder: Embedder = embedder or MiniLMEmbedder(model_name=resolved_settings.embedder_model)

    @asynccontextmanager
    async def lifespan(application: FastAPI):
        init_db(application.state.engine)
        if not resolved_settings.skip_model_load and not resolved_settings.lazy_load_models:
            try:
                if not application.state.ocr_service.is_loaded:
                    logger.info("Loading OCR model: %s", application.state.ocr_service.model_name)
                    application.state.ocr_service.load()
            except Exception:
                logger.exception("Failed to preload OCR model")
            try:
                if not application.state.embedder.is_loaded:
                    logger.info("Loading embedder model: %s", application.state.embedder.model_name)
                    application.state.embedder.load()
            except Exception:
                logger.exception("Failed to preload embedder model")
        yield
        application.state.engine.dispose()

    application = FastAPI(
        title="Smart Evaluator API",
        version="1.0.0",
        description="Local-first handwritten answer evaluation backend (OpenCV + TrOCR + MiniLM).",
        lifespan=lifespan,
    )

    application.state.settings = resolved_settings
    application.state.engine = db_engine
    application.state.session_factory = session_factory
    application.state.ocr_service = resolved_ocr
    application.state.embedder = resolved_embedder

    application.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @application.get("/api/v1/health", response_model=HealthResponse, tags=["health"])
    def health(request: Request) -> HealthResponse:
        active_ocr: OCRService = request.app.state.ocr_service
        active_embedder: Embedder = request.app.state.embedder
        device = getattr(active_ocr, "device", None) or select_torch_device()
        return HealthResponse(
            status="ok",
            ocr_model=active_ocr.model_name,
            ocr_loaded=bool(active_ocr.is_loaded),
            embedder_model=active_embedder.model_name,
            embedder_loaded=bool(active_embedder.is_loaded),
            device=device,
        )

    application.include_router(auth.router, prefix="/api/v1")
    application.include_router(exams.router, prefix="/api/v1")
    application.include_router(rubrics.router, prefix="/api/v1")
    application.include_router(answers.router, prefix="/api/v1")

    return application


app = create_app()
