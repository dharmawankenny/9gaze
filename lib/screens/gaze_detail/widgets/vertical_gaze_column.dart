// Vertical stack of half-square gaze cells.
//
// Each cell is the full column width and half a square tall.
// Tap an empty cell to import one or more photos. Tap a filled
// cell to open the slot editor. Rearrange mode drags photos
// between cells, including empty ones, and Save writes the
// order. Reposition mode pinches the source photo. With three
// or more cells, a left swipe asks before deleting that cell.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/app_database.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/models/slot_key.dart';
import 'package:kensa_9gaze/models/slot_key_localized_label.dart';
import 'package:kensa_9gaze/repositories/gaze_slots_repository.dart';
import 'package:kensa_9gaze/screens/gaze_detail/widgets/gaze_direction_grid.dart';
import 'package:kensa_9gaze/screens/slot_editor/slot_editor_screen.dart';
import 'package:kensa_9gaze/services/face_aligner.dart';
import 'package:kensa_9gaze/services/image_storage.dart';
import 'package:kensa_9gaze/services/thumbnail_renderer.dart';
import 'package:kensa_9gaze/utils/undo_redo_stack.dart';
import 'package:kensa_9gaze/widgets/animated_gaze_face.dart';
import 'package:kensa_9gaze/widgets/gaze_slot_image.dart';

/// Column of [verticalCount] half-square photo slots.
class VerticalGazeColumn extends StatefulWidget {
  const VerticalGazeColumn({
    super.key,
    required this.gazeId,
    required this.gazeExportName,
    required this.verticalCount,
    this.isEditMode = false,
    this.isRepositionMode = false,
    this.isCellTapEnabled = true,
    this.onPendingRepositionChanged,
    this.onSaveReposition,
    this.onCommitRepositionBound,
    this.onSaveEdits,
    this.onPendingReorderChanged,
    this.onCommitEditsBound,
    this.onUndoRearrangeBound,
    this.onRedoRearrangeBound,
    this.onRearrangeUndoRedoChanged,
    this.onDeleteSlot,
    this.actionsEnabled = true,
    this.overlayBuilder,
  });

  final int gazeId;
  final String gazeExportName;
  final int verticalCount;
  final bool isEditMode;
  final bool isRepositionMode;
  final bool isCellTapEnabled;
  final ValueChanged<Map<int, SlotTransformPatch>>? onPendingRepositionChanged;
  final ValueChanged<Map<int, SlotTransformPatch>>? onSaveReposition;
  final void Function(VoidCallback fn)? onCommitRepositionBound;
  final void Function(Map<int, String> changes)? onSaveEdits;
  final void Function(Map<int, String> changes)? onPendingReorderChanged;
  final void Function(VoidCallback fn)? onCommitEditsBound;
  final void Function(VoidCallback fn)? onUndoRearrangeBound;
  final void Function(VoidCallback fn)? onRedoRearrangeBound;
  final void Function(bool canUndo, bool canRedo)? onRearrangeUndoRedoChanged;

  /// Removes the cell at this index after the swipe is confirmed.
  final void Function(int index)? onDeleteSlot;

  /// False while a slot is being added or removed, so a second
  /// swipe cannot start on a stale index.
  final bool actionsEnabled;
  final Widget Function(double width, double height)? overlayBuilder;

  @override
  State<VerticalGazeColumn> createState() => _VerticalGazeColumnState();
}

class _VerticalGazeColumnState extends State<VerticalGazeColumn> {
  final _slotsRepo = GazeSlotsRepository(appDatabase);
  late Stream<List<GazeSlot>> _stream;
  final _picking = <SlotKey>{};
  final Map<int, SlotTransformPatch> _patches = {};

  /// In-memory order while rearrange mode is open. Null until the
  /// first database snapshot arrives.
  Map<SlotKey, GazeSlot?>? _pendingSlotMap;
  SlotKey? _dragOverKey;
  final UndoRedoStack<Map<SlotKey, GazeSlot?>> _rearrangeHistory =
      UndoRedoStack();

  /// Stable identity for each visible cell, so a dismissed row
  /// is not reused when the cells below it shift up.
  final List<int> _slotTokens = [];
  int _tokenSeq = 0;

  /// Compacted slot map shown while a delete is still writing.
  Map<String, GazeSlot?>? _optimisticMap;

  @override
  void initState() {
    super.initState();
    _resetTokens(_count);
    _stream = _slotsRepo.watchAllForGaze(widget.gazeId);
    widget.onCommitRepositionBound?.call(_commitReposition);
    _bindRearrange();
  }

  @override
  void didUpdateWidget(VerticalGazeColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gazeId != widget.gazeId) {
      _stream = _slotsRepo.watchAllForGaze(widget.gazeId);
      _pendingSlotMap = null;
      _optimisticMap = null;
      _resetTokens(_count);
    } else {
      _syncTokens(oldWidget.verticalCount);
    }
    widget.onCommitRepositionBound?.call(_commitReposition);
    _bindRearrange();
    if (!oldWidget.isEditMode && widget.isEditMode) {
      _pendingSlotMap = null;
      _rearrangeHistory.clear();
      _notifyRearrangeUndoRedo();
    }
    if (oldWidget.isEditMode && !widget.isEditMode) {
      _pendingSlotMap = null;
      _dragOverKey = null;
      _rearrangeHistory.clear();
      widget.onPendingReorderChanged?.call({});
      _notifyRearrangeUndoRedo();
    }
  }

  /// Hands the detail screen the same rearrange controls the 3×3 uses.
  void _bindRearrange() {
    widget.onCommitEditsBound?.call(_commitEdits);
    widget.onUndoRearrangeBound?.call(_undoRearrange);
    widget.onRedoRearrangeBound?.call(_redoRearrange);
  }

  /// Copies the in-progress patches up to the detail screen.
  void _commitReposition() {
    widget.onSaveReposition?.call(Map<int, SlotTransformPatch>.from(_patches));
  }

  int get _count =>
      widget.verticalCount.clamp(kVerticalSlotMin, kVerticalSlotMax);

  /// Gives [count] cells fresh identities.
  void _resetTokens(int count) {
    _slotTokens
      ..clear()
      ..addAll([for (var i = 0; i < count; i++) _tokenSeq++]);
  }

  /// Grows the token list when a cell is added.
  ///
  /// A delete shortens the list locally before [verticalCount]
  /// catches up. That shorter list is left alone until the new
  /// count arrives, then the optimistic map is dropped.
  void _syncTokens(int previousCount) {
    final next = _count;
    final previous = previousCount.clamp(kVerticalSlotMin, kVerticalSlotMax);
    if (next == previous && _optimisticMap == null) return;
    if (_optimisticMap != null) {
      if (next == _slotTokens.length) _optimisticMap = null;
      return;
    }
    if (next > _slotTokens.length) {
      while (_slotTokens.length < next) {
        _slotTokens.add(_tokenSeq++);
      }
      return;
    }
    if (next < _slotTokens.length) _resetTokens(next);
  }

  /// Asks before a swiped slot is removed.
  ///
  /// Returns true only when the user confirms. Cancel snaps the
  /// slot back, matching the home-list rows.
  Future<bool> _confirmDeleteSlot() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kGlassSheet,
        shape: AppTheme.dialogShape(),
        title: Text(
          l10n.verticalDeleteSlotTitle,
          style: AppText.style(color: kWhite, fontWeight: FontWeight.w700),
        ),
        content: Text(
          l10n.verticalDeleteSlotMessage,
          style: AppText.style(color: kWhite.withValues(alpha: 0.7)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              l10n.cancel,
              style: AppText.style(color: kWhite.withValues(alpha: 0.5)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              l10n.delete,
              style: AppText.style(color: kError, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  /// Hides [index] immediately and tells the parent to persist it.
  ///
  /// Cells under the removed one move up in the optimistic map so
  /// the stack does not flash the deleted photo while writing.
  void _applyOptimisticDelete(int index, Map<String, GazeSlot?> raw) {
    final next = <String, GazeSlot?>{};
    var dest = 0;
    for (var i = 0; i < _count; i++) {
      if (i == index) continue;
      next[verticalSlotAt(dest).name] = raw[verticalSlotAt(i).name];
      dest++;
    }
    setState(() {
      if (index >= 0 && index < _slotTokens.length) {
        _slotTokens.removeAt(index);
      }
      _optimisticMap = next;
    });
    widget.onDeleteSlot?.call(index);
  }

  /// Empty cells from [from] downward, then wrapping to the top.
  List<SlotKey> _emptyFrom(SlotKey from, Map<String, GazeSlot?> slotMap) {
    final order = [for (var i = 0; i < _count; i++) verticalSlotAt(i)];
    final start = order.indexOf(from);
    if (start < 0) return const [];
    final rotated = [...order.sublist(start), ...order.sublist(0, start)];
    return rotated.where((key) => slotMap[key.name] == null).toList();
  }

  /// Imports one or more photos into empty cells starting at [from].
  Future<void> _pick(SlotKey from, Map<String, GazeSlot?> slotMap) async {
    final targets = _emptyFrom(from, slotMap);
    if (targets.isEmpty || !mounted) return;

    final picker = ImagePicker();
    final List<XFile> picked;
    if (targets.length == 1) {
      final one = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 100,
      );
      if (one == null || !mounted) return;
      picked = [one];
    } else {
      picked = await picker.pickMultipleMedia(limit: targets.length);
      if (picked.isEmpty || !mounted) return;
    }

    final assign = targets.take(picked.length).toList();
    setState(() => _picking.addAll(assign));
    final fast = picked.length > 1;
    for (var i = 0; i < assign.length; i++) {
      try {
        await _storeSlot(
          key: assign[i],
          sourcePath: picked[i].path,
          fastDetect: fast,
        );
      } catch (_) {
        // Leave the cell empty so the user can retry.
      } finally {
        if (mounted) setState(() => _picking.remove(assign[i]));
      }
    }
  }

  /// Copies, aligns, and thumbnails one picked photo.
  Future<void> _storeSlot({
    required SlotKey key,
    required String sourcePath,
    required bool fastDetect,
  }) async {
    final relPath = await ImageStorage.copySlotImage(
      sourcePath: sourcePath,
      gazeId: widget.gazeId,
      slotKey: key.name,
    );
    final absPath = await ImageStorage.resolveAbsPath(relPath);
    final bytes = await File(absPath).readAsBytes();
    final dims = _jpegSize(bytes);
    final srcW = dims?.$1 ?? 1080;
    final srcH = dims?.$2 ?? 1080;
    final eyes = await FaceAligner.detectEyes(absPath, fast: fastDetect);
    final autoFit = eyes != null
        ? FaceAligner.computeAutoFit(
            eyes: eyes,
            sourceWidth: srcW,
            sourceHeight: srcH,
          )
        : AutoFit.identity;

    await _slotsRepo.upsert(
      gazeId: widget.gazeId,
      key: key,
      imagePath: relPath,
      sourceWidth: srcW,
      sourceHeight: srcH,
      translateX: autoFit.translateX,
      translateY: autoFit.translateY,
      scale: autoFit.scale,
      rotation: autoFit.rotation,
      eyeLeftX: eyes?.leftX,
      eyeLeftY: eyes?.leftY,
      eyeRightX: eyes?.rightX,
      eyeRightY: eyes?.rightY,
    );
    try {
      await ImageStorage.generateThumbnails(
        relPath: relPath,
        params: SlotTransformParams(
          sourceWidth: srcW,
          sourceHeight: srcH,
          translateX: autoFit.translateX,
          translateY: autoFit.translateY,
          scale: autoFit.scale,
          rotation: autoFit.rotation,
          eyeLeftX: eyes?.leftX,
          eyeLeftY: eyes?.leftY,
          eyeRightX: eyes?.rightX,
          eyeRightY: eyes?.rightY,
        ),
      );
    } catch (_) {}
  }

  /// Opens the 2:1 slot editor for a filled cell.
  Future<void> _openEditor(SlotKey key, GazeSlot slot) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => SlotEditorScreen(
          slot: slot,
          gazeId: widget.gazeId,
          slotKey: key,
          isCompact: true,
          gazeExportName: widget.gazeExportName,
        ),
      ),
    );
  }

  /// Copies the database rows into the pending order once.
  ///
  /// An empty first snapshot must not stick, or every cell stays
  /// blank and Save never enables.
  void _initPendingIfNeeded(Map<String, GazeSlot> dbSlotMap) {
    final dbHasSlot = dbSlotMap.isNotEmpty;
    if (_pendingSlotMap != null) {
      final pendingHasSlot = _pendingSlotMap!.values.any(
        (slot) => slot != null,
      );
      if (pendingHasSlot || !dbHasSlot) return;
      _pendingSlotMap = null;
    }
    if (!dbHasSlot) return;
    _pendingSlotMap = {
      for (var i = 0; i < _count; i++)
        verticalSlotAt(i): dbSlotMap[verticalSlotAt(i).name],
    };
    _notifyRearrangeUndoRedo();
  }

  /// Exchanges two cells in the pending order, including an empty cell.
  void _swapPending(SlotKey from, SlotKey to) {
    if (from == to) return;
    final map = _pendingSlotMap;
    if (map == null) return;
    _rearrangeHistory.push(Map<SlotKey, GazeSlot?>.from(map));
    final tmp = map[from];
    map[from] = map[to];
    map[to] = tmp;
    widget.onPendingReorderChanged?.call(_reorderChanges(map));
    _notifyRearrangeUndoRedo();
    setState(() => _dragOverKey = null);
  }

  /// Slot id to the key it should have when Save is pressed.
  Map<int, String> _reorderChanges(Map<SlotKey, GazeSlot?> map) {
    final targetKeyById = <int, String>{};
    for (final entry in map.entries) {
      final slot = entry.value;
      if (slot == null) continue;
      final targetKey = entry.key.name;
      if (slot.slotKey != targetKey) {
        targetKeyById[slot.id] = targetKey;
      }
    }
    return targetKeyById;
  }

  /// Publishes the pending order for the detail screen to write.
  void _commitEdits() {
    final pending = _pendingSlotMap;
    if (pending == null) return;
    final changes = _reorderChanges(pending);
    _pendingSlotMap = null;
    _rearrangeHistory.clear();
    _notifyRearrangeUndoRedo();
    if (changes.isNotEmpty) {
      widget.onSaveEdits?.call(changes);
    }
  }

  void _notifyRearrangeUndoRedo() {
    widget.onRearrangeUndoRedoChanged?.call(
      _rearrangeHistory.canUndo,
      _rearrangeHistory.canRedo,
    );
  }

  void _undoRearrange() {
    final pending = _pendingSlotMap;
    if (pending == null) return;
    final prior = _rearrangeHistory.undo(Map<SlotKey, GazeSlot?>.from(pending));
    if (prior == null) return;
    _pendingSlotMap = Map<SlotKey, GazeSlot?>.from(prior);
    widget.onPendingReorderChanged?.call(_reorderChanges(prior));
    _notifyRearrangeUndoRedo();
    setState(() => _dragOverKey = null);
  }

  void _redoRearrange() {
    final pending = _pendingSlotMap;
    if (pending == null) return;
    final next = _rearrangeHistory.redo(Map<SlotKey, GazeSlot?>.from(pending));
    if (next == null) return;
    _pendingSlotMap = Map<SlotKey, GazeSlot?>.from(next);
    widget.onPendingReorderChanged?.call(_reorderChanges(next));
    _notifyRearrangeUndoRedo();
    setState(() => _dragOverKey = null);
  }

  /// Records a finished pinch so Save can persist it.
  void _rememberPatch(int slotId, SlotTransformPatch patch) {
    _patches[slotId] = patch;
    widget.onPendingRepositionChanged?.call(
      Map<int, SlotTransformPatch>.from(_patches),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: StreamBuilder<List<GazeSlot>>(
        stream: _stream,
        builder: (context, snapshot) {
          final dbSlotMap = {
            for (final slot in snapshot.data ?? const <GazeSlot>[])
              slot.slotKey: slot,
          };
          if (widget.isEditMode) {
            _initPendingIfNeeded(dbSlotMap);
          }
          final Map<String, GazeSlot?> slotMap =
              widget.isEditMode && _pendingSlotMap != null
              ? {
                  for (final entry in _pendingSlotMap!.entries)
                    entry.key.name: entry.value,
                }
              : dbSlotMap;
          final viewMap = _optimisticMap ?? slotMap;
          final displayCount = _slotTokens.length;
          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final cellH = width / 2;
              final height = cellH * displayCount;
              final column = Column(
                children: [
                  for (var i = 0; i < displayCount; i++)
                    _cell(
                      context,
                      l10n,
                      verticalSlotAt(i),
                      viewMap,
                      width,
                      cellH,
                      index: i,
                      token: _slotTokens[i],
                      canSwipe:
                          widget.actionsEnabled &&
                          widget.onDeleteSlot != null &&
                          displayCount > kVerticalSlotMin &&
                          _optimisticMap == null &&
                          !widget.isEditMode &&
                          !widget.isRepositionMode &&
                          widget.isCellTapEnabled,
                    ),
                ],
              );
              final overlay = widget.overlayBuilder;
              if (overlay == null) return column;
              return SizedBox(
                width: width,
                height: height,
                child: Stack(
                  children: [
                    Positioned.fill(child: column),
                    Positioned.fill(child: overlay(width, height)),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// One half-square cell, including drag and pinch modes.
  Widget _cell(
    BuildContext context,
    AppLocalizations l10n,
    SlotKey key,
    Map<String, GazeSlot?> slotMap,
    double width,
    double height, {
    required int index,
    required int token,
    required bool canSwipe,
  }) {
    final slot = slotMap[key.name];
    final label = slotKeyLocalizedLabel(l10n, key);
    final picking = _picking.contains(key);

    Widget frameCell() {
      final Widget body;
      if (picking) {
        body = const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: kWhite),
          ),
        );
      } else if (slot != null && widget.isRepositionMode) {
        body = _VerticalPinchCell(
          slot: slot,
          width: width,
          height: height,
          onGestureEnd: (patch) => _rememberPatch(slot.id, patch),
        );
      } else if (slot != null) {
        body = _Thumb(slot: slot, width: width, height: height);
      } else {
        body = _EmptyStackCell(label: label, height: height);
      }

      return Semantics(
        label: label,
        button: true,
        child: SizedBox(
          width: width,
          height: height,
          child: ColoredBox(
            color: kDarkBlue.withValues(alpha: 0.5),
            child: body,
          ),
        ),
      );
    }

    if (widget.isEditMode) {
      final hovering = _dragOverKey == key;
      Widget cellWithChrome() {
        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              frameCell(),
              Positioned(
                top: 4,
                right: 4,
                child: Icon(
                  Icons.drag_indicator,
                  size: 14,
                  color: kWhite.withValues(alpha: 0.6),
                ),
              ),
              if (hovering)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: kAccentBlue, width: 2),
                    color: kAccentBlue.withValues(alpha: 0.15),
                  ),
                ),
            ],
          ),
        );
      }

      return DragTarget<SlotKey>(
        onWillAcceptWithDetails: (details) {
          if (details.data == key) return false;
          setState(() => _dragOverKey = key);
          return true;
        },
        onLeave: (_) {
          if (_dragOverKey == key) setState(() => _dragOverKey = null);
        },
        onAcceptWithDetails: (details) => _swapPending(details.data, key),
        builder: (context, candidate, rejected) {
          return Draggable<SlotKey>(
            data: key,
            feedback: Opacity(
              opacity: 0.75,
              child: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: width * 0.85,
                  height: height * 0.85,
                  child: frameCell(),
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.3, child: cellWithChrome()),
            child: cellWithChrome(),
          );
        },
      );
    }

    final cell = GestureDetector(
      onTap: !widget.isCellTapEnabled || _optimisticMap != null
          ? null
          : () {
              if (slot == null) {
                _pick(key, slotMap);
              } else if (!widget.isRepositionMode) {
                _openEditor(key, slot);
              }
            },
      child: frameCell(),
    );
    if (!canSwipe) return cell;

    return Dismissible(
      key: ValueKey<int>(token),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => _confirmDeleteSlot(),
      onDismissed: (_) => _applyOptimisticDelete(index, slotMap),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        color: kErrorContainer,
        child: const Icon(Icons.delete_outline, color: Colors.white, size: 28),
      ),
      child: cell,
    );
  }
}

/// Pinch preview. The matrix is applied to the source photo,
/// matching the crop written when reposition is saved.
class _VerticalPinchCell extends StatefulWidget {
  const _VerticalPinchCell({
    required this.slot,
    required this.width,
    required this.height,
    required this.onGestureEnd,
  });

  final GazeSlot slot;
  final double width;
  final double height;
  final ValueChanged<SlotTransformPatch> onGestureEnd;

  @override
  State<_VerticalPinchCell> createState() => _VerticalPinchCellState();
}

class _VerticalPinchCellState extends State<_VerticalPinchCell> {
  late double _tx = widget.slot.translateX;
  late double _ty = widget.slot.translateY;
  late double _scale = widget.slot.scale;
  late double _rotation = widget.slot.rotation;
  late double _startTx;
  late double _startTy;
  late double _startScale;
  late double _startRotation;
  late Offset _startFocal;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onScaleStart: (details) {
        _startTx = _tx;
        _startTy = _ty;
        _startScale = _scale;
        _startRotation = _rotation;
        _startFocal = details.focalPoint;
      },
      onScaleUpdate: (details) {
        final slot = widget.slot;
        final sw = slot.sourceWidth.toDouble();
        final sh = slot.sourceHeight.toDouble();
        final fw = widget.width;
        final fh = widget.height;
        final hasEyes =
            slot.eyeLeftX != null &&
            slot.eyeLeftY != null &&
            slot.eyeRightX != null &&
            slot.eyeRightY != null;
        final double base;
        if (hasEyes) {
          final elx = slot.eyeLeftX! * sw;
          final ely = slot.eyeLeftY! * sh;
          final erx = slot.eyeRightX! * sw;
          final ery = slot.eyeRightY! * sh;
          final span = math.sqrt(
            math.pow(erx - elx, 2) + math.pow(ery - ely, 2),
          );
          base = span > 0 ? fw / span : math.max(fw / sw, fh / sh);
        } else {
          base = math.max(fw / sw, fh / sh);
        }
        final total = base * _startScale;
        final dx = details.focalPoint.dx - _startFocal.dx;
        final dy = details.focalPoint.dy - _startFocal.dy;
        setState(() {
          _tx = (_startTx - dx / (total * sw)).clamp(0.0, 1.0);
          _ty = (_startTy - dy / (total * sh)).clamp(0.0, 1.0);
          _scale = (_startScale * details.scale).clamp(0.2, 10.0);
          _rotation = _startRotation + details.rotation;
        });
      },
      onScaleEnd: (_) {
        widget.onGestureEnd(
          SlotTransformPatch(
            translateX: _tx,
            translateY: _ty,
            scale: _scale,
            rotation: _rotation,
          ),
        );
      },
      child: RepaintBoundary(
        child: GazeSlotImage(
          slot: widget.slot,
          renderSize: Size(widget.width, widget.height),
          overrideTranslateX: _tx,
          overrideTranslateY: _ty,
          overrideScale: _scale,
          overrideRotation: _rotation,
        ),
      ),
    );
  }
}

/// Filled cell using the 192 px thumbnail.
///
/// The JPEG is already cropped to the saved framing. The file path
/// does not change when that crop is replaced, and [cacheWidth]
/// would keep the first centered decode. [updatedAt] changes only
/// after the new JPEG is written, so the key reloads it.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.slot, required this.width, required this.height});

  final GazeSlot slot;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final path = ImageStorage.thumbAbsPathSync(slot.imagePath, ThumbSize.px192);
    if (path == null) {
      return GazeSlotImage(slot: slot, renderSize: Size(width, height));
    }
    return Image.file(
      File(path),
      key: ValueKey(
        'thumb192_${slot.id}_${slot.updatedAt.millisecondsSinceEpoch}',
      ),
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) {
        return GazeSlotImage(slot: slot, renderSize: Size(width, height));
      },
    );
  }
}

/// Placeholder for an empty stack cell.
class _EmptyStackCell extends StatelessWidget {
  const _EmptyStackCell({required this.label, required this.height});

  final String label;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Opacity(
          opacity: 0.35,
          child: AnimatedGazeFace.static(
            direction: GazeDirection.primary,
            size: height * 0.28,
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(color: kWhite, fontSize: 12)),
      ],
    );
  }
}

/// Reads JPEG width and height without decoding pixels.
(int, int)? _jpegSize(List<int> bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  var i = 2;
  while (i < bytes.length - 8) {
    if (bytes[i] != 0xFF) break;
    final marker = bytes[i + 1];
    final segLen = (bytes[i + 2] << 8) | bytes[i + 3];
    if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
      final h = (bytes[i + 5] << 8) | bytes[i + 6];
      final w = (bytes[i + 7] << 8) | bytes[i + 8];
      return (w, h);
    }
    if (segLen < 2) break;
    i += 2 + segLen;
  }
  return null;
}
