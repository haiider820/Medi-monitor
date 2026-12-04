import 'package:bp_estimation/core/sqi.dart';
import 'package:bp_estimation/services/trace_export.dart';
import 'package:flutter_test/flutter_test.dart';

import 'realistic_ppg_test.dart';

void main() {
  group('trace export', () {
    test('csv carries the sqi header, stats and one row per frame', () {
      final window = realisticWindow();
      final sqi = const SqiCalculator().compute(window);
      final csv = traceCsv(window, sqi);
      final lines = csv.split('\n').where((l) => l.isNotEmpty).toList();
      expect(lines.first, '# PulseCheck trace export');
      expect(lines[1], startsWith('# sample_rate_hz,30'));
      expect(lines[2], '# frames,600');
      expect(lines[3], startsWith('# sqi,'));
      expect(lines[4], contains('luminance mean,'));
      expect(lines[5], 'frame,luminance,filtered');
      // One data row per frame, first row is frame 0.
      expect(lines.length, 600 + 6);
      expect(lines[6], startsWith('0,'));
      final firstRow = lines[6].split(',');
      expect(firstRow.length, 3);
      expect(double.parse(firstRow[1]), closeTo(window.ppg[0], 0.001));
      // Filtered column is finite for every row.
      for (final line in lines.skip(6)) {
        expect(double.parse(line.split(',')[2]).isFinite, isTrue);
      }
    });

    test('csv of the dark phone trace keeps the low mean visible', () {
      final window = realisticWindow();
      final dark = CaptureWindow(
        ppg: List<double>.generate(
          600,
          (i) => 1.8 + (i % 2 == 0 ? 0.1 : -0.1),
        ),
        sampleRateHz: 30.0,
        sensorSamples: window.sensorSamples,
      );
      final sqi = const SqiCalculator().compute(dark);
      final csv = traceCsv(dark, sqi);
      expect(csv, contains('luminance mean,1.8'));
    });
  });
}
