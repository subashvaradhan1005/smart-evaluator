#!/usr/bin/env bash
# Runs all 71 automated backend/ML (46) + Flutter unit/widget (25) checks locally.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "[1/3] Running Backend + Offline ML Golden Tests (pytest)..."
cd "${ROOT_DIR}/server"
HF_HOME="${ROOT_DIR}/server/models_cache" HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 .venv/bin/python -m pytest -v

echo "[2/3] Running Flutter Static Analysis..."
cd "${ROOT_DIR}/mobile"
flutter analyze --no-fatal-infos

echo "[3/3] Running Flutter Unit & Widget Tests..."
flutter test

echo "All Smart Evaluator checks passed!"
