// Bottom sheet form for creating a new Gaze entry. Shows a
// single gaze_detail-name field and a submit button. On submit it
// writes to the DB, switches the button to a l10n.created state,
// waits 500 ms, then closes the sheet.

import 'package:flutter/material.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/models/gaze_layout.dart';
import 'package:kensa_9gaze/models/slot_key.dart';
import 'package:kensa_9gaze/repositories/gazes_repository.dart';
import 'package:kensa_9gaze/screens/gaze_detail/gaze_detail_screen.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_controller.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_step.dart';
import 'package:kensa_9gaze/widgets/animated_gaze_face.dart';
import 'package:kensa_9gaze/widgets/glass_panel.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_scope.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_target.dart';

/// Modal bottom sheet content for the "New Gaze" flow.
///
/// Owns the text field, submission logic, and the transient
/// l10n.created confirmation state before auto-closing.
class NewGazeSheet extends StatefulWidget {
  const NewGazeSheet({super.key});

  @override
  State<NewGazeSheet> createState() => _NewGazeSheetState();
}

class _NewGazeSheetState extends State<NewGazeSheet> {
  final _repo = GazesRepository(appDatabase);
  final _nameController = TextEditingController();
  final _notesController = TextEditingController();
  final _focusNode = FocusNode();
  final _notesFocusNode = FocusNode();

  /// True while the async insert is in-flight.
  bool _loading = false;

  /// True after a successful insert, triggers the confirmation UI.
  bool _submitted = false;

  /// Layout chosen for the new gaze. The tour stays on the 3×3 grid.
  String _layout = GazeLayout.grid3x3;

  /// Stack length when [_layout] is vertical.
  int _verticalCount = kVerticalSlotMin;

  OnboardingController? _onboarding;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_syncCreateNameAdvanceEnabled);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _tryStartSheetShowcase(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = OnboardingScope.maybeOf(context);
    if (next != _onboarding) {
      _onboarding?.removeListener(_onOnboardingStepChanged);
      _onboarding = next;
      _onboarding?.addListener(_onOnboardingStepChanged);
    }
  }

  @override
  void dispose() {
    _onboarding?.removeListener(_onOnboardingStepChanged);
    _nameController.dispose();
    _notesController.dispose();
    _focusNode.dispose();
    _notesFocusNode.dispose();
    super.dispose();
  }

  void _onOnboardingStepChanged() {
    _syncCreateNameAdvanceEnabled();
    if (_onboarding?.currentStep == OnboardingStep.createNotes) {
      _notesFocusNode.requestFocus();
    } else if (_onboarding?.currentStep == OnboardingStep.createLayout) {
      _focusNode.unfocus();
      _notesFocusNode.unfocus();
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _tryStartSheetShowcase(),
    );
  }

  /// Enables tooltip Next once the gaze name field has text.
  void _syncCreateNameAdvanceEnabled() {
    final onboarding = _onboarding;
    if (onboarding == null ||
        !onboarding.isActive ||
        onboarding.currentStep != OnboardingStep.createName) {
      return;
    }
    onboarding.setCreateNameAdvanceEnabled(
      _nameController.text.trim().isNotEmpty,
    );
  }

  void _tryStartSheetShowcase() {
    final onboarding = _onboarding;
    if (onboarding == null || !onboarding.isActive || !mounted) return;

    final step = onboarding.currentStep;
    if (step == OnboardingStep.createName ||
        step == OnboardingStep.createNotes ||
        step == OnboardingStep.createLayout ||
        step == OnboardingStep.createSubmit) {
      onboarding.startShowcaseForCurrentStep();
    }
  }

  /// Keeps the tour on the 3×3 grid. Later steps assume that layout.
  void _handleLayoutSelected(String layout) {
    if (_submitted || _onboarding?.isActive == true) return;
    setState(() => _layout = layout);
  }

  /// Validates, inserts the gaze, shows confirmation, closes the
  /// sheet, then pushes [GazeDetailScreen] with the new row.
  Future<void> _handleSubmit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _loading || _submitted) return;

    setState(() => _loading = true);

    final notes = _notesController.text.trim();
    final touring = OnboardingScope.maybeOf(context)?.isActive == true;
    final newId = await _repo.create(
      name,
      notes: notes.isEmpty ? null : notes,
      layout: touring ? GazeLayout.grid3x3 : _layout,
      verticalCount: _verticalCount,
    );
    final newGaze = await _repo.getById(newId);

    if (!mounted) return;
    setState(() {
      _loading = false;
      _submitted = true;
    });

    // Brief confirmation pause before navigating away.
    await Future<void>.delayed(const Duration(milliseconds: 500));

    if (!mounted) return;
    // Pop the sheet first, then push the detail screen so the
    // back button on the detail screen returns to home.
    Navigator.of(context).pop();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GazeDetailScreen(gaze: newGaze)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hintColor = kWhite.withValues(alpha: 0.5);
    final l10n = AppLocalizations.of(context)!;
    // Pad above keyboard so the field stays visible.
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return GlassPanel(
      sheet: true,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(kRadiusXl),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 32 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Drag handle ──────────────────────────────────────
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: kWhite.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // ── Sheet title ──────────────────────────────────────
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                l10n.gazeDetails,
                style: AppText.style(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: kWhite,
                ),
              ),
            ),

            // ── Gaze detail name field ───────────────────────────────
            OnboardingTarget(
              step: OnboardingStep.createName,
              targetBorderRadius: BorderRadius.circular(kRadiusMd),
              child: RimField(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 4,
                ),
                borderRadius: const BorderRadius.all(
                  Radius.circular(kRadiusMd),
                ),
                child: TextField(
                  controller: _nameController,
                  focusNode: _focusNode,
                  autofocus: true,
                  enabled: !_submitted,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _handleSubmit(),
                  style: AppText.style(color: kWhite, fontSize: 16),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: l10n.gazeDetailName,
                    hintStyle: AppText.style(color: hintColor, fontSize: 16),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // ── Notes textarea ───────────────────────────────────
            OnboardingTarget(
              step: OnboardingStep.createNotes,
              targetBorderRadius: BorderRadius.circular(kRadiusMd),
              child: RimField(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                borderRadius: const BorderRadius.all(
                  Radius.circular(kRadiusMd),
                ),
                child: TextField(
                  controller: _notesController,
                  focusNode: _notesFocusNode,
                  enabled: !_submitted,
                  maxLines: 4,
                  minLines: 3,
                  textInputAction: TextInputAction.newline,
                  style: AppText.style(color: kWhite, fontSize: 14),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: l10n.notesOptional,
                    hintStyle: AppText.style(color: hintColor, fontSize: 14),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            OnboardingTarget(
              step: OnboardingStep.createLayout,
              targetBorderRadius: BorderRadius.circular(kRadiusMd),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.layoutLabel,
                    style: AppText.style(
                      color: kWhite.withValues(alpha: 0.7),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _LayoutChoice(
                          label: l10n.layoutGrid,
                          selected: _layout == GazeLayout.grid3x3,
                          onPressed: _submitted
                              ? null
                              : () => _handleLayoutSelected(GazeLayout.grid3x3),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LayoutChoice(
                          label: l10n.layoutVertical,
                          selected: _layout == GazeLayout.vertical,
                          onPressed: _submitted
                              ? null
                              : () =>
                                    _handleLayoutSelected(GazeLayout.vertical),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_layout == GazeLayout.vertical) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.verticalCountLabel,
                      style: AppText.style(color: kWhite, fontSize: 14),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.verticalRemoveTitle,
                    onPressed: _submitted || _verticalCount <= kVerticalSlotMin
                        ? null
                        : () => setState(() => _verticalCount--),
                    icon: const Icon(Icons.remove, color: kWhite),
                  ),
                  Text(
                    '$_verticalCount',
                    style: AppText.style(
                      color: kWhite,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.verticalCountLabel,
                    onPressed: _submitted || _verticalCount >= kVerticalSlotMax
                        ? null
                        : () => setState(() => _verticalCount++),
                    icon: const Icon(Icons.add, color: kWhite),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),

            // ── Submit button ────────────────────────────────────
            OnboardingTarget(
              step: OnboardingStep.createSubmit,
              targetBorderRadius: BorderRadius.circular(50),
              onTargetTap: _submitted
                  ? null
                  : () {
                      final onboarding = OnboardingScope.maybeOf(context);
                      if (onboarding?.isActive == true &&
                          onboarding!.currentStep ==
                              OnboardingStep.createSubmit) {
                        onboarding.advance(
                          step: OnboardingStep.detailSlotsGrid,
                        );
                      }
                      _handleSubmit();
                    },
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _submitted
                      ? null
                      : () {
                          final onboarding = OnboardingScope.maybeOf(context);
                          if (onboarding?.isActive == true &&
                              onboarding!.currentStep ==
                                  OnboardingStep.createSubmit) {
                            return;
                          }
                          _handleSubmit();
                        },
                  style: AppTheme.primaryPill(
                    backgroundColor: _submitted
                        ? kAccentBlue.withValues(alpha: 0.6)
                        : kAccentBlue,
                  ),
                  child: _submitted
                      ? _buildSubmittedContent(l10n)
                      : _buildIdleContent(l10n),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Button content after successful insert.
  Widget _buildSubmittedContent(AppLocalizations l10n) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        AnimatedGazeFace.static(
          direction: GazeDirection.levoelevation,
          size: 28,
          eyeColor: kAccentBlue.withValues(alpha: 0.6),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              l10n.created,
              style: AppText.style(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: kWhite,
              ),
              textAlign: TextAlign.start,
            ),
          ),
        ),
        const Icon(Icons.check, color: kWhite, size: 24),
      ],
    );
  }

  /// Default idle button content.
  Widget _buildIdleContent(AppLocalizations l10n) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              l10n.createGaze,
              style: AppText.style(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: kWhite,
              ),
              textAlign: TextAlign.start,
            ),
          ),
        ),
        const Icon(Icons.arrow_forward, color: kWhite, size: 24),
      ],
    );
  }
}

/// One of the two layout choices on the create sheet.
class _LayoutChoice extends StatelessWidget {
  const _LayoutChoice({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: kWhite,
          backgroundColor: selected ? kAccentBlue : kGlassCard,
          side: selected ? AppTheme.buttonSide : const BorderSide(color: kRim),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusMd),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        child: Text(
          label,
          style: AppText.style(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
