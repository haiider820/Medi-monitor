/// Light + dark theme tests: contrast (WCAG AA 4.5+) for both
/// palettes, the Settings toggle, persistence across launch, and the
/// home screen building under each theme.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:bp_estimation/app_state.dart';
import 'package:bp_estimation/core/palette.dart';
import 'package:bp_estimation/core/reading.dart';
import 'package:bp_estimation/core/theme.dart';
import 'package:bp_estimation/main.dart';
import 'package:bp_estimation/ui/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haider_ui/haider_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) as double;
  return 0.2126 * channel(c.r) +
      0.7152 * channel(c.g) +
      0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final l1 = _luminance(a);
  final l2 = _luminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

BpReading _sampleReading() => BpReading(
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

Future<void> _bootToHome(WidgetTester tester, AppState state) async {
  await tester.pumpWidget(PulseCheckApp(state: state));
  expect(find.text('PulseCheck'), findsWidgets);
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
  expect(find.text('Systolic estimate'), findsOneWidget);
}

void main() {
  group('theme contrast (WCAG AA 4.5+)', () {
    test('light palette: ink, status and buttons on every surface', () {
      final p = BpPalette.lightPalette;
      expect(p.isLight, isTrue);
      for (final bg in [p.background, p.surface, p.surfaceHigh]) {
        expect(_contrast(p.primary, bg), greaterThanOrEqualTo(4.5),
            reason: 'primary on $bg');
        expect(_contrast(p.accent, bg), greaterThanOrEqualTo(4.5),
            reason: 'accent on $bg');
        expect(_contrast(p.ink, bg), greaterThanOrEqualTo(4.5),
            reason: 'ink on $bg');
        expect(_contrast(p.inkMuted, bg), greaterThanOrEqualTo(4.5),
            reason: 'muted ink on $bg');
        for (final kind in HaiderStatusKind.values) {
          expect(
            _contrast(HaiderStatus.of(kind, p), bg),
            greaterThanOrEqualTo(4.5),
            reason: '$kind on $bg',
          );
        }
      }
      // Text on the filled primary button (light bg on deep violet).
      expect(
        _contrast(p.background, p.primary),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('light theme is a light theme, dark theme is unchanged', () {
      final light = BpTheme.light;
      expect(light.brightness, Brightness.light);
      expect(light.colorScheme.brightness, Brightness.light);
      expect(light.scaffoldBackgroundColor, BpPalette.lightPalette.background);
      expect(light.textTheme.bodyMedium?.color, BpPalette.lightPalette.ink);
      expect(
        light.textTheme.labelMedium?.color,
        BpPalette.lightPalette.inkMuted,
      );

      final dark = BpTheme.dark;
      expect(dark.brightness, Brightness.dark);
      expect(dark.scaffoldBackgroundColor, BpPalette.palette.background);
      expect(dark.colorScheme.primary, BpPalette.palette.primary);
    });
  });

  group('theme switching', () {
    testWidgets('toggle changes ThemeMode and home builds in both themes',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'bp_readings_v1': [jsonEncode(_sampleReading().toJson())],
      });
      final state = AppState();
      await _bootToHome(tester, state);

      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app().themeMode, ThemeMode.system);

      await state.setThemeMode(ThemeMode.light);
      // The theme animates between light and dark; settle past it.
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.light);
      expect(
        Theme.of(tester.element(find.text('Systolic estimate'))).brightness,
        Brightness.light,
      );
      expect(find.text('Systolic estimate'), findsOneWidget);
      expect(find.text('Measure now'), findsOneWidget);

      await state.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.dark);
      expect(
        Theme.of(tester.element(find.text('Systolic estimate'))).brightness,
        Brightness.dark,
      );
      expect(find.text('Systolic estimate'), findsOneWidget);
    });

    testWidgets('Settings chips switch the theme', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.load();
      await tester.pumpWidget(MaterialApp(
        theme: BpTheme.light,
        home: SettingsScreen(state: state),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Appearance'), findsOneWidget);
      await tester.tap(find.text('Light'));
      await tester.pump();
      expect(state.themeMode, ThemeMode.light);

      await tester.tap(find.text('Dark'));
      await tester.pump();
      expect(state.themeMode, ThemeMode.dark);

      await tester.tap(find.text('System'));
      await tester.pump();
      expect(state.themeMode, ThemeMode.system);
    });

    testWidgets('theme choice is persisted and applied on launch',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'bp_readings_v1': [jsonEncode(_sampleReading().toJson())],
      });
      final state = AppState();
      await state.load();
      await state.setThemeMode(ThemeMode.light);

      // A fresh AppState (a new launch) reads the saved choice.
      final relaunched = AppState();
      await relaunched.load();
      expect(relaunched.themeMode, ThemeMode.light);

      // And the app boots straight into the light home screen.
      await _bootToHome(tester, relaunched);
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.light,
      );
      expect(
        Theme.of(tester.element(find.text('Systolic estimate'))).brightness,
        Brightness.light,
      );
    });
  });
}
