import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';

/// The window's theme, read from the saved settings.
class Look {
  const Look(this.mode, this.accent, this.style);

  factory Look.of(Prefs prefs) {
    // Before the settings have arrived, or if they never do.
    if (prefs.json.isEmpty) {
      return Look(ThemeMode.system, parseHex(blue), ColorStyle.vivid);
    }
    final theme = prefs.text('theme');
    return Look(
      switch (theme) {
        'light' || 'claude' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      parseHex(prefs.text('accentColor')),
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

  static final _themes = <Brightness, (Color, ColorStyle, ThemeData)>{};

  /// The same one until its colors change. For another, the kit fades from a
  /// picture of the whole window, which doubles whatever moves meanwhile.
  ThemeData theme(Brightness brightness) {
    if (_themes[brightness] case (final color, final look, final theme)
        when color == accent && look == style) {
      return theme;
    }
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: brightness,
        style: style,
      ),
    );
    _themes[brightness] = (accent, style, theme);
    return theme;
  }
}
