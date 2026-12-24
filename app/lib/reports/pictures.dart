import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core.dart';
import '../desktop.dart';

const pictureLimit = 5;
const _mib = 1024 * 1024;
const _thumbnail = 180;

/// A picture for a problem report. Whoever drops it disposes its [preview].
typedef Picture = ({
  String name,
  String mime,
  Uint8List bytes,
  ui.Image preview,
});

/// Adds the files at [paths] to [current], or throws a [CoreError] and adds
/// none. The core checks the same limits:
/// `crates/app/src/reports/archive.rs`.
Future<List<Picture>> addPictures(
  Desktop desktop,
  List<Picture> current,
  List<String> paths,
) async {
  Never fail(String key, [Map<String, Object> values = const {}]) =>
      throw CoreError(desktop.l('diagnosticsReport.$key', values));
  if (current.length + paths.length > pictureLimit) {
    fail('maxImages', {'count': pictureLimit});
  }
  var total = current.fold(0, (sum, picture) => sum + picture.bytes.length);
  final added = <Picture>[];
  try {
    // One at a time, so that only one is decoded at any moment.
    for (final path in paths) {
      final name = path.split(Platform.pathSeparator).last;
      final file = File(path);
      final size = await file.length();
      if (size > 5 * _mib) fail('imageTooLarge', {'name': name});
      if ((total += size) > 20 * _mib) fail('maxTotalSize');
      final bytes = await file.readAsBytes();
      final mime = _mimeOf(bytes);
      if (mime == null) fail('notImage', {'name': name});
      final ui.Image? preview;
      try {
        preview = await _shrink(bytes);
      } catch (_) {
        fail('notImage', {'name': name});
      }
      if (preview == null) fail('imageValidationFailed');
      added.add((name: name, mime: mime, bytes: bytes, preview: preview));
    }
  } catch (failure) {
    dropPictures(added);
    if (failure is CoreError) rethrow;
    fail('imageValidationFailed');
  }
  return [...current, ...added];
}

void dropPictures(Iterable<Picture> pictures) {
  for (final picture in pictures) {
    picture.preview.dispose();
  }
}

/// The formats the core takes, told by how the file starts as it does.
String? _mimeOf(Uint8List bytes) {
  final start = latin1.decode(bytes.sublist(0, math.min(bytes.length, 12)));
  if (start.startsWith('\x89PNG\r\n\x1a\n')) return 'image/png';
  if (start.startsWith('\xff\xd8\xff')) return 'image/jpeg';
  if (start.startsWith('GIF87a') || start.startsWith('GIF89a')) {
    return 'image/gif';
  }
  if (start.startsWith('RIFF') && start.endsWith('WEBP')) return 'image/webp';
  return null;
}

/// Decodes a picture at the size of a thumbnail, which also shows that it is
/// not damaged. Null when it has too many pixels.
Future<ui.Image?> _shrink(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final picture = await ui.ImageDescriptor.encoded(buffer);
  buffer.dispose();
  try {
    final (width, height) = (picture.width, picture.height);
    if (width > 16384 || height > 16384 || width * height > 32 * _mib) {
      return null;
    }
    final large = math.min(width, height) > _thumbnail;
    final codec = await picture.instantiateCodec(
      targetWidth: large && width <= height ? _thumbnail : null,
      targetHeight: large && height < width ? _thumbnail : null,
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } finally {
    picture.dispose();
  }
}

/// A report as `App::report` in `crates/app/src/reports.rs` reads it: one line
/// of JSON, then the pictures as they are.
Uint8List frame(Json form, List<Picture> pictures) {
  final header = jsonEncode({
    ...form,
    'images': [
      for (final picture in pictures)
        {'size': picture.bytes.length, 'mime': picture.mime},
    ],
  });
  final report = BytesBuilder(copy: false)..add(utf8.encode('$header\n'));
  for (final picture in pictures) {
    report.add(picture.bytes);
  }
  return report.takeBytes();
}
