import 'dart:async';
import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';

typedef Json = Map<String, Object?>;

/// What a request answers when it fails, in words for the person to read.
class CoreError implements Exception {
  const CoreError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The Rust half of the app. Tests put their own in its place.
abstract interface class Core {
  /// Runs one of the requests in `crates/app/src/commands.rs`.
  Future<Object?> call(String name, [Json args = const {}]);

  Stream<({String name, Object? payload})> get events;

  bool get inChinese;
  Map<String, String> strings({required bool chinese});
  WavePalette palette({required String wave, String width, Json? custom});
}

class NativeCore implements Core {
  NativeCore() {
    _listen(_event.nativeFunction);
  }

  static final _library = DynamicLibrary.process();
  static final _free = _library
      .lookupFunction<Void Function(_Text), void Function(_Text)>('oh_free');
  static final _listen = _library
      .lookupFunction<
        Void Function(Pointer<NativeFunction<_Event>>),
        void Function(Pointer<NativeFunction<_Event>>)
      >('oh_listen');
  static final _call = _library
      .lookupFunction<
        Void Function(Int64, _Text, _Text, Pointer<NativeFunction<_Reply>>),
        void Function(int, _Text, _Text, Pointer<NativeFunction<_Reply>>)
      >('oh_call');
  static final _strings = _library
      .lookupFunction<_Text Function(Bool), _Text Function(bool)>('oh_strings');
  static final _inChinese = _library
      .lookupFunction<Bool Function(), bool Function()>('oh_in_chinese');
  static final _palette = _library
      .lookupFunction<_Text Function(_Text), _Text Function(_Text)>(
        'oh_palette',
      );

  final _events =
      StreamController<({String name, Object? payload})>.broadcast();
  final _waiting = <int, Completer<Object?>>{};
  int _last = 0;

  // The core answers from its own threads. A listener brings each answer to
  // this isolate.
  late final _event = NativeCallable<_Event>.listener((_Text raw) {
    final event = _json(raw);
    _events.add((name: event['event']! as String, payload: event['payload']));
  });
  late final _reply = NativeCallable<_Reply>.listener((int id, _Text raw) {
    final reply = _json(raw);
    final waiting = _waiting.remove(id)!;
    if (reply['error'] case final String error) {
      waiting.completeError(CoreError(error));
    } else {
      waiting.complete(reply['ok']);
    }
  });

  static Json _json(_Text raw) {
    final text = raw.toDartString();
    _free(raw);
    return jsonDecode(text) as Json;
  }

  static T _with<T>(String text, T Function(_Text raw) use) {
    final raw = text.toNativeUtf8();
    try {
      return use(raw);
    } finally {
      malloc.free(raw);
    }
  }

  @override
  Stream<({String name, Object? payload})> get events => _events.stream;

  @override
  Future<Object?> call(String name, [Json args = const {}]) {
    final id = ++_last;
    final waiting = _waiting[id] = Completer<Object?>();
    _with(
      name,
      (name) => _with(
        jsonEncode(args),
        (args) => _call(id, name, args, _reply.nativeFunction),
      ),
    );
    return waiting.future;
  }

  @override
  bool get inChinese => _inChinese();

  @override
  Map<String, String> strings({required bool chinese}) =>
      _json(_strings(chinese)).cast<String, String>();

  @override
  WavePalette palette({
    required String wave,
    String width = 'short',
    Json? custom,
  }) => WavePalette.of(
    _with(
      jsonEncode({'wave': wave, 'width': width, 'custom': ?custom}),
      (settings) => _json(_palette(settings)),
    ),
  );
}

typedef _Text = Pointer<Utf8>;
typedef _Event = Void Function(_Text);
typedef _Reply = Void Function(Int64, _Text);

class WavePalette {
  const WavePalette({required this.bars, required this.timer});

  WavePalette.of(Json json)
    : bars = [for (final bar in json['bars']! as List) parseHex(bar as String)],
      timer = parseHex(json['timer']! as String);

  final List<Color> bars;
  final Color timer;
}

Color parseHex(String hex) =>
    Color(0xFF000000 | int.parse(hex.replaceFirst('#', ''), radix: 16));
