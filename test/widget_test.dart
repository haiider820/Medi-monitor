import 'dart:convert';

import 'package:bp_estimation/app_state.dart';
import 'package:bp_estimation/core/reading.dart';
import 'package:bp_estimation/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('app boots to the dashboard with a saved reading',
      (tester) async {
    // One saved reading so the home screen shows its hero number
    // (the empty state uses Rive artwork, which is not exercised in
    // widget tests — see the golden/screenshot loop on a real phone).
    final reading = BpReading(
      timestamp: DateTime(2026, 12, 4, 9, 30),
      systolic: 128,
      diastolic: 82,
      heartRate: 72,
      confidence: 0.81,
      sqi: 0.86,
      state: ActivityState.resting,
      calibrationAgeDays: 9,
      lowConfidence: false,
    );
    SharedPreferences.setMockInitialValues({
      'bp_readings_v1': [jsonEncode(reading.toJson())],
    });
    final state = AppState();
    await tester.pumpWidget(PulseCheckApp(state: state));
    // Splash shows while loading, then the dashboard replaces it.
    expect(find.text('PulseCheck'), findsWidgets);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Systolic estimate'), findsOneWidget);
    expect(find.text('Estimate'), findsWidgets);
    expect(find.text('Measure now'), findsOneWidget);
  });
}
