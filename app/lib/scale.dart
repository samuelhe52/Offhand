import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// `prism_ui` is measured for a phone, where body text is 17 points. On a Mac
/// it is 13, so everything is drawn smaller, as macOS draws iPad apps at 0.77.
const interfaceScale = 0.8;

/// The size of the system's own small text, in points on the screen.
const _smallestText = 11.0;

/// Draws the whole interface at [interfaceScale]. Everything inside Flutter
/// then works in one kind of units, which a transform around the pages would
/// not give: menus, dragging and scrolling all measure from the window.
class ScaledBinding extends WidgetsFlutterBinding {
  static void ensureInitialized() => ScaledBinding();

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final view = renderView.flutterView;
    final ratio = view.devicePixelRatio * interfaceScale;
    final physical = BoxConstraints.fromViewConstraints(
      view.physicalConstraints,
    );
    return ViewConfiguration(
      physicalConstraints: physical,
      logicalConstraints: physical / ratio,
      devicePixelRatio: ratio,
    );
  }

  @override
  Widget wrapWithDefaultView(Widget rootWidget) =>
      super.wrapWithDefaultView(_ScaledMedia(child: rootWidget));

  @override
  void handlePointerEvent(PointerEvent event) =>
      super.handlePointerEvent(scaledEvent(event));

  @override
  BinaryMessenger createBinaryMessenger() =>
      ScaledMessenger(super.createBinaryMessenger());
}

class _ScaledMedia extends StatelessWidget {
  const _ScaledMedia({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MediaQuery(data: scaledMedia(MediaQuery.of(context)), child: child);
}

@visibleForTesting
MediaQueryData scaledMedia(MediaQueryData media) => media.copyWith(
  size: media.size / interfaceScale,
  devicePixelRatio: media.devicePixelRatio * interfaceScale,
  padding: media.padding / interfaceScale,
  viewPadding: media.viewPadding / interfaceScale,
  viewInsets: media.viewInsets / interfaceScale,
);

/// A pointer event in the units of the pages.
@visibleForTesting
PointerEvent scaledEvent(PointerEvent event) {
  final position = event.position / interfaceScale;
  return switch (event) {
    PointerScrollEvent() => PointerScrollEvent(
      viewId: event.viewId,
      timeStamp: event.timeStamp,
      kind: event.kind,
      device: event.device,
      position: position,
      scrollDelta: event.scrollDelta / interfaceScale,
      embedderId: event.embedderId,
      onRespond: event.respond,
    ),
    PointerPanZoomUpdateEvent() => event.copyWith(
      position: position,
      pan: event.pan / interfaceScale,
      panDelta: event.panDelta / interfaceScale,
    ),
    _ => event.copyWith(
      position: position,
      delta: event.delta / interfaceScale,
    ),
  };
}

/// Tells the system where a text field is in the window's own units, so that
/// the list of an input method opens beside the text.
@visibleForTesting
class ScaledMessenger extends BinaryMessenger {
  const ScaledMessenger(this._system);

  final BinaryMessenger _system;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) =>
      _system.send(channel, _scaled(channel, message));

  ByteData? _scaled(String channel, ByteData? message) {
    if (channel != SystemChannels.textInput.name || message == null) {
      return message;
    }
    const codec = JSONMethodCodec();
    final call = codec.decodeMethodCall(message);
    if (call.method != 'TextInput.setEditableSizeAndTransform') return message;
    final place = call.arguments as Map<String, dynamic>;
    final matrix = (place['transform'] as List).cast<num>();
    return codec.encodeMethodCall(
      MethodCall(call.method, {
        ...place,
        'transform': [
          // By columns. The first two rows are across and down.
          for (final (index, value) in matrix.indexed)
            index % 4 < 2 ? value * interfaceScale : value,
        ],
      }),
    );
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      _system.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) =>
      // The interface still asks for it.
      // ignore: deprecated_member_use
      _system.handlePlatformMessage(channel, data, callback);
}

/// Keeps small print readable: nothing is drawn smaller than the system's own
/// small text.
class ReadableText extends TextScaler {
  const ReadableText(this._system);

  final TextScaler _system;

  /// The kit asks what 1 becomes to size its spacing, which has no minimum.
  static const _leastAsked = 8.0;

  @override
  double scale(double fontSize) {
    final size = _system.scale(fontSize);
    return fontSize < _leastAsked
        ? size
        : math.max(size, _smallestText / interfaceScale);
  }

  @override
  // The base class still asks for it.
  // ignore: deprecated_member_use
  double get textScaleFactor => _system.textScaleFactor;

  @override
  bool operator ==(Object other) =>
      other is ReadableText && other._system == _system;

  @override
  int get hashCode => _system.hashCode;
}
