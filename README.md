# LaiCuiBa

A self-maintained Flutter desktop media client, reimplemented from scratch to
stay close to BieCuiLe 1.0.6 (Windows) in look and feel while fixing the
playback defects that the original cannot escape.

> LaiCuiBa is an independent project. It shares no code with the original —
> that build is a Flutter AOT snapshot and cannot be decompiled. It uses the
> `libmpv` shipped by `media_kit_libs_video` and the OFL-licensed title typeface;
> Node / Python runtimes are assembled from matching local installations.

## Current state

The app runs on Windows (and has an Android runner). Source ingestion, the
playback chain and the settings pages are all backed by real data — there is no
demo catalogue: with no configured source the pages show an honest empty or
failure state, never sample content.

- **Sources**: catvod bundles, Python spiders, single-file TVBox `.js` sites,
  and Emby / Jellyfin mounts all resolve through their own runtimes. Adding a
  source runs a real probe; the resource page reports measured counts, not
  guesses.
- **Playback**: one `PlaybackClock` gates every seek, in-stream HLS ads are
  stripped before mpv sees them, intro/outro skipping only applies when the
  user configured it. Tracks, aspect ratio, subtitle preferences, external
  subtitles and danmaku are wired through.
- **UI**: home / resources / favourites / history / settings / detail / search,
  plus custom pages backed by real widget data sources. Settings that cannot
  be truly implemented are labelled `本版未接入` rather than shown as fake
  switches.
- **Tests**: 814 passing (`flutter test`).

Some areas remain honest gaps: Android ijk/exo/mdk kernels, WebDAV sync,
Bangumi / Douban scraping, and the download engine (the download dialog hands
real links to an external tool instead). See `ARCHITECTURE.md` for the full
module map and phase status.

## Requirements

| Component | Version | Why pinned |
| --- | --- | --- |
| Flutter | **3.44.9** | Same framework revision (`6b182d2`) as the original build |
| Dart | **3.12.2** | Shipped with Flutter 3.44.9 |
| Visual Studio 2022 + "Desktop development with C++" | 17.x | Windows runner |
| Node.js | **18.x** | Catvod / TVBox `.js` source hosts |
| Python | **3.11.x** | Python spider host |

Node and Python binaries are **not** in git — `tool/sync_runtime.sh` assembles
git-ignored portable copies from this machine's version managers (override with
`LAI_CUI_BA_NODE` / `LAI_CUI_BA_PYTHON`). Without them the corresponding source
types stay unavailable and the pages say so.

The Flutter/Dart pin lives in three places and they must agree:

- `.fvmrc` — machine-readable, picked up by FVM
- `.flutter-version` — plain text, picked up by other version managers
- `pubspec.yaml` — `environment.sdk` / `environment.flutter`

Check the active toolchain before you build:

```bash
dart run tool/verify_toolchain.dart
```

It exits non-zero and tells you what to install if anything drifts. Flutter
differences are not cosmetic here: Material 3 metrics and text layout shift
between minors, which invalidates the screenshot comparisons in `.probe/`.

## Run

```bash
flutter pub get
bash tool/sync_runtime.sh      # assemble Node 18 / Python 3.11 runtime
flutter run -d windows          # hot reload
flutter build windows --debug   # build/windows/x64/runner/Debug/LaiCuiBa.exe
flutter test                    # full suite (814 tests)
```

### Release build

`flutter build` does **not** bundle Node / Python. `RuntimePaths.resolve` and
`PyRuntimePaths.resolve` look in `<exe dir>/runtime/` first, then fall back to
`<cwd>/assets/runtime/`. `flutter run` has the project root as its cwd, so the
fallback works; a packaged app does not, so its runtime must be copied next to
the exe. The order matters — the build recreates that directory, so sync **after**
it:

```bash
flutter build windows --release   # → build/windows/x64/runner/Release/LaiCuiBa.exe
bash tool/sync_runtime.sh --release  # → Release/runtime/{node,python,pyhost}/
# zip build/windows/x64/runner/Release and you have a working distributable
```

`--release` only copies the already-assembled runtimes into Release (fast, no
pip install) and verifies Node / Python can start. Run a full
`bash tool/sync_runtime.sh` once first if `assets/runtime/` is empty. The same
steps run in `.github/workflows/release.yml` when you push a `vX.Y.Z` tag; skip
either and the app starts but every source reports unavailable.

### Android

Android has no separate runtime copy: Python 3.11 is compiled into the APK by
Chaquopy, and mpv is bundled by `media_kit`. Catvod `.js` sources still need the
user to install the original's 18.20.4 `libnode.so` (SHA256-verified per ABI)
from the 猫源 settings row; without it that one source type stays unavailable.

Releases ship two APKs, matching the original's x64 / x32 builds:

```bash
# Chaquopy needs an explicit abiFilters and AGP forbids it with splits.abi,
# so build each ABI separately rather than using --split-per-abi.
for spec in android-arm64:arm64-v8a android-arm:armeabi-v7a; do
  platform="${spec%%:*}"; abi="${spec##*:}"
  flutter build apk --release --target-platform="$platform" \
    -Pdisable-abi-filtering=true
  cp build/app/outputs/flutter-apk/app-release.apk "app-$abi.apk"
done
```

The CI job in `.github/workflows/release.yml` runs the same two builds with a
pinned CPython 3.11 passed as `LAI_CUI_BA_BUILD_PYTHON`, then attaches both APKs
to the GitHub Release.

## Layout

```
lib/
  core/       theme tokens (colors, metrics, typography)
  models/     domain models
  services/   data sources and runtimes; no demo catalogue
  ui/
    shell.dart          sidebar + top bar + page switching
    pages/              home, resources, favorites, history, settings, detail, search
    widgets/            hero banner, media card, poster art, player panels
tool/         developer scripts, runtime sync, live self-checks, release checks
windows/      Win32 runner, frameless window
android/      Android runner (phone / TV)
assets/fonts/ LcbSerif (SIL OFL 1.1)
```

Two probe directories serve different purposes:

- `.probe/` (this directory) holds screenshots captured from the running app.
- `../.probe/` holds the reverse-engineering evidence: the original's pixel
  baselines, the extracted source-file inventory, `so_strings_utf16.txt`, and
  the window automation scripts (`win.py`, `shot_win.py`, `click_at.py`).

## Docs and releases

- `ARCHITECTURE.md` — module map, reconstruction limits, phase roadmap and the
  measured parameters used to match the original.
- `CHANGELOG.md` — Keep a Changelog format; GitHub releases read the section
  whose heading matches the pushed tag.

Releases are driven by tags: pushing `vX.Y.Z` triggers
`.github/workflows/release.yml`, which checks the version and changelog, builds
the Windows x64 package and Android APK, and publishes a Release from the
matching changelog section. The maintainer pushes and tags manually; the agent
does not.
