/// Splash (Rule 2): animated, never a static logo. The living thing
/// is the beating heart at a resting 60 bpm; the app name lands with
/// it. Lasts only as long as the app needs to load (target < 2 s).
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import '../../app_state.dart';
import 'home_screen.dart';
import '../widgets/beating_heart.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.state});

  final AppState state;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _ready();
  }

  Future<void> _ready() async {
    final started = DateTime.now();
    await widget.state.load();
    final elapsed = DateTime.now().difference(started);
    if (elapsed < const Duration(milliseconds: 1200)) {
      await Future<void>.delayed(
        Duration(milliseconds: 1200 - elapsed.inMilliseconds),
      );
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => HomeScreen(state: widget.state),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.haider;
    return Scaffold(
      backgroundColor: palette.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(HaiderSpacing.s24),
          child: Column(
            children: [
              const Spacer(),
              const BeatingHeart(size: 140, beatsPerMinute: 60),
              const SizedBox(height: HaiderSpacing.s24),
              const Text('PulseCheck', style: HaiderText.display),
              const SizedBox(height: HaiderSpacing.s8),
              Text(
                'Your BP trend, honestly estimated.',
                style: HaiderText.muted,
                textAlign: TextAlign.center,
              ),
              const Spacer(),
              Text(
                'Estimate only — not a diagnostic device.',
                style: HaiderText.label.copyWith(
                  color: HaiderPalette.mutedText,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: HaiderSpacing.s16),
            ],
          ),
        ),
      ),
    );
  }
}
