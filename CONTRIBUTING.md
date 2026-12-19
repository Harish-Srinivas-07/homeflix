# Contributing

Thanks for helping improve HomeFlix!

## Local Checks

Run all checks before opening a PR:

```bash
# Flutter app
flutter pub get
flutter analyze
flutter test

# Cloudflare Worker
npm --prefix worker ci
npm --prefix worker run typecheck
npm --prefix worker test

# Setup script tests
node --test scripts
```

## Guidelines

- Keep PRs focused and preserve existing TV D-pad focus and mobile touch behaviour.
- Never commit secrets (`worker/.dev.vars`, `worker/wrangler.local.jsonc`, `android/key.properties`, `android/*.jks`, signed URLs, or real account IDs).
- Update `CHANGELOG.md` and `pubspec.yaml` only in release commits.
- Prefer passing build config through `--dart-define` / `env:` rather than hardcoding URLs or tokens.
- Keep third-party GitHub Actions pinned to full commit SHAs (updated via Dependabot).
- For forks, see [docs/forking.md](docs/forking.md).
