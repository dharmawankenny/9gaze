// Slot editor screen for fine-tuning gaze-direction slot images.
//
// Opened after the ML Kit auto-fit has been applied (or when the
// user taps an already-filled grid cell). Lets the user pan, pinch-
// zoom, and rotate the photo within the slot frame using multi-touch
// gestures, then save or discard the changes.
//
// The editor maintains a local copy of the transform state and
// persists it to the DB only on explicit "Save". "Reset" snaps back
// to the auto-fit recommended transform stored on the slot row.
//
// Guide overlay:
//   - Horizontal eye-line at 50% frame height.
//   - Vertical centre line at 50% frame width.
//   - Subtle white border around the frame.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:kensa_9gaze/l10n/app_localizations.dart';
import 'package:image_picker/image_picker.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/app_database.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/models/slot_key.dart';
import 'package:kensa_9gaze/models/slot_key_localized_label.dart';
import 'package:kensa_9gaze/repositories/gaze_slots_repository.dart';
import 'package:kensa_9gaze/services/face_aligner.dart';
import 'package:kensa_9gaze/services/gaze_exporter.dart';
import 'package:kensa_9gaze/services/image_storage.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_step.dart';
import 'package:kensa_9gaze/services/thumbnail_renderer.dart';
import 'package:kensa_9gaze/utils/undo_redo_stack.dart';
import 'package:kensa_9gaze/widgets/gaze_slot_image.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_scope.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_target.dart';

/// Full-screen modal for adjusting pan/zoom/rotation of a slot photo.
///
/// [slot] is the current DB row. [gazeId] and [slotKey] are needed
/// when the user replaces the photo from within the editor.
/// [isCompact] determines the slot's aspect ratio (1:1 vs 2:1).
/// [gazeExportName] feeds gallery export filenames (see [GazeExporter.exportSlotToGallery]).
class SlotEditorScreen extends StatefulWidget {
  const SlotEditorScreen({
    super.key,
    required this.slot,
    required this.gazeId,
    required this.slotKey,
    this.isCompact = false,
    this.gazeExportName,
  });

  final GazeSlot slot;
  final int gazeId;
  final SlotKey slotKey;
  final bool isCompact;

  /// Parent gaze name used in gallery export filenames; optional.
  final String? gazeExportName;

  @override
  State<SlotEditorScreen> createState() => _SlotEditorScreenState();
}

class _SlotEditorScreenState extends State<SlotEditorScreen> {
  late final GazeSlotsRepository _repo;

  // ── Mutable transform state ──────────────────────────────────

  /// Normalised horizontal centre (0–1 of source image width).
  late double _translateX;

  /// Normalised vertical centre (0–1 of source image height).
  late double _translateY;

  late double _scale;
  late double _rotation;

  /// Last persisted transform baseline — used by Reset.
  late double _savedTranslateX;
  late double _savedTranslateY;
  late double _savedScale;
  late double _savedRotation;

  // ── Gesture bookkeeping ──────────────────────────────────────

  double _gestureStartScale = 1.0;
  double _gestureStartRotation = 0.0;
  double _gestureStartTx = 0.5;
  double _gestureStartTy = 0.5;
  Offset _gestureFocalStart = Offset.zero;

  /// Captured inside LayoutBuilder; needed for pan delta conversion.
  Size _frameSize = Size.zero;

  bool _saving = false;
  bool _exportingSlot = false;

  /// Brief success state on Export (matches gaze-detail save feedback).
  bool _slotExportSuccessFlash = false;
  late GazeSlot _currentSlot;

  /// Undo/redo history for transform edits in this editor session.
  final UndoRedoStack<_TransformSnapshot> _history = UndoRedoStack();

  /// Tour gates for the undo-then-redo step.
  bool _onboardingDidUndo = false;
  bool _onboardingDidRedo = false;

  /// Tour gates for the reset-then-recenter step.
  bool _onboardingDidReset = false;
  bool _onboardingDidRecenter = false;
  Animation<double>? _routeAnimation;
  AnimationStatusListener? _routeStatusListener;

  _TransformSnapshot _gestureStartSnapshot = const _TransformSnapshot(
    translateX: 0.5,
    translateY: 0.5,
    scale: 1.0,
    rotation: 0.0,
  );

  @override
  void initState() {
    super.initState();
    _repo = GazeSlotsRepository(appDatabase);
    _currentSlot = widget.slot;
    _translateX = widget.slot.translateX;
    _translateY = widget.slot.translateY;
    _scale = widget.slot.scale;
    _rotation = widget.slot.rotation;
    _savedTranslateX = widget.slot.translateX;
    _savedTranslateY = widget.slot.translateY;
    _savedScale = widget.slot.scale;
    _savedRotation = widget.slot.rotation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scheduleSlotOnboardingShowcase();
    });
  }

  @override
  void dispose() {
    if (_routeStatusListener != null) {
      _routeAnimation?.removeStatusListener(_routeStatusListener!);
    }
    super.dispose();
  }

  /// Starts the editor tour after the fullscreen route has opened.
  void _scheduleSlotOnboardingShowcase() {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      _startSlotOnboardingShowcase();
      return;
    }
    _routeAnimation = animation;
    _routeStatusListener = (status) {
      if (status != AnimationStatus.completed || !mounted) return;
      animation.removeStatusListener(_routeStatusListener!);
      _routeStatusListener = null;
      _startSlotOnboardingShowcase();
    };
    animation.addStatusListener(_routeStatusListener!);
  }

  /// Shows the tooltip for the current slot-editor step.
  void _startSlotOnboardingShowcase() {
    final onboarding = OnboardingScope.maybeOf(context);
    final step = onboarding?.currentStep;
    if (onboarding == null ||
        !onboarding.isActive ||
        step == null ||
        !step.isSlotEditorStep) {
      return;
    }
    onboarding.dismissShowcase();
    onboarding.startShowcaseForCurrentStep();
  }

  /// Moves the tour to [step] and shows that tooltip.
  void _advanceOnboarding(OnboardingStep step) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null || !onboarding.isActive) return;
    onboarding.dismissShowcase();
    onboarding.advance(step: step);
    onboarding.startShowcaseForCurrentStep();
  }

  // ── Actions ──────────────────────────────────────────────────

  /// Whether session has undo/redo history (edits since open / last reset).
  bool get _hasSessionUndoHistory => _history.canUndo || _history.canRedo;

  /// Restores transform to last saved DB values and clears undo/redo.
  void _handleReset() {
    if (_saving || !_hasSessionUndoHistory) return;
    setState(() {
      _translateX = _savedTranslateX;
      _translateY = _savedTranslateY;
      _scale = _savedScale;
      _rotation = _savedRotation;
      _history.clear();
    });
    _noteOnboardingResetRecenter(didReset: true);
  }

  /// Re-centers transform to MLKit auto-detected framing.
  ///
  /// Uses current slot landmarks to recompute auto-fit without
  /// re-running detector.
  void _handleRecenter() {
    final autoFit = _computeAutoFitFromCurrentSlot();
    _applyActionWithHistory(
      _TransformSnapshot(
        translateX: autoFit.translateX,
        translateY: autoFit.translateY,
        scale: autoFit.scale,
        rotation: autoFit.rotation,
      ),
    );
    _noteOnboardingResetRecenter(didRecenter: true);
  }

  /// Computes MLKit-like auto-fit from current slot metadata.
  AutoFit _computeAutoFitFromCurrentSlot() {
    final hasEyes =
        _currentSlot.eyeLeftX != null &&
        _currentSlot.eyeLeftY != null &&
        _currentSlot.eyeRightX != null &&
        _currentSlot.eyeRightY != null;
    if (!hasEyes) return AutoFit.identity;
    return FaceAligner.computeAutoFit(
      eyes: EyeLandmarks(
        leftX: _currentSlot.eyeLeftX!,
        leftY: _currentSlot.eyeLeftY!,
        rightX: _currentSlot.eyeRightX!,
        rightY: _currentSlot.eyeRightY!,
      ),
      sourceWidth: _currentSlot.sourceWidth,
      sourceHeight: _currentSlot.sourceHeight,
    );
  }

  /// Persists the current transform to the DB, regenerates all
  /// thumbnails to reflect the new framing, then pops the screen.
  Future<void> _handleSave() async {
    if (_saving) return;
    setState(() => _saving = true);

    // Write the new crops before the row's timestamp changes.
    // The home list reloads when updatedAt changes, and it must
    // read the new files rather than the centered crop.
    try {
      await ImageStorage.generateThumbnails(
        relPath: _currentSlot.imagePath,
        params: SlotTransformParams(
          sourceWidth: _currentSlot.sourceWidth,
          sourceHeight: _currentSlot.sourceHeight,
          translateX: _translateX,
          translateY: _translateY,
          scale: _scale,
          rotation: _rotation,
          eyeLeftX: _currentSlot.eyeLeftX,
          eyeLeftY: _currentSlot.eyeLeftY,
          eyeRightX: _currentSlot.eyeRightX,
          eyeRightY: _currentSlot.eyeRightY,
        ),
      );
    } catch (_) {
      // The transform still saves. List thumbs stay on the
      // previous crop until a later save regenerates them.
    }

    await _repo.updateTransform(
      _currentSlot.id,
      translateX: _translateX,
      translateY: _translateY,
      scale: _scale,
      rotation: _rotation,
    );

    if (mounted) Navigator.of(context).pop();
  }

  bool get _hasUnsavedTransform {
    const eps = 0.000001;
    return (_translateX - _savedTranslateX).abs() > eps ||
        (_translateY - _savedTranslateY).abs() > eps ||
        (_scale - _savedScale).abs() > eps ||
        (_rotation - _savedRotation).abs() > eps;
  }

  bool get _canUndo => _history.canUndo;
  bool get _canRedo => _history.canRedo;

  _TransformSnapshot _snapshot() {
    return _TransformSnapshot(
      translateX: _translateX,
      translateY: _translateY,
      scale: _scale,
      rotation: _rotation,
    );
  }

  bool _sameSnapshot(_TransformSnapshot a, _TransformSnapshot b) {
    const eps = 0.000001;
    return (a.translateX - b.translateX).abs() <= eps &&
        (a.translateY - b.translateY).abs() <= eps &&
        (a.scale - b.scale).abs() <= eps &&
        (a.rotation - b.rotation).abs() <= eps;
  }

  void _applySnapshot(_TransformSnapshot value) {
    setState(() {
      _translateX = value.translateX;
      _translateY = value.translateY;
      _scale = value.scale;
      _rotation = value.rotation;
    });
  }

  void _pushIfChanged(_TransformSnapshot before, _TransformSnapshot after) {
    if (_sameSnapshot(before, after)) return;
    _history.push(before);
  }

  void _undo() {
    if (_saving) return;
    final prior = _history.undo(_snapshot());
    if (prior == null) return;
    _applySnapshot(prior);
    _noteOnboardingUndoRedo(didUndo: true);
  }

  void _redo() {
    if (_saving) return;
    final next = _history.redo(_snapshot());
    if (next == null) return;
    _applySnapshot(next);
    _noteOnboardingUndoRedo(didRedo: true);
  }

  /// Advances after the tour has seen both undo and redo.
  void _noteOnboardingUndoRedo({bool didUndo = false, bool didRedo = false}) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null ||
        !onboarding.isActive ||
        onboarding.currentStep != OnboardingStep.slotEditorUndoRedo) {
      return;
    }
    if (didUndo) _onboardingDidUndo = true;
    if (didRedo) _onboardingDidRedo = true;
    if (!_onboardingDidUndo || !_onboardingDidRedo) return;
    _advanceOnboarding(OnboardingStep.slotEditorResetRecenter);
  }

  /// Advances after the tour has used both Reset and Recenter.
  void _noteOnboardingResetRecenter({
    bool didReset = false,
    bool didRecenter = false,
  }) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null ||
        !onboarding.isActive ||
        onboarding.currentStep != OnboardingStep.slotEditorResetRecenter) {
      return;
    }
    if (didReset) _onboardingDidReset = true;
    if (didRecenter) _onboardingDidRecenter = true;
    if (!_onboardingDidReset || !_onboardingDidRecenter) return;
    _advanceOnboarding(OnboardingStep.slotEditorTools);
  }

  void _applyActionWithHistory(_TransformSnapshot next) {
    if (_saving) return;
    final before = _snapshot();
    _pushIfChanged(before, next);
    _applySnapshot(next);
  }

  /// Allows the user to pick a new photo from gallery, re-running
  /// ML detection and replacing the current slot image.
  Future<void> _handleReplaceImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 100,
    );
    if (picked == null || !mounted) return;

    // Delete old file and its thumbnails from disk.
    await ImageStorage.deleteThumbnails(_currentSlot.imagePath);
    await ImageStorage.deleteSlotFile(_currentSlot.imagePath);

    // Copy new file into the app sandbox.
    final newRelPath = await ImageStorage.copySlotImage(
      sourcePath: picked.path,
      gazeId: widget.gazeId,
      slotKey: widget.slotKey.name,
    );

    // Resolve absolute path and read source dimensions.
    final absPath = await ImageStorage.resolveAbsPath(newRelPath);
    final bytes = await File(absPath).readAsBytes();
    final dims = _parseImageDimensions(bytes);
    final srcW = dims?.$1 ?? _currentSlot.sourceWidth;
    final srcH = dims?.$2 ?? _currentSlot.sourceHeight;

    // Run ML Kit detection on the new image.
    final eyes = await FaceAligner.detectEyes(absPath);
    final AutoFit autoFit;
    if (eyes != null) {
      autoFit = FaceAligner.computeAutoFit(
        eyes: eyes,
        sourceWidth: srcW,
        sourceHeight: srcH,
      );
    } else {
      autoFit = AutoFit.identity;
    }

    // Upsert slot row with new image + auto-fit.
    await _repo.upsert(
      gazeId: widget.gazeId,
      key: widget.slotKey,
      imagePath: newRelPath,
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

    // Evict Flutter's image cache for the old and new paths so the
    // widget tree always loads the freshly copied file.
    await FileImage(File(absPath)).evict();

    // Generate thumbnails for the new image + auto-fit transform.
    try {
      await ImageStorage.generateThumbnails(
        relPath: newRelPath,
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
    } catch (_) {
      // Best-effort; full-resolution image remains usable.
    }

    final updated = await _repo.getOne(widget.gazeId, widget.slotKey);
    if (updated != null && mounted) {
      setState(() {
        _currentSlot = updated;
        _translateX = autoFit.translateX;
        _translateY = autoFit.translateY;
        _scale = autoFit.scale;
        _rotation = autoFit.rotation;
        _savedTranslateX = autoFit.translateX;
        _savedTranslateY = autoFit.translateY;
        _savedScale = autoFit.scale;
        _savedRotation = autoFit.rotation;
        _history.clear();
      });
    }
  }

  /// Writes current on-screen framing to the gallery (JPEG), using
  /// live transforms so unsaved edits are included.
  Future<void> _handleExportSlotToGallery() async {
    if (_saving || _exportingSlot || _slotExportSuccessFlash) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _exportingSlot = true;
      _slotExportSuccessFlash = false;
    });
    try {
      final result = await GazeExporter.exportSlotToGallery(
        slot: _currentSlot,
        slotKey: widget.slotKey,
        isCompact: widget.isCompact,
        translateX: _translateX,
        translateY: _translateY,
        scale: _scale,
        rotation: _rotation,
        gazeNameForFile: widget.gazeExportName ?? '',
      );
      if (!mounted) return;
      if (result.success) {
        setState(() => _slotExportSuccessFlash = true);
        Future<void>.delayed(const Duration(seconds: 2), () {
          if (!mounted) return;
          setState(() => _slotExportSuccessFlash = false);
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text(
              l10n.exportFailed(result.error ?? ''),
              style: AppText.style(color: kWhite),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingSlot = false);
    }
  }

  // ── Gesture handlers ─────────────────────────────────────────

  void _onScaleStart(ScaleStartDetails d) {
    _gestureStartScale = _scale;
    _gestureStartRotation = _rotation;
    _gestureStartTx = _translateX;
    _gestureStartTy = _translateY;
    _gestureFocalStart = d.focalPoint;
    _gestureStartSnapshot = _snapshot();
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_frameSize == Size.zero) return;

    final sw = _currentSlot.sourceWidth.toDouble();
    final sh = _currentSlot.sourceHeight.toDouble();
    final fw = _frameSize.width;
    final fh = _frameSize.height;

    // Compute base scale to convert pixel deltas to source coords.
    final hasEyes = _currentSlot.eyeLeftX != null;
    double baseScale;
    if (hasEyes) {
      final elx = _currentSlot.eyeLeftX! * sw;
      final ely = _currentSlot.eyeLeftY! * sh;
      final erx = _currentSlot.eyeRightX! * sw;
      final ery = _currentSlot.eyeRightY! * sh;
      final span = math.sqrt(math.pow(erx - elx, 2) + math.pow(ery - ely, 2));
      baseScale = span > 0 ? fw / span : fw / sw;
    } else {
      baseScale = math.max(fw / sw, fh / sh);
    }

    final totalScale = baseScale * _gestureStartScale;

    // Convert focal point delta (logical px) to normalised source
    // coordinate delta by dividing by (totalScale × sourcePx).
    final dx = d.focalPoint.dx - _gestureFocalStart.dx;
    final dy = d.focalPoint.dy - _gestureFocalStart.dy;
    final newTx = _gestureStartTx - dx / (totalScale * sw);
    final newTy = _gestureStartTy - dy / (totalScale * sh);

    setState(() {
      _scale = (_gestureStartScale * d.scale).clamp(0.2, 10.0);
      _rotation = _gestureStartRotation + d.rotation;
      _translateX = newTx.clamp(0.0, 1.0);
      _translateY = newTy.clamp(0.0, 1.0);
    });
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final before = _gestureStartSnapshot;
    final after = _snapshot();
    _pushIfChanged(before, after);
    if (!_sameSnapshot(before, after)) {
      final onboarding = OnboardingScope.maybeOf(context);
      if (onboarding?.isActive == true &&
          onboarding!.currentStep == OnboardingStep.slotEditorGestures) {
        _advanceOnboarding(OnboardingStep.slotEditorUndoRedo);
      }
    }
    if (mounted) setState(() {});
  }

  // ── Build ────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final aspectRatio = widget.isCompact ? 2.0 : 1.0;
    final l10n = AppLocalizations.of(context)!;
    final onboarding = OnboardingScope.maybeOf(context);
    final blockSlotFileActions =
        onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.slotEditorTools;

    return Scaffold(
      backgroundColor: kBlack,
      appBar: AppBar(
        backgroundColor: kBlack,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 20 + AppTheme.headerChipHeight,
        titleSpacing: 8,
        leading: Padding(
          padding: const EdgeInsets.only(left: 20),
          child: IconButton(
            icon: const Icon(Icons.close, color: kWhite, size: 24),
            tooltip: l10n.discard,
            style: AppTheme.circleIcon(size: AppTheme.headerChipHeight),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        title: Text(
          slotKeyLocalizedLabel(l10n, widget.slotKey),
          style: AppText.style(
            color: kWhite,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: OnboardingTarget(
              step: OnboardingStep.slotEditorSave,
              targetBorderRadius: BorderRadius.circular(20),
              onTargetTap: _handleOnboardingSave,
              child: TextButton(
                onPressed: (_saving || !_hasUnsavedTransform)
                    ? null
                    : () {
                        if (_isOnboardingSaveStep()) return;
                        _handleSave();
                      },
                style: AppTheme.headerChip(
                  saveable: !_saving && _hasUnsavedTransform,
                  pending: _saving || !_hasUnsavedTransform,
                ),
                child: Text(
                  _saving ? l10n.saving : l10n.save,
                  style: AppText.style(
                    color: kWhite,
                    fontSize: 14,
                    height: 1,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.pinchZoomDragTwist,
                textAlign: TextAlign.center,
                style: AppText.style(
                  color: kWhite.withValues(alpha: 0.35),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: AppTheme.card(),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    OnboardingTarget(
                      step: OnboardingStep.slotEditorUndoRedo,
                      targetBorderRadius: BorderRadius.circular(12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: l10n.undo,
                            color: kWhite.withValues(alpha: 0.9),
                            onPressed: (_saving || !_canUndo) ? null : _undo,
                            icon: const Icon(Icons.undo_rounded),
                          ),
                          IconButton(
                            tooltip: l10n.redo,
                            color: kWhite.withValues(alpha: 0.9),
                            onPressed: (_saving || !_canRedo) ? null : _redo,
                            icon: const Icon(Icons.redo_rounded),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: OnboardingTarget(
                        step: OnboardingStep.slotEditorResetRecenter,
                        targetBorderRadius: BorderRadius.circular(12),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: l10n.reset,
                              color: kWhite.withValues(alpha: 0.9),
                              onPressed: (_saving || !_hasSessionUndoHistory)
                                  ? null
                                  : _handleReset,
                              icon: const Icon(Icons.restart_alt_rounded),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: _saving ? null : _handleRecenter,
                              style: TextButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                foregroundColor: kWhite.withValues(alpha: 0.8),
                                disabledBackgroundColor: Colors.transparent,
                                disabledForegroundColor: kWhite.withValues(
                                  alpha: 0.8,
                                ),
                                side: const BorderSide(color: kRim),
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 15,
                                ),
                                minimumSize: const Size(0, 35),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                l10n.recenter,
                                style: AppText.style(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                  color: kWhite.withValues(alpha: 0.8),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OnboardingTarget(
                step: OnboardingStep.slotEditorTools,
                targetBorderRadius: BorderRadius.circular(16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: (_saving || blockSlotFileActions)
                            ? null
                            : _handleReplaceImage,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: kWhite.withValues(alpha: 0.8),
                          backgroundColor: kGlassCard,
                          disabledBackgroundColor: kGlassCard,
                          disabledForegroundColor: kWhite.withValues(
                            alpha: 0.8,
                          ),
                          side: const BorderSide(color: kRim),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(kRadiusXl),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: Text(l10n.replace),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            (_saving ||
                                _exportingSlot ||
                                _slotExportSuccessFlash ||
                                blockSlotFileActions)
                            ? null
                            : _handleExportSlotToGallery,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: kWhite.withValues(alpha: 0.8),
                          backgroundColor: kGlassCard,
                          disabledBackgroundColor: kGlassCard,
                          disabledForegroundColor: kWhite.withValues(
                            alpha: 0.8,
                          ),
                          side: const BorderSide(color: kRim),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(kRadiusXl),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: _exportingSlot
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: kWhite,
                                ),
                              )
                            : _slotExportSuccessFlash
                            ? Text(
                                l10n.exportDone,
                                style: AppText.style(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              )
                            : Text(
                                l10n.exportVerb,
                                style: AppText.style(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: OnboardingTarget(
        step: OnboardingStep.slotEditorGestures,
        targetBorderRadius: BorderRadius.circular(8),
        child: Column(
          children: [
            // ── Slot frame ───────────────────────────────────
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final maxW = constraints.maxWidth;
                  final maxH = constraints.maxHeight;
                  // Largest frame with width/height = aspectRatio that fits in
                  // maxW×maxH (wide tablets / fold inner / landscape).
                  final fh = math.min(maxH, maxW / aspectRatio);
                  final fw = aspectRatio * fh;
                  _frameSize = Size(fw, fh);
                  final frameSize = Size(fw, fh);

                  return Center(
                    child: SizedBox(
                      width: fw,
                      height: fh,
                      child: Stack(
                        children: [
                          // Image with live transform.
                          GestureDetector(
                            onScaleStart: _onScaleStart,
                            onScaleUpdate: _onScaleUpdate,
                            onScaleEnd: _onScaleEnd,
                            child: GazeSlotImage(
                              slot: _currentSlot,
                              renderSize: frameSize,

                              overrideTranslateX: _translateX,
                              overrideTranslateY: _translateY,
                              overrideScale: _scale,
                              overrideRotation: _rotation,
                            ),
                          ),

                          // Guide overlay (non-interactive).
                          IgnorePointer(
                            child: CustomPaint(
                              size: frameSize,
                              painter: _GuideOverlayPainter(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// True while the tour is waiting for the Save tap.
  bool _isOnboardingSaveStep() {
    final onboarding = OnboardingScope.maybeOf(context);
    return onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.slotEditorSave;
  }

  /// Saves the slot and hands the tour back to the detail screen.
  void _handleOnboardingSave() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.slotEditorSave) {
      onboarding.advance(step: OnboardingStep.detailBulkEditButton);
    }
    _handleSave();
  }
}

class _TransformSnapshot {
  const _TransformSnapshot({
    required this.translateX,
    required this.translateY,
    required this.scale,
    required this.rotation,
  });

  final double translateX;
  final double translateY;
  final double scale;
  final double rotation;
}

// ── Guide overlay painter ────────────────────────────────────────

/// Paints horizontal + vertical centre guide lines and a subtle
/// frame border to help the user align the eye midpoint.
class _GuideOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = const Color(0x40FFFFFF)
      ..strokeWidth = 1.0;

    // Horizontal eye-line.
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      linePaint,
    );

    // Vertical centre line.
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      linePaint,
    );

    // Crosshair at centre.
    const crossR = 12.0;
    final crossPaint = Paint()
      ..color = const Color(0x80FFFFFF)
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(size.width / 2 - crossR, size.height / 2),
      Offset(size.width / 2 + crossR, size.height / 2),
      crossPaint,
    );
    canvas.drawLine(
      Offset(size.width / 2, size.height / 2 - crossR),
      Offset(size.width / 2, size.height / 2 + crossR),
      crossPaint,
    );

    // Frame border.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()
        ..color = const Color(0x40FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(_GuideOverlayPainter old) => false;
}

// ── Image header parsers ──────────────────────────────────────────
// These are module-level helpers so they are accessible from both
// [_SlotEditorScreenState] and can be reused without a dependency
// on internal FaceAligner methods.

/// Extracts (width, height) from raw JPEG or PNG bytes by reading
/// only the image header. Returns null if the format is unrecognised.
(int, int)? _parseImageDimensions(List<int> bytes) {
  if (bytes.length > 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    return _parseJpegDimensions(bytes);
  }
  if (bytes.length > 24 && bytes[0] == 0x89 && bytes[1] == 0x50) {
    final w =
        (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
    final h =
        (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
    return (w, h);
  }
  return null;
}

/// Scans a JPEG byte array for SOF0/SOF1/SOF2 markers to extract
/// the encoded image height and width.
(int, int)? _parseJpegDimensions(List<int> bytes) {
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
    i += 2 + segLen;
  }
  return null;
}
