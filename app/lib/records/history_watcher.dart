import 'package:flutter/widgets.dart';

import '../desktop.dart';

/// Loads what a page shows of History when the page opens, and again when
/// History changes while it is on screen.
mixin HistoryWatcher<T extends StatefulWidget> on State<T> {
  late final Desktop desktop;
  late final Listenable _changes;

  /// The version of History on screen, or null while another page is.
  int? _seen;

  /// The page's name in `desktop.page`.
  String get page;

  /// Runs inside [setState].
  void reload();

  /// Another page took its place.
  void left() {}

  @override
  void initState() {
    super.initState();
    desktop = context.getInheritedWidgetOfExactType<DesktopScope>()!.notifier!;
    _changes = Listenable.merge([desktop, desktop.page])..addListener(_look);
    _look();
  }

  @override
  void dispose() {
    _changes.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (desktop.page.value != page) {
      if (_seen == null) return;
      _seen = null;
      left();
    } else if (_seen != desktop.historyVersion) {
      _seen = desktop.historyVersion;
      setState(reload);
    }
  }
}
