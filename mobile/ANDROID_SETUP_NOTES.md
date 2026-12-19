# Android Setup Notes (Post `flutter create --platforms=android .`)

Apply these exact edits right after bootstrapping the `android/` directory and before running `flutter build apk`.

## 1. `android/app/src/main/AndroidManifest.xml`

### Permissions (inside `<manifest>`, above `<application>`)
```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />
<uses-permission
    android:name="android.permission.READ_EXTERNAL_STORAGE"
    android:maxSdkVersion="32" />

<uses-feature
    android:name="android.hardware.camera"
    android:required="false" />
```

### Local HTTP Cleartext Traffic (attribute on `<application>`)
Required for connecting to the laptop FastAPI server over a private local Wi-Fi hotspot (`http://192.168.43.1:8000`) or USB `adb reverse` (`http://127.0.0.1:8000`):
```xml
<application
    android:label="Smart Evaluator"
    android:name="${applicationName}"
    android:icon="@mipmap/ic_launcher"
    android:usesCleartextTraffic="true">
```

### `image_cropper` UCropActivity (inside `<application>`)
Required for manual free-aspect answer cropping (`image_cropper: ^8.0.2`):
```xml
<activity
    android:name="com.yalantis.ucrop.UCropActivity"
    android:screenOrientation="portrait"
    android:theme="@style/Theme.AppCompat.Light.NoActionBar" />
```

### Queries block (optional, for `share_plus` / camera intents on Android 11+)
Ensure `<queries>` inside `<manifest>` permits `ACTION_SEND` if sharing CSV directly:
```xml
<queries>
    <intent>
        <action android:name="android.intent.action.SEND" />
        <data android:mimeType="text/csv" />
    </intent>
</queries>
```

## 2. `android/app/build.gradle` (or `build.gradle.kts`)

Ensure `minSdk` is at least `21` (recommended `21` or `23` for `flutter_secure_storage` and `image_cropper`):
```groovy
defaultConfig {
    minSdk = 21
    // ...
}
```
And for Kotlin DSL (`build.gradle.kts`):
```kotlin
defaultConfig {
    minSdk = 21
    // ...
}
```

## 3. `android/gradle.properties`

Cap Gradle daemon memory for 8 GB Apple Silicon Macs:
```properties
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
```

## 4. Testing Notes
- **USB cable (recommended for demo/reliability):**
  ```bash
  adb reverse tcp:8000 tcp:8000
  ```
  Then use the default server URL `http://127.0.0.1:8000` inside the app.
- **Local Wi-Fi hotspot:**
  Find the laptop LAN IP (e.g., `http://192.168.43.1:8000`) and enter it under **Server Settings** on the Login screen or Exams top bar.
- **APK build:**
  ```bash
  flutter pub get
  flutter analyze
  flutter test
  flutter build apk --release
  ```
