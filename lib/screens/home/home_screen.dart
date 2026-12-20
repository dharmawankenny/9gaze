// Main home screen that composes the top bar, search bar,
// gaze list, and sticky new-gaze button.
//
// Owns the single gazes stream and the search query so both
// the list and the button share state without extra streams.

import 'package:flutter/material.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/app_database.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/main.dart';
import 'package:kensa_9gaze/repositories/gaze_slots_repository.dart';
import 'package:kensa_9gaze/repositories/gazes_repository.dart';
import 'package:kensa_9gaze/screens/home/widgets/gaze_list_view.dart';
import 'package:kensa_9gaze/screens/home/widgets/home_search_bar.dart';
import 'package:kensa_9gaze/screens/home/widgets/home_top_bar.dart';
import 'package:kensa_9gaze/screens/home/widgets/new_gaze_button.dart';
import 'package:kensa_9gaze/screens/settings/settings_screen.dart';
import 'package:kensa_9gaze/screens/home/widgets/new_gaze_sheet.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_controller.dart';
import 'package:kensa_9gaze/services/onboarding/onboarding_step.dart';
import 'package:kensa_9gaze/services/thumbnail_backfill.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_scope.dart';
import 'package:kensa_9gaze/widgets/onboarding/onboarding_target.dart';
import 'package:kensa_9gaze/widgets/onboarding/welcome_onboarding_page.dart';

/// Root screen for the home tab. Holds the gazes stream so the
/// list and the bottom button share one subscription.
///
/// Also owns the native splash dismissal: the splash is held
/// until the first frame renders so the user never sees a
/// blank black frame between splash and content.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _repo = GazesRepository(appDatabase);
  final _slotsRepo = GazeSlotsRepository(appDatabase);
  late final Stream<List<Gaze>> _gazesStream;
  late final Stream<List<GazeSlot>> _slotsStream;
  final _searchController = TextEditingController();
  String _query = '';
  bool _onboardingBootstrapDone = false;
  bool _onboardingBootstrapInFlight = false;

  @override
  void initState() {
    super.initState();
    _gazesStream = _repo.watchAll();
    _slotsStream = _slotsRepo.watchAll();
    // After the first frame, so a large backfill does not hitch launch.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ThumbnailBackfill.runOnce(appDatabase);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      removeSplash();
      _bootstrapOnboarding();
    });
  }

  /// Starts the welcome tour when first-run eligibility passes.
  Future<void> _bootstrapOnboarding() async {
    if (!mounted || _onboardingBootstrapInFlight) return;
    if (_onboardingBootstrapDone) return;

    final onboarding = OnboardingScope.of(context);
    if (onboarding.isActive) return;

    _onboardingBootstrapInFlight = true;
    _onboardingBootstrapDone = true;
    try {
      await _startOnboardingIfEligible(onboarding);
    } finally {
      if (mounted) _onboardingBootstrapInFlight = false;
    }
  }

  /// Opens welcome when [onboarding] is eligible for this launch.
  Future<void> _startOnboardingIfEligible(
    OnboardingController onboarding,
  ) async {
    final eligible = await onboarding.startIfEligible();
    if (!eligible || !mounted) return;
    if (onboarding.currentStep != OnboardingStep.welcome) return;

    await _showWelcomeDialog(onboarding);
  }

  /// Presents step 1; on Next advances to home list showcase (Phase 2).
  Future<void> _showWelcomeDialog(OnboardingController onboarding) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      useSafeArea: true,
      builder: (dialogContext) {
        return PopScope(
          canPop: false,
          child: Dialog.fullscreen(
            backgroundColor: Colors.black,
            child: WelcomeOnboardingPage(
              onNext: () => Navigator.of(dialogContext).pop(),
            ),
          ),
        );
      },
    );

    if (!mounted) return;
    final nextStep = onboarding.skipEmptyHomeList
        ? OnboardingStep.homeCreateButton
        : OnboardingStep.homeEmptyList;
    onboarding.advance(step: nextStep);
    onboarding.startShowcaseForCurrentStep();
  }

  /// Restarts the tour from the welcome step.
  Future<void> _handleRestartTutorial() async {
    final onboarding = OnboardingScope.of(context);
    await onboarding.startTutorialReplay();
    if (!mounted) return;
    await _showWelcomeDialog(onboarding);
  }

  /// Opens the settings page. Tutorial restart runs after it closes.
  void _handleOpenSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SettingsScreen(onRestartTutorial: _handleRestartTutorial),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Updates query state on every keystroke.
  void _handleSearchChanged(String value) {
    setState(() => _query = value.trim().toLowerCase());
  }

  /// Opens the new-gaze bottom sheet.
  void _handleNewGaze() {
    final onboarding = OnboardingScope.maybeOf(context);
    if (onboarding?.isActive == true &&
        onboarding!.currentStep == OnboardingStep.homeCreateButton) {
      // Tap is handled by [OnboardingTarget.onTargetClick] to avoid
      // opening the sheet twice.
      return;
    }
    _openNewGazeSheet();
  }

  void _openNewGazeSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      sheetAnimationStyle: AppTheme.sheetMotion,
      builder: (_) => const NewGazeSheet(),
    );
  }

  void _maybeStartHomeShowcase({
    required OnboardingController onboarding,
    required bool isLoading,
    required bool isEmptyList,
    required bool isFiltered,
  }) {
    if (!onboarding.isActive || isLoading) return;

    switch (onboarding.currentStep) {
      case OnboardingStep.homeEmptyList:
        if (isEmptyList && !isFiltered) {
          onboarding.startShowcaseForCurrentStep();
        }
        break;
      case OnboardingStep.homeCreateButton:
        onboarding.startShowcaseForCurrentStep();
        break;
      default:
        break;
    }
  }

  /// Filters [all] by the current [_query] (case-insensitive
  /// substring match on name). Returns [all] unchanged when
  /// the query is empty.
  List<Gaze> _applyFilter(List<Gaze> all) {
    if (_query.isEmpty) return all;
    return all.where((g) => g.name.toLowerCase().contains(_query)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final onboarding = OnboardingScope.of(context);

    return ListenableBuilder(
      listenable: onboarding,
      builder: (context, _) {
        return StreamBuilder<List<Gaze>>(
          stream: _gazesStream,
          builder: (context, snapshot) {
            final allGazes = snapshot.data ?? [];
            final hasEntries = allGazes.isNotEmpty;
            final filtered = _applyFilter(allGazes);
            final isLoading =
                snapshot.connectionState == ConnectionState.waiting;

            if (onboarding.isActive) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                _maybeStartHomeShowcase(
                  onboarding: onboarding,
                  isLoading: isLoading,
                  isEmptyList: allGazes.isEmpty,
                  isFiltered: _query.isNotEmpty,
                );
              });
            }

            return StreamBuilder<List<GazeSlot>>(
              stream: _slotsStream,
              builder: (context, slotSnapshot) {
                final slotsByGaze = <int, List<GazeSlot>>{};
                for (final slot in slotSnapshot.data ?? const <GazeSlot>[]) {
                  (slotsByGaze[slot.gazeId] ??= <GazeSlot>[]).add(slot);
                }

                return Scaffold(
                  body: SafeArea(
                    bottom: false,
                    child: Column(
                      children: [
                        const SizedBox(height: 16),
                        HomeTopBar(onOpenSettings: _handleOpenSettings),
                        if (hasEntries) ...[
                          const SizedBox(height: 20),
                          HomeSearchBar(
                            controller: _searchController,
                            onChanged: _handleSearchChanged,
                          ),
                          const SizedBox(height: 16),
                        ],
                        Expanded(
                          child: GazeListView(
                            gazes: filtered,
                            slotsByGaze: slotsByGaze,
                            isLoading: isLoading,
                            hasError: snapshot.hasError,
                            isFiltered: _query.isNotEmpty,
                            onDelete: (gaze) => _repo.delete(gaze.id),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                  bottomNavigationBar: OnboardingTarget(
                    step: OnboardingStep.homeCreateButton,
                    targetBorderRadius: BorderRadius.circular(50),
                    onTargetTap: () {
                      onboarding.advance(step: OnboardingStep.createName);
                      _openNewGazeSheet();
                    },
                    child: NewGazeButton(
                      onPressed: _handleNewGaze,
                      showFace: hasEntries,
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
