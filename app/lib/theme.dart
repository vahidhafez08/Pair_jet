import 'package:flutter/material.dart';

const indigo = Color(0xFF536DFE);
const cyan = Color(0xFF35C8E8);
const navy = Color(0xFF111B35);

ThemeData pairJetTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(seedColor: indigo, brightness: brightness).copyWith(
    primary: indigo,
    onPrimary: Colors.white,
    secondary: cyan,
    surface: dark ? navy : const Color(0xFFF7F8FE),
    onSurface: dark ? Colors.white : navy,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
  );
}
