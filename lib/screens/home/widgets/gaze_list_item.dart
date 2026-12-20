// Single row in the gaze list. Supports slide-left-to-delete
// via Dismissible, guarded by a confirmation dialog. The full
// row area is tappable via InkWell to navigate to the detail
// screen.
//
// The thumbnail on the left renders a micro-grid of the gaze:
//   Standard    : 96×96 container, 32×32 cells.
//   Compact     : 96×48 container, 32×16 cells.
//   Dual-primary: centre cell splits top/bottom into two 32×16
//                 halves inside the standard 96×96 container.
//   Vertical    : 96×96 container. Cells stay 2:1 and the stack
//                 is contained, so two cells fill the tile.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:kensa_9gaze/l10n/app_localizations.dart';

import 'package:kensa_9gaze/app/theme.dart';
import 'package:kensa_9gaze/db/app_database.dart';
import 'package:kensa_9gaze/models/gaze_layout.dart';
import 'package:kensa_9gaze/models/slot_key.dart';
import 'package:kensa_9gaze/screens/gaze_detail/gaze_detail_screen.dart';
import 'package:kensa_9gaze/services/image_storage.dart';
import 'package:kensa_9gaze/services/thumbnail_renderer.dart';
import 'package:kensa_9gaze/widgets/animated_gaze_face.dart';

/// Formats a [DateTime] as "DD/MM/YYYY · HH:mm".
final _kDateFmt = DateFormat('dd/MM/yyyy · HH:mm');

/// A single dismissible, tappable gaze row.
///
/// Sliding left reveals a red delete background. The swipe
/// triggers [onDeleteConfirmed] only after the user confirms
/// the action in an [AlertDialog]; otherwise the item snaps
/// back via [confirmDismiss]. Tapping anywhere on the row
/// navigates to [GazeDetailScreen].
class GazeListItem extends StatelessWidget {
  const GazeListItem({
    super.key,
    required this.gaze,
    required this.slots,
    required this.onDeleteConfirmed,
  });

  final Gaze gaze;
  final List<GazeSlot> slots;

  /// Called when the user confirms deletion. The caller owns
  /// the actual DB delete so the list can refresh reactively.
  final VoidCallback onDeleteConfirmed;

  /// Shows a confirmation dialog and returns true only when
  /// the user taps "Delete".
  Future<bool> _confirmDelete(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kGlassSheet,
        shape: AppTheme.dialogShape(),
        title: Text(
          l10n.deleteGazeTitle,
          style: AppText.style(color: kWhite, fontWeight: FontWeight.w700),
        ),
        content: Text(
          l10n.deleteGazeMessage(gaze.name),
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

  /// Pushes [GazeDetailScreen] for this gaze entry.
  void _handleTap(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => GazeDetailScreen(gaze: gaze)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final formattedDate = _kDateFmt.format(gaze.updatedAt);

    return RepaintBoundary(
      child: Dismissible(
        key: ValueKey(gaze.id),
        direction: DismissDirection.endToStart,
        confirmDismiss: (_) => _confirmDelete(context),
        onDismissed: (_) => onDeleteConfirmed(),
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: const BoxDecoration(color: kErrorContainer),
          child: const Icon(
            Icons.delete_outline,
            color: Colors.white,
            size: 28,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          // Material + InkWell makes the entire row hittable with a
          // ripple, clipped to the rounded corners.
          child: DecoratedBox(
            decoration: AppTheme.card(),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(kRadiusXl),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _handleTap(context),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // ── Gaze direction mosaic thumbnail ──────────
                      // Height shrinks to 48 in compact mode.
                      Container(
                        width: 96,
                        height: gaze.layout == GazeLayout.vertical
                            ? 96
                            : (gaze.isCompact ? 48 : 96),
                        margin: const EdgeInsets.only(right: 16),
                        decoration: BoxDecoration(
                          // Gaze-detail empty slots paint kDarkBlue at
                          // 50% over the black canvas. Flatten that
                          // here so the card behind this tile does not
                          // tint it.
                          color: Color.alphaBlend(
                            kDarkBlue.withValues(alpha: 0.5),
                            kBlack,
                          ),
                          borderRadius: BorderRadius.circular(kRadiusLg),
                          border: Border.all(color: kRim),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(kRadiusLg),
                          child: _GazeThumbnailGrid(gaze: gaze, slots: slots),
                        ),
                      ),

                      // ── Text content ──────────────────────────────
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              gaze.name,
                              style: AppText.style(
                                color: kWhite,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              l10n.lastEdited(formattedDate),
                              style: AppText.mono(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Thumbnail grid ───────────────────────────────────────────────

/// Mosaic for one gaze. A vertical stack keeps its real shape
/// inside the 96 px tile instead of stretching the row.
class _GazeThumbnailGrid extends StatelessWidget {
  const _GazeThumbnailGrid({required this.gaze, required this.slots});

  final Gaze gaze;
  final List<GazeSlot> slots;

  @override
  Widget build(BuildContext context) {
    final slotMap = {for (final slot in slots) slot.slotKey: slot};
    if (gaze.layout == GazeLayout.vertical) {
      return _VerticalMosaic(gaze: gaze, slotMap: slotMap);
    }

    final isDualPrimary = gaze.isDoublePrimary;

    Widget buildRow(List<SlotKey> keys) {
      return Row(
        children: keys.map((key) {
          if (key == SlotKey.primary && isDualPrimary) {
            return Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: _ThumbnailCell(
                      direction: GazeDirection.primary,
                      slot: slotMap[SlotKey.primary.name],
                    ),
                  ),
                  Expanded(
                    child: _ThumbnailCell(
                      direction: GazeDirection.primary,
                      slot: slotMap[SlotKey.primarySecondary.name],
                    ),
                  ),
                ],
              ),
            );
          }
          return Expanded(
            child: _ThumbnailCell(
              direction: kSlotKeyToDirection[key]!,
              slot: slotMap[key.name],
            ),
          );
        }).toList(),
      );
    }

    // Rows share the frame's inner box. A fixed 96 px grid
    // overflows once the rim is inset.
    return Column(
      children: [
        Expanded(
          child: buildRow([
            SlotKey.dextroelevation,
            SlotKey.elevation,
            SlotKey.levoelevation,
          ]),
        ),
        Expanded(
          child: buildRow([
            SlotKey.dextroversion,
            SlotKey.primary,
            SlotKey.levoversion,
          ]),
        ),
        Expanded(
          child: buildRow([
            SlotKey.dextrodepression,
            SlotKey.depression,
            SlotKey.levodepression,
          ]),
        ),
      ],
    );
  }
}

/// Vertical stack contained in the 96 px list tile.
///
/// A cell is twice as wide as it is tall. Two cells are a square
/// and fill the tile. Three or more are taller, so the width
/// shrinks and the sides of the tile stay empty.
class _VerticalMosaic extends StatelessWidget {
  const _VerticalMosaic({required this.gaze, required this.slotMap});

  final Gaze gaze;
  final Map<String, GazeSlot> slotMap;

  @override
  Widget build(BuildContext context) {
    final count = gaze.verticalCount.clamp(kVerticalSlotMin, kVerticalSlotMax);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        // Each cell is 2:1. Fit that stack in the inner frame.
        var stackW = maxH * 2 / count;
        var stackH = maxH;
        if (stackW > maxW) {
          stackW = maxW;
          stackH = stackW * count / 2;
        }
        return Center(
          child: SizedBox(
            width: stackW,
            height: stackH,
            child: Column(
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: _ThumbnailCell(
                      direction: GazeDirection.primary,
                      slot: slotMap[verticalSlotAt(i).name],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One mosaic cell. Missing files render as an empty box.
class _ThumbnailCell extends StatelessWidget {
  const _ThumbnailCell({required this.direction, this.slot});

  final GazeDirection direction;
  final GazeSlot? slot;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final filled = slot;
        if (filled == null) {
          final face = constraints.maxHeight * 0.5;
          return Center(
            child: Opacity(
              opacity: 0.1,
              child: AnimatedGazeFace.static(direction: direction, size: face),
            ),
          );
        }

        final thumbPath = ImageStorage.thumbAbsPathSync(
          filled.imagePath,
          ThumbSize.px32,
        );
        if (thumbPath == null) return const SizedBox.expand();

        return Image.file(
          File(thumbPath),
          // The file path stays the same when the crop is replaced.
          // updatedAt changes after the new JPEG is written, so this
          // key makes the list decode that file instead of the first
          // centered crop it cached.
          key: ValueKey(
            'thumb32_${filled.id}_${filled.updatedAt.millisecondsSinceEpoch}',
          ),
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) {
            return const SizedBox.shrink();
          },
        );
      },
    );
  }
}
