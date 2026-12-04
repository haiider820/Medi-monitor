import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import 'app_state.dart';
import 'core/palette.dart';
import 'ui/screens/splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Needed by HaiderEmptyState's Rive artwork (kit bundle).
  await HaiderRive.init();
  runApp(PulseCheckApp(state: AppState()));
}

class PulseCheckApp extends StatelessWidget {
  const PulseCheckApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PulseCheck',
      theme: HaiderTheme.fromPalette(BpPalette.palette),
      debugShowCheckedModeBanner: false,
      home: SplashScreen(state: state),
    );
  }
}
