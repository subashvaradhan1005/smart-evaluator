---
description: Workspace rules for Smart Evaluator — GitHub auto-push, self-containment, and 8 GB Mac build constraints.
---

# Smart Evaluator — Agent Workspace Rules

1. **GitHub Auto-Publish (`origin/main`):**
   - Canonical remote: `https://github.com/subashvaradhan1005/smart-evaluator.git` (authenticated via `gh`).
   - Whenever a commit or finalized sequence of commits is made inside `smart-evaluator/`, **always publish immediately** with `git push origin main` after tests/checks pass.
   - Never force-push (`--force`) to `main` unless explicitly requested by the user.

2. **Self-Contained Project Boundary & Binary Hygiene:**
   - Keep all Smart Evaluator code, scripts, SDLC docs, presentation files, and local runtime caches inside `/Users/subash/Documents/Projeccts/smart-evaluator/`.
   - Never commit files `> 100 MB` (such as `server/.venv/`, `server/models_cache/`, `server/data/`, `mobile/build/`, or `*.apk`) to Git history; use `scripts/bootstrap_macos.sh` for reproducible setup and GitHub Releases (`gh release`) for APK binaries.

3. **8 GB Apple Silicon Mac Constraints:**
   - Do **not** launch Android Studio GUI or an Android Emulator; use standalone `/opt/homebrew/share/android-commandlinetools` (`adb`), `/opt/homebrew/opt/openjdk@17`, and `/opt/homebrew/bin/flutter` with a physical USB/Wi-Fi Android device.
   - Keep Gradle memory capped (`-Xmx2G` in `mobile/android/gradle.properties`) and run local ML inference offline (`HF_HUB_OFFLINE=1`, `TRANSFORMERS_OFFLINE=1`, `HF_HOME=server/models_cache`).

4. **Operational Runbook & Handoff Context:**
   - Read `docs/sdlc/06_handoff_context.md`, `docs/sdlc/05_deployment_runbook.md`, `mobile/ANDROID_SETUP_NOTES.md`, and `README.md` at the start of new sessions for complete architecture state and 1-command server (`server/scripts/start_server.sh`), Android APK build (`scripts/build_android_apk.sh`), phone install (`scripts/install_to_phone.sh`), test (`scripts/run_all_checks.sh`), and GitHub release steps.
