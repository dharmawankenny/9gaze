// Gaze detail screen. Displays gaze_detail info as read-only text.
import 'dart:async';
// An l10n.update button in the header opens a bottom sheet that
// allows editing and writes changes back to the DB.

import 'package:flutter/material.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';
import 'package:flutter/scheduler.dart';
import 'package:drift/drift.dart' show Value;

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/app_database.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/models/gaze_layout.dart';
import 'package:kensa_9gaze/models/slot_key.dart';
import 'package:kensa_9gaze/repositories/gaze_text_overlays_repository.dart';
import 'package:kensa_9gaze/repositories/gaze_slots_repository.dart';
import 'package:kensa_9gaze/repositories/gazes_repository.dart';
import 'package:kensa_9gaze/screens/gaze_detail/update_gaze_sheet.dart';
import 'package:kensa_9gaze/screens/gaze_detail/widgets/gaze_direction_grid.dart';
import 'package:kensa_9gaze/widgets/glass_panel.dart';
import 'package:kensa_9gaze/screens/gaze_detail/widgets/vertical_gaze_column.dart';
import 'package:kensa_9gaze/services/gaze_exporter.dart';
import 'package:kensa_9gaze/services/image_storage.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_step.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_complete_dialog.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_scope.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_target.dart';
import 'package:kensa_9gaze/services/text_overlay_layout.dart';
import 'package:kensa_9gaze/services/thumbnail_renderer.dart';
import 'package:kensa_9gaze/utils/undo_redo_stack.dart';

/// Detail view for a single [Gaze] entry.
///
/// Displays gaze_detail info read-only. The Update button opens
/// [UpdateGazeSheet] which pops back with the refreshed [Gaze]
/// so this screen updates in place without a route push.
class GazeDetailScreen extends StatefulWidget {
  const GazeDetailScreen({super.key, required this.gaze});

  final Gaze gaze;

  @override
  State<GazeDetailScreen> createState() => _GazeDetailScreenState();
}

class _GazeDetailScreenState extends State<GazeDetailScreen> {
  double? _lastOverlayGridWidth;
  static const double _overlayHandleRadius = 14.0;

  late final GazesRepository _repo;
  late final GazeSlotsRepository _slotsRepo;
  late final GazeTextOverlaysRepository _overlayRepo;

  /// Mutable local copy; updated when the sheet returns a new row.
  late Gaze _current;

  late bool _compactMode;
  late bool _dualPrimary;

  /// Guard against concurrent flag writes.
  bool _flagsLoading = false;

  /// Guard against concurrent export calls.
  bool _exporting = false;
  bool _exportSuccessFlash = false;

  /// Edit flow stage:
  /// none -> normal view
  /// menu -> choose Rearrange or Add/Update Text
  /// rearrange -> drag-swap mode
  /// text -> text overlay editing mode
  _EditStage _editStage = _EditStage.none;

  /// Guard against concurrent save-edits calls.
  bool _savingEdits = false;

  /// Keeps unsaved swaps when a tour tooltip wraps the grid.
  final GlobalKey _gridKey = GlobalKey();

  /// Callback set by the grid to let this screen trigger commitEdits.
  VoidCallback? _commitEdits;
  VoidCallback? _commitReposition;
  VoidCallback? _undoReposition;
  VoidCallback? _redoReposition;
  VoidCallback? _undoRearrange;
  VoidCallback? _redoRearrange;

  /// Undo/redo availability in reposition mode.
  bool _canUndoReposition = false;
  bool _canRedoReposition = false;

  /// Undo/redo availability in rearrange mode.
  bool _canUndoRearrange = false;
  bool _canRedoRearrange = false;

  /// Slot key updates captured from grid commit.
  Map<int, String> _pendingSlotChanges = {};
  Map<int, SlotTransformPatch> _pendingRepositionChanges = {};

  /// Local overlay drafts used only in edit mode.
  List<_OverlayDraft> _overlayDrafts = [];
  List<_OverlayDraft> _overlayTextBaseline = [];
  int _overlayLocalIdSeed = -1;
  int? _selectedOverlayId;

  /// Undo/redo history for text edit mode.
  final UndoRedoStack<_TextEditorSnapshot> _textHistory = UndoRedoStack();
  _TextEditorSnapshot? _textGestureStart;

  /// Controlled input for selected overlay text.
  final TextEditingController _textInputController = TextEditingController();
  int? _textInputOverlayId;
  bool _isSyncingTextInput = false;

  /// Debounce typing so one typing burst becomes one history step.
  Timer? _textInputDebounce;
  _TextEditorSnapshot? _textTypingStart;

  /// Waits for the push animation before starting the detail showcase.
  Animation<double>? _routeAnimation;
  AnimationStatusListener? _routeStatusListener;

  @override
  void initState() {
    super.initState();
    _repo = GazesRepository(appDatabase);
    _slotsRepo = GazeSlotsRepository(appDatabase);
    _overlayRepo = GazeTextOverlaysRepository(appDatabase);
    _current = widget.gaze;
    _compactMode = _current.isCompact;
    _dualPrimary = _current.isDoublePrimary;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scheduleDetailOnboardingShowcase();
    });
  }

  /// Starts the grid highlight after the push animation.
  ///
  /// A showcase started during the route transition is inserted under the
  /// new page, so this waits until the route is current.
  void _scheduleDetailOnboardingShowcase() {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.status == AnimationStatus.completed) {
      _startDetailOnboardingShowcase();
      return;
    }
    _routeAnimation = animation;
    _routeStatusListener = (status) {
      if (status != AnimationStatus.completed || !mounted) return;
      animation.removeStatusListener(_routeStatusListener!);
      _routeStatusListener = null;
      _startDetailOnboardingShowcase();
    };
    animation.addStatusListener(_routeStatusListener!);
  }

  /// Dismisses any leftover overlay and starts the active detail step.
  void _startDetailOnboardingShowcase() {
    final onboarding = OnboardingScope.maybeOf(context);
    final step = onboarding?.currentStep;
    if (onboarding == null ||
        !onboarding.isActive ||
        step == null ||
        !step.isGazeDetailIntro) {
      return;
    }
    onboarding.dismissShowcase();
    onboarding.startShowcaseForCurrentStep();
  }

  @override
  void dispose() {
    if (_routeStatusListener != null) {
      _routeAnimation?.removeStatusListener(_routeStatusListener!);
    }
    _textInputDebounce?.cancel();
    _textInputController.dispose();
    super.dispose();
  }

  /// Persists both flag values to the DB, updating local state
  /// optimistically so the UI responds instantly.
  ///
  /// The two flags are mutually exclusive: enabling one forces the
  /// other off. This is enforced here so both the DB write and the
  /// local state stay consistent regardless of which toggle fired.
  Future<void> _handleFlagChanged({bool? compact, bool? doublePrimary}) async {
    if (_flagsLoading) return;

    // Mutual exclusion: turning one on always turns the other off.
    late final bool nextCompact;
    late final bool nextDouble;
    if (compact != null) {
      nextCompact = compact;
      nextDouble = compact ? false : _dualPrimary;
    } else if (doublePrimary != null) {
      nextDouble = doublePrimary;
      nextCompact = doublePrimary ? false : _compactMode;
    } else {
      nextCompact = _compactMode;
      nextDouble = _dualPrimary;
    }

    setState(() {
      _compactMode = nextCompact;
      _dualPrimary = nextDouble;
      _current = _current.copyWith(
        isCompact: nextCompact,
        isDoublePrimary: nextDouble,
      );
      _flagsLoading = true;
    });

    await _repo.updateFlags(
      _current.id,
      isCompact: nextCompact,
      isDoublePrimary: nextDouble,
    );

    if (mounted) setState(() => _flagsLoading = false);
  }

  /// Grows or shrinks the vertical stack. Removing a filled tail
  /// cell asks first, then deletes that photo.
  Future<void> _handleVerticalCount(int next) async {
    final clamped = next.clamp(kVerticalSlotMin, kVerticalSlotMax);
    final current = _current.verticalCount.clamp(
      kVerticalSlotMin,
      kVerticalSlotMax,
    );
    if (clamped == current || _flagsLoading) return;

    if (clamped < current) {
      final slots = await _slotsRepo.getAllForGaze(_current.id);
      final doomed = slots.where((slot) {
        final key = SlotKey.values.where((item) => item.name == slot.slotKey);
        if (key.isEmpty) return false;
        final index = verticalSlotIndex(key.first);
        return index != null && index >= clamped;
      }).toList();
      if (doomed.isNotEmpty && mounted) {
        final l10n = AppLocalizations.of(context)!;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: kGlassSheet,
            title: Text(l10n.verticalRemoveTitle),
            content: Text(l10n.verticalRemoveMessage),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.delete),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
      }
      for (final slot in doomed) {
        await ImageStorage.deleteSlotFile(slot.imagePath);
        await ImageStorage.deleteThumbnails(slot.imagePath);
        await _slotsRepo.deleteById(slot.id);
      }
    }

    await _repo.updateVerticalCount(_current.id, clamped);
    final updated = await _repo.getById(_current.id);
    if (!mounted) return;
    setState(() => _current = updated);
  }

  /// Renders the 3×3 collage and exports it to the device gallery.
  ///
  /// Fetches all slot rows for the current gaze, delegates rendering
  /// to [GazeExporter]. On failure shows a SnackBar; success uses
  /// the bottom button flash state like [SlotEditorScreen] export.
  Future<bool> _handleSaveToGallery() async {
    final l10n = AppLocalizations.of(context)!;
    if (_exporting) return false;
    setState(() {
      _exporting = true;
      _exportSuccessFlash = false;
    });

    try {
      final slots = await _slotsRepo.getAllForGaze(_current.id);
      final overlays = await _overlayRepo.getForGaze(_current.id);
      final gazeForExport = _current.copyWith(
        isCompact: _compactMode,
        isDoublePrimary: _dualPrimary,
      );
      final result = await GazeExporter.export(
        gaze: gazeForExport,
        slots: slots,
        overlays: overlays,
        locale: Localizations.localeOf(context),
        referenceFrameWidth: _lastOverlayGridWidth,
      );

      if (!mounted) return false;
      if (result.success) {
        setState(() => _exportSuccessFlash = true);
        Future<void>.delayed(const Duration(seconds: 2), () {
          if (!mounted) return;
          setState(() => _exportSuccessFlash = false);
        });
        return true;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(
            l10n.exportFailed(result.error ?? ''),
            style: AppText.style(color: kWhite),
          ),
        ),
      );
      return false;
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  bool get _isAnyEditMode => _editStage != _EditStage.none;
  bool get _isRepositionMode => _editStage == _EditStage.reposition;
  bool get _isRearrangeMode => _editStage == _EditStage.rearrange;
  bool get _isTextMode => _editStage == _EditStage.text;
  bool get _isEditMenuMode => _editStage == _EditStage.menu;

  String _getGazeDetailScreenTitle() {
    if (_isEditMenuMode) {
      return AppLocalizations.of(context)!.editGaze;
    } else if (_isRepositionMode) {
      return AppLocalizations.of(context)!.editReposition;
    } else if (_isRearrangeMode) {
      return AppLocalizations.of(context)!.editRearrange;
    } else if (_isTextMode) {
      return AppLocalizations.of(context)!.editTexts;
    }
    return AppLocalizations.of(context)!.gazeDetails;
  }

  /// Enters edit menu (step 1) or exits all edit modes.
  Future<void> _handleToggleEditMode() async {
    if (_savingEdits) return;
    if (_isAnyEditMode) {
      final rewindTour = _isMidBulkEditTour();
      setState(() {
        _editStage = _EditStage.none;
        _overlayDrafts = [];
        _overlayTextBaseline = [];
        _selectedOverlayId = null;
        _textHistory.clear();
        _textGestureStart = null;
        _textInputDebounce?.cancel();
        _textInputDebounce = null;
        _textTypingStart = null;
        _pendingSlotChanges = {};
        _pendingRepositionChanges = {};
      });
      if (rewindTour) _rewindBulkTourToEditButton();
      return;
    }
    final rows = await _overlayRepo.getForGaze(_current.id);
    if (!mounted) return;
    setState(() {
      _editStage = _EditStage.menu;
      _overlayDrafts = rows
          .map(
            (r) => _OverlayDraft(
              localId: r.id,
              text: r.content,
              x: r.x,
              y: r.y,
              scale: r.scale,
              textColor: r.textColor,
              bgColor: r.bgColor,
              zIndex: r.zIndex,
            ),
          )
          .toList();
      _overlayTextBaseline = _cloneDrafts(_overlayDrafts);
      _selectedOverlayId = _overlayDrafts.isEmpty
          ? null
          : _overlayDrafts.last.localId;
      _textHistory.clear();
      _textGestureStart = null;
      _textInputDebounce?.cancel();
      _textInputDebounce = null;
      _textTypingStart = null;
      _pendingSlotChanges = {};
      _pendingRepositionChanges = {};
    });
  }

  /// True while the tour is inside edit mode, before the Done step.
  bool _isMidBulkEditTour() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true) return false;
    final step = onboarding!.currentStep;
    if (step == OnboardingStep.detailEditMenu ||
        step == OnboardingStep.detailReposition ||
        step == OnboardingStep.detailRearrange) {
      return true;
    }
    return step == OnboardingStep.detailText &&
        onboarding.bulkFocus != OnboardingBulkFocus.exit;
  }

  /// True while the tour is waiting for the Done tap.
  bool _isOnboardingTextExit() {
    final onboarding = OnboardingScope.maybeOf(context);
    return onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailText &&
        onboarding.bulkFocus == OnboardingBulkFocus.exit;
  }

  /// True while the tour is waiting for the Add Text tap.
  bool _isOnboardingTextAdd() {
    final onboarding = OnboardingScope.maybeOf(context);
    return onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailText &&
        onboarding.bulkFocus == OnboardingBulkFocus.primary;
  }

  /// True when the header action must run from the showcase tap.
  bool _tourOwnsHeaderAction() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true) return false;
    final step = onboarding!.currentStep;
    if (!_isAnyEditMode && step == OnboardingStep.detailBulkEditButton) {
      return true;
    }
    if (onboarding.bulkFocus != OnboardingBulkFocus.save) return false;
    if (_isRepositionMode && step == OnboardingStep.detailReposition) {
      return true;
    }
    if (_isRearrangeMode && step == OnboardingStep.detailRearrange) {
      return true;
    }
    return _isTextMode && step == OnboardingStep.detailText;
  }

  /// Sends a cancelled bulk-edit step back to its first highlight.
  void _rewindBulkTourToEditButton() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null || !onboarding.isActive) return;
    onboarding.dismissShowcase();
    onboarding.advance(step: OnboardingStep.detailBulkEditButton);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Re-opens the mode the user just cancelled so the tour can continue.
  void _restoreBulkEditModeAfterCancel(OnboardingStep step) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true || onboarding!.currentStep != step) {
      return;
    }
    onboarding.dismissShowcase();
    onboarding.setBulkFocus(OnboardingBulkFocus.primary);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (OnboardingScope.maybeOf(context)?.currentStep != step) return;
      if (step == OnboardingStep.detailReposition) {
        _handleEnterRepositionMode();
      } else if (step == OnboardingStep.detailRearrange) {
        _handleEnterRearrangeMode();
      } else if (step == OnboardingStep.detailText) {
        _handleEnterTextMode();
      }
      OnboardingScope.maybeOf(context)?.startShowcaseForCurrentStep();
    });
  }

  /// Runs [action] after the current frame when called during build.
  void _deferCoach(VoidCallback action) {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        action();
      });
      return;
    }
    action();
  }

  /// True when [step] matches the edit mode currently on screen.
  bool _isInBulkStepMode(OnboardingStep step) {
    return switch (step) {
      OnboardingStep.detailReposition => _isRepositionMode,
      OnboardingStep.detailRearrange => _isRearrangeMode,
      OnboardingStep.detailText => _isTextMode,
      _ => false,
    };
  }

  /// Drops the save highlight when the pending edit is cleared.
  void _revertBulkSaveHighlight(OnboardingStep step) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true || onboarding!.currentStep != step) {
      return;
    }
    if (!_isInBulkStepMode(step)) return;
    if (onboarding.bulkFocus != OnboardingBulkFocus.save) return;
    onboarding.dismissShowcase();
    onboarding.setBulkFocus(OnboardingBulkFocus.primary);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Moves the rearrange tip to Save after a real swap.
  void _syncRearrangeCoach(Map<int, String> changes) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true ||
        onboarding!.currentStep != OnboardingStep.detailRearrange) {
      return;
    }
    if (changes.isEmpty) {
      _revertBulkSaveHighlight(OnboardingStep.detailRearrange);
      return;
    }
    if (onboarding.bulkFocus != OnboardingBulkFocus.primary) return;
    onboarding.dismissShowcase();
    onboarding.setBulkFocus(OnboardingBulkFocus.save);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Moves the reposition tip to Save after a gesture lands.
  void _promoteRepositionCoachToSave() {
    if (!_isRepositionMode || _pendingRepositionChanges.isEmpty) return;
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true ||
        onboarding!.currentStep != OnboardingStep.detailReposition ||
        onboarding.bulkFocus != OnboardingBulkFocus.primary) {
      return;
    }
    onboarding.dismissShowcase();
    onboarding.setBulkFocus(OnboardingBulkFocus.save);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Header Edit or Save, unless the tour handles that tap itself.
  void _handleHeaderActionTap() {
    if (_tourOwnsHeaderAction()) return;
    if (_isAnyEditMode) {
      if (!_canSaveCurrentEditStage) return;
      if (_isRepositionMode) {
        _handleSaveRepositionMode();
      } else if (_isRearrangeMode) {
        _handleSaveRearrangeMode();
      } else {
        _handleSaveTextMode();
      }
      return;
    }
    _handleToggleEditMode();
  }

  /// Opens the edit menu and shows the three-mode tip.
  Future<void> _handleOnboardingOpenEdit() async {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailBulkEditButton) {
      onboarding.advance(step: OnboardingStep.detailEditMenu);
    }
    await _handleToggleEditMode();
    if (!mounted) return;
    OnboardingScope.maybeOf(context)?.startShowcaseForCurrentStep();
  }

  /// True while a mode button tap must come from the showcase.
  bool _tourOwnsModeButton() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive != true) return false;
    final step = onboarding!.currentStep;
    if (step == OnboardingStep.detailEditMenu) return true;
    if (onboarding.bulkFocus != OnboardingBulkFocus.pickMode) return false;
    return step == OnboardingStep.detailReposition ||
        step == OnboardingStep.detailRearrange ||
        step == OnboardingStep.detailText;
  }

  /// Leaves the three-mode tip and highlights Reposition.
  void _handleOnboardingEnterReposition() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null || !onboarding.isActive) return;
    onboarding.advance(step: OnboardingStep.detailReposition);
    onboarding.setBulkFocus(OnboardingBulkFocus.pickMode);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Opens reposition after the tour highlights that button.
  void _handleOnboardingOpenReposition() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailReposition) {
      onboarding.dismissShowcase();
      onboarding.setBulkFocus(OnboardingBulkFocus.primary);
    }
    _handleEnterRepositionMode();
    onboarding?.startShowcaseForCurrentStep();
  }

  /// Opens rearrange after the tour highlights that button.
  void _handleOnboardingOpenRearrange() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailRearrange) {
      onboarding.dismissShowcase();
      onboarding.setBulkFocus(OnboardingBulkFocus.primary);
    }
    _handleEnterRearrangeMode();
    onboarding?.startShowcaseForCurrentStep();
  }

  /// Opens text mode after the tour highlights that button.
  void _handleOnboardingOpenText() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailText) {
      onboarding.dismissShowcase();
      onboarding.setBulkFocus(OnboardingBulkFocus.primary);
    }
    _handleEnterTextMode();
    onboarding?.startShowcaseForCurrentStep();
  }

  /// Highlights the next mode button once the menu is on screen again.
  void _showBulkModePick(OnboardingStep step) {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null || !onboarding.isActive) return;
    if (onboarding.currentStep != step) {
      onboarding.advance(step: step);
    }
    onboarding.setBulkFocus(OnboardingBulkFocus.pickMode);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Saves reposition edits, then highlights Rearrange.
  Future<void> _handleOnboardingSaveReposition() async {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailReposition) {
      onboarding.advance(step: OnboardingStep.detailRearrange);
      onboarding.setBulkFocus(OnboardingBulkFocus.pickMode);
    }
    await _handleSaveRepositionMode();
    if (!mounted) return;
    _showBulkModePick(OnboardingStep.detailRearrange);
  }

  /// Saves the swap, then highlights Texts.
  Future<void> _handleOnboardingSaveRearrange() async {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailRearrange) {
      onboarding.advance(step: OnboardingStep.detailText);
      onboarding.setBulkFocus(OnboardingBulkFocus.pickMode);
    }
    await _handleSaveRearrangeMode();
    if (!mounted) return;
    _showBulkModePick(OnboardingStep.detailText);
  }

  /// Adds a label, then explains how to place it.
  void _handleOnboardingAddText() {
    _handleAddOverlay();
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null || !onboarding.isActive) return;
    onboarding.dismissShowcase();
    onboarding.setBulkFocus(OnboardingBulkFocus.coach);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Moves the text tip from the panel onto Save.
  void _handleOnboardingTextReadyToSave() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null || !onboarding.isActive) return;
    if (!_hasTextDraftChanges) {
      onboarding.startShowcaseForCurrentStep();
      return;
    }
    onboarding.setBulkFocus(OnboardingBulkFocus.save);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Saves the label, then highlights Done.
  Future<void> _handleOnboardingSaveText() async {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailText) {
      onboarding.dismissShowcase();
      onboarding.setBulkFocus(OnboardingBulkFocus.exit);
    }
    await _handleSaveTextMode();
    if (!mounted) return;
    OnboardingScope.maybeOf(context)?.startShowcaseForCurrentStep();
  }

  /// Leaves edit mode and highlights Export to Gallery.
  void _handleOnboardingExitEdit() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailText) {
      onboarding.advance(step: OnboardingStep.detailExport);
    }
    _handleToggleEditMode();
    OnboardingScope.maybeOf(context)?.startShowcaseForCurrentStep();
  }

  /// True while the tour is waiting for the export tap.
  bool _isOnboardingExportStep() {
    final onboarding = OnboardingScope.maybeOf(context);
    return onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.detailExport;
  }

  /// Exports the grid, then shows the closing dialog.
  Future<void> _handleOnboardingExport() async {
    final saved = await _handleSaveToGallery();
    if (!mounted) return;
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding == null ||
        !onboarding.isActive ||
        onboarding.currentStep != OnboardingStep.detailExport) {
      return;
    }
    if (!saved) {
      onboarding.startShowcaseForCurrentStep();
      return;
    }
    onboarding.dismissShowcase();
    onboarding.advance(step: OnboardingStep.complete);
    await OnboardingCompleteDialog.show(context);
    if (!mounted) return;
    await OnboardingScope.maybeOf(context)?.complete();
  }

  /// Highlights the header control for the active bulk-edit step.
  Widget _wrapHeaderActionForTour(Widget child) {
    if (!_isAnyEditMode) {
      return OnboardingTarget(
        step: OnboardingStep.detailBulkEditButton,
        targetBorderRadius: BorderRadius.circular(20),
        enableAutoScroll: true,
        scrollAlignment: 0.15,
        onTargetTap: _handleOnboardingOpenEdit,
        child: child,
      );
    }
    if (_isRepositionMode) {
      return OnboardingTarget(
        step: OnboardingStep.detailReposition,
        isShown: (onboarding) =>
            onboarding.bulkFocus == OnboardingBulkFocus.save,
        forceTapToAdvance: true,
        targetBorderRadius: BorderRadius.circular(20),
        onTargetTap: _handleOnboardingSaveReposition,
        child: child,
      );
    }
    if (_isRearrangeMode) {
      return OnboardingTarget(
        step: OnboardingStep.detailRearrange,
        isShown: (onboarding) =>
            onboarding.bulkFocus == OnboardingBulkFocus.save,
        forceTapToAdvance: true,
        targetBorderRadius: BorderRadius.circular(20),
        onTargetTap: _handleOnboardingSaveRearrange,
        child: child,
      );
    }
    if (_isTextMode) {
      return OnboardingTarget(
        step: OnboardingStep.detailText,
        isShown: (onboarding) =>
            onboarding.bulkFocus == OnboardingBulkFocus.save,
        forceTapToAdvance: true,
        tooltipPosition: TooltipPosition.bottom,
        targetBorderRadius: BorderRadius.circular(20),
        onTargetTap: _handleOnboardingSaveText,
        child: child,
      );
    }
    return child;
  }

  void _captureRepositionChanges(Map<int, SlotTransformPatch> updates) {
    _pendingRepositionChanges = updates;
  }

  void _setStateSafely(VoidCallback fn) {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(fn);
      });
      return;
    }
    setState(fn);
  }

  void _capturePendingRepositionChanges(Map<int, SlotTransformPatch> updates) {
    _pendingRepositionChanges = updates;
    _setStateSafely(() {});
    if (updates.isEmpty) {
      _deferCoach(
        () => _revertBulkSaveHighlight(OnboardingStep.detailReposition),
      );
    }
  }

  void _handleEnterRepositionMode() {
    if (_savingEdits) return;
    setState(() {
      _pendingRepositionChanges = {};
      _canUndoReposition = false;
      _canRedoReposition = false;
      _editStage = _EditStage.reposition;
    });
  }

  void _handleCancelRepositionMode() {
    if (_savingEdits) return;
    setState(() {
      _pendingRepositionChanges = {};
      _canUndoReposition = false;
      _canRedoReposition = false;
      _editStage = _EditStage.menu;
    });
    _restoreBulkEditModeAfterCancel(OnboardingStep.detailReposition);
  }

  Future<void> _handleSaveRepositionMode() async {
    if (_savingEdits) return;
    _commitReposition?.call();
    setState(() => _savingEdits = true);
    try {
      if (_pendingRepositionChanges.isNotEmpty) {
        final slots = await _slotsRepo.getAllForGaze(_current.id);
        final slotById = {for (final s in slots) s.id: s};
        for (final entry in _pendingRepositionChanges.entries) {
          final slot = slotById[entry.key];
          if (slot == null) continue;
          final patch = entry.value;
          if (!_hasTransformChanged(slot, patch)) {
            continue;
          }
          try {
            await ImageStorage.generateThumbnails(
              relPath: slot.imagePath,
              params: SlotTransformParams(
                sourceWidth: slot.sourceWidth,
                sourceHeight: slot.sourceHeight,
                translateX: patch.translateX,
                translateY: patch.translateY,
                scale: patch.scale,
                rotation: patch.rotation,
                eyeLeftX: slot.eyeLeftX,
                eyeLeftY: slot.eyeLeftY,
                eyeRightX: slot.eyeRightX,
                eyeRightY: slot.eyeRightY,
              ),
            );
          } catch (_) {}
          await _slotsRepo.updateTransform(
            slot.id,
            translateX: patch.translateX,
            translateY: patch.translateY,
            scale: patch.scale,
            rotation: patch.rotation,
          );
        }
      }
      if (!mounted) return;
      // Exit reposition mode only after all DB writes + thumbnails complete,
      // so UI stays in full-resolution rendering while save is in-flight.
      setState(() {
        _pendingRepositionChanges = {};
        _canUndoReposition = false;
        _canRedoReposition = false;
        _editStage = _EditStage.menu;
      });
    } finally {
      if (mounted) setState(() => _savingEdits = false);
    }
  }

  bool _hasTransformChanged(GazeSlot slot, SlotTransformPatch patch) {
    const eps = 0.000001;
    return (slot.translateX - patch.translateX).abs() > eps ||
        (slot.translateY - patch.translateY).abs() > eps ||
        (slot.scale - patch.scale).abs() > eps ||
        (slot.rotation - patch.rotation).abs() > eps;
  }

  bool get _canUndoText => _textHistory.canUndo;
  bool get _canRedoText => _textHistory.canRedo;

  _TextEditorSnapshot _captureTextSnapshot() {
    return _TextEditorSnapshot(
      drafts: _cloneDrafts(_overlayDrafts),
      selectedOverlayId: _selectedOverlayId,
    );
  }

  bool _sameTextSnapshot(_TextEditorSnapshot a, _TextEditorSnapshot b) {
    if (a.selectedOverlayId != b.selectedOverlayId) return false;
    if (a.drafts.length != b.drafts.length) return false;
    const eps = 0.000001;
    for (var i = 0; i < a.drafts.length; i++) {
      final x = a.drafts[i];
      final y = b.drafts[i];
      if (x.localId != y.localId ||
          x.text != y.text ||
          (x.x - y.x).abs() > eps ||
          (x.y - y.y).abs() > eps ||
          (x.scale - y.scale).abs() > eps ||
          x.textColor != y.textColor ||
          x.bgColor != y.bgColor ||
          x.zIndex != y.zIndex) {
        return false;
      }
    }
    return true;
  }

  void _restoreTextSnapshot(_TextEditorSnapshot snapshot) {
    setState(() {
      _overlayDrafts = _cloneDrafts(snapshot.drafts);
      _selectedOverlayId = snapshot.selectedOverlayId;
    });
    _syncTextInputController();
  }

  void _pushTextHistoryIfChanged(_TextEditorSnapshot before) {
    final after = _captureTextSnapshot();
    if (_sameTextSnapshot(before, after)) return;
    _textHistory.push(before);
    _setStateSafely(() {});
  }

  void _syncTextInputController() {
    final selected = _selectedOverlay;
    final nextId = selected?.localId;
    final nextText = selected?.text ?? '';
    if (_textInputOverlayId == nextId &&
        _textInputController.text == nextText) {
      return;
    }
    _isSyncingTextInput = true;
    _textInputOverlayId = nextId;
    _textInputController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _isSyncingTextInput = false;
  }

  void _flushPendingTextInputHistory() {
    _textInputDebounce?.cancel();
    _textInputDebounce = null;
    final before = _textTypingStart;
    _textTypingStart = null;
    if (before != null) {
      _pushTextHistoryIfChanged(before);
    }
  }

  void _scheduleTextInputHistoryPush() {
    _textInputDebounce?.cancel();
    _textInputDebounce = Timer(const Duration(milliseconds: 500), () {
      _textInputDebounce = null;
      final before = _textTypingStart;
      _textTypingStart = null;
      if (before != null) {
        _pushTextHistoryIfChanged(before);
      }
    });
  }

  void _undoText() {
    if (_savingEdits) return;
    _flushPendingTextInputHistory();
    final prior = _textHistory.undo(_captureTextSnapshot());
    if (prior == null) return;
    _restoreTextSnapshot(prior);
  }

  void _redoText() {
    if (_savingEdits) return;
    _flushPendingTextInputHistory();
    final next = _textHistory.redo(_captureTextSnapshot());
    if (next == null) return;
    _restoreTextSnapshot(next);
  }

  bool get _hasTextDraftChanges {
    if (_overlayDrafts.length != _overlayTextBaseline.length) return true;
    for (var i = 0; i < _overlayDrafts.length; i++) {
      final a = _overlayDrafts[i];
      final b = _overlayTextBaseline[i];
      if (a.localId != b.localId ||
          a.text != b.text ||
          (a.x - b.x).abs() > 0.000001 ||
          (a.y - b.y).abs() > 0.000001 ||
          (a.scale - b.scale).abs() > 0.000001 ||
          a.textColor != b.textColor ||
          a.bgColor != b.bgColor ||
          a.zIndex != b.zIndex) {
        return true;
      }
    }
    return false;
  }

  bool get _canSaveCurrentEditStage {
    if (_isRepositionMode) return _pendingRepositionChanges.isNotEmpty;
    if (_isRearrangeMode) return _pendingSlotChanges.isNotEmpty;
    if (_isTextMode) return _hasTextDraftChanges;
    return false;
  }

  void _handleEnterRearrangeMode() {
    if (_savingEdits) return;
    setState(() {
      _pendingSlotChanges = {};
      _canUndoRearrange = false;
      _canRedoRearrange = false;
      _editStage = _EditStage.rearrange;
    });
  }

  void _handleCancelRearrangeMode() {
    if (_savingEdits) return;
    setState(() {
      // Grid pending map resets when isEditMode flips true -> false.
      _pendingSlotChanges = {};
      _canUndoRearrange = false;
      _canRedoRearrange = false;
      _editStage = _EditStage.menu;
    });
    _restoreBulkEditModeAfterCancel(OnboardingStep.detailRearrange);
  }

  Future<void> _handleSaveRearrangeMode() async {
    if (_savingEdits) return;
    _commitEdits?.call();
    setState(() => _savingEdits = true);
    try {
      if (_pendingSlotChanges.isNotEmpty) {
        await _slotsRepo.reorderSlots(_pendingSlotChanges);
      }
      if (!mounted) return;
      setState(() {
        _pendingSlotChanges = {};
        _canUndoRearrange = false;
        _canRedoRearrange = false;
        _editStage = _EditStage.menu;
      });
    } finally {
      if (mounted) setState(() => _savingEdits = false);
    }
  }

  void _handleEnterTextMode() {
    if (_savingEdits) return;
    setState(() {
      _overlayTextBaseline = _cloneDrafts(_overlayDrafts);
      _textHistory.clear();
      _textGestureStart = null;
      _textInputDebounce?.cancel();
      _textInputDebounce = null;
      _textTypingStart = null;
      _editStage = _EditStage.text;
    });
    _syncTextInputController();
  }

  void _handleCancelTextMode() {
    if (_savingEdits) return;
    setState(() {
      _overlayDrafts = _cloneDrafts(_overlayTextBaseline);
      _selectedOverlayId = _overlayDrafts.isEmpty
          ? null
          : _overlayDrafts.last.localId;
      _textHistory.clear();
      _textGestureStart = null;
      _textInputDebounce?.cancel();
      _textInputDebounce = null;
      _textTypingStart = null;
      _editStage = _EditStage.menu;
    });
    _syncTextInputController();
    _restoreBulkEditModeAfterCancel(OnboardingStep.detailText);
  }

  void _captureSlotEditChanges(Map<int, String> changes) {
    _pendingSlotChanges = changes;
  }

  void _capturePendingReorderChanges(Map<int, String> changes) {
    _pendingSlotChanges = changes;
    _setStateSafely(() {});
    _deferCoach(() => _syncRearrangeCoach(changes));
  }

  Future<void> _handleSaveTextMode() async {
    if (_savingEdits) return;
    _flushPendingTextInputHistory();
    setState(() => _savingEdits = true);
    try {
      final overlayRows = _overlayDrafts
          .asMap()
          .entries
          .map(
            (entry) => GazeTextOverlaysCompanion.insert(
              gazeId: _current.id,
              content: Value(entry.value.text),
              x: Value(entry.value.x),
              y: Value(entry.value.y),
              scale: Value(entry.value.scale),
              textColor: Value(entry.value.textColor),
              bgColor: Value(entry.value.bgColor),
              zIndex: Value(entry.key),
              updatedAt: Value(DateTime.now()),
            ),
          )
          .toList();
      await _overlayRepo.replaceAllForGaze(_current.id, overlayRows);
      if (!mounted) return;
      setState(() {
        _overlayTextBaseline = _cloneDrafts(_overlayDrafts);
        _textHistory.clear();
        _textGestureStart = null;
        _textInputDebounce?.cancel();
        _textInputDebounce = null;
        _textTypingStart = null;
        _editStage = _EditStage.menu;
      });
    } finally {
      if (mounted) {
        setState(() {
          _savingEdits = false;
        });
      }
    }
  }

  /// Opens the update sheet and refreshes [_current] on save.
  Future<void> _handleOpenUpdateSheet() async {
    final updated = await showModalBottomSheet<Gaze>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      sheetAnimationStyle: AppTheme.sheetMotion,
      builder: (_) => UpdateGazeSheet(gaze: _current),
    );

    if (updated != null && mounted) {
      setState(() => _current = updated);
    }
  }

  void _handleAddOverlay() {
    if (!_isTextMode) return;
    final before = _captureTextSnapshot();
    final draft = _OverlayDraft(
      localId: _overlayLocalIdSeed--,
      text: AppLocalizations.of(context)!.textDefault,
      x: 0.5,
      y: 0.5,
      scale: 1.0,
      textColor: 0xFFFFFFFF,
      bgColor: 0xAA000000,
      zIndex: _overlayDrafts.length,
    );
    setState(() {
      _overlayDrafts = [..._overlayDrafts, draft];
      _selectedOverlayId = draft.localId;
    });
    _pushTextHistoryIfChanged(before);
  }

  void _handleDeleteOverlay() {
    final id = _selectedOverlayId;
    if (id == null) return;
    final before = _captureTextSnapshot();
    setState(() {
      _overlayDrafts = _overlayDrafts.where((o) => o.localId != id).toList();
      _selectedOverlayId = _overlayDrafts.isEmpty
          ? null
          : _overlayDrafts.last.localId;
    });
    _pushTextHistoryIfChanged(before);
  }

  _OverlayDraft? get _selectedOverlay {
    final id = _selectedOverlayId;
    if (id == null) return null;
    for (final ov in _overlayDrafts) {
      if (ov.localId == id) return ov;
    }
    return null;
  }

  Size _measureOverlaySize({
    required _OverlayDraft overlay,
    required double gridWidth,
  }) {
    return _measureOverlaySizeFromText(
      text: overlay.text,
      textColor: overlay.textColor,
      scale: overlay.scale,
      gridWidth: gridWidth,
    );
  }

  Size _measureOverlaySizeFromText({
    required String text,
    required int textColor,
    required double scale,
    required double gridWidth,
  }) {
    final layout = TextOverlayLayout.compute(
      text: text,
      textColor: textColor,
      scale: scale,
      normalizedX: 0,
      normalizedY: 0,
      frameWidth: gridWidth,
      frameHeight: gridWidth,
      locale: Localizations.localeOf(context),
    );
    return Size(layout.boxWidth, layout.boxHeight);
  }

  double _clampOverlayLeft(double left, double width, double gridWidth) {
    const minVisiblePx = 4.0;
    final minLeft = -(width - minVisiblePx);
    final maxLeft = gridWidth - minVisiblePx;
    return left.clamp(minLeft, maxLeft);
  }

  double _clampOverlayTop(double top, double height, double gridHeight) {
    const minVisiblePx = 4.0;
    final minTop = -(height - minVisiblePx);
    final maxTop = gridHeight - minVisiblePx;
    return top.clamp(minTop, maxTop);
  }

  Widget _buildOverlayLayer(double gridWidth, double gridHeight) {
    _lastOverlayGridWidth = gridWidth;
    // Overlay should only capture gestures in text edit mode.
    // In all other modes, pass pointers through so slot taps/drags
    // work even when user touches on top of text overlays.
    final passThroughOverlay = !_isTextMode;
    final overlays = _isTextMode ? _overlayDrafts : null;
    if (_isTextMode) {
      return Stack(
        children: overlays!.map((ov) {
          final isSelected = ov.localId == _selectedOverlayId;
          final layout = TextOverlayLayout.compute(
            text: ov.text,
            textColor: ov.textColor,
            scale: ov.scale,
            normalizedX: ov.x,
            normalizedY: ov.y,
            frameWidth: gridWidth,
            frameHeight: gridHeight,
            locale: Localizations.localeOf(context),
          );
          final overlaySize = Size(layout.boxWidth, layout.boxHeight);
          final left = layout.left;
          final top = layout.top;
          // Keep text scale proportional to grid width so export can
          // mirror it 1:1 by using the same width ratio.
          return Positioned(
            left: left - _overlayHandleRadius,
            top: top - _overlayHandleRadius,
            child: GestureDetector(
              onTap: () {
                if (_selectedOverlayId == ov.localId) return;
                final before = _captureTextSnapshot();
                setState(() => _selectedOverlayId = ov.localId);
                _pushTextHistoryIfChanged(before);
              },
              onPanStart: (_) {
                _textGestureStart = _captureTextSnapshot();
              },
              onPanUpdate: (d) {
                setState(() {
                  final currentLeft = ov.x * gridWidth;
                  final currentTop = ov.y * gridHeight;
                  final nextLeft = _clampOverlayLeft(
                    currentLeft + d.delta.dx,
                    overlaySize.width,
                    gridWidth,
                  );
                  final nextTop = _clampOverlayTop(
                    currentTop + d.delta.dy,
                    overlaySize.height,
                    gridHeight,
                  );
                  ov.x = nextLeft / gridWidth;
                  ov.y = nextTop / gridHeight;
                });
              },
              onPanEnd: (_) {
                final before = _textGestureStart;
                _textGestureStart = null;
                if (before != null) _pushTextHistoryIfChanged(before);
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  SizedBox(
                    width: overlaySize.width + (_overlayHandleRadius * 2),
                    height: overlaySize.height + (_overlayHandleRadius * 2),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (isSelected)
                          Positioned(
                            left: _overlayHandleRadius,
                            top: _overlayHandleRadius,
                            right: _overlayHandleRadius,
                            bottom: _overlayHandleRadius,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: kAccentBlue,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          left: _overlayHandleRadius,
                          top: _overlayHandleRadius,
                          child: SizedBox(
                            width: layout.boxWidth,
                            height: layout.boxHeight,
                            child: CustomPaint(
                              painter: TextOverlayBoxPainter(
                                layout: layout,
                                bgColor: ov.bgColor,
                              ),
                            ),
                          ),
                        ),
                        if (isSelected) ...[
                          Positioned(
                            left: 0,
                            top: 0,
                            child: _ResizeHandle(
                              onPanStart: () {
                                _textGestureStart = _captureTextSnapshot();
                              },
                              onPanUpdate: (delta) {
                                setState(() {
                                  final oldSize = _measureOverlaySize(
                                    overlay: ov,
                                    gridWidth: gridWidth,
                                  );
                                  final oldLeft = ov.x * gridWidth;
                                  final oldTop = ov.y * gridHeight;
                                  final oldRight = oldLeft + oldSize.width;
                                  final oldBottom = oldTop + oldSize.height;
                                  final next =
                                      ov.scale + (-(delta.dx + delta.dy) / 220);
                                  ov.scale = next.clamp(0.5, 4.0);
                                  final newSize = _measureOverlaySizeFromText(
                                    text: ov.text,
                                    textColor: ov.textColor,
                                    scale: ov.scale,
                                    gridWidth: gridWidth,
                                  );
                                  final nextLeft = _clampOverlayLeft(
                                    oldRight - newSize.width,
                                    newSize.width,
                                    gridWidth,
                                  );
                                  final nextTop = _clampOverlayTop(
                                    oldBottom - newSize.height,
                                    newSize.height,
                                    gridHeight,
                                  );
                                  ov.x = nextLeft / gridWidth;
                                  ov.y = nextTop / gridHeight;
                                });
                              },
                              onPanEnd: () {
                                final before = _textGestureStart;
                                _textGestureStart = null;
                                if (before != null) {
                                  _pushTextHistoryIfChanged(before);
                                }
                              },
                            ),
                          ),
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: _ResizeHandle(
                              onPanStart: () {
                                _textGestureStart = _captureTextSnapshot();
                              },
                              onPanUpdate: (delta) {
                                setState(() {
                                  final next =
                                      ov.scale + ((delta.dx + delta.dy) / 220);
                                  ov.scale = next.clamp(0.5, 4.0);
                                });
                              },
                              onPanEnd: () {
                                final before = _textGestureStart;
                                _textGestureStart = null;
                                if (before != null) {
                                  _pushTextHistoryIfChanged(before);
                                }
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      );
    }
    return IgnorePointer(
      ignoring: passThroughOverlay,
      child: StreamBuilder<List<GazeTextOverlay>>(
        stream: _overlayRepo.watchForGaze(_current.id),
        builder: (_, snap) {
          final rows = snap.data ?? const <GazeTextOverlay>[];
          return Stack(
            children: rows.map((ov) {
              final layout = TextOverlayLayout.compute(
                text: ov.content,
                textColor: ov.textColor,
                scale: ov.scale,
                normalizedX: ov.x,
                normalizedY: ov.y,
                frameWidth: gridWidth,
                frameHeight: gridHeight,
                locale: Localizations.localeOf(context),
              );
              return Positioned(
                left: layout.left,
                top: layout.top,
                child: SizedBox(
                  width: layout.boxWidth,
                  height: layout.boxHeight,
                  child: CustomPaint(
                    painter: TextOverlayBoxPainter(
                      layout: layout,
                      bgColor: ov.bgColor,
                    ),
                  ),
                ),
              );
            }).toList(),
          );
        },
      ),
    );
  }

  Widget _buildEditBottomPanel() {
    final l10n = AppLocalizations.of(context)!;
    const textSwatches = <int>[
      0xFFFFFFFF,
      0xFF000000,
      0xFFFF0000,
      0xFF00FF00,
      0xFF0000FF,
      0xFFFFFF00,
    ];
    const bgSwatches = <int?>[
      null,
      0xAA000000,
      0xAAFFFFFF,
      0xAAFF0000,
      0xAA00FF00,
      0xAA0000FF,
    ];
    final selected = _selectedOverlay;
    _syncTextInputController();
    final screenH = MediaQuery.of(context).size.height;
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    return OnboardingTarget(
      step: OnboardingStep.detailText,
      isShown: (onboarding) =>
          onboarding.bulkFocus == OnboardingBulkFocus.coach,
      tooltipPosition: TooltipPosition.top,
      targetBorderRadius: BorderRadius.circular(14),
      onAdvance: _handleOnboardingTextReadyToSave,
      child: SafeArea(
        top: false,
        child: Padding(
          // Lift panel above keyboard.
          padding: EdgeInsets.only(bottom: keyboardInset),
          child: GlassPanel(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            highlightOnFocus: true,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                // Hard cap prevents RenderFlex overflow on small heights.
                maxHeight: screenH * 0.4,
              ),
              child: ListView(
                shrinkWrap: true,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: (_savingEdits || !_canUndoText)
                              ? null
                              : _undoText,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: kWhite.withValues(alpha: 0.8),
                            side: BorderSide(
                              color: kWhite.withValues(alpha: 0.15),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          icon: const Icon(Icons.undo, size: 16),
                          label: Text(l10n.undo),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: (_savingEdits || !_canRedoText)
                              ? null
                              : _redoText,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: kWhite.withValues(alpha: 0.8),
                            side: BorderSide(
                              color: kWhite.withValues(alpha: 0.15),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                          icon: const Icon(Icons.redo, size: 16),
                          label: Text(l10n.redo),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OnboardingTarget(
                        step: OnboardingStep.detailText,
                        isShown: (onboarding) =>
                            onboarding.bulkFocus == OnboardingBulkFocus.primary,
                        forceTapToAdvance: true,
                        tooltipPosition: TooltipPosition.top,
                        targetBorderRadius: BorderRadius.circular(12),
                        onTargetTap: _handleOnboardingAddText,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            if (_isOnboardingTextAdd()) return;
                            _handleAddOverlay();
                          },
                          style: AppTheme.primaryPill(),
                          icon: const Icon(Icons.add, size: 16),
                          label: Text(l10n.addText),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (selected != null)
                        ElevatedButton.icon(
                          onPressed: _handleDeleteOverlay,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kGlassCard,
                            foregroundColor: kError,
                            side: const BorderSide(color: kRim),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(kRadiusMd),
                            ),
                          ),
                          icon: const Icon(Icons.delete_outline, size: 16),
                          label: Text(l10n.delete),
                        ),
                    ],
                  ),
                  if (selected != null) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      key: ValueKey(selected.localId),
                      controller: _textInputController,
                      onChanged: (v) {
                        if (_isSyncingTextInput) return;
                        final current = _selectedOverlay;
                        if (current == null) return;
                        _textTypingStart ??= _captureTextSnapshot();
                        current.text = v;
                        setState(() {});
                        _scheduleTextInputHistoryPush();
                      },
                      style: AppText.style(color: kWhite),
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      minLines: 3,
                      maxLines: null,
                      decoration: InputDecoration(
                        hintText: l10n.overlayTextHint,
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: textSwatches
                          .map(
                            (c) => _SwatchDot(
                              color: Color(c),
                              selected: selected.textColor == c,
                              onTap: () {
                                final before = _captureTextSnapshot();
                                selected.textColor = c;
                                setState(() {});
                                _pushTextHistoryIfChanged(before);
                              },
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: bgSwatches
                          .map(
                            (c) => _SwatchDot(
                              color: c == null ? Colors.transparent : Color(c),
                              showBorder: true,
                              selected: selected.bgColor == c,
                              onTap: () {
                                final before = _captureTextSnapshot();
                                selected.bgColor = c;
                                setState(() {});
                                _pushTextHistoryIfChanged(before);
                              },
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.dragMovePinchScale,
                      style: AppText.style(
                        color: kWhite.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One edit-menu action, with a tour highlight when it is next.
  Widget _buildTourModeButton({
    required String label,
    required OnboardingStep step,
    required VoidCallback onEnter,
    required VoidCallback onTourTap,
  }) {
    return OnboardingTarget(
      step: step,
      isShown: (onboarding) =>
          onboarding.bulkFocus == OnboardingBulkFocus.pickMode,
      forceTapToAdvance: true,
      tooltipPosition: TooltipPosition.top,
      targetBorderRadius: BorderRadius.circular(12),
      onTargetTap: onTourTap,
      child: OutlinedButton(
        onPressed: _savingEdits
            ? null
            : () {
                if (_tourOwnsModeButton()) return;
                onEnter();
              },
        style: OutlinedButton.styleFrom(
          foregroundColor: kWhite.withValues(alpha: 0.8),
          side: BorderSide(color: kWhite.withValues(alpha: 0.15)),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _buildEditMenuBottomBar() {
    final l10n = AppLocalizations.of(context)!;
    return OnboardingTarget(
      step: OnboardingStep.detailEditMenu,
      tooltipPosition: TooltipPosition.top,
      targetBorderRadius: BorderRadius.circular(12),
      onAdvance: _handleOnboardingEnterReposition,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: _buildTourModeButton(
                  label: l10n.reposition,
                  step: OnboardingStep.detailReposition,
                  onEnter: _handleEnterRepositionMode,
                  onTourTap: _handleOnboardingOpenReposition,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildTourModeButton(
                  label: l10n.rearrange,
                  step: OnboardingStep.detailRearrange,
                  onEnter: _handleEnterRearrangeMode,
                  onTourTap: _handleOnboardingOpenRearrange,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildTourModeButton(
                  label: l10n.texts,
                  step: OnboardingStep.detailText,
                  onEnter: _handleEnterTextMode,
                  onTourTap: _handleOnboardingOpenText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_OverlayDraft> _cloneDrafts(List<_OverlayDraft> source) {
    return source
        .map(
          (o) => _OverlayDraft(
            localId: o.localId,
            text: o.text,
            x: o.x,
            y: o.y,
            scale: o.scale,
            textColor: o.textColor,
            bgColor: o.bgColor,
            zIndex: o.zIndex,
          ),
        )
        .toList();
  }

  /// Builds the undo/redo bottom bar shown during reposition/rearrange.
  Widget _buildEditUndoRedoBar({
    required bool canUndo,
    required bool canRedo,
    required VoidCallback? onUndo,
    required VoidCallback? onRedo,
  }) {
    final l10n = AppLocalizations.of(context)!;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: canUndo ? onUndo : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: canUndo
                    ? kWhite
                    : kWhite.withValues(alpha: 0.3),
                side: BorderSide(
                  color: canUndo
                      ? kWhite.withValues(alpha: 0.5)
                      : kWhite.withValues(alpha: 0.15),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(50),
                ),
              ),
              icon: const Icon(Icons.undo, size: 18),
              label: Text(l10n.undo),
            ),
            const SizedBox(width: 16),
            OutlinedButton.icon(
              onPressed: canRedo ? onRedo : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: canRedo
                    ? kWhite
                    : kWhite.withValues(alpha: 0.3),
                side: BorderSide(
                  color: canRedo
                      ? kWhite.withValues(alpha: 0.5)
                      : kWhite.withValues(alpha: 0.15),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(50),
                ),
              ),
              icon: const Icon(Icons.redo, size: 18),
              label: Text(l10n.redo),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tourLocked = OnboardingScope.of(context).interactionLocked;
    return PopScope(
      canPop: !tourLocked,
      child: AbsorbPointer(
        absorbing: tourLocked,
        child: Scaffold(
          bottomNavigationBar: _isTextMode
              ? _buildEditBottomPanel()
              : _isEditMenuMode
              ? _buildEditMenuBottomBar()
              : _isRepositionMode
              ? _buildEditUndoRedoBar(
                  canUndo: _canUndoReposition,
                  canRedo: _canRedoReposition,
                  onUndo: _undoReposition,
                  onRedo: _redoReposition,
                )
              : _isRearrangeMode
              ? _buildEditUndoRedoBar(
                  canUndo: _canUndoRearrange,
                  canRedo: _canRedoRearrange,
                  onUndo: _undoRearrange,
                  onRedo: _redoRearrange,
                )
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                    ).copyWith(bottom: 16),
                    child: SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: OnboardingTarget(
                        step: OnboardingStep.detailExport,
                        tooltipPosition: TooltipPosition.top,
                        targetBorderRadius: BorderRadius.circular(50),
                        onTargetTap: _handleOnboardingExport,
                        child: ElevatedButton(
                          onPressed: _exporting
                              ? null
                              : () {
                                  if (_isOnboardingExportStep()) return;
                                  _handleSaveToGallery();
                                },
                          style: AppTheme.primaryPill(),
                          child: _exportSuccessFlash && !_exporting
                              ? Center(
                                  child: Text(
                                    l10n.exportedSuccessfully,
                                    textAlign: TextAlign.center,
                                    style: AppText.style(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: kWhite,
                                    ),
                                  ),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (_exporting)
                                      const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: kWhite,
                                        ),
                                      )
                                    else
                                      const Icon(
                                        Icons.download_for_offline_outlined,
                                        color: kWhite,
                                        size: 24,
                                      ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        _exporting
                                            ? l10n.exporting
                                            : l10n.saveToGallery,
                                        style: AppText.style(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: kWhite,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Top bar ──────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        if (!_isAnyEditMode) ...[
                          IconButton(
                            onPressed: () {
                              if (_isEditMenuMode) {
                                _handleToggleEditMode();
                                return;
                              }
                              Navigator.of(context).pop();
                            },
                            style: AppTheme.circleIcon(
                              size: AppTheme.headerChipHeight,
                            ),
                            icon: const Icon(
                              Icons.arrow_back,
                              color: kWhite,
                              size: 24,
                            ),
                            tooltip: l10n.back,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Text(
                          _getGazeDetailScreenTitle(),
                          style: AppText.style(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: kWhite,
                            letterSpacing: -1.2,
                          ),
                        ),
                        const Spacer(),
                        // Right-side actions by edit stage.
                        _savingEdits
                            ? const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: kWhite,
                                  ),
                                ),
                              )
                            : _isEditMenuMode
                            ? OnboardingTarget(
                                step: OnboardingStep.detailText,
                                isShown: (onboarding) =>
                                    onboarding.bulkFocus ==
                                    OnboardingBulkFocus.exit,
                                forceTapToAdvance: true,
                                tooltipPosition: TooltipPosition.bottom,
                                targetBorderRadius: BorderRadius.circular(20),
                                onTargetTap: _handleOnboardingExitEdit,
                                child: TextButton(
                                  onPressed: () {
                                    if (_isOnboardingTextExit()) return;
                                    _handleToggleEditMode();
                                  },
                                  style: AppTheme.headerChip(),
                                  child: Text(
                                    l10n.done,
                                    style: AppText.style(
                                      fontSize: 14,
                                      height: 1,
                                      fontWeight: FontWeight.w600,
                                      color: kWhite,
                                    ),
                                  ),
                                ),
                              )
                            : _wrapHeaderActionForTour(
                                TextButton(
                                  onPressed: _handleHeaderActionTap,
                                  style: AppTheme.headerChip(
                                    saveable:
                                        _isAnyEditMode &&
                                        _canSaveCurrentEditStage,
                                    pending:
                                        _isAnyEditMode &&
                                        !_canSaveCurrentEditStage,
                                  ),
                                  child: Text(
                                    _isAnyEditMode ? l10n.save : l10n.edit,
                                    style: AppText.style(
                                      fontSize: 14,
                                      height: 1,
                                      fontWeight: FontWeight.w600,
                                      color: kWhite,
                                    ),
                                  ),
                                ),
                              ),
                        if (_isRearrangeMode ||
                            _isTextMode ||
                            _isRepositionMode) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: _isRepositionMode
                                ? _handleCancelRepositionMode
                                : _isRearrangeMode
                                ? _handleCancelRearrangeMode
                                : _handleCancelTextMode,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              l10n.cancel,
                              style: AppText.style(
                                fontSize: 14,
                                color: kWhite.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ] else if (!_isEditMenuMode)
                          const SizedBox(width: 8),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),

                        // ── Gaze grid or vertical stack ───────────────────
                        if (_current.layout == GazeLayout.vertical)
                          VerticalGazeColumn(
                            gazeId: _current.id,
                            gazeExportName: _current.name,
                            verticalCount: _current.verticalCount,
                            isEditMode: _isRearrangeMode,
                            isRepositionMode: _isRepositionMode,
                            isCellTapEnabled: !_isAnyEditMode,
                            onPendingRepositionChanged:
                                _capturePendingRepositionChanges,
                            onSaveReposition: _captureRepositionChanges,
                            onCommitRepositionBound: (fn) =>
                                _commitReposition = fn,
                            onSaveEdits: _captureSlotEditChanges,
                            onPendingReorderChanged:
                                _capturePendingReorderChanges,
                            onCommitEditsBound: (fn) => _commitEdits = fn,
                            onUndoRearrangeBound: (fn) => _undoRearrange = fn,
                            onRedoRearrangeBound: (fn) => _redoRearrange = fn,
                            onRearrangeUndoRedoChanged: (canUndo, canRedo) {
                              _setStateSafely(() {
                                _canUndoRearrange = canUndo;
                                _canRedoRearrange = canRedo;
                              });
                            },
                            overlayBuilder: _buildOverlayLayer,
                          )
                        else
                          OnboardingTarget(
                            step: OnboardingStep.detailRearrange,
                            isShown: (onboarding) =>
                                onboarding.bulkFocus ==
                                OnboardingBulkFocus.primary,
                            targetBorderRadius: BorderRadius.circular(8),
                            child: OnboardingTarget(
                              step: OnboardingStep.detailReposition,
                              isShown: (onboarding) =>
                                  onboarding.bulkFocus ==
                                  OnboardingBulkFocus.primary,
                              targetBorderRadius: BorderRadius.circular(8),
                              child: OnboardingTarget(
                                step: OnboardingStep.detailSlotsGrid,
                                targetBorderRadius: BorderRadius.circular(8),
                                child: GazeDirectionGrid(
                                  key: _gridKey,
                                  gazeId: _current.id,
                                  gazeExportName: _current.name,
                                  isDoublePrimary: _dualPrimary,
                                  isCompact: _compactMode,
                                  isEditMode: _isRearrangeMode,
                                  isRepositionMode: _isRepositionMode,
                                  isCellTapEnabled: !_isAnyEditMode,
                                  onDoublePrimaryEnabled: () =>
                                      _handleFlagChanged(doublePrimary: true),
                                  onSaveEdits: _captureSlotEditChanges,
                                  onPendingReorderChanged:
                                      _capturePendingReorderChanges,
                                  onSaveReposition: _captureRepositionChanges,
                                  onPendingRepositionChanged:
                                      _capturePendingRepositionChanges,
                                  onCommitEditsBound: (fn) => _commitEdits = fn,
                                  onCommitRepositionBound: (fn) =>
                                      _commitReposition = fn,
                                  onUndoRepositionBound: (fn) =>
                                      _undoReposition = fn,
                                  onRedoRepositionBound: (fn) =>
                                      _redoReposition = fn,
                                  onUndoRearrangeBound: (fn) =>
                                      _undoRearrange = fn,
                                  onRedoRearrangeBound: (fn) =>
                                      _redoRearrange = fn,
                                  onRearrangeUndoRedoChanged:
                                      (canUndo, canRedo) {
                                        _setStateSafely(() {
                                          _canUndoRearrange = canUndo;
                                          _canRedoRearrange = canRedo;
                                        });
                                      },
                                  onRepositionUndoRedoChanged:
                                      (canUndo, canRedo) {
                                        _setStateSafely(() {
                                          _canUndoReposition = canUndo;
                                          _canRedoReposition = canRedo;
                                        });
                                        if (canUndo)
                                          _promoteRepositionCoachToSave();
                                      },
                                  overlayBuilder: _buildOverlayLayer,
                                ),
                              ),
                            ),
                          ),

                        // ── Sections below greyed out in edit mode ────────
                        AnimatedOpacity(
                          opacity: _isAnyEditMode ? 0.25 : 1.0,
                          duration: const Duration(milliseconds: 200),
                          child: IgnorePointer(
                            ignoring: _isAnyEditMode,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 12),

                                // ── Layout settings ───────────────────────────
                                if (_current.layout == GazeLayout.vertical)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 8,
                                      ),
                                      decoration: AppTheme.card(),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              l10n.verticalCountLabel,
                                              style: AppText.style(
                                                color: kWhite,
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: l10n.verticalRemoveTitle,
                                            onPressed:
                                                _current.verticalCount <=
                                                    kVerticalSlotMin
                                                ? null
                                                : () => _handleVerticalCount(
                                                    _current.verticalCount - 1,
                                                  ),
                                            icon: const Icon(
                                              Icons.remove,
                                              color: kWhite,
                                            ),
                                          ),
                                          Text(
                                            '${_current.verticalCount.clamp(kVerticalSlotMin, kVerticalSlotMax)}',
                                            style: AppText.style(
                                              color: kWhite,
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: l10n.verticalCountLabel,
                                            onPressed:
                                                _current.verticalCount >=
                                                    kVerticalSlotMax
                                                ? null
                                                : () => _handleVerticalCount(
                                                    _current.verticalCount + 1,
                                                  ),
                                            icon: const Icon(
                                              Icons.add,
                                              color: kWhite,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                else
                                  OnboardingTarget(
                                    step: OnboardingStep.detailCompactDual,
                                    enableAutoScroll: true,
                                    scrollAlignment: 0.72,
                                    targetBorderRadius: BorderRadius.circular(
                                      16,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          16,
                                          16,
                                          12,
                                        ),
                                        decoration: AppTheme.card(),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: _ToggleRow(
                                                label: l10n.compactMode,
                                                value: _compactMode,
                                                onChanged: (v) =>
                                                    _handleFlagChanged(
                                                      compact: v,
                                                    ),
                                              ),
                                            ),
                                            Container(
                                              width: 1,
                                              height: 40,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                  ),
                                              color: kWhite.withValues(
                                                alpha: 0.08,
                                              ),
                                            ),
                                            Expanded(
                                              child: _ToggleRow(
                                                label: l10n.dualPrimary,
                                                value: _dualPrimary,
                                                onChanged: (v) =>
                                                    _handleFlagChanged(
                                                      doublePrimary: v,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),

                                const SizedBox(height: 12),

                                // ── Gaze Detail card ─────────────────────
                                OnboardingTarget(
                                  step: OnboardingStep.detailInfoEdit,
                                  enableAutoScroll: true,
                                  scrollAlignment: 0.72,
                                  targetBorderRadius: BorderRadius.circular(16),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 20,
                                        vertical: 12,
                                      ),
                                      decoration: AppTheme.card(),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              Expanded(
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: Text(
                                                    l10n.gazeDetail,
                                                    style: AppText.style(
                                                      fontSize: 13.5,
                                                      height: 1,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: kWhite.withValues(
                                                        alpha: 0.5,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              TextButton(
                                                onPressed:
                                                    _handleOpenUpdateSheet,
                                                style: TextButton.styleFrom(
                                                  backgroundColor: kGlassCard,
                                                  foregroundColor: kWhite,
                                                  side: const BorderSide(
                                                    color: kRim,
                                                  ),
                                                  shape: const StadiumBorder(),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 12,
                                                      ),
                                                  minimumSize: const Size(
                                                    0,
                                                    28,
                                                  ),
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                ),
                                                child: Text(
                                                  l10n.update,
                                                  style: AppText.style(
                                                    fontSize: 13,
                                                    height: 1,
                                                    fontWeight: FontWeight.w600,
                                                    color: kWhite,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            _current.name,
                                            style: AppText.style(
                                              fontSize: 24,
                                              fontWeight: FontWeight.w700,
                                              color: kWhite,
                                            ),
                                          ),
                                          if (_current.notes != null) ...[
                                            const SizedBox(height: 4),
                                            Opacity(
                                              opacity: 0.75,
                                              child: Text(
                                                _current.notes!,
                                                style: AppText.style(
                                                  fontSize: 14,
                                                  color: kWhite,
                                                ),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 4),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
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
        ),
      ),
    );
  }
}

/// A label with a No/Yes switch displayed in a compact row.
///
/// The switch sits beside Yes / No. Off uses the same navy
/// as an unselected layout choice, and on uses cobalt.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppText.style(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: kWhite.withValues(alpha: 0.4),
          ),
        ),
        Row(
          children: [
            Switch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: kWhite,
              activeTrackColor: kAccentBlue,
              inactiveThumbColor: kOnSurfaceVariant,
              inactiveTrackColor: kGlassCard,
              trackOutlineColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) return kButtonRim;
                return kRim;
              }),
            ),
            const SizedBox(width: 8),
            Text(
              value ? l10n.yes : l10n.no,
              style: AppText.style(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: kWhite,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _OverlayDraft {
  _OverlayDraft({
    required this.localId,
    required this.text,
    required this.x,
    required this.y,
    required this.scale,
    required this.textColor,
    required this.bgColor,
    required this.zIndex,
  });

  final int localId;
  String text;
  double x;
  double y;
  double scale;
  int textColor;
  int? bgColor;
  int zIndex;
}

class _TextEditorSnapshot {
  const _TextEditorSnapshot({
    required this.drafts,
    required this.selectedOverlayId,
  });

  final List<_OverlayDraft> drafts;
  final int? selectedOverlayId;
}

class _SwatchDot extends StatelessWidget {
  const _SwatchDot({
    required this.color,
    required this.selected,
    this.onTap,
    this.showBorder = false,
  });

  final Color color;
  final bool selected;
  final VoidCallback? onTap;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? kAccentBlue
                : (showBorder
                      ? kWhite.withValues(alpha: 0.25)
                      : Colors.transparent),
            width: selected ? 2 : 1,
          ),
        ),
      ),
    );
  }
}

class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({
    required this.onPanUpdate,
    this.onPanStart,
    this.onPanEnd,
  });

  final ValueChanged<Offset> onPanUpdate;
  final VoidCallback? onPanStart;
  final VoidCallback? onPanEnd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => onPanStart?.call(),
      onPanUpdate: (d) => onPanUpdate(d.delta),
      onPanEnd: (_) => onPanEnd?.call(),
      child: SizedBox(
        width: 28,
        height: 28,
        child: Center(
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: kAccentBlue,
              shape: BoxShape.circle,
              border: Border.all(color: kWhite, width: 1.2),
            ),
          ),
        ),
      ),
    );
  }
}

enum _EditStage { none, menu, reposition, rearrange, text }
