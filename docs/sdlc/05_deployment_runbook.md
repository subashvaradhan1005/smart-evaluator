# 05 — Offline Deployment & Presentation Demo Runbook

## 1. Installed Toolchain (Zero Android Studio, Zero Emulator)
- **Python 3.11.18** (`/opt/homebrew/bin/python3.11`) + venv at `server/.venv`
- **Eclipse / OpenJDK 17** (`/opt/homebrew/opt/openjdk@17`)
- **Flutter 3.50.1** (`/opt/homebrew/bin/flutter`)
- **Android Command-Line Tools** (`/opt/homebrew/share/android-commandlinetools`) with `platform-tools`, `platforms;android-35/36`, `build-tools;35.0.0/36.0.0`
- **Cached Offline ML Models:** `microsoft/trocr-base-handwritten` (MIT License, default) and `sentence-transformers/all-MiniLM-L6-v2` (Apache-2.0 License), plus `microsoft/trocr-small-handwritten` cached as an optional lightweight fallback
- **Gradle RAM cap:** `-Xmx2G` in `mobile/android/gradle.properties` (safe on 8 GB RAM)

## 2. Installing the Standalone APK on Your Android Phone (One-Time)
1. Enable **Developer Options → USB Debugging** on your Android 8+ phone.
2. Connect via USB cable and confirm:
   ```bash
   /opt/homebrew/share/android-commandlinetools/platform-tools/adb devices
   ```
3. Install the compiled APK:
   ```bash
   /opt/homebrew/share/android-commandlinetools/platform-tools/adb install -r /Users/subash/Documents/Projeccts/smart-evaluator/mobile/build/app/outputs/flutter-apk/app-release.apk
   ```
   *(You can also copy `app-release.apk` directly to the phone and tap to install.)*

## 3. Starting the 100% Offline Server (For Your Presentation Demo)
```bash
cd /Users/subash/Documents/Projeccts/smart-evaluator/server
./scripts/start_server.sh
```
The script automatically sets `HF_HUB_OFFLINE=1` & `TRANSFORMERS_OFFLINE=1`, ensures the demo SQLite DB is seeded, and prints your Mac's LAN IP (`http://<LAN-IP>:8000/api/v1`).

**Default Demo Login:**
- **Teacher Code:** `TEACHER01`
- **Passcode:** `smart1234`

**Two Offline Connection Options (Pick One):**
- **Option A — USB Cable (Most Reliable for Presentations!):**
  ```bash
  /opt/homebrew/share/android-commandlinetools/platform-tools/adb reverse tcp:8000 tcp:8000
  ```
  Keep server URL in the app set to **`http://127.0.0.1:8000`**.
- **Option B — Private Local Wi-Fi Hotspot (No USB, Mobile Data OFF):**
  Turn on your phone's Personal Hotspot (even with mobile data turned off), join it from your Mac, run `./scripts/start_server.sh`, and enter the printed `http://<Mac-IP>:8000` in **Server Settings** on the Login screen.

## 4. Recommended 3-Minute Live Demo Script
1. **Login Screen** → Show green **"Server connected"** badge → sign in (`TEACHER01` / `smart1234`).
2. **Biology — Unit Test 1 → Questions → Q1 ("Define osmosis", 3 marks)** → Show the 3 concept rubric rows + red-tagged **Distractor** (`"From high to low solute concentration"`, 0 marks).
3. **Capture Answer #1 (Correct handwritten note):** Photograph & crop → Submit → Show **`3 / 3 marks`**, each matched span + cosine similarity → tap **Accept** (1 tap!).
4. **Capture Answer #2 (Opposite direction handwritten note):** Photograph `"high to low"` answer → Show **`2 / 3 marks`** with red **Distractor Matched** badge and exact evidence explaining why `0 / 1` was given!
5. **Show Offline Queue Resilience:** Toggle Airplane Mode on phone → capture a photo → confirm it queues locally (amber badge) instead of failing → reconnect → retry evaluates automatically.
6. **Results & Export CSV:** Open **Results** → show consolidated student totals → tap **Export CSV** to share the register file!

## 5. Switching to Lightweight `trocr-small-handwritten` (Optional Low-RAM Fallback)
`microsoft/trocr-base-handwritten` is now the default offline OCR model on Apple Silicon Metal (`mps`). If running on a very low-memory CPU-only machine, you can switch to the smaller cached model anytime with:
```bash
TROCR_MODEL=microsoft/trocr-small-handwritten ./scripts/start_server.sh
```
