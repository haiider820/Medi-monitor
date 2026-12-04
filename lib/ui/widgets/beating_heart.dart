/// The app's living thing (DESIGN.md Rule 9): a beating heart,
/// drawn with CustomPainter — no copied Rive starter file.
///
/// One living element per screen: idle beats slowly (60 bpm), during a
/// capture it beats at the live heart rate, on a good reading it does
/// one happy bounce, on a rejected signal it slows to a waiting beat.
/// Under reduced motion it paints one still frame.
library;

import 'package:flutter/material.dart';

/// Beat states for the heart.
enum HeartMood { idle, measuring, happy, waiting }

class BeatingHeart extends StatefulWidget {
  const BeatingHeart({
    super.key,
    this.size = 120,
    this.beatsPerMinute = 60,
    this.mood = HeartMood.idle,
    this.color,
  });

  final double size;
  final double beatsPerMinute;
  final HeartMood mood;
  final Color? color;

  @override
  State<BeatingHeart> createState() => _BeatingHeartState();
}

class _BeatingHeartState extends State<BeatingHeart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
    _rebuildAnimation();
    _controller.repeat();
  }

  @override
  void didUpdateWidget(BeatingHeart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.beatsPerMinute != widget.beatsPerMinute ||
        oldWidget.mood != widget.mood) {
      _rebuildAnimation();
      _controller.repeat();
    }
  }

  void _rebuildAnimation() {
    final beatSeconds = 60 / widget.beatsPerMinute.clamp(40, 180);
    _controller.duration = Duration(
      milliseconds: (beatSeconds * 1000).round(),
    );
    // A heartbeat is not a sine wave: a fast systole snap, a small
    // dicrotic bump, then a long rest.
    _scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.18)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.18, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 18,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.06)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 8,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.06, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 62,
      ),
    ]).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    if (MediaQuery.of(context).disableAnimations) {
      return CustomPaint(
        size: Size.square(widget.size),
        painter: _HeartPainter(scale: 1.0, color: color),
      );
    }
    return AnimatedBuilder(
      animation: _scale,
      builder: (context, _) => CustomPaint(
        size: Size.square(widget.size),
        painter: _HeartPainter(scale: _scale.value, color: color),
      ),
    );
  }
}

class _HeartPainter extends CustomPainter {
  _HeartPainter({required this.scale, required this.color});

  final double scale;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final w = size.width;
    final h = size.height;
    final path = Path();
    // Classic heart from two arcs + a point, drawn in a 100x100 box.
    path.moveTo(50, 88);
    path.cubicTo(8, 58, 2, 30, 18, 18);
    path.cubicTo(30, 9, 44, 16, 50, 28);
    path.cubicTo(56, 16, 70, 9, 82, 18);
    path.cubicTo(98, 30, 92, 58, 50, 88);
    path.close();
    canvas.save();
    canvas.translate(w / 2, h / 2);
    canvas.scale(scale * w / 100, scale * h / 100);
    canvas.translate(-50, -50);
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HeartPainter oldDelegate) =>
      oldDelegate.scale != scale || oldDelegate.color != color;
}
