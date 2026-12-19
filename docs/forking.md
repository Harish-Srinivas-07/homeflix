# Forking HomeFlix

Follow these steps to run your own independent fork and release channel.

## 1. Updater Slug

CI automatically sets `--dart-define=UPDATE_REPO=${{ github.repository }}` and `--dart-define=UPDATE_BRANCH=${{ github.ref_name }}`.
- Your fork's CI-built APKs check **your fork's GitHub Releases**, never the upstream repo.
- Local builds without `--dart-define=UPDATE_REPO=...` disable startup update checks cleanly.
- `AboutScreen` reads `AppConfig.updateRepo` and hides the repository row when empty.

## 2. Release Keystore (Backup Warning)

Run `node scripts/setup.mjs` (or create `android/homeflix.jks` manually — see [docs/setup.md](setup.md#5-android-release-signing)).

> **CRITICAL:** Back up `android/homeflix.jks`, `storePassword`, `keyPassword`, and `keyAlias` in a password manager. Losing the keystore prevents in-place OTA updates forever — users must uninstall and lose saved pairing/settings.

Verify both files stay ignored:

```bash
git check-ignore android/homeflix.jks android/key.properties
```

## 3. Optional: Rename `applicationId`

If you want your fork installed side by side with upstream HomeFlix:

1. Change `applicationId` (and optionally `namespace`) in `android/app/build.gradle.kts`.
2. Update `AppConfig.applicationId` in `lib/core/config.dart`.
3. Update `package` / directory path of `android/app/src/main/kotlin/.../MainActivity.kt` if you rename `namespace`.
4. Update the app label in `android/app/src/main/AndroidManifest.xml` and `--dart-define=APP_NAME=...`.

## 4. Releases

- Push to `main`/`master` touching app files (pushes to `worker/**`, `docs/**`, or `**/*.md` skip APK builds).
- Bump `version:` in `pubspec.yaml` and add a matching `## x.y.z` section in `CHANGELOG.md` before pushing.
- Forks without signing secrets upload debug-signed APKs as workflow artifacts instead of failing.
