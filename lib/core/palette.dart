/// The app's own palette (DESIGN.md Rule 4 + APP_BRIEF.md §3).
///
/// Deep plum background, soft violet primary, warm orange accent —
/// distinct from the kit's four apps. Both colours pass WCAG AA (4.5+)
/// on the background and on the surface steps.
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
}
