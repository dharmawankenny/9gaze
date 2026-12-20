# Vertical grid

Two layouts, chosen when the gaze is created. Existing rows stay
3×3. The layout cannot be switched later, because the slot keys
are not the same shape. During the first-run tour the picker is
hidden and the created gaze is a 3×3.

## grid3x3

The current grid, including compact mode and dual-primary. No
behavior change.

## vertical

One column. Default 2 cells. The user can go from 2 to 10. Each
cell is the full square width and half a square tall (the same 2:1
frame as a compact cell). Three cells are 1.5 squares tall. Ten
cells are 5 squares tall.

Add appends an empty cell at the bottom. Remove drops the last
cell, and asks before deleting its photo. The count never drops
below 2 or rises above 10.

Slot keys are `stack_0` … `stack_9`. Export filenames use
`stack_1` … `stack_10`. There is no second primary-strip file.

## Schema v6

- `gazes.layout` text, default `grid3x3`.
- `gazes.vertical_count` integer, default `2`. Ignored for a 3×3.
- Opening an older backup migrates these columns in with those
  defaults, so a missing layout is a 3×3.

## Surfaces

- Create sheet: layout choice, and a count stepper for vertical.
- Detail: 3×3 keeps Compact and Dual Primary. Vertical hides those
  toggles and shows the count stepper. The column supports pick,
  multi-fill in order, drag to rearrange, text overlays, and export.
- Home mosaic: the stack fits inside the existing 96 px tile.
- Slot editor: 2:1 frame, same as compact.
- Export width stays 1080 px. Cell height is 540. Canvas height is
  `540 * count` (5400 px at 10).
