// Home header: gaze icon, title, and the settings button.

import 'package:flutter/material.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/widgets/animated_gaze_face.dart';

/// Renders the gaze icon, the "9Gaze" title, and a settings button.
///
/// The mark is a 48 px frame in the primary button fill, with
/// the same inner cobalt rim, and a 24 px face.
class HomeTopBar extends StatelessWidget {
  const HomeTopBar({super.key, required this.onOpenSettings});

  /// Called when the user taps the settings button.
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: kAccentBlue,
              border: Border.fromBorderSide(AppTheme.buttonSide),
              borderRadius: BorderRadius.circular(kRadiusLg),
            ),
            alignment: Alignment.center,
            child: const AnimatedGazeFace.static(
              direction: GazeDirection.primary,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '9Gaze',
                  style: AppText.style(
                    fontSize: 48,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -4.8,
                    color: kWhite,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.settings,
            onPressed: onOpenSettings,
            style: AppTheme.circleIcon(),
            icon: const Icon(Icons.settings_outlined, color: kWhite, size: 24),
          ),
        ],
      ),
    );
  }
}
