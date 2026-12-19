#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${SERVER_DIR}"

if [[ -f ".venv/bin/activate" ]]; then
  # shellcheck disable=SC1091
  source ".venv/bin/activate"
else
  echo "Error: .venv not found in ${SERVER_DIR}. Create it with Python 3.11 and install requirements.txt." >&2
  exit 1
fi

DB_FILE="${DB_PATH:-${DATA_DIR:-${SERVER_DIR}/data}/smart_evaluator.db}"
if [[ ! -f "${DB_FILE}" ]]; then
  echo "Database not found at ${DB_FILE} — seeding demo data..."
  python scripts/seed_demo.py
fi

LAN_IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || echo "127.0.0.1")"

echo "========================================================"
echo "  Smart Evaluator API Server"
echo "  LAN URL  : http://${LAN_IP}:8000/api/v1"
echo "  Health   : http://${LAN_IP}:8000/api/v1/health"
echo "  USB hint : adb reverse tcp:8000 tcp:8000"
echo "             -> http://127.0.0.1:8000/api/v1"
echo "========================================================"

if [[ -d "${SERVER_DIR}/models_cache" ]]; then
  export HF_HOME="${HF_HOME:-${SERVER_DIR}/models_cache}"
fi
export HF_HUB_OFFLINE="${HF_HUB_OFFLINE:-1}"
export TRANSFORMERS_OFFLINE="${TRANSFORMERS_OFFLINE:-1}"

exec uvicorn app.main:app --host 0.0.0.0 --port 8000
