import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:ffi' as ffi show Size;
import 'dart:isolate';
import 'dart:typed_data';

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

  /// The suggested name for a problem report.
  String get reportName;

  /// Writes a problem report as a ZIP file. [report] is a line of JSON and
  /// then the pictures.
  Future<void> saveReport(Uint8List report, String path);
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

  static final _reportName = _library
      .lookupFunction<_Text Function(), _Text Function()>('oh_report_name');
  static final _report = _library
      .lookupFunction<
        _Text Function(Pointer<Uint8>, ffi.Size, _Text),
        _Text Function(Pointer<Uint8>, int, _Text)
      >('oh_report');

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

  static String _take(_Text raw) {
    final text = raw.toDartString();
    _free(raw);
    return text;
  }

  static Json _json(_Text raw) => jsonDecode(_take(raw)) as Json;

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

  @override
  String get reportName => _take(_reportName());

  @override
  Future<void> saveReport(Uint8List report, String path) async {
    // It compresses the pictures, which would hold up the window.
    final failure = await Isolate.run(() {
      final bytes = malloc<Uint8>(report.length);
      try {
        bytes.asTypedList(report.length).setAll(0, report);
        final failure = _with(
          path,
          (path) => _report(bytes, report.length, path),
        );
        return failure == nullptr ? null : _take(failure);
      } finally {
        malloc.free(bytes);
      }
    });
    if (failure != null) throw CoreError(failure);
  }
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
