/// Live PPG waveform view: the raw luminance trace scrolling during
/// a capture, so the user can see their pulse as it is measured.
///
/// Note: the trace is auto-scaled to its own min–max, so a nearly
/// flat trace still looks wavy. Always read the live mean/range
/// shown next to it on the capture screen — those numbers, not the
/// shape alone, say whether a pulse is really there.
library;

import 'dart:math' as math;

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
    final minValue = trace.reduce(math.min);
    final maxValue = trace.reduce(math.max);
    final range = (maxValue - minValue).abs() < 1e-9
        ? 1.0
        : maxValue - minValue;
    final path = Path();
    for (var i = 0; i < trace.length; i++) {
      final x = i / (trace.length - 1) * size.width;
      final y = size.height -
          8 -
          ((trace[i] - minValue) / range) * (size.height - 16);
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
