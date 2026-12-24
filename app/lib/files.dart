import 'package:flutter/services.dart';

/// The system's open and save dialogs: `Files.swift`.
abstract final class Files {
  static const _channel = MethodChannel('offhand/files');

  /// The chosen files, or none when the person cancels.
  static Future<List<String>> open({
    required String title,
    List<String> extensions = const [],
    bool multiple = false,
  }) async =>
      await _channel.invokeListMethod<String>('open', {
        'title': title,
        'extensions': extensions,
        'multiple': multiple,
      }) ??
      const [];

  static Future<String?> folder({required String title}) async {
    final chosen = await _channel.invokeListMethod<String>('open', {
      'title': title,
      'folder': true,
    });
    return chosen?.firstOrNull;
  }

  /// Where to save, or null when the person cancels. macOS asks before it lets
  /// them choose a file that exists.
  static Future<String?> save({
    required String title,
    required String name,
    List<String> extensions = const [],
  }) => _channel.invokeMethod<String>('save', {
    'title': title,
    'name': name,
    'extensions': extensions,
  });
}
