/// Daily trend chart: one median point per day, systolic line in the
/// primary colour and diastolic line in the accent colour. Drawn with
/// CustomPainter so the app needs no chart dependency.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

class TrendChart extends StatelessWidget {
  const TrendChart({super.key, required this.points, this.height = 180});

  final List<({DateTime day, double systolic, double diastolic})> points;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _TrendPainter(
          points: points,
          systolicColor: Theme.of(context).colorScheme.primary,
          diastolicColor: Theme.of(context).colorScheme.secondary,
          gridColor: Theme.of(context).colorScheme.outline,
          textColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.points,
    required this.systolicColor,
    required this.diastolicColor,
    required this.gridColor,
    required this.textColor,
  });

  final List<({DateTime day, double systolic, double diastolic})> points;
  final Color systolicColor;
  final Color diastolicColor;
  final Color gridColor;
  final Color textColor;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 32.0;
    const bottomPad = 20.0;
    const topPad = 8.0;
    final plotWidth = size.width - leftPad - 8;
    final plotHeight = size.height - topPad - bottomPad;

    final allValues = [
      ...points.map((p) => p.systolic),
      ...points.map((p) => p.diastolic),
    ];
    var minValue = allValues.reduce(math.min) - 10;
    var maxValue = allValues.reduce(math.max) + 10;
    if (maxValue - minValue < 20) {
      maxValue = minValue + 20;
    }

    double xAt(int i) => points.length == 1
        ? leftPad + plotWidth / 2
        : leftPad + i / (points.length - 1) * plotWidth;
    double yAt(double v) =>
        topPad + (1 - (v - minValue) / (maxValue - minValue)) * plotHeight;

    // Gridlines + value labels at 100 / 120 / 140.
    final labelStyle = TextStyle(color: textColor, fontSize: 12);
    for (final gridValue in [80.0, 100.0, 120.0, 140.0]) {
      if (gridValue < minValue || gridValue > maxValue) continue;
      final y = yAt(gridValue);
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(size.width - 8, y),
        Paint()..color = gridColor,
      );
      final tp = TextPainter(
        text: TextSpan(text: gridValue.toInt().toString(), style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }

    void drawLine(
      List<double> values,
      Color color,
      double width,
    ) {
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final point = Offset(xAt(i), yAt(values[i]));
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
      for (var i = 0; i < values.length; i++) {
        canvas.drawCircle(Offset(xAt(i), yAt(values[i])), 3, Paint()..color = color);
      }
    }

    drawLine(points.map((p) => p.diastolic).toList(), diastolicColor, 2);
    drawLine(points.map((p) => p.systolic).toList(), systolicColor, 2.5);
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) =>
      oldDelegate.points != points;
}
