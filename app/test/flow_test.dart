import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/editor.dart';
import 'package:offhand/rows.dart';
import 'package:offhand/scale.dart';
import 'package:offhand/shell/free_space.dart';
import 'package:offhand/shell/page.dart';
import 'package:offhand/shell/panel.dart';
import 'package:offhand/shell/sidebar.dart';
import 'package:offhand/shortcut_row.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _beside = Offset(400, 400);

final _question = find.text('Discard your changes?');

/// The words in sight.
Set<String?> _texts() => {
  for (final text in find.byType(Text).hitTestable().evaluate())
    (text.widget as Text).data,
};

void main() {
  group('panels', () {
    testApp('close by Escape, their button or a click beside them', (
      tester,
    ) async {
      final desktop = await openApp(tester, filled());
      for (final close in <Future<void> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(_beside),
        () => closePanel(tester),
      ]) {
        await openPage(tester, AppPage.rules);
        expect(find.byType(Panel), findsOneWidget);
        await close();
        await settle(tester);
        expect(find.byType(Panel), findsNothing);
        expect(desktop.page.value, AppPage.ai);
      }
    });

    testApp('the sidebar stays in use beside a panel', (tester) async {
      final desktop = await openApp(tester, filled());
      await openPage(tester, AppPage.translate);
      Finder place(AppPage page) => placeButton(desktop, page);
      await tap(tester, place(AppPage.words));
      expect(desktop.page.value, AppPage.words);
      expect(find.byType(Panel), findsNothing);
      // The place it belongs to is as it was left, and a second click
      // closes what is open there.
      await tap(tester, place(AppPage.ai));
      expect(desktop.page.value, AppPage.translate);
      expect(find.byType(Panel), findsOneWidget);
      await tap(tester, place(AppPage.ai));
      expect(desktop.page.value, AppPage.ai);
      expect(find.byType(Panel), findsNothing);
    });

    testApp('Escape closes a panel that was left open', (tester) async {
      final desktop = await openApp(tester, filled());
      await openPage(tester, AppPage.translate);
      await tap(tester, placeButton(desktop, AppPage.words));
      await tap(tester, placeButton(desktop, AppPage.ai));
      expect(desktop.page.value, AppPage.translate);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(desktop.page.value, AppPage.ai);
      expect(find.byType(Panel), findsNothing);
    });

    testApp('a page chosen in the menu never drops what was typed', (
      tester,
    ) async {
      final desktop = await openApp(tester, filled());
      await openPage(tester, AppPage.ai);
      await tap(tester, await reach(tester, find.byTooltip('New style')));
      await tester.enterText(
        inPanel(find.byType(TextField)).last,
        'A long prompt',
      );
      await tester.pump();
      await fromWindow(tester, 'page', 'help');
      await settle(tester);
      expect(desktop.page.value, AppPage.help);
      await tap(tester, placeButton(desktop, AppPage.ai));
      expect(find.text('A long prompt'), findsOneWidget);
      expect(_question, findsNothing);
    });

    testApp('cursor context is opt-in before selection editing is offered', (
      tester,
    ) async {
      final core = filled(
        prefs: {
          'aiEnabled': false,
          'contextAwareWritingEnabled': false,
          'contextSelectionEditPrompt': 'Preserve spelling',
        },
      );
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.ai);
      final toggle = find.text(desktop.l('settings.contextAware.title'));
      final edit = wayTo(desktop, AppPage.selection);
      await reach(tester, toggle);
      await Scrollable.ensureVisible(tester.element(toggle), alignment: 0.5);
      await settle(tester);
      expect(
        find.text(desktop.l('settings.contextAware.footer')),
        findsOneWidget,
      );
      expect(edit, findsNothing);
      await shoot(tester, 'cursor-off');
      await tap(tester, toggle);
      expect(desktop.prefs.flag('contextAwareWritingEnabled'), isTrue);
      expect(find.byType(Panel), findsNothing);
      expect(find.text('Waits for AI cleanup, which is off'), findsWidgets);
      await shoot(tester, 'cursor-on');
      await tap(tester, edit);
      expect(
        inPanel(find.text(desktop.l('settings.contextAware.model'))),
        findsOneWidget,
      );
      expect(inPanel(find.text('Preserve spelling')), findsOneWidget);
      await closePanel(tester);
      await tap(tester, toggle);
      expect(edit, findsNothing);
      expect(
        desktop.prefs.text('contextSelectionEditPrompt'),
        'Preserve spelling',
      );
    });

    testApp('restoring settings can turn off a panel left open in AI', (
      tester,
    ) async {
      final core = filled();
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.selection);
      await openPage(tester, AppPage.data);
      core.prefs['contextAwareWritingEnabled'] = false;
      core.send('preferences-changed', null);
      await settle(tester);
      await tap(tester, placeButton(desktop, AppPage.ai));
      expect(desktop.page.value, AppPage.ai);
      expect(find.byType(Panel), findsNothing);
      expect(wayTo(desktop, AppPage.selection), findsNothing);
    });

    testApp('a menu inside a panel takes the first Escape', (tester) async {
      await openApp(tester, filled());
      await openPage(tester, AppPage.translate);
      await tap(tester, inPanel(find.text('English')));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(Panel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(Panel), findsNothing);
    });
  });

  group('sidebar', () {
    testApp('folds into icons and stays that way', (tester) async {
      final core = filled();
      final desktop = await openApp(tester, core);
      double width() => tester.getSize(find.byType(Sidebar)).width;
      final wide = width();
      final button = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            '${widget.properties.label}'.endsWith(' the sidebar'),
      );
      await tester.tap(button);
      await tester.pump();
      final seen = <double>{};
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        seen.add(width());
      }
      expect(seen.length, greaterThan(6));
      expect(width(), lessThan(wide / 2));
      expect(core.argsOf('configure').single['patch'], {
        'sidebarCollapsed': true,
      });
      // The icons still have names, and lead where the names did.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == desktop.l(AppPage.words.title),
        ),
        findsOneWidget,
      );
      await tap(tester, placeButton(desktop, AppPage.words));
      expect(desktop.page.value, AppPage.words);
      await tester.tap(button);
      await settle(tester);
      expect(width(), wide);
      expect(desktop.prefs.flag('sidebarCollapsed'), isFalse);
    });
  });

  testApp('only another color or mode fades the whole window', (tester) async {
    final desktop = await openApp(tester, filled());
    ThemeData theme() => Theme.of(tester.element(find.byType(Sidebar)));
    final before = theme();
    await desktop.save({'sidebarCollapsed': true});
    await settle(tester);
    expect(theme(), same(before));
    await desktop.save({'accentColor': '#1f9d6b'});
    await settle(tester);
    expect(theme(), isNot(same(before)));
  });

  testApp('AI cleanup can be switched in every place', (tester) async {
    final core = filled(prefs: {'aiEnabled': true});
    await openApp(tester, core);
    for (final place in AppPage.places) {
      await openPage(tester, place);
      core.calls.clear();
      await tap(tester, find.byType(CleanupSwitch).hitTestable());
      expect(
        [for (final call in core.calls) '${call.name} ${call.args}'].join(),
        contains('toggle-default-ai'),
        reason: place.name,
      );
    }
  });

  testApp('the size changes when the slider is let go', (tester) async {
    final core = filled();
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.appearance);
    final slider = await reach(tester, find.byType(Slider));
    final before = tester.getRect(slider);
    final press = await tester.startGesture(before.center);
    await press.moveTo(before.centerRight - const Offset(8, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('140%'), findsWidgets);
    // Not yet, or the slider would leave the pointer.
    expect(tester.getRect(slider), before);
    expect(core.argsOf('configure'), isEmpty);
    await press.up();
    await settle(tester);
    expect(core.argsOf('configure').single['patch'], {'interfaceScale': 1.4});
    expect(interfaceScale, 1.4);
    expect(
      MediaQuery.sizeOf(tester.element(find.byType(Sidebar))).width,
      closeTo(1120 / 1.4, .01),
    );
    await tap(tester, find.byTooltip('Back to 90%'));
    expect(desktop.prefs['interfaceScale'], usualScale);
    expect(find.byTooltip('Back to 90%'), findsNothing);
  });

  // What a review found.

  testApp('Vocabulary can be searched until the field is empty', (
    tester,
  ) async {
    final core = FakeCore(
      prefs: {
        'customHotwordThemes': [
          {
            'id': 'n',
            'name': 'Neighbors',
            'words': ['Jun', 'Marta'],
          },
          for (final name in ['Work', 'Chem', 'Friends', 'Law'])
            {
              'id': name,
              'name': name,
              'words': [for (var i = 0; i < 15; i++) '$name-$i'],
            },
        ],
      },
    );
    await openApp(tester, core);
    await openPage(tester, AppPage.words);
    // A group is also found by its name, with all of its words.
    await tester.enterText(find.byType(SearchField), 'neigh');
    await settle(tester);
    expect(find.text('Marta'), findsOneWidget);
    await tester.enterText(find.byType(SearchField), 'jun');
    await settle(tester);
    expect(find.text('Marta'), findsNothing);
    await tester.enterText(find.byType(SearchField), 'Chem');
    await settle(tester);
    expect(find.text('Work'), findsNothing);
    expect(find.text('Chem-14'), findsOneWidget);
    await tap(tester, find.byTooltip('Delete'));
    await tap(tester, find.text('Delete').hitTestable().last);
    // Even if there are fewer words than need a search by now.
    await tester.enterText(find.byType(SearchField), '');
    await settle(tester);
    expect(_texts(), containsAll(['Work', 'Friends', 'Law']));
  });

  testApp('a download that fails out of sight is told', (tester) async {
    final core = filled(prefs: {'workMode': 'local'});
    final done = Completer<Object?>();
    core.replies['model'] = (_) => done.future;
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.speech);
    await tap(
      tester,
      find
          .byWidgetPredicate(
            (widget) =>
                widget is IconButton &&
                '${widget.tooltip}'.startsWith('Download ('),
          )
          .hitTestable()
          .first,
    );
    await tap(tester, find.text(desktop.l('mode.cloudApi')));
    done.completeError(const CoreError('The connection was lost.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('connection was lost'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('an export goes on without its page and says how it went', (
    tester,
  ) async {
    final core = filled();
    final done = Completer<Object?>();
    core.replies['backup_export'] = (_) => done.future;
    final desktop = await openApp(tester, core);
    answer(tester, 'offhand/files', (_) => '/tmp/offhand-backup.zip');
    await openPage(tester, AppPage.data);
    await tap(tester, find.text(desktop.l('backup.export')).last);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await openPage(tester, AppPage.general);
    await openPage(tester, AppPage.data);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(
      find.text(desktop.l('backup.export')).last,
      warnIfMissed: false,
    );
    await settle(tester);
    expect(core.argsOf('backup_export'), hasLength(1));
    await openPage(tester, AppPage.general);
    done.completeError(const CoreError('The disk is full.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('disk is full'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('a shortcut can be changed and cleared by a screen reader', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final core = filled(prefs: {'shortcutToggleAi': 'F9'});
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.general);
    final title = desktop.l('settings.shortcuts.toggleAi');
    await reach(tester, find.text(title));
    final row = find.widgetWithText(ShortcutRow, title);
    SemanticsNode node(Pattern label) => tester.getSemantics(
      find.descendant(of: row, matching: find.bySemanticsLabel(label)).last,
    );
    final keys = node(RegExp('F9'));
    expect(keys.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    keys.owner!.performAction(keys.id, SemanticsAction.tap);
    await settle(tester);
    expect(core.argsOf('shortcut_edit'), isNotEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    final clear = node(RegExp('Clear'));
    clear.owner!.performAction(clear.id, SemanticsAction.tap);
    await settle(tester);
    expect(desktop.prefs.text('shortcutToggleAi'), '');
    handle.dispose();
  });

  testApp('what waits for a dictation says so only that long', (tester) async {
    final core = filled();
    final desktop = await openApp(tester, core);
    const waits = 'Finish the dictation first.';
    await openPage(tester, AppPage.general);
    core.send('session', {'busy': true});
    await settle(tester);
    final row = find.text(desktop.l('settings.shortcuts.toggleAi'));
    await tap(tester, await reach(tester, row));
    expect(find.text(waits), findsOneWidget);
    core.send('session', {'busy': false});
    await settle(tester);
    expect(find.text(waits), findsNothing);

    await openPage(tester, AppPage.speech);
    core.send('session', {'busy': true});
    await settle(tester);
    expect(find.text(waits), findsOneWidget);
    await tester.tap(
      find.text(desktop.l('mode.localMac')).last,
      warnIfMissed: false,
    );
    await settle(tester);
    expect(desktop.prefs.text('workMode'), 'cloud_api');
  });

  testApp('a report says what it still needs', (tester) async {
    final desktop = await openApp(tester, filled());
    await openPage(tester, AppPage.help);
    await tap(
      tester,
      await reach(
        tester,
        find.text('${desktop.l('diagnosticsReport.title')}…'),
      ),
    );
    expect(find.text('Choose what went wrong.'), findsOneWidget);
    await tap(tester, find.text(desktop.l('diagnosticsReport.issue.other')));
    expect(find.text('Describe what happened.'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_question, findsOneWidget);
    expect(find.byType(EditorPanel), findsOneWidget);
  });

  testApp(
    'a prompt left open follows an import and still saves what is typed',
    (tester) async {
      final core = filled(prefs: {'translate.prompt': 'My old prompt'});
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.translate);
      await tap(tester, placeButton(desktop, AppPage.general));
      void import(String prompt) {
        core.prefs['translate.prompt'] = prompt;
        core.send('preferences-changed', null);
      }

      import('An imported prompt');
      await settle(tester);
      await tap(tester, placeButton(desktop, AppPage.ai));
      expect(find.text('An imported prompt'), findsOneWidget);
      await closePanel(tester);
      expect(core.argsOf('configure'), isEmpty);

      // What was typed wins, because the person sees it.
      await openPage(tester, AppPage.translate);
      await tester.enterText(find.text('An imported prompt'), 'Typed');
      import('Another prompt');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Typed'), findsOneWidget);
      await settle(tester);
      expect(desktop.prefs.text('translate.prompt'), 'Typed');
    },
  );

  testApp('a failed download is told in its row whenever that is shown', (
    tester,
  ) async {
    final core = filled(prefs: {'workMode': 'local'});
    var done = Completer<Object?>();
    core.replies['model'] = (_) => done.future;
    final desktop = await openApp(tester, core);
    final reason = find.textContaining('connection was lost');
    Future<void> fail() async {
      done.completeError(const CoreError('The connection was lost.'));
      await settle(tester);
    }

    // Begun elsewhere, as in the guide for new profiles.
    final model = desktop.models.firstWhere((row) => row['installed'] != true);
    unawaited(desktop.model('download', model['id']! as String));
    await openPage(tester, AppPage.speech);
    await fail();
    expect(reason, findsOneWidget);

    // Trying again takes it away, also when the list was built anew.
    done = Completer();
    unawaited(desktop.model('download', model['id']! as String));
    await settle(tester);
    expect(reason, findsNothing);
    await tap(tester, find.text(desktop.l('mode.cloudApi')));
    await tap(tester, find.text(desktop.l('mode.localMac')).last);
    await fail();
    expect(reason, findsOneWidget);
  });

  testApp('a size is only taken once the button is up', (tester) async {
    final core = filled();
    await openApp(tester, core);
    await openPage(tester, AppPage.appearance);
    final slider = await reach(tester, find.byType(Slider));
    final track = tester.getRect(slider);
    // Held for a moment first, which the slider takes for a click.
    final press = await tester.startGesture(
      track.centerRight - const Offset(4, 0),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await press.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 200));
    expect(core.argsOf('configure'), isEmpty);
    expect(tester.getRect(slider), track);
    await press.up();
    await settle(tester);
    expect(core.argsOf('configure'), hasLength(1));
    // A click and the arrow keys need no more than that.
    await tester.tapAt(tester.getRect(find.byType(Slider)).center);
    await settle(tester);
    expect(core.argsOf('configure'), hasLength(2));
  });

  testApp('small print has its least size after another size is chosen', (
    tester,
  ) async {
    final desktop = await openApp(tester, filled());
    Map<String, double> heights() => {
      for (final text in find.byType(RichText).evaluate())
        (text.widget as RichText).text.toPlainText():
            (text.renderObject! as RenderParagraph).textSize.height,
    };
    await desktop.save({'interfaceScale': .8});
    await settle(tester);
    final changed = heights();
    await tester.pumpWidget(const SizedBox());
    await openApp(tester, filled(prefs: {'interfaceScale': .8}));
    final fresh = heights();
    await desktop.save({'interfaceScale': 1.0});
    expect(changed, fresh);
  });

  testApp('a server that does not answer can be left, or edited', (
    tester,
  ) async {
    final core = filled();
    final done = Completer<Object?>();
    core.replies['webdav_list'] = (_) => done.future;
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.data);
    Future<void> check() async {
      await tap(tester, find.byTooltip(desktop.l('webdav.settingsTitle')));
      await tester.tap(find.text(desktop.l('webdav.test')));
      await settle(tester);
      expect(find.text(desktop.l('common.checking')), findsOneWidget);
    }

    await check();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(EditorPanel), findsNothing);

    // The answer would be about another server.
    await check();
    await tester.enterText(
      inPanel(find.byType(TextField)).first,
      'https://other.example.com/dav',
    );
    await settle(tester);
    expect(find.text(desktop.l('common.checking')), findsNothing);
    done.complete(const <Object?>[]);
    await settle(tester);
    expect(find.text(desktop.l('webdav.testOk', {'count': 0})), findsNothing);
  });

  testApp('two requests from the menu ask one question', (tester) async {
    final desktop = await openApp(tester, filled());
    await openPage(tester, AppPage.data);
    await tap(tester, find.byTooltip(desktop.l('webdav.settingsTitle')));
    await tester.enterText(
      inPanel(find.byType(TextField)).first,
      'https://other.example.com/dav',
    );
    await settle(tester);
    for (final page in ['help', 'general']) {
      await fromWindow(tester, 'page', page);
      await settle(tester);
    }
    expect(_question, findsOneWidget);
    await tap(tester, find.text('Discard'));
    expect(_question, findsNothing);
    expect(find.byType(EditorPanel), findsNothing);
  });

  testApp('a shortcut is taken from everything that has it', (tester) async {
    final core = filled(
      prefs: {
        'shortcutHandsFree': 'Fn+F5',
        'shortcutPTT': '',
        'shortcutToggleAi': 'Fn+F6',
      },
    );
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.general);
    final row = find.widgetWithText(
      ShortcutRow,
      desktop.l('settings.shortcuts.ptt'),
    );
    await reach(tester, row);
    await tap(
      tester,
      find.descendant(
        of: row,
        matching: find.text(desktop.l('shortcut.notSet')),
      ),
    );
    await fromWindow(tester, 'fn', true);
    await fromWindow(tester, 'fn', false);
    await settle(tester);
    expect(
      find.textContaining(
        'is already used by ${desktop.l('settings.shortcuts.handsFree')} and '
        '${desktop.l('settings.shortcuts.toggleAi')}.',
      ),
      findsOneWidget,
    );
    await tap(tester, find.text('Use it here'));
    expect(core.argsOf('configure').single['patch'], {
      'shortcutPTT': 'Fn',
      'shortcutHandsFree': '',
      'shortcutToggleAi': '',
    });
  });

  testApp('a screen reader finds what a closed dictation offers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final desktop = await openApp(tester, filled());
    await openPage(tester, AppPage.history);
    for (final name in ['record.copy', 'record.favorite']) {
      expect(
        find.semantics.byPredicate(
          (node) => node.getSemanticsData().tooltip == desktop.l(name),
        ),
        findsWidgets,
        reason: name,
      );
    }
    handle.dispose();
  });

  testApp('the window hears where its title is free after every change', (
    tester,
  ) async {
    final desktop = await openApp(tester, filled());
    var told = const <double>[];
    answer(tester, 'offhand/window', (call) {
      if (call.method == 'free') told = (call.arguments as List).cast();
      return null;
    });
    await openPage(tester, AppPage.usage);
    double sidebar() => tester.getRect(find.byType(Sidebar)).right;
    Rect title() => tester.getRect(
      find
          .ancestor(
            of: inPanel(find.text(desktop.l('nav.usage'))).first,
            matching: find.byType(FreeSpace),
          )
          .first,
    );
    void check(String when) => expect(told, [
      // In points of the screen.
      for (final x in [0, sidebar(), title().left, title().right])
        closeTo(x * interfaceScale, .01),
    ], reason: when);
    check('at first');
    tester.view.physicalSize = const Size(1500, 900);
    await settle(tester);
    check('in a larger window');
    await desktop.save({'sidebarCollapsed': true});
    await settle(tester);
    check('beside a folded sidebar');
  }, skip: !Platform.isMacOS);

  testApp('a form in the guide for new profiles asks before it closes', (
    tester,
  ) async {
    final core = FakeCore(prefs: {'onboardingComplete': false});
    final desktop = await openApp(tester, core);
    while (find.text('Next').evaluate().isNotEmpty) {
      await tap(tester, find.text('Next'));
    }
    await tap(tester, find.text(desktop.l('mode.cloudApi')));
    await tap(tester, find.text(desktop.l('asr.add')).last);
    await tester.enterText(inPanel(find.byType(TextField)).last, 'typed');
    await settle(tester);
    await closePanel(tester);
    expect(_question, findsOneWidget);
    await tap(tester, find.text('Discard'));
    expect(find.byType(Panel), findsNothing);
  });

  for (final from in [AppPage.home, AppPage.help]) {
    testApp('what is typed in a rule stays when ${from.name} leads to AI', (
      tester,
    ) async {
      final core = filled(prefs: {'aiEnabled': true});
      final desktop = await openApp(tester, core);
      await openPage(tester, AppPage.rules);
      await tap(
        tester,
        inPanel(find.byTooltip(desktop.l('appPrompt.newRule'))),
      );
      await tester.enterText(inPanel(find.byType(TextField)).first, 'My rule');
      await settle(tester);
      if (from == AppPage.home) {
        core.prefs['cloudAi.profiles'] = <Object?>[];
        core.send('preferences-changed', null);
      }
      await openPage(tester, from);
      await tap(
        tester,
        from == AppPage.home
            ? find.text('No AI service')
            : find.widgetWithText(SettingRow, desktop.l('titleBar.aiCleanup')),
      );
      expect(find.text('My rule'), findsOneWidget);
      expect(_question, findsOneWidget);
    });
  }

  testApp('the back button of a mouse can be a shortcut', (tester) async {
    final core = filled();
    final desktop = await openApp(tester, core);
    await openPage(tester, AppPage.ask);
    final row = inPanel(find.byType(ShortcutRow));
    Future<void> back() async {
      await tester.tapAt(
        tester.getCenter(row),
        buttons: kBackMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);
    }

    await tap(tester, row);
    await back();
    expect(desktop.prefs.text('shortcutAsk'), 'XButton1');
    expect(find.byType(Panel), findsOneWidget);
    // And otherwise it goes back.
    await back();
    expect(find.byType(Panel), findsNothing);
  });

  for (final (page, size, scale) in [
    (AppPage.ask, const Size(1120, 768), 1.0),
    (AppPage.general, const Size(800, 600), 1.4),
  ]) {
    testApp('a shortcut that is taken fits on ${page.name}', (tester) async {
      final core = filled(prefs: {'shortcutAsk': '', 'interfaceScale': scale});
      final desktop = await openApp(tester, core, size: size);
      await openPage(tester, page);
      await tap(
        tester,
        await reach(
          tester,
          find.byWidgetPredicate(
            (widget) => widget is ShortcutRow && widget.name == 'shortcutAsk',
          ),
        ),
      );
      const keys = [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.keyT,
      ];
      for (final key in keys) {
        await tester.sendKeyDownEvent(key);
      }
      for (final key in keys.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await settle(tester);
      await shoot(tester, 'taken-${page.name}');
      await tap(tester, find.text('Use it here'));
      expect(desktop.prefs.text('shortcutAsk'), isNotEmpty);
      expect(desktop.prefs.text('shortcutTranslate'), '');
    });
  }

  testApp('a shortcut can be clicked twice in a moment', (tester) async {
    await openApp(tester, filled());
    await openPage(tester, AppPage.general);
    final row = await reach(tester, find.byType(ShortcutRow).first);
    for (var click = 0; click < 3; click++) {
      await tester.tap(row);
      await tester.pump(const Duration(milliseconds: 60));
    }
    await settle(tester);
  });

  testApp('an import goes on while another tab is looked at', (tester) async {
    final core = filled();
    final done = Completer<Object?>();
    core.replies['backup_inspect'] = (_) => done.future;
    await openApp(tester, core);
    answer(tester, 'offhand/files', (_) => ['/tmp/backup.zip']);
    await openPage(tester, AppPage.data);
    await tap(tester, find.text('Import').last);
    expect(find.byType(ActivityIndicator), findsOneWidget);
    await openPage(tester, AppPage.help);
    await openPage(tester, AppPage.data);
    expect(find.byType(ActivityIndicator), findsOneWidget);
    done.completeError(const CoreError('The disk went away.'));
    await settle(tester);
    // In its place on the page.
    expect(find.textContaining('disk went away').hitTestable(), findsOneWidget);
    expect(find.byType(ActivityIndicator), findsNothing);
  });

  testApp('a backup that cannot be read is told without its page', (
    tester,
  ) async {
    final core = filled();
    final done = Completer<Object?>();
    core.replies['backup_inspect'] = (_) => done.future;
    await openApp(tester, core);
    answer(tester, 'offhand/files', (_) => ['/tmp/backup.zip']);
    await openPage(tester, AppPage.data);
    await tap(tester, find.text('Import').last);
    await openPage(tester, AppPage.general);
    done.completeError(const CoreError('The disk went away.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('disk went away'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testApp('Home offers no style to a speech service that cleans up itself', (
    tester,
  ) async {
    final models = (FakeCore.samples['catalog']! as Json)['asr']! as List;
    final omni = models.cast<Json>().firstWhere(
      (model) => model['integrated'] == true,
    );
    final core = filled(
      prefs: {
        'aiEnabled': true,
        'workMode': 'cloud_api',
        'cloudAsr.activeProfileId': 'omni',
        'cloudAsr.profiles': [
          {
            'id': 'omni',
            'name': '',
            'provider': omni['provider'],
            'model': omni['id'],
            'apiUrl': '',
            'apiKey': '',
            'apiKeyRef': 'saved',
          },
        ],
      },
    );
    final desktop = await openApp(tester, core);
    await tap(tester, find.text('By the speech service'));
    expect(desktop.page.value, AppPage.speech);
  });

  testApp('a screen reader hears the size and can change it', (tester) async {
    final handle = tester.ensureSemantics();
    final desktop = await openApp(tester, filled());
    await openPage(tester, AppPage.appearance);
    final slider = await reach(tester, find.byType(Slider));
    SemanticsNode node() => tester.getSemantics(slider);
    expect(
      (node().label, node().value, node().increasedValue),
      ('Size', '90%', '95%'),
    );
    node().owner!.performAction(node().id, SemanticsAction.increase);
    await settle(tester);
    expect(desktop.prefs['interfaceScale'], .95);
    expect(node().value, '95%');
    handle.dispose();
  });
}
