# Android Build, SDK & Device Deployment Guide (`mobile/`)

Complete reference for compiling, testing, installing, and troubleshooting the **Smart Evaluator** Flutter Android application on an **8 GB Apple Silicon / Intel Mac** with **zero Android Studio GUI** and **zero Android Emulator**.

---

## 1. Installed CLI Toolchain & Environment Variables

All Android build tools are installed via Homebrew (`./scripts/bootstrap_macos.sh`):

| Component | Path (Apple Silicon `/opt/homebrew`) | Version / Notes |
| :--- | :--- | :--- |
| **OpenJDK 17 (`JAVA_HOME`)** | `/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home` | Required by Gradle & Kotlin JVM 17 |
| **Android CLI SDK (`ANDROID_HOME`)** | `/opt/homebrew/share/android-commandlinetools` | `platform-tools` (`adb`), `platforms;android-34/35/36`, `build-tools;35.0.0/36.0.0`, `cmake;3.22.1` |
| **Flutter SDK** | `/opt/homebrew/bin/flutter` | Flutter `3.50.1` (Dart 3) |
| **ADB Binary** | `/opt/homebrew/share/android-commandlinetools/platform-tools/adb` | USB install + `adb reverse tcp:8000 tcp:8000` |

If building manually in a fresh shell where environment variables are not exported in `~/.zshrc`:
```bash
export BREW_PREFIX="$(brew --prefix)"
export JAVA_HOME="${BREW_PREFIX}/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
export ANDROID_HOME="${BREW_PREFIX}/share/android-commandlinetools"
export ANDROID_SDK_ROOT="${ANDROID_HOME}"
export PATH="${BREW_PREFIX}/opt/openjdk@17/bin:${BREW_PREFIX}/bin:${ANDROID_HOME}/platform-tools:${PATH}"
```
*(Or simply run **`./scripts/build_android_apk.sh`**, which configures all paths automatically!)*

---

## 2. One-Command Android APK Build & Phone Install

### Build Standalone Release APK (Runs `pub get` → `analyze` → `test` → `build apk --release`)
```bash
# Build release APK -> copies to releases/SmartEvaluator-v1.0-release.apk
/Users/subash/Documents/Projeccts/smart-evaluator/scripts/build_android_apk.sh

# Build AND immediately install + open USB tunnel + launch on connected phone:
/Users/subash/Documents/Projeccts/smart-evaluator/scripts/build_android_apk.sh --install
```

### Install Existing Built APK & Open USB Port Tunnel Without Rebuilding
```bash
/Users/subash/Documents/Projeccts/smart-evaluator/scripts/install_to_phone.sh
```

### Upload Updated APK to GitHub Releases (`v1.0.0`)
```bash
cd /Users/subash/Documents/Projeccts/smart-evaluator
gh release upload v1.0.0 releases/SmartEvaluator-v1.0-release.apk --clobber
```

---

## 3. Key Android Project Configuration Files

### A. `android/gradle.properties` (8 GB Mac Memory Guard)
Caps Gradle daemon heap at `2 GB` so APK compilation runs smoothly on 8 GB RAM Macs without swap thrashing:
```properties
org.gradle.jvmargs=-Xmx2G -XX:MaxMetaspaceSize=1G -XX:ReservedCodeCacheSize=256m -XX:+HeapDumpOnOutOfMemoryError -Dfile.encoding=UTF-8
android.useAndroidX=true
```
> **Tip on 8 GB RAM:** When running `flutter build apk --release`, let Gradle finish (~30 s) before starting heavy concurrent tasks, or keep only the single Uvicorn server process running.

### B. `android/app/build.gradle.kts`
- **Application ID / Namespace:** `com.smartevaluator.smart_evaluator`
- **Java / Kotlin Target:** `JavaVersion.VERSION_17` / `JvmTarget.JVM_17`
- **SDK Levels:** `minSdk = 21` (Android 5.0+), `targetSdk` / `compileSdk` = Flutter latest (Android 15 / API 35+ edge-to-edge safe)
- **Release Signing:** Uses `signingConfigs.getByName("debug")` out-of-the-box so standalone `app-release.apk` installs directly via `adb install -r` or file transfer without requiring a separate private keystore file.

### C. `android/app/src/main/AndroidManifest.xml`
- **Permissions:** `INTERNET`, `CAMERA`, `READ_MEDIA_IMAGES` (Android 13+), `READ_EXTERNAL_STORAGE` (`maxSdkVersion="32"`), optional `android.hardware.camera` (`required="false"`).
- **Local Offline HTTP Cleartext (`android:usesCleartextTraffic="true"`):** Enables offline communication with the local FastAPI server over USB (`http://127.0.0.1:8000`) or a private Wi-Fi hotspot (`http://<Mac-LAN-IP>:8000`).
- **CSV Share Intent `<queries>`:** Declares `android.intent.action.SEND` (`text/csv`) for Android 11+ package visibility when exporting marksheets via `share_plus`.
- **Native Flutter Cropping (`AnswerCropperScreen`):** Photo rotation (`-90°/+90°`), fine-angle straightening (`-30°..+30°`), pinch-to-zoom scaling (`1.0×–6.0×`), and free-aspect cropping are rendered 100% natively in Dart/Impeller (`lib/screens/answer_cropper_screen.dart`), avoiding Android 15 `UCropActivity` edge-to-edge status-bar overlap and 90° aspect-clipping bugs.

---

## 4. Connecting Phone to Local Offline Server

1. **USB Cable Mode (Recommended — Zero Wi-Fi Needed):**
   ```bash
   adb devices -l
   adb reverse tcp:8000 tcp:8000
   ```
   Set Server URL in the app to **`http://127.0.0.1:8000`**.
   *(Note: If the USB cable is unplugged and replugged, re-run `adb reverse tcp:8000 tcp:8000` or `./scripts/install_to_phone.sh`.)*

2. **Wireless Personal Hotspot Mode (Mobile Data OFF):**
   - Enable Personal Hotspot on the Android phone (mobile data can remain OFF) and connect the Mac to that hotspot.
   - Run `cd server && ./scripts/start_server.sh` and note the printed `http://<Mac-LAN-IP>:8000`.
   - Enter `http://<Mac-LAN-IP>:8000` under **Server Settings** on the app's Login screen.
