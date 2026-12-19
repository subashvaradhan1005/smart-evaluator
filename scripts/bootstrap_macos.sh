#!/usr/bin/env bash
# One-command full setup for Smart Evaluator after cloning from GitHub on macOS.
# Installs Python 3.11, OpenJDK 17, Flutter, Android CLI SDK (no Android Studio / no Emulator),
# sets up server/.venv, pre-caches TrOCR + MiniLM offline models inside server/models_cache/,
# seeds the demo SQLite database, runs tests, and compiles the standalone Android release APK.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_DIR="${ROOT_DIR}/server"
MOBILE_DIR="${ROOT_DIR}/mobile"
RELEASES_DIR="${ROOT_DIR}/releases"

echo "============================================================"
echo "  Smart Evaluator — Full macOS Bootstrap Setup"
echo "  Project Root: ${ROOT_DIR}"
echo "============================================================"

if ! command -v brew >/dev/null 2>&1; then
  echo "Error: Homebrew is required on macOS. Install from https://brew.sh first." >&2
  exit 1
fi

echo "[1/7] Installing Homebrew formulae & casks (Python 3.11, OpenJDK 17, Flutter, Android CLI Tools)..."
brew list python@3.11 >/dev/null 2>&1 || brew install python@3.11
brew list openjdk@17 >/dev/null 2>&1 || brew install openjdk@17
brew list --cask flutter >/dev/null 2>&1 || brew install --cask flutter
brew list --cask android-commandlinetools >/dev/null 2>&1 || brew install --cask android-commandlinetools

BREW_PREFIX="$(brew --prefix)"
export JAVA_HOME="${BREW_PREFIX}/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
export ANDROID_HOME="${BREW_PREFIX}/share/android-commandlinetools"
export PATH="${BREW_PREFIX}/opt/openjdk@17/bin:${BREW_PREFIX}/bin:${ANDROID_HOME}/platform-tools:${PATH}"

echo "[2/7] Accepting Android SDK licenses & installing SDK platforms/build-tools..."
yes | sdkmanager --sdk_root="${ANDROID_HOME}" --licenses >/dev/null || true
sdkmanager --sdk_root="${ANDROID_HOME}" \
  "platform-tools" \
  "platforms;android-34" \
  "platforms;android-35" \
  "platforms;android-36" \
  "build-tools;35.0.0" \
  "build-tools;36.0.0" \
  "cmake;3.22.1"

echo "[3/7] Creating Python 3.11 virtual environment & installing backend/ML dependencies..."
cd "${SERVER_DIR}"
if [[ ! -d ".venv" ]]; then
  "${BREW_PREFIX}/bin/python3.11" -m venv .venv
fi
.venv/bin/pip install --upgrade pip
.venv/bin/pip install -r requirements.txt

echo "[4/7] Downloading & caching offline AI models (TrOCR + all-MiniLM-L6-v2) into server/models_cache/..."
export HF_HOME="${SERVER_DIR}/models_cache"
.venv/bin/python scripts/download_models.py

echo "[5/7] Seeding demo SQLite database (TEACHER01 / smart1234 + Osmosis & Newton demos)..."
HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 .venv/bin/python scripts/seed_demo.py

echo "[6/7] Running automated backend test suite..."
.venv/bin/python -m pytest -v

echo "[7/7] Configuring Flutter & building standalone release APK..."
flutter config --no-analytics --android-sdk "${ANDROID_HOME}" --jdk-dir "${JAVA_HOME}"
cd "${MOBILE_DIR}"
flutter pub get
flutter test
flutter build apk --release

mkdir -p "${RELEASES_DIR}"
cp "${MOBILE_DIR}/build/app/outputs/flutter-apk/app-release.apk" "${RELEASES_DIR}/SmartEvaluator-v1.0-release.apk"

echo "============================================================"
echo "  Setup Complete!"
echo "  Release APK : ${RELEASES_DIR}/SmartEvaluator-v1.0-release.apk"
echo "  Start Server: cd ${SERVER_DIR} && ./scripts/start_server.sh"
echo "  Install App : ${ROOT_DIR}/scripts/install_to_phone.sh"
echo "============================================================"
