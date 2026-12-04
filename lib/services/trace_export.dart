/// Trace export — the raw capture data, as a CSV the user can share.
///
/// Phone bug, 2026-12-04: after the torch fix, the phone finally
/// records light (mean 62.8, contact 100) but the extractor still
/// finds no periodic pulse (periodicity 7%). A screenshot of the
/// rejection screen cannot show *why* — the waveform shape, the
/// drift, the noise are all invisible in one number. So the app
/// keeps the last capture window and can export it as a CSV:
/// one row per frame (index, raw luminance, filtered luminance),
/// plus the SQI sub-scores as a header comment. Luna analyses the
/// CSV in the VM (FFT / autocorrelation / plot) and fixes the exact
/// cause instead of guessing again.
///
/// The CSV builder is pure and unit-tested; only the file save
/// touches the platform (path_provider) and the share sheet
/// (share_plus, called from the UI).
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../core/ppg_signal.dart';
import '../core/sqi.dart';

/// Pure CSV for a capture window: header comment lines with the
/// SQI numbers, then `frame,luminance,filtered` rows.
String traceCsv(CaptureWindow window, SqiResult sqi) {
  final buffer = StringBuffer();
  buffer.writeln('# PulseCheck trace export');
  buffer.writeln('# sample_rate_hz,${window.sampleRateHz}');
  buffer.writeln('# frames,${window.ppg.length}');
  buffer.writeln(
    '# sqi,${sqi.combined.toStringAsFixed(2)}'
    ' (motion ${sqi.motion.toStringAsFixed(2)}'
    ' contact ${sqi.contact.toStringAsFixed(2)}'
    ' light ${sqi.light.toStringAsFixed(2)}'
    ' periodicity ${sqi.periodicity.toStringAsFixed(2)})',
  );
  final stats = ppgStats(window.ppg, window.sampleRateHz);
  buffer.writeln(
    '# luminance mean,${stats.mean.toStringAsFixed(1)}'
    ' range,${stats.range.toStringAsFixed(1)}'
    ' std,${stats.std.toStringAsFixed(1)}',
  );
  // Mean V (Cr) redness, for calibrating the finger threshold:
  // a real fingertip is ~180–220, a TV screen ~128. Without this
  // number the next "finger detected but it was the TV" report
  // cannot be checked against the threshold.
  buffer.writeln('# redness mean,${window.redness.toStringAsFixed(1)}');
  buffer.writeln('frame,luminance,filtered');
  final filtered = preprocessPpg(window.ppg, window.sampleRateHz);
  for (var i = 0; i < window.ppg.length; i++) {
    buffer.writeln(
      '$i,${window.ppg[i].toStringAsFixed(3)},'
      '${filtered[i].toStringAsFixed(3)}',
    );
  }
  return buffer.toString();
}

/// Saves the last capture window as
/// `pulsecheck_trace_<timestamp>.csv` in the app documents folder
/// and returns the file path, or null when the save fails.
Future<String?> saveTraceCsv(
  CaptureWindow window,
  SqiResult sqi,
) async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final file = File('${dir.path}/pulsecheck_trace_$stamp.csv');
    await file.writeAsString(traceCsv(window, sqi));
    return file.path;
  } catch (_) {
    return null;
  }
}
