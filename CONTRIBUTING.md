# Contributing to LaiCuiBa

Thanks for taking the time. This is a from-scratch Flutter reimplementation of
BieCuiLe 1.0.6; contributions that keep the app honest about its data and close
to the original's behaviour are especially welcome.

## Setup

See the [Requirements](README.md#requirements) section of the README for the
pinned toolchain (Flutter 3.44.9 / Dart 3.12.2). Then:

```bash
flutter pub get
bash tool/sync_runtime.sh      # assemble local Node 18 / Python 3.11 runtimes
dart run tool/verify_toolchain.dart
```

The runtime sync is optional for most work — E2E tests that need Node or Python
skip themselves when the binaries are absent. Without them those source types
stay unavailable in the app as well.

## Before you open a PR

Run both checks locally and make sure they pass:

```bash
flutter analyze
flutter test
```

If you changed behaviour, add or update a test that fails without your fix.
Purely visual tweaks (colours, spacing, focus rings) don't need a new test,
but the full suite should still be green.

A few things to keep in mind:

- **No fake data.** Never add a demo catalogue or seed sample content as a
  fallback. Empty states and retry buttons are the intended behaviour.
- **Match the original.** Feature names and semantics should follow BieCuiLe
  1.0.6. Check `ARCHITECTURE.md` and the parity notes before inventing a new
  feature surface.
- **Keep docs in sync.** Update the README (and `README_zh.md`) when user-facing
  behaviour or setup steps change, and add a `CHANGELOG.md` entry for anything
  notable.

## Pull requests

Open a PR against `master` with a short description of what changed and why.
Keep the diff focused; unrelated refactors are easier to review separately.
CI runs `flutter analyze` and `flutter test` on every push and pull request.

## Reporting issues

Use GitHub Issues. Include your platform (Windows / Android, device and OS
version), the source type involved, and the exact error text or screenshot.
For source-specific problems, note whether the same source works in the
original BieCuiLe app.
