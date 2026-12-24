import 'dart:async';

import 'package:flutter/services.dart';

/// Plays one saved recording at a time: `Player.swift`.
abstract final class Player {
  static const _channel = MethodChannel('offhand/player');
  static final _ended = StreamController<void>.broadcast();

  /// The recording played to its end.
  static Stream<void> get ended {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'ended') _ended.add(null);
    });
    return _ended.stream;
  }

  /// Stops the last recording and gets this one ready. Answers with its length
  /// in seconds, or null when it is gone or another one was asked for since.
  static Future<double?> load(String id) => _channel.invokeMethod('load', id);

  static Future<bool> play() async =>
      await _channel.invokeMethod<bool>('play') ?? false;
  static Future<void> pause() => _channel.invokeMethod('pause');
  static Future<void> stop() => _channel.invokeMethod('stop');
  static Future<void> seek(double seconds) =>
      _channel.invokeMethod('seek', seconds);
  static Future<void> rate(double rate) => _channel.invokeMethod('rate', rate);
  static Future<double> position() async =>
      await _channel.invokeMethod<double>('position') ?? 0;
}
