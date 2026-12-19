# 1.4.0 Performance and vertical grid

Status: implemented. Profile numbers still need a physical phone.

9Gaze 1.4.0 makes a large library scroll smoothly on a mid-range
phone, and adds a vertical stack layout beside the existing 3×3 grid.

## Device target

Galaxy A55-class: mid GPU, 6–8 GB RAM. Measure on a physical phone
in profile mode. An emulator and a debug build are not the number
we compare.

## Scope

- One slot query for the home list, no disk work in `build`, and
  decode images to the size on screen.
- Thumbnails from a single decode, off the UI isolate. Backfill
  yields. Multi-pick face detect uses fast mode.
- Reposition previews paint the 192 px thumb. A pinch does not
  rebuild the whole detail screen.
- New gazes choose `grid3x3` (unchanged, including compact and
  dual-primary) or `vertical` (2–10 half-square cells, default 2).
  Layout is fixed at creation. The first-run tour still creates a
  3×3.

## Out of this release

- A single precomposed collage image per gaze.
- Caching `GoogleFonts` text styles.
- Changing Impeller or the image-cache byte limit without a trace.

## Read next

- [performance.md](performance.md) — why the list lags, and how to
  measure before and after.
- [vertical-grid.md](vertical-grid.md) — layout rules and schema.
- [decisions.md](decisions.md) — dated choices.
