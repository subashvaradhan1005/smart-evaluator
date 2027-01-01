#!/usr/bin/env bash
# Self-contained Android APK build script for Smart Evaluator (no Android Studio / no Emulator).
# Auto-detects Homebrew OpenJDK 17, Android Command-Line Tools SDK, and Flutter, runs static
# analysis + unit/widget tests, builds the standalone release APK, and copies it to releases/.
# Pass `--install` to automatically install & launch on a USB-connected Android phone afterwards.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOBILE_DIR="${ROOT_DIR}/mobile"
RELEASES_DIR="${ROOT_DIR}/releases"

if command -v brew >/dev/null 2>&1; then
  BREW_PREFIX="$(brew --prefix)"
else
  BREW_PREFIX="/opt/homebrew"
fi

export JAVA_HOME="${JAVA_HOME:-${BREW_PREFIX}/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
export ANDROID_HOME="${ANDROID_HOME:-${BREW_PREFIX}/share/android-commandlinetools}"
export ANDROID_SDK_ROOT="${ANDROID_HOME}"
export PATH="${BREW_PREFIX}/opt/openjdk@17/bin:${BREW_PREFIX}/bin:${ANDROID_HOME}/platform-tools:${ANDROID_HOME}/cmdline-tools/latest/bin:${PATH}"

echo "============================================================"
echo "  Smart Evaluator — Standalone Android Release APK Build"
echo "  JAVA_HOME   : ${JAVA_HOME}"
echo "  ANDROID_HOME: ${ANDROID_HOME}"
echo "  MOBILE_DIR  : ${MOBILE_DIR}"
echo "============================================================"

if ! command -v flutter >/dev/null 2>&1; then
  echo "Error: flutter not found on PATH. Run ./scripts/bootstrap_macos.sh first." >&2
  exit 1
fi

flutter config --no-analytics --android-sdk "${ANDROID_HOME}" --jdk-dir "${JAVA_HOME}" >/dev/null

cd "${MOBILE_DIR}"

echo "[1/4] Resolving Dart/Flutter packages..."
flutter pub get

echo "[2/4] Running Flutter static analyzer..."
flutter analyze --no-fatal-infos

echo "[3/4] Running 25 Flutter unit & widget tests..."
flutter test

echo "[4/4] Compiling standalone Android release APK (-Xmx2G Gradle cap)..."
LAN_IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)"
if [[ -n "${LAN_IP}" ]]; then
  flutter build apk --release --dart-define="FALLBACK_LAN_URL=http://${LAN_IP}:8000"
else
  flutter build apk --release
fi

mkdir -p "${RELEASES_DIR}"
OUT_APK="${RELEASES_DIR}/SmartEvaluator-v1.0-release.apk"
cp "${MOBILE_DIR}/build/app/outputs/flutter-apk/app-release.apk" "${OUT_APK}"

APK_SIZE="$(du -h "${OUT_APK}" | awk '{print $1}')"
echo "============================================================"
echo "  APK Build Succeeded! (${APK_SIZE})"
echo "  Gradle Output : ${MOBILE_DIR}/build/app/outputs/flutter-apk/app-release.apk"
echo "  Release Copy  : ${OUT_APK}"
echo "============================================================"

if [[ "${1:-}" == "--install" ]]; then
  "${ROOT_DIR}/scripts/install_to_phone.sh"
fi
