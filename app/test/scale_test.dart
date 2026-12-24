import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offhand/desktop.dart';
import 'package:offhand/scale.dart';

import 'app.dart';
import 'fake_core.dart';

/// Draws the window at [scale], as the setting does.
Future<void> _draw(double scale) async {
  Future<void> follow(double scale) async {
    final desktop = Desktop(FakeCore(prefs: {'interfaceScale': scale}));
    addTearDown(desktop.dispose);
    await desktop.load();
    followScale(desktop);
  }

  await follow(scale);
  addTearDown(() => follow(1));
}

void main() {
  test('the usual size is the default of the settings', () {
    final settings = FakeCore.samples['preferences']! as Map;
    expect(settings['interfaceScale'], usualScale);
  });

  test('pointer events arrive in the units of the pages', () async {
    await _draw(0.8);
    const at = Offset(80, 40);
    for (final event in <PointerEvent>[
      const PointerDownEvent(position: at),
      const PointerHoverEvent(position: at),
      const PointerPanZoomStartEvent(position: at),
      const PointerScrollEvent(position: at),
    ]) {
      final scaled = scaledEvent(event);
      expect(scaled.runtimeType, event.runtimeType);
      expect(scaled.position, const Offset(100, 50));
    }
    final move = scaledEvent(
      const PointerMoveEvent(position: at, delta: Offset(8, 4)),
    );
    expect(move.delta, const Offset(10, 5));
    // The page follows the fingers and the wheel point by point.
    final pan = scaledEvent(
      const PointerPanZoomUpdateEvent(
        position: at,
        pan: Offset(0, 16),
        panDelta: Offset(0, 8),
        scale: 1.5,
      ),
    );
    expect(pan, isA<PointerPanZoomUpdateEvent>());
    pan as PointerPanZoomUpdateEvent;
    expect((pan.pan.dy, pan.panDelta.dy, pan.scale), (20, 10, 1.5));
    bool? allowed;
    final wheel = scaledEvent(
      PointerScrollEvent(
        position: at,
        scrollDelta: const Offset(0, 8),
        onRespond: ({required allowPlatformDefault}) =>
            allowed = allowPlatformDefault,
      ),
    ) as PointerScrollEvent;
    expect(wheel.scrollDelta.dy, 10);
    wheel.respond(allowPlatformDefault: false);
    expect(allowed, isFalse);
  });

  test('the system hears where a text field is in its own units', () async {
    await _draw(0.8);
    final system = _Recorder();
    final messenger = ScaledMessenger(system);
    final field = Matrix4.translationValues(100, 50, 0);
    await messenger.send(
      'flutter/textinput',
      const JSONMethodCodec().encodeMethodCall(
        MethodCall('TextInput.setEditableSizeAndTransform', {
          'width': 200.0,
          'height': 30.0,
          'transform': field.storage,
        }),
      ),
    );
    final sent = const JSONMethodCodec().decodeMethodCall(system.sent.single);
    final matrix = Matrix4.fromList([
      for (final value in (sent.arguments as Map)['transform'] as List)
        (value as num).toDouble(),
    ]);
    expect(
      MatrixUtils.transformPoint(matrix, const Offset(10, 20)),
      const Offset(88, 56),
    );
    // Anything else passes as it is.
    final other = ByteData(3);
    await messenger.send('offhand/window', other);
    expect(system.sent.last, same(other));
  });

  test('small print keeps the size of the system\'s own', () async {
    await _draw(0.8);
    final text = ReadableText(TextScaler.noScaling);
    expect(text.scale(11) * interfaceScale, closeTo(11, .001));
    expect(text.scale(17), 17);
    // The kit sizes its spacing by what 1 becomes.
    expect(text.scale(1), 1);
  });

  testApp('the pages fill the window at a smaller scale', (tester) async {
    await openApp(tester, FakeCore(prefs: {'interfaceScale': 0.8}));
    final context = tester.element(find.text('Home').first);
    expect(MediaQuery.sizeOf(context), const Size(1400, 960));
  });
}

class _Recorder extends BinaryMessenger {
  final sent = <ByteData?>[];

  @override
  Future<ByteData?>? send(String channel, ByteData? message) async {
    sent.add(message);
    return null;
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    void Function(ByteData?)? callback,
  ) async {}
}
