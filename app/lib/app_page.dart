import 'package:prism_ui/icons/icons.dart';

import 'glyphs.dart';

/// Everything that can fill the window. A page without a [parent] is a place
/// in the sidebar, in this order. Any other opens inside its parent's place,
/// with a way back. The menus ask for a page by its name.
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
  storage('nav.storage', AppGlyphs.folder, parent: general),
  backup('nav.backup', AppGlyphs.backupRestore, parent: general),
  diagnostics('nav.diagnostics', AppGlyphs.logs, parent: general),
  about('nav.about', AppGlyphs.info, parent: general);

  const AppPage(this.title, this.glyph, {this.parent});

  /// The name of its title in `crates/bridge/strings`.
  final String title;
  final Glyph glyph;
  final AppPage? parent;

  /// The place in the sidebar that holds this page.
  AppPage get place => parent ?? this;

  static final places = [
    for (final page in values)
      if (page.parent == null) page,
  ];
}
