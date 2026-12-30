import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_page.dart';
import 'scale.dart';

/// The native window around the pages: `MainFlutterWindow.swift` and, on
/// Windows, `window.cpp`.
abstract final class AppWindow {
  static const _channel = MethodChannel('offhand/window');
  static final _pages = StreamController<AppPage>.broadcast();
  static final _fn = StreamController<bool>.broadcast();

  /// Pages that the menus ask for.
  static Stream<AppPage> get pages => _pages.stream;

  /// Presses of the Fn key, which Flutter does not report.
  static Stream<bool> get fnKey => _fn.stream;

  static final _focus = StreamController<bool>.broadcast();

  /// Whether keys go to this window. The app can be active without it.
  static Stream<bool> get focus => _focus.stream;

  static final _timeChanges = StreamController<void>.broadcast();
  static Stream<void> get timeChanges => _timeChanges.stream;

  /// Whether the system asks for less motion. Flutter does not hear that on a
  /// Mac.
  static final still = ValueNotifier(false);

  static ValueChanged<String>? _onColor;

  /// Opens the system's color panel. [onChanged] hears every color on the way,
  /// until another caller opens the panel.
  static void pickColor(String hex, ValueChanged<String> onChanged) {
    _onColor = onChanged;
    unawaited(_channel.invokeMethod('color', hex));
  }

  /// Closes the color panel, if [onChanged] is what it was opened for.
  static void endPicking(ValueChanged<String> onChanged) {
    if (_onColor != onChanged) return;
    _onColor = null;
    unawaited(_channel.invokeMethod('color'));
  }

  static Future<void> connect() async {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'page':
          _pages.add(AppPage.values.byName(call.arguments as String));
        case 'fn':
          _fn.add(call.arguments as bool);
        case 'focus':
          _focus.add(call.arguments as bool);
        case 'timeChanged':
          _timeChanges.add(null);
        case 'still':
          still.value = call.arguments as bool;
        case 'color':
          _onColor?.call(call.arguments as String);
      }
    });
    if (Platform.isMacOS) {
      still.value = await _channel.invokeMethod<bool>('still') ?? false;
    }
    // A menu can open the window before anything here is listening.
    final page = await _channel.invokeMethod<String>('page');
    if (page != null) _pages.add(AppPage.values.byName(page));
  }

  static double _sidebar = 0;
  static (double, double) _title = (0, 0);
  static List<double> _free = const [];

  /// The parts of the title bar that hold no control: all of it above the
  /// [sidebar], which is that wide, and from the start to the end of a [title].
  /// A double click there zooms the window. Only a Mac needs it.
  static void setFreeSpace({double? sidebar, (double, double)? title}) {
    _sidebar = sidebar ?? _sidebar;
    _title = title ?? _title;
    final points = [
      for (final end in [0.0, _sidebar, _title.$1, _title.$2])
        end * interfaceScale,
    ];
    if (listEquals(points, _free) || !Platform.isMacOS) return;
    _free = points;
    unawaited(_channel.invokeMethod('free', points));
  }

  /// Makes the title bar and the sidebar's material light, dark or, for
  /// `system`, whatever the system is.
  static void setAppearance(String mode) =>
      unawaited(_channel.invokeMethod('appearance', mode));
}
