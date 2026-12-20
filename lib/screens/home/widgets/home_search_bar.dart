// Pill-shaped search bar with a people-search icon and live
// text input. Notifies parent of query changes via [onChanged].

import 'package:flutter/material.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/widgets/glass_panel.dart';

/// Rounded search input with a leading person-search icon.
///
/// [controller] and [onChanged] are required so the parent
/// screen can filter the list reactively without duplicating
/// controller ownership.
class HomeSearchBar extends StatelessWidget {
  const HomeSearchBar({
    super.key,
    required this.controller,
    required this.onChanged,
  });

  /// Text controller owned by the parent.
  final TextEditingController controller;

  /// Called on every keystroke with the current query string.
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final hintColor = kOnSurfaceVariant;
    final l10n = AppLocalizations.of(context)!;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: RimField(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
        child: Row(
          children: [
            Icon(Icons.person_search, color: hintColor, size: 24),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                style: AppText.style(color: kWhite, fontSize: 16),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: l10n.searchByNameHint,
                  hintStyle: AppText.style(color: hintColor, fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
