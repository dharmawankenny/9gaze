// Profile-mode scroll of a seeded home list.
//
// Deletes gazes named "Perf NN" and inserts 50 filled gazes, then
// flings the list. Other library rows are left alone. Run with:
//
//   flutter drive \
//     --driver=test_driver/perf_driver.dart \
//     --target=integration_test/scroll_perf_test.dart \
//     --profile -d <deviceId>

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:kensa_9gaze/db/database_provider.dart';
import 'package:kensa_9gaze/main.dart';
import 'package:kensa_9gaze/models/slot_key.dart';
import 'package:kensa_9gaze/repositories/gaze_slots_repository.dart';
import 'package:kensa_9gaze/repositories/gazes_repository.dart';
import 'package:kensa_9gaze/services/image_storage.dart';
import 'package:kensa_9gaze/services/thumbnail_renderer.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const int _kGazeCount = 50;
const String _kNamePrefix = 'Perf ';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('scroll a library of fifty filled gazes', (tester) async {
    await _seedPerfLibrary();
    await tester.pumpWidget(const NineGazeApp());
    await tester.pumpAndSettle(const Duration(seconds: 15));

    final list = find.byType(ListView);
    expect(list, findsOneWidget);

    await binding.watchPerformance(() async {
      for (var i = 0; i < 4; i++) {
        await tester.fling(list, const Offset(0, -700), 2500);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.fling(list, const Offset(0, 700), 2500);
        await tester.pump(const Duration(milliseconds: 400));
      }
    }, reportKey: 'scrolling_summary');
  });
}

/// Removes previous Perf gazes, then inserts a fixed library.
Future<void> _seedPerfLibrary() async {
  await ImageStorage.warmDocsRoot();
  final gazes = GazesRepository(appDatabase);
  final existing = await gazes.getAll();
  for (final gaze in existing) {
    if (gaze.name.startsWith(_kNamePrefix)) {
      await gazes.delete(gaze.id);
    }
  }

  final jpeg = Uint8List.fromList(
    img.encodeJpg(
      img.Image(width: 64, height: 64, numChannels: 3),
      quality: 80,
    ),
  );
  final tempDir = await getTemporaryDirectory();
  final source = File(p.join(tempDir.path, '9gaze_perf_seed.jpg'));
  await source.writeAsBytes(jpeg, flush: true);

  final slots = GazeSlotsRepository(appDatabase);
  for (var i = 0; i < _kGazeCount; i++) {
    final name = '$_kNamePrefix${(i + 1).toString().padLeft(2, '0')}';
    final id = await gazes.create(name);
    for (final key in kGridSlotOrder) {
      final rel = await ImageStorage.copySlotImage(
        sourcePath: source.path,
        gazeId: id,
        slotKey: key.name,
      );
      final thumbRel = ImageStorage.resolveThumbRelPath(rel, ThumbSize.px32);
      final thumbAbs = await ImageStorage.resolveAbsPath(thumbRel);
      await File(thumbAbs).writeAsBytes(jpeg, flush: true);
      await slots.upsert(
        gazeId: id,
        key: key,
        imagePath: rel,
        sourceWidth: 64,
        sourceHeight: 64,
      );
    }
  }
}
