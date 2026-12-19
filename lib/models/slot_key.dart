// SlotKey enum and helpers for mapping gaze-direction slots to
// the existing GazeDirection rendering enum.
//
// Each value corresponds to one cell in the 3x3 gaze grid, plus
// the optional tenth slot used when isDoublePrimary is enabled.
// The string representation is what gets persisted in the DB.

import 'package:kensa_9gaze/widgets/animated_gaze_face.dart';

/// Identifies one of the ten possible gaze-direction image slots.
///
/// Nine slots map 1:1 to [GazeDirection] values. The tenth slot,
/// [primarySecondary], shares the centre cell with [primary] when
/// [Gaze.isDoublePrimary] is true and maps to [GazeDirection.primary]
/// for rendering purposes.
enum SlotKey {
  dextroelevation,
  elevation,
  levoelevation,
  dextroversion,
  primary,
  levoversion,
  dextrodepression,
  depression,
  levodepression,

  /// Optional second image for the centre cell, active only when
  /// the parent gaze has [Gaze.isDoublePrimary] set to true.
  primarySecondary,

  /// Vertical-stack cells, top to bottom. Only used when the gaze
  /// layout is `vertical`. Index 0 is the top cell.
  stack_0,
  stack_1,
  stack_2,
  stack_3,
  stack_4,
  stack_5,
  stack_6,
  stack_7,
  stack_8,
  stack_9,
}

/// Maps each [SlotKey] to its corresponding [GazeDirection] for
/// rendering the gaze-face overlay icon and export grid.
///
/// [SlotKey.primarySecondary] maps to [GazeDirection.primary] since
/// both halves of the dual-primary cell show a centre gaze.
const Map<SlotKey, GazeDirection> kSlotKeyToDirection = {
  SlotKey.dextroelevation: GazeDirection.dextroelevation,
  SlotKey.elevation: GazeDirection.elevation,
  SlotKey.levoelevation: GazeDirection.levoelevation,
  SlotKey.dextroversion: GazeDirection.dextroversion,
  SlotKey.primary: GazeDirection.primary,
  SlotKey.levoversion: GazeDirection.levoversion,
  SlotKey.dextrodepression: GazeDirection.dextrodepression,
  SlotKey.depression: GazeDirection.depression,
  SlotKey.levodepression: GazeDirection.levodepression,
  SlotKey.primarySecondary: GazeDirection.primary,
  SlotKey.stack_0: GazeDirection.primary,
  SlotKey.stack_1: GazeDirection.primary,
  SlotKey.stack_2: GazeDirection.primary,
  SlotKey.stack_3: GazeDirection.primary,
  SlotKey.stack_4: GazeDirection.primary,
  SlotKey.stack_5: GazeDirection.primary,
  SlotKey.stack_6: GazeDirection.primary,
  SlotKey.stack_7: GazeDirection.primary,
  SlotKey.stack_8: GazeDirection.primary,
  SlotKey.stack_9: GazeDirection.primary,
};

/// Top-to-bottom order of a vertical stack. Index 0 is the top.
const List<SlotKey> kVerticalSlotOrder = [
  SlotKey.stack_0,
  SlotKey.stack_1,
  SlotKey.stack_2,
  SlotKey.stack_3,
  SlotKey.stack_4,
  SlotKey.stack_5,
  SlotKey.stack_6,
  SlotKey.stack_7,
  SlotKey.stack_8,
  SlotKey.stack_9,
];

/// Minimum and maximum cell counts for a vertical gaze.
const int kVerticalSlotMin = 2;
const int kVerticalSlotMax = 10;

/// Slot key for vertical cell [index], where 0 is the top.
SlotKey verticalSlotAt(int index) => kVerticalSlotOrder[index];

/// Index of a vertical slot, or null when [key] is a 3×3 cell.
int? verticalSlotIndex(SlotKey key) {
  final index = kVerticalSlotOrder.indexOf(key);
  return index < 0 ? null : index;
}

/// The canonical reading-order sequence of the nine grid cells.
///
/// Row-major order: top-left → top-center → top-right, then
/// middle row, then bottom row. [primarySecondary] is excluded
/// because it shares its grid position with [primary].
const List<SlotKey> kGridSlotOrder = [
  SlotKey.dextroelevation,
  SlotKey.elevation,
  SlotKey.levoelevation,
  SlotKey.dextroversion,
  SlotKey.primary,
  SlotKey.levoversion,
  SlotKey.dextrodepression,
  SlotKey.depression,
  SlotKey.levodepression,
];

/// Human-readable label for each slot, shown beneath the icon in
/// the gaze direction grid.
const Map<SlotKey, String> kSlotKeyLabel = {
  SlotKey.dextroelevation: 'Top-left',
  SlotKey.elevation: 'Top-center',
  SlotKey.levoelevation: 'Top-right',
  SlotKey.dextroversion: 'Center-left',
  SlotKey.primary: 'Center',
  SlotKey.levoversion: 'Center-right',
  SlotKey.dextrodepression: 'Bottom-left',
  SlotKey.depression: 'Bottom-center',
  SlotKey.levodepression: 'Bottom-right',
  SlotKey.primarySecondary: 'Center 2',
  SlotKey.stack_0: '1',
  SlotKey.stack_1: '2',
  SlotKey.stack_2: '3',
  SlotKey.stack_3: '4',
  SlotKey.stack_4: '5',
  SlotKey.stack_5: '6',
  SlotKey.stack_6: '7',
  SlotKey.stack_7: '8',
  SlotKey.stack_8: '9',
  SlotKey.stack_9: '10',
};

/// Snake_case suffix for exported single-slot filenames (e.g.
/// `_top_right`, `_center_secondary`).
const Map<SlotKey, String> kSlotKeyExportSlug = {
  SlotKey.dextroelevation: 'top_left',
  SlotKey.elevation: 'top_center',
  SlotKey.levoelevation: 'top_right',
  SlotKey.dextroversion: 'center_left',
  SlotKey.primary: 'center',
  SlotKey.levoversion: 'center_right',
  SlotKey.dextrodepression: 'bottom_left',
  SlotKey.depression: 'bottom_center',
  SlotKey.levodepression: 'bottom_right',
  SlotKey.primarySecondary: 'center_secondary',
  SlotKey.stack_0: 'stack_1',
  SlotKey.stack_1: 'stack_2',
  SlotKey.stack_2: 'stack_3',
  SlotKey.stack_3: 'stack_4',
  SlotKey.stack_4: 'stack_5',
  SlotKey.stack_5: 'stack_6',
  SlotKey.stack_6: 'stack_7',
  SlotKey.stack_7: 'stack_8',
  SlotKey.stack_8: 'stack_9',
  SlotKey.stack_9: 'stack_10',
};
