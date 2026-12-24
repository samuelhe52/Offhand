import 'package:prism_ui/icons/icons.dart';

import 'glyphs.dart';

/// Everything the menus can ask for by its name. A page without a [parent] is
/// a place in the sidebar, in this order. Any other is a tab of Settings, or
/// opens as a panel over its parent.
enum AppPage {
  home('nav.home', AppGlyphs.dashboard),
  history('nav.history', AppGlyphs.clock),
  words('nav.words', AppGlyphs.book),
  speech('nav.speech', AppGlyphs.mic),
  ai('nav.ai', AppGlyphs.sparkle),
  general('nav.settings', AppGlyphs.settings),

  usage('nav.usage', AppGlyphs.chart, parent: home),

  rules('nav.rules', AppGlyphs.target, parent: ai),
  selection('nav.selection', AppGlyphs.textShort, parent: ai),
  translate('voiceActions.translate.title', AppGlyphs.language, parent: ai),
  ask('voiceActions.ask.title', AppGlyphs.send, parent: ai),

  appearance('nav.appearance', AppGlyphs.appearance, parent: general),
  data('nav.data', AppGlyphs.folder, parent: general),
  help('nav.help', AppGlyphs.info, parent: general);

  const AppPage(this.title, this.glyph, {this.parent});

  /// The name of its title in `crates/bridge/strings`.
  final String title;
  final Glyph glyph;
  final AppPage? parent;

  /// The place in the sidebar that holds this page.
  AppPage get place => parent ?? this;

  /// Whether it shares the screen with the other pages of Settings, which are
  /// one click apart.
  bool get isTab => place == general;

  bool get isPanel => parent != null && !isTab;

  static final tabs = [
    for (final page in values)
      if (page.isTab) page,
  ];

  static final places = [
    for (final page in values)
      if (page.parent == null) page,
  ];
}
