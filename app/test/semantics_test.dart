import 'dart:ui' show Tristate, CheckedState;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/customize/words.dart';

import 'app.dart';
import 'fake_core.dart';

List<SemanticsData> _nodes() => [
  for (final node in find.semantics.byPredicate((_) => true).evaluate())
    if (!node.isInvisible && !node.isMergedIntoParent) node.getSemanticsData(),
];

void main() {
  testApp('a screen reader hears what every switch and check box is for', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await openApp(tester, filled());
    final nameless = <String>{};
    for (final page in AppPage.values) {
      await openPage(tester, page);
      final position = tester.state<ScrollableState>(list).position;
      for (var at = 0.0; ; at += 300) {
        position.jumpTo(at.clamp(0, position.maxScrollExtent));
        await settle(tester);
        for (final node in _nodes()) {
          final flags = node.flagsCollection;
          final used =
              flags.isToggled != Tristate.none ||
              flags.isChecked != CheckedState.none;
          if (used && node.label.isEmpty) {
            nameless.add('${page.name}: ${node.rect}');
          }
        }
        if (at >= position.maxScrollExtent) break;
      }
    }
    expect(nameless, isEmpty);
    handle.dispose();
  });

  testApp('a screen reader hears each word of a group by itself', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final desktop = await openApp(tester, filled());
    await openPage(tester, AppPage.words);
    final word = desktop.ownGroups.first.words.first;
    final nodes = _nodes();
    expect(nodes.where((node) => node.label == word), isNotEmpty);
    final fields = nodes.where((node) => node.flagsCollection.isTextField);
    expect(fields, isNotEmpty);
    for (final field in fields) {
      expect(field.label, isNot(contains(word)));
    }
    handle.dispose();
  });

  testApp('a screen reader finds the test of a service beside its row', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final desktop = await openApp(tester, filled());
    for (final page in [AppPage.speech, AppPage.ai]) {
      await openPage(tester, page);
      final tests = _nodes().where(
        (node) =>
            node.tooltip.contains('Click to test again') ||
            node.tooltip == desktop.l('common.test'),
      );
      expect(tests, isNotEmpty, reason: page.name);
      for (final node in tests) {
        expect(node.flagsCollection.isButton, isTrue, reason: node.label);
        expect(node.label, isNot(contains('\n')), reason: page.name);
      }
    }
    handle.dispose();
  });

  testApp('a chosen file survives clicks outside, but Escape cancels', (
    tester,
  ) async {
    final core = filled()..replies['read_words'] = (_) => 'Fern\nMoss';
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.words);
    answer(tester, 'offhand/files', (_) => ['/tmp/Plants.txt']);
    await tap(tester, find.byTooltip('Import words'));
    expect(find.text('Plants'), findsOneWidget);
    await tester.tapAt(const Offset(300, 400));
    await settle(tester);
    expect(find.text('Plants'), findsOneWidget);
    for (final place in [AppPage.words, AppPage.home]) {
      await tester.tapAt(tester.getCenter(placeButton(desktop, place)));
      await settle(tester);
      expect(desktop.page.value, AppPage.words);
      expect(find.text('Plants'), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('Plants'), findsNothing);
    expect(desktop.hasGroupNamed('Plants'), isFalse);
  });
}
