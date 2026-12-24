import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:offhand/core.dart';

/// Answers the pages from memory, and remembers what they asked.
class FakeCore implements Core {
  FakeCore({
    this.inChinese = false,
    Json prefs = const {},
    Json health = const {},
  }) {
    this.prefs.addAll(prefs);
    this.health.addAll(health);
  }

  @override
  bool inChinese;

  final calls = <({String name, Json args})>[];
  final _events =
      StreamController<({String name, Object? payload})>.broadcast();

  /// The next request with this name fails with this text.
  final failures = <String, String>{};

  final Json prefs = {
    'ui.language': 'system',
    'theme': 'light',
    'pasteMethod': 'standard',
    'selectedMic': '',
    'shortcutHandsFree': 'MetaRight',
    'shortcutPTT': 'Fn',
    'shortcutTranslate': 'ControlLeft+AltLeft+KeyT',
    'shortcutAsk': '',
    'showTranscriptOnFailure': true,
    'readySoundEnabled': true,
    'historyEnabled': true,
    'audioRetentionEnabled': true,
    'audioRetentionDays': 90,
    'micNoiseSuppression': true,
    'aiEnabled': true,
    'onboardingComplete': true,
  };

  final Json health = {
    'os': 'macos',
    'version': '0.4.0',
    'permission': true,
    'microphone': 'authorized',
    'keys': true,
    'keyError': '',
    'secureInput': false,
    'translocated': false,
    'previousApp': false,
    'controlSettings': 'accessibility',
  };

  @override
  Stream<({String name, Object? payload})> get events => _events.stream;

  void send(String name, Object? payload) =>
      _events.add((name: name, payload: payload));

  Iterable<Json> argsOf(String name) =>
      calls.where((call) => call.name == name).map((call) => call.args);

  @override
  Future<Object?> call(String name, [Json args = const {}]) async {
    calls.add((name: name, args: args));
    if (failures.remove(name) case final failure?) throw CoreError(failure);
    return switch (name) {
      'preferences' => {...prefs},
      'configure' => {...prefs..addAll(args['patch']! as Json)},
      'health' => {...health},
      'session' => <String, Object?>{'phase': 'idle', 'turn': 0},
      'devices' => [
        {'id': 'built-in', 'name': 'MacBook Pro Microphone', 'default': true},
        {'id': 'usb', 'name': 'Podcast Microphone', 'default': false},
      ],
      'statistics' => <String, Object?>{
        'characters': 48213,
        'seconds': 14520.0,
      },
      'query_history' => [
        for (final (index, text) in const [
          'Could you move our call to Thursday and send me the notes before then',
          '把周四的会议改到下午三点，然后把上次的记录发给大家看看，谢谢。',
          'Remember to renew the passport.',
        ].indexed)
          <String, Object?>{
            'id': '$index',
            'timestamp': DateTime(
              2026,
              12,
              24,
              9,
              30 + index,
            ).millisecondsSinceEpoch,
            'asrText': text,
            'llmText': index == 1 ? text : '',
          },
      ],
      'test_microphone' => 0.42,
      _ => null,
    };
  }

  @override
  Map<String, String> strings({required bool chinese}) => (jsonDecode(
    File('../ui/strings/${chinese ? 'zh-CN' : 'en'}.json').readAsStringSync(),
  ) as Json).cast<String, String>();

  @override
  WavePalette palette({
    required String wave,
    String width = 'short',
    Json? custom,
  }) {
    final from = parseHex('${custom?['from'] ?? '#4ade80'}');
    final to = parseHex('${custom?['to'] ?? '#f87171'}');
    final count = switch (width) {
      'medium' => 18,
      'long' => 24,
      _ => 12,
    };
    return WavePalette(
      bars: [
        for (var i = 0; i < count; i++) Color.lerp(from, to, i / (count - 1))!,
      ],
      timer: const Color(0xFFFEF08A),
    );
  }
}
