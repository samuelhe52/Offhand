import 'dart:async';
import 'dart:io';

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

  /// Keeps the window open when the result that opened it is gone, because it
  /// is in use for something else now. Only Windows needs it.
  static void keep() => unawaited(_channel.invokeMethod('keep'));

  static Future<void> connect() async {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'page':
          _pages.add(AppPage.values.byName(call.arguments as String));
        case 'fn':
          _fn.add(call.arguments as bool);
        case 'focus':
          _focus.add(call.arguments as bool);
        case 'color':
          _onColor?.call(call.arguments as String);
      }
    });
    // A menu can open the window before anything here is listening.
    final page = await _channel.invokeMethod<String>('page');
    if (page != null) _pages.add(AppPage.values.byName(page));
  }

  static (double, double)? _title;

  /// Where the title of the page is, from left to right. A double click there
  /// zooms the window. Only a Mac needs it.
  static void setTitleSpace(double start, double end) {
    if (_title == (start, end) || !Platform.isMacOS) return;
    _title = (start, end);
    unawaited(
      _channel.invokeMethod('title', [
        start * interfaceScale,
        end * interfaceScale,
      ]),
    );
  }

  /// Makes the title bar and the sidebar's material light, dark or, for
  /// `system`, whatever the system is.
  static void setAppearance(String mode) =>
      unawaited(_channel.invokeMethod('appearance', mode));
}
