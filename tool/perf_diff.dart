// Prints a before/after diff of two scroll_summary.json files.
//
// Usage:
//   dart run tool/perf_diff.dart before.json after.json

import 'dart:convert';
import 'dart:io';

const _keys = <String>[
  'average_frame_build_time_millis',
  '90th_percentile_frame_build_time_millis',
  '99th_percentile_frame_build_time_millis',
  'worst_frame_build_time_millis',
  'missed_frame_build_budget_count',
  'average_frame_rasterizer_time_millis',
  '90th_percentile_frame_rasterizer_time_millis',
  '99th_percentile_frame_rasterizer_time_millis',
  'worst_frame_rasterizer_time_millis',
  'missed_frame_rasterizer_budget_count',
  'frame_count',
  'new_gen_gc_count',
  'old_gen_gc_count',
];

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: dart run tool/perf_diff.dart before.json after.json',
    );
    exitCode = 64;
    return;
  }

  final before = _read(args[0]);
  final after = _read(args[1]);
  stdout.writeln('metric\tbefore\tafter');
  for (final key in _keys) {
    stdout.writeln('$key\t${before[key]}\t${after[key]}');
  }
}

Map<String, dynamic> _read(String path) {
  final raw = jsonDecode(File(path).readAsStringSync());
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return raw.cast<String, dynamic>();
  throw FormatException('Expected a JSON object in $path');
}
