# Decisions

## 2026-12-09

- Layout is chosen at creation and is not switched afterwards.
- The home-list thumbnail for a vertical stack stays inside the
  existing 96 px tile. Detail and export use the real half-square
  geometry.
- Reposition paints the 192 px thumb, not the camera original.
- Before/after numbers come from `flutter drive --profile`
  (`watchPerformance`), not from `dumpsys gfxinfo`.
- A pinch updates the cell locally. The detail screen hears about
  the edit when the gesture ends.
- Multi-pick face detect uses fast mode. A single slot replace
  stays on accurate mode.
- The perf harness only deletes gazes named `Perf NN`, so a phone
  that already has a library is not wiped.
