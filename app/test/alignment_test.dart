import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/app_page.dart';
import 'package:offhand/core.dart';
import 'package:offhand/rows.dart';
import 'package:offhand/scale.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app.dart';
import 'fake_core.dart';

const _sharp = 4;

/// What is on screen, as colors.
class _Picture {
  _Picture(this._bytes, this._width);

  final ByteData _bytes;
  final int _width;

  int _at(int x, int y) => _bytes.getUint32((y * _width + x) * 4);

  /// How far the last thing drawn in [box] is from its end, in points.
  double? end(Rect box) {
    final scale = _sharp * interfaceScale;
    final right = ((box.right - 2) * scale).round();
    final left = ((box.left + 2) * scale).round();
    // The middle, because the first and last row have round corners.
    final top = ((box.center.dy - 9) * scale).round();
    final bottom = ((box.center.dy + 9) * scale).round();
    final plain = _at(left, (top + bottom) ~/ 2);
    for (var x = right; x > left; x--) {
      for (var y = top; y < bottom; y++) {
        if (_differs(_at(x, y), plain)) return box.right - x / scale;
      }
    }
    return null;
  }

  /// How far the hover extends from the glyph, in eight directions.
  Iterable<double> radii(_Picture before, Rect glyph) sync* {
    final scale = _sharp * interfaceScale;
    for (var i = 0; i < 8; i++) {
      final direction = Offset.fromDirection(i * math.pi / 4);
      // From the icon out to the first gap, before the tooltip.
      var radius = glyph.width / 2;
      while (radius < glyph.width * 2) {
        final point = (glyph.center + direction * radius) * scale;
        final x = point.dx.floor();
        final y = point.dy.floor();
        if (!_differs(_at(x, y), before._at(x, y))) break;
        radius += 0.5;
      }
      yield radius;
    }
  }

  static bool _differs(int a, int b) {
    for (final shift in [8, 16, 24]) {
      if (((a >> shift & 0xFF) - (b >> shift & 0xFF)).abs() > 7) return true;
    }
    return false;
  }
}

Future<_Picture> _look(WidgetTester tester) async {
  final boundary = tester.firstRenderObject(
    find.byType(RepaintBoundary),
  ) as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _sharp * interfaceScale);
    return _Picture((await image.toByteData())!, image.width);
  }))!;
}

/// Goes through the rows on screen, and says which are out of line.
Future<List<String>> _outOfLine(WidgetTester tester) async {
  final picture = await _look(tester);
  final wrong = <String>[];
  // Where the first title of each kind starts, with an icon and without.
  final starts = <bool, double>{};
  for (final row in find.byType(DecorationListItem).hitTestable().evaluate()) {
    final item = row.widget as DecorationListItem;
    final name = '${row.findAncestorWidgetOfExactType<SettingRow>()?.title}';
    final box = row.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final title = tester.getRect(
      find.descendant(
        of: find.byWidget(item),
        matching: find.byWidget(item.title),
      ),
    );
    final start = title.left - rect.left;
    final usual = starts.putIfAbsent(item.leading != null, () => start);
    if ((start - usual).abs() > 0.5) {
      wrong.add('$name starts at $start and not at $usual');
    }
    if (item.trailing == null) continue;
    if (rect.height > 100) wrong.add('$name is too high');
    final end = picture.end(rect);
    // Letters leave a little space at their own sides.
    if (end != null && (end - ListInsets.wide.leading).abs() > 1.5) {
      wrong.add('$name ends ${end.toStringAsFixed(1)} from the edge');
    }
  }
  return wrong;
}

void main() {
  const size = Size(1120, 2400);

  testApp('header hovers are circles centered on their icons', (tester) async {
    await openApp(tester, filled(prefs: {'theme': 'light'}));
    await openPage(tester, AppPage.ai);
    final before = await _look(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    for (final label in ['Add an AI service', 'New style', 'Test all']) {
      final button = find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == label,
      );
      final icon = find.descendant(
        of: button,
        matching: find.byType(GlyphIcon),
      );
      final box = tester.getRect(icon);
      await mouse.moveTo(box.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final picture = await _look(tester);
      final radii = picture.radii(before, box).toList();
      expect(radii, everyElement(greaterThan(box.width / 2)), reason: label);
      expect(radii, everyElement(closeTo(radii.first, 1)), reason: label);
      await shoot(tester, 'hover-${label.replaceAll(' ', '-')}');
    }
    await mouse.removePointer();
  });

  for (final page in AppPage.values) {
    testApp('rows start and end on the same lines: ${page.name}', (
      tester,
    ) async {
      await openApp(tester, filled(), size: size);
      await openPage(tester, page);
      expect(await _outOfLine(tester), isEmpty);
    });
  }

  testApp('rows start and end on the same lines: local speech', (tester) async {
    final core = filled(prefs: {'workMode': 'local'});
    final [first, second, third, ...] = [
      for (final model in FakeCore.samples['weights']! as List)
        {...model as Json},
    ];
    first['installed'] = true;
    second['partial'] = 400 << 20;
    core.replies['weights'] = (_) => [first, second, third];
    core.replies['model_folder'] = (_) => {'current': '/a', 'default': '/b'};
    final desktop = await openApp(tester, core, size: size);
    await openPage(tester, AppPage.speech);
    await tap(tester, find.text(desktop.l('voiceEngine.advanced')));
    expect(await _outOfLine(tester), isEmpty);
    core.send('download', {'id': third['id'], 'bytes': 1, 'total': 3});
    await settle(tester);
    expect(await _outOfLine(tester), isEmpty);
  });
}
