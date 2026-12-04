/// The app's two themes, built from the Haider design kit.
///
/// Dark is the default (DESIGN.md Rule 4: light is optional, never
/// the default). Both themes come from the same plum/violet/orange
/// identity — only the surfaces and ink change.
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import 'palette.dart';

abstract final class BpTheme {
  static ThemeData get dark => HaiderTheme.fromPalette(BpPalette.palette);

  static ThemeData get light =>
      HaiderTheme.fromPalette(BpPalette.lightPalette);
}
