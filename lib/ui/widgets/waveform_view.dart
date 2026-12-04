/// Live PPG waveform view: the raw luminance trace scrolling during
/// a capture, so the user can see their pulse as it is measured.
///
/// Fixed scale, not auto-scaled (changed 2026-12-04): the trace is
/// plotted as deviation from its own mean, clipped to ±6 luminance
/// units. A real pulse is ~1–3 units, so it shows as a modest wave;
/// a flat trace is a flat line. The old auto-scale to min–max made
/// a 0.2-range noise trace look like a strong pulse, which is
/// exactly what misled the phone diagnosis twice.
library;

import 'package:flutter/material.dart';

class WaveformView extends StatelessWidget {
  const WaveformView({super.key, required this.trace, this.height = 96});

  /// Most recent luminance samples (already in capture order).
  final List<double> trace;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _WaveformPainter(
          trace: trace,
          color: Theme.of(context).colorScheme.primary,
          muted: Theme.of(context).colorScheme.outline,
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.trace,
    required this.color,
    required this.muted,
  });

  final List<double> trace;
  final Color color;
  final Color muted;

  @override
  void paint(Canvas canvas, Size size) {
    // Baseline.
    canvas.drawLine(
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
      Paint()..color = muted,
    );
    if (trace.length < 2) return;
    // Fixed ±6-unit window around the trace mean: deviation from
    // the mean, clipped, so amplitude is honest (see file doc).
    final mean =
        trace.reduce((a, b) => a + b) / trace.length;
    const halfWindow = 6.0;
    final path = Path();
    for (var i = 0; i < trace.length; i++) {
      final x = i / (trace.length - 1) * size.width;
      final deviation =
          ((trace[i] - mean) / halfWindow).clamp(-1.0, 1.0);
      final y = size.height / 2 - deviation * (size.height / 2 - 8);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.trace != trace;
}
