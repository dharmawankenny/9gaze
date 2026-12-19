// Vertical stack of half-square gaze cells.
//
// Each cell is the full column width and half a square tall.
// Tap an empty cell to import one or more photos. Tap a filled
// cell to open the slot editor. Rearrange mode drags photos
// between cells. Reposition mode pinches the 192 px preview.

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
  final Widget Function(double width, double height)? overlayBuilder;

  @override
  State<VerticalGazeColumn> createState() => _VerticalGazeColumnState();
}

class _VerticalGazeColumnState extends State<VerticalGazeColumn> {
  final _slotsRepo = GazeSlotsRepository(appDatabase);
  late Stream<List<GazeSlot>> _stream;
  final _picking = <SlotKey>{};
  final Map<int, SlotTransformPatch> _patches = {};

  @override
  void initState() {
    super.initState();
    _stream = _slotsRepo.watchAllForGaze(widget.gazeId);
    widget.onCommitRepositionBound?.call(_commitReposition);
  }

  @override
  void didUpdateWidget(VerticalGazeColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gazeId != widget.gazeId) {
      _stream = _slotsRepo.watchAllForGaze(widget.gazeId);
    }
    widget.onCommitRepositionBound?.call(_commitReposition);
  }

  /// Copies the in-progress patches up to the detail screen.
  void _commitReposition() {
    widget.onSaveReposition?.call(Map<int, SlotTransformPatch>.from(_patches));
  }

  int get _count =>
      widget.verticalCount.clamp(kVerticalSlotMin, kVerticalSlotMax);

  /// Empty cells from [from] downward, then wrapping to the top.
  List<SlotKey> _emptyFrom(SlotKey from, Map<String, GazeSlot> slotMap) {
    final order = [for (var i = 0; i < _count; i++) verticalSlotAt(i)];
    final start = order.indexOf(from);
    if (start < 0) return const [];
    final rotated = [...order.sublist(start), ...order.sublist(0, start)];
    return rotated.where((key) => slotMap[key.name] == null).toList();
  }

  /// Imports one or more photos into empty cells starting at [from].
  Future<void> _pick(SlotKey from, Map<String, GazeSlot> slotMap) async {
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

  /// Swaps two cells, or moves a photo onto an empty cell.
  Future<void> _drop(
    SlotKey from,
    SlotKey to,
    Map<String, GazeSlot> slotMap,
  ) async {
    if (from == to) return;
    final source = slotMap[from.name];
    if (source == null) return;
    final target = slotMap[to.name];
    if (target == null) {
      await _slotsRepo.moveSlotKey(id: source.id, slotKey: to.name);
      return;
    }
    await _slotsRepo.swapSlotKeys(
      idA: source.id,
      keyA: from.name,
      idB: target.id,
      keyB: to.name,
    );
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
          final slotMap = {
            for (final slot in snapshot.data ?? const <GazeSlot>[])
              slot.slotKey: slot,
          };
          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final cellH = width / 2;
              final height = cellH * _count;
              final column = Column(
                children: [
                  for (var i = 0; i < _count; i++)
                    _cell(
                      context,
                      l10n,
                      verticalSlotAt(i),
                      slotMap,
                      width,
                      cellH,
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
    Map<String, GazeSlot> slotMap,
    double width,
    double height,
  ) {
    final slot = slotMap[key.name];
    final label = slotKeyLocalizedLabel(l10n, key);
    final picking = _picking.contains(key);

    Widget body;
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

    final framed = Semantics(
      label: label,
      button: true,
      child: SizedBox(
        width: width,
        height: height,
        child: ColoredBox(color: kDarkBlue.withValues(alpha: 0.5), child: body),
      ),
    );

    if (widget.isEditMode && slot != null) {
      return DragTarget<SlotKey>(
        onAcceptWithDetails: (details) {
          _drop(details.data, key, slotMap);
        },
        builder: (context, candidate, rejected) {
          return LongPressDraggable<SlotKey>(
            data: key,
            feedback: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: width * 0.6,
                height: height * 0.6,
                child: framed,
              ),
            ),
            child: framed,
          );
        },
      );
    }

    return GestureDetector(
      onTap: !widget.isCellTapEnabled
          ? null
          : () {
              if (slot == null) {
                _pick(key, slotMap);
              } else if (!widget.isRepositionMode) {
                _openEditor(key, slot);
              }
            },
      child: framed,
    );
  }
}

/// Pinch preview that paints the 192 px thumbnail.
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
        final sw = widget.slot.sourceWidth.toDouble();
        final sh = widget.slot.sourceHeight.toDouble();
        final base = math.max(widget.width / sw, widget.height / sh);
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
          useDetailThumb: true,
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
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.file(
      File(path),
      width: width,
      height: height,
      fit: BoxFit.cover,
      cacheWidth: (width * dpr).round().clamp(1, 2048),
      cacheHeight: (height * dpr).round().clamp(1, 2048),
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
