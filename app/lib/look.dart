import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';

/// The window's theme, read from the saved settings.
class Look {
  const Look(this.mode, this.accent, this.style);

  factory Look.of(Prefs prefs) {
    final theme = prefs.text('theme', 'system');
    return Look(
      switch (theme) {
        'light' || 'claude' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      // The old interface had a warm theme instead of accent colors.
      parseHex(prefs.text('accentColor', theme == 'claude' ? warm : blue)),
      ColorStyle.values.asNameMap()[prefs.text('colorStyle')] ??
          ColorStyle.vivid,
    );
  }

  static const blue = '#0a84ff';
  static const warm = '#bd4c0a';
  static const accents = [blue, '#7c5cff', warm, '#1f9d6b', '#e0457b'];

  final ThemeMode mode;
  final Color accent;
  final ColorStyle style;

  ThemeData theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
      style: style,
    ),
  );
}
