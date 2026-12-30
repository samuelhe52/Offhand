import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:offhand/core.dart';
import 'package:offhand/records/statistics.dart';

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

  /// Answers for requests that a test needs something particular from.
  final replies = <String, Object? Function(Json args)>{};

  /// The next request with this name fails with this text.
  final failures = <String, String>{};

  /// What a new profile answers, written by `make samples`.
  static final Json samples =
      jsonDecode(File('test/samples.json').readAsStringSync()) as Json;

  static final _commands = (samples['commands']! as List).toSet();

  final Json prefs = {
    ...samples['preferences']! as Json,
    'theme': 'light',
    'shortcutPTT': 'Fn',
    'shortcutTranslate': 'ControlLeft+AltLeft+KeyT',
    'audioRetentionDays': 90,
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
    'previousApp': null,
    'controlSettings': 'accessibility',
  };

  @override
  Stream<({String name, Object? payload})> get events => _events.stream;

  void send(String name, Object? payload) =>
      _events.add((name: name, payload: payload));

  Iterable<Json> argsOf(String name) =>
      calls.where((call) => call.name == name).map((call) => call.args);

  /// The settings that were saved, one patch for each time.
  Iterable<Json> get patches =>
      argsOf('configure').map((args) => args['patch']! as Json);

  Json _configure(Json patch) {
    for (final name in patch.keys) {
      if (!prefs.containsKey(name)) throw ArgumentError('No setting is $name');
    }
    return {...prefs..addAll(patch)};
  }

  @override
  Future<Object?> call(String name, [Json args = const {}]) async {
    if (!_commands.contains(name)) throw ArgumentError('No command is $name');
    calls.add((name: name, args: args));
    if (failures.remove(name) case final failure?) throw CoreError(failure);
    if (replies[name] case final reply?) return reply(args);
    return switch (name) {
      'library' || 'catalog' || 'weights' => samples[name],
      'preferences' => {...prefs},
      'configure' => _configure(args['patch']! as Json),
      'health' => {...health},
      'session' => <String, Object?>{'phase': 'idle', 'turn': 0},
      'devices' => [
        {'id': 'built-in', 'name': 'MacBook Pro Microphone', 'default': true},
        {'id': 'usb', 'name': 'Podcast Microphone', 'default': false},
      ],
      'statistics' => <String, Object?>{
        'today': '${DateTime.now()}'.substring(0, 10),
      },
      'query_history' when args['canceledOnly'] == true => const <Json>[],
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

  static final _strings = <bool, Map<String, String>>{};

  @override
  Map<String, String> strings({required bool chinese}) =>
      _strings[chinese] ??= (jsonDecode(
        File('../crates/bridge/strings/${chinese ? 'zh-CN' : 'en'}.json')
            .readAsStringSync(),
      ) as Json).cast<String, String>();

  /// The problem reports written so far, by path.
  final reports = <String, Uint8List>{};

  @override
  String get reportName => 'offhand-report.zip';

  @override
  Future<void> saveReport(Uint8List report, String path) async =>
      reports[path] = report;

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

/// A working profile. An empty one hides much of the interface.
FakeCore filled({Json prefs = const {}}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  Json service(
    String id,
    String provider,
    String model, [
    Json more = const {},
  ]) => {
    'id': id,
    'name': '',
    'provider': provider,
    'model': model,
    'apiUrl': '',
    'apiKey': '',
    'apiKeyRef': 'ref-$id',
    ...more,
  };
  final core = FakeCore(
    prefs: {
      'workMode': 'cloud_api',
      'contextAwareWritingEnabled': true,
      'injectHotwordsToPrompt': true,
      'shortcutHandsFree': 'AltRight',
      'cloudAsr.activeProfileId': 'doubao',
      'cloudAsr.profiles': [
        service('doubao', 'doubao', 'Doubao-Seed-ASR-2.0', {'console': 'new'}),
        service('qwen', 'qwen', 'qwen-audio-3.1-asr-flash-streaming'),
        service('groq', 'groq', 'whisper-large-v3-turbo', {
          'apiKeyRef': null,
          'problem': 'asrProvider.missingKey',
        }),
      ],
      'cloudAi.activeProfileId': 'deepseek',
      'cloudAi.profiles': [
        service('deepseek', 'deepseek', 'deepseek-flash', {
          'apiUrl': 'https://api.deepseek.com',
        }),
        service('zhipu', 'zhipu', 'glm-4.7-flash', {
          'apiUrl': 'https://open.bigmodel.cn/api/paas/v4',
        }),
      ],
      'serviceChecks': {
        'doubao': {'ok': true, 'latencyMs': 640, 'audioSec': 10.84, 'at': now},
        'qwen': {'ok': true, 'latencyMs': 2210, 'audioSec': 10.84, 'at': now},
        'deepseek': {'ok': true, 'latencyMs': 820, 'at': now},
        'zhipu': {'ok': false, 'at': now, 'reason': 'HTTP 401: invalid key'},
      },
      'customHotwordThemes': [
        {
          'id': 'work',
          'name': 'Work',
          'words': ['Offhand', 'prism_ui', 'Kubernetes', 'Grafana'],
        },
        {
          'id': 'people',
          'name': 'People',
          'words': ['Marta Kowalczyk', 'Jun Watanabe'],
        },
      ],
      'customThemeActive': {'work': true, 'people': true},
      'presetShortcuts': {'light': 'F13'},
      'promptPresets': [
        {
          'id': 'mail',
          'name': 'Letters',
          'systemPrompt': 'Write a polite letter.',
        },
      ],
      'appPromptRules': [
        {
          'id': 'code',
          'name': 'Editors',
          'enabled': true,
          'matches': ['Code', 'Zed'],
          'presetId': 'organized',
          'prompt': '',
        },
      ],
      'webdav.url': 'https://dav.example.com/backups/',
      'webdav.confirmedFolder': 'https://dav.example.com/backups/Offhand/',
      'webdav.confirmedUser': 'sam',
      'webdav.username': 'sam',
      'webdav.hasPassword': true,
      'webdav.enabled': true,
      'webdav.lastBackupAt': now,
      'webdav.lastAttemptAt': now,
      ...prefs,
    },
  );
  core.replies['statistics'] = (_) => _usage;
  return core;
}

final _usage = {
  'today': '${DateTime.now()}'.substring(0, 10),
  'days': {
    for (final (index, day) in lastDays(14, DateTime.now()).indexed)
      // Nothing on some days.
      if (index % 6 != 4)
        '$day'.substring(0, 10): {
          'count': 9 + index % 5,
          'words': 180 + index * 37 % 420,
          'typed': 160.0 + index * 37 % 420,
          'talking': 70.0 + index * 11 % 90,
          'waiting': 8.0,
        },
  },
  'hours': const [
    2, 0, 0, 0, 0, 1, 4, 18, 64, 120, 142, 96, //
    40, 88, 131, 150, 122, 90, 44, 30, 52, 47, 28, 15,
  ],
  'presets': {
    for (final range in usageDays.keys)
      range: [
        ['Clean', 4],
        ['Letters', 3],
        ['For coding agents', 2],
      ],
  },
  'apps': {
    for (final range in usageDays.keys)
      range: [
        ['Zed', 5],
        ['Mail', 2],
        ['微信', 1],
        ['Safari', 1],
      ],
  },
};
