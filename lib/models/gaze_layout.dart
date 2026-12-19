// Layout kind stored on a gaze row.

/// String values persisted in `gazes.layout`.
class GazeLayout {
  GazeLayout._();

  /// The original 3×3 direction grid.
  static const String grid3x3 = 'grid3x3';

  /// A single column of half-square cells.
  static const String vertical = 'vertical';
}
