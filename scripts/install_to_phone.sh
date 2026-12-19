#!/usr/bin/env bash
# Installs Smart Evaluator APK onto a USB-connected Android phone, forwards port 8000,
# pushes demo sample images into Gallery, and launches the app.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APK_RELEASE="${ROOT_DIR}/releases/SmartEvaluator-v1.0-release.apk"
APK_BUILD="${ROOT_DIR}/mobile/build/app/outputs/flutter-apk/app-release.apk"

if [[ -f "${APK_BUILD}" ]]; then
  APK_PATH="${APK_BUILD}"
elif [[ -f "${APK_RELEASE}" ]]; then
  APK_PATH="${APK_RELEASE}"
else
  echo "Error: Release APK not found. Run 'cd mobile && flutter build apk --release' first." >&2
  exit 1
fi

ADB_BIN="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}/platform-tools/adb"
if ! command -v "${ADB_BIN}" >/dev/null 2>&1; then
  ADB_BIN="$(command -v adb || true)"
fi
if [[ -z "${ADB_BIN}" ]]; then
  echo "Error: adb not found. Run ./scripts/bootstrap_macos.sh first." >&2
  exit 1
fi

echo "Checking connected Android devices..."
"${ADB_BIN}" devices -l

echo "Installing ${APK_PATH}..."
"${ADB_BIN}" install -r "${APK_PATH}"

echo "Setting up USB port tunnel (phone 127.0.0.1:8000 -> Mac localhost:8000)..."
"${ADB_BIN}" reverse tcp:8000 tcp:8000

echo "Pushing sample test answer images to phone Gallery (/sdcard/Pictures/SmartEvaluator/)..."
"${ADB_BIN}" shell mkdir -p /sdcard/Pictures/SmartEvaluator
for img in "${ROOT_DIR}"/server/demo_samples/*.png; do
  if [[ -f "${img}" ]]; then
    fname="$(basename "${img}")"
    "${ADB_BIN}" push "${img}" "/sdcard/Pictures/SmartEvaluator/${fname}"
    "${ADB_BIN}" shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE \
      -d "file:///sdcard/Pictures/SmartEvaluator/${fname}" >/dev/null || true
  fi
done

echo "Launching Smart Evaluator on phone..."
"${ADB_BIN}" shell am start -n com.smartevaluator.smart_evaluator/.MainActivity
echo "Done! Default login: TEACHER01 / smart1234"
