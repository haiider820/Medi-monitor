/// The app's own palettes (DESIGN.md Rule 4 + APP_BRIEF.md §3).
///
/// Dark (default): deep plum background, soft violet primary, warm
/// orange accent — distinct from the kit's four apps. Light: the same
/// plum/violet/orange identity on light plum surfaces, with a deeper
/// violet and a deeper orange so both still pass WCAG AA (4.5+) on
/// the light background and on the surface steps (checked in
/// `test/theme_test.dart`).
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

class BpPalette {
  const BpPalette._();

  static const HaiderPalette palette = HaiderPalette(
    name: 'PulseCheck',
    background: Color(0xFF171022), // deep plum
    primary: Color(0xFFC084FC), // soft violet — heartbeat
    accent: Color(0xFFFB923C), // warm orange — alert / energy
  );

  static const HaiderPalette lightPalette = HaiderPalette(
    name: 'PulseCheck Light',
    background: Color(0xFFF6F1FA), // light plum
    primary: Color(0xFF6D28D9), // deep violet — heartbeat
    accent: Color(0xFF9A3412), // deep orange — alert / energy
  );
}
