import 'package:prism_ui/icons/icons.dart';

import 'glyphs.dart';

/// The pages, in the order of the sidebar. The menus ask for one by its name.
enum AppPage {
  home('nav.home', AppGlyphs.dashboard),
  history('nav.history', AppGlyphs.clock),
  speech('nav.voiceEngine', AppGlyphs.mic),
  hotwords('nav.hotwords', AppGlyphs.book),
  cleanup('nav.aiInstructions', AppGlyphs.sparkle),
  providers('nav.aiService', AppGlyphs.bolt),
  general('settingsNav.general', AppGlyphs.settings),
  appearance('settingsNav.appearance', AppGlyphs.appearance),
  backup('backup.title', AppGlyphs.backupRestore),
  usage('settingsNav.personalization', AppGlyphs.chart),
  diagnostics('settingsNav.diagnostics', AppGlyphs.logs),
  about('nav.about', AppGlyphs.info);

  const AppPage(this.title, this.glyph);

  /// The name of its title in `crates/bridge/strings`.
  final String title;
  final Glyph glyph;
}
