# Performance

## Why a large library lags

Each home row used to open its own Drift watch of that gaze's slots.
Scrolling a long list created and destroyed those watches. Every
thumbnail cell also called `getApplicationDocumentsDirectory` and
`File.existsSync` inside `build`, including on each search keystroke.

When a 32 px or 192 px thumb was missing, the cell decoded the full
camera JPEG with no `targetWidth`. Reposition mode always took that
path. Saving a slot decoded the same JPEG three times on the UI
isolate (300, 192, and 32). Startup backfill did that for every
legacy slot before the user could scroll. Multi-pick face detect
used accurate mode plus contours.

Export already preferred the 300 px thumb. The slow path was the
full-resolution fallback.

## What shipped

- One `watchAll` for slots, grouped by gaze id in memory.
- Documents directory cached once. Thumbnail paths are built
  synchronously. `Image.file` uses `errorBuilder`, `cacheWidth`,
  and `cacheHeight`. No `existsSync` in the list build.
- `GazeSlotImage` decodes with `targetWidth`. The painter uses the
  decoded bitmap's size so a downsample stays aligned.
- One decode produces all three thumbs inside `compute`, using the
  `image` package. Backfill runs after the first frame, a few slots
  at a time.
- Multi-pick can call `FaceAligner.detectEyes(path, fast: true)`.
  A single replace stays on accurate mode.
- Reposition paints the 192 px thumb. The parent detail screen is
  notified when the gesture ends, not on every pointer move.

## How to measure

Do not use `adb shell dumpsys gfxinfo`. Flutter draws to its own
surface, so gfxinfo often reports no frames
(flutter/flutter#91406). Android Studio's profiler is for one
look, not the diff.

```bash
flutter devices
flutter drive \
  --driver=test_driver/perf_driver.dart \
  --target=integration_test/scroll_perf_test.dart \
  --profile \
  -d <deviceId>
```

Add `--no-dds` if the host cannot connect to the device VM service.

The test writes `build/scroll_summary.json` (frame count, average /
p90 / p99 / worst build and raster, missed budgets, GC counts).
Compare two runs:

```bash
dart run tool/perf_diff.dart \
  build/scroll_summary_before.json \
  build/scroll_summary.json
```

The test deletes gazes named `Perf NN` and inserts 50 gazes with
nine filled slots each. Other gazes are left in place. For a
comparable baseline, use a phone whose library has no other gazes.
Running this replaces those `Perf` rows and their photos.

Success on an A55-class phone: scroll p90 build and raster under
16 ms, and the worst frame not piled up past 32 ms.

`traceAction` plus a timeline file is the optional deep trace
(`chrome://tracing` or ui.perfetto.dev) when a summary gets worse.

## Before and after

No frame-time JSON was recorded for 1.4.0. On 2026-12-09 the host
saw only macOS and Chrome (`flutter devices`). No physical Android
phone was attached, so neither the pre-change baseline nor the
1.4.0 profile scroll was run. Do not treat an emulator or a debug
build as that comparison.

When a phone is connected, save the first profile summary, then
run the same command on this tree and diff them:

```bash
dart run tool/perf_diff.dart \
  build/scroll_summary_before.json \
  build/scroll_summary.json
```

Paste both summaries here. The manual pass (existing 3×3 with
compact, dual-primary, and export; a 2-cell vertical gaze; a
10-cell vertical gaze with add, remove, and export; the tour still
creating a 3×3) is the same device session.

What did run on the host: `flutter test test/widget_test.dart`
passed, and `dart analyze` reported no errors. Version in
`pubspec.yaml` is `1.4.0+5`.
