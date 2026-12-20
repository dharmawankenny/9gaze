// Writes the scroll perf summary produced by scroll_perf_test.dart.

import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() {
  return integrationDriver(
    responseDataCallback: (data) async {
      final summary = data?['scrolling_summary'];
      final file = File('build/scroll_summary.json');
      await file.parent.create(recursive: true);
      const encoder = JsonEncoder.withIndent('  ');
      await file.writeAsString('${encoder.convert(summary)}\n');
      // ignore: avoid_print
      print('Wrote ${file.path}');
    },
  );
}
