import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/rows.dart';
import 'package:offhand/shell/page.dart';
import 'package:offhand/shell/sidebar.dart';

import 'app.dart';
import 'fake_core.dart';

const _frame = Duration(milliseconds: 16);

/// Where a page is, and how opaque, at one moment.
typedef _Sight = ({double left, double top, double opacity});

/// The page that is [shown], seen from the title.
_Sight _see(WidgetTester tester, AppPage shown) {
  final page = find.byWidgetPredicate(
    (widget) => widget is PageFrame && widget.page == shown,
  );
  var opacity = 1.0;
  tester.element(page).visitAncestorElements((element) {
    if (element.widget case FadeTransition(opacity: final fade)) {
      opacity *= fade.value;
    }
    return true;
  });
  final Offset(:dx, :dy) = tester.getTopLeft(page);
  return (
    left: dx.roundToDouble(),
    top: (dy * 10).round() / 10,
    opacity: (opacity * 100).round() / 100,
  );
}

/// What a person sees of [page] in the first frames after [open].
Future<List<_Sight>> _watch(
  WidgetTester tester,
  AppPage page,
  Future<void> Function() open,
) async {
  await open();
  await tester.pump();
  final seen = <_Sight>[];
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(_frame);
    seen.add(_see(tester, page));
  }
  await settle(tester);
  seen.add(_see(tester, page));
  return seen;
}

Future<void> Function() _click(
  WidgetTester tester,
  Desktop desktop,
  AppPage place,
) =>
    () => tester.tap(
      find.descendant(
        of: find.byType(Sidebar),
        matching: find.text(desktop.l(place.title)),
      ),
    );

void main() {
  testApp('every place arrives the same way, each time', (tester) async {
    final desktop = await openApp(tester, filled());
    await settle(tester);
    List<_Sight>? usual;
    for (var visit = 0; visit < 2; visit++) {
      for (final place in AppPage.places.reversed) {
        final seen = await _watch(
          tester,
          place,
          _click(tester, desktop, place),
        );
        usual ??= seen;
        expect(seen, usual, reason: '${place.name}, visit $visit');
      }
    }
    expect(usual!.first.opacity, lessThan(0.5));
    expect(usual.first.top, greaterThan(0));
    expect(usual.last, (left: usual.first.left, top: 0.0, opacity: 1.0));
  });

  testApp('every page inside a place arrives the same way', (tester) async {
    final desktop = await openApp(tester, filled());
    await settle(tester);
    List<_Sight>? usual;
    for (final page in AppPage.values) {
      if (page.parent == null) continue;
      await openPage(tester, page.place);
      final row = await reach(tester, find.text(desktop.l(page.title)));
      final seen = await _watch(tester, page, () => tester.tap(row));
      usual ??= seen;
      expect(seen, usual, reason: page.name);
    }
    expect(usual!.first.left, greaterThan(usual.last.left));
  });

  /// How high [section] is in the frames after [change].
  Future<List<double>> heights(
    WidgetTester tester,
    Finder section,
    Future<void> Function() change,
  ) async {
    final heights = [tester.getSize(section).height];
    await change();
    await tester.pump();
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(_frame);
      heights.add(tester.getSize(section).height);
    }
    return heights;
  }

  Finder sectionWith(String text) =>
      find.ancestor(of: find.text(text), matching: find.byType(SettingSection));

  testApp('rows that come and go grow and shrink', (tester) async {
    final core = filled(prefs: {'workMode': 'local'});
    core.replies['model_folder'] = (_) => {'current': '/a', 'default': '/a'};
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    final advanced = desktop.l('voiceEngine.advanced');
    await reach(tester, find.text(advanced));
    for (var turn = 0; turn < 2; turn++) {
      final seen = await heights(
        tester,
        sectionWith(advanced),
        () => tester.tap(find.text(advanced)),
      );
      expect(seen.last, isNot(seen.first));
      expect(seen.toSet().length, greaterThan(6));
      await settle(tester);
    }
  });

  testApp('with less motion everything is there at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final core = filled(prefs: {'workMode': 'local'});
    final desktop = await openApp(tester, core);
    await settle(tester);
    for (final place in AppPage.places.reversed) {
      final seen = await _watch(tester, place, _click(tester, desktop, place));
      expect(seen.toSet(), hasLength(1), reason: place.name);
    }
    await openPage(tester, AppPage.general);
    final row = find.text(desktop.l(AppPage.appearance.title));
    final seen = await _watch(
      tester,
      AppPage.appearance,
      () => tester.tap(row),
    );
    expect(seen.map((sight) => sight.left).toSet(), hasLength(1));
    await openPage(tester, AppPage.speech);
    final advanced = desktop.l('voiceEngine.advanced');
    await reach(tester, find.text(advanced));
    final grown = await heights(
      tester,
      sectionWith(advanced),
      () => tester.tap(find.text(advanced)),
    );
    expect(grown.skip(1).toSet(), hasLength(1));
  });
}
