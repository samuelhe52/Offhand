import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tests have only a font of empty boxes, which are wider than real letters.
/// The Mac's own font shows whether the text fits. Chinese stays boxes, which
/// are as wide as the real characters.
Future<void> testExecutable(FutureOr<void> Function() run) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final file = File('/System/Library/Fonts/SFNS.ttf');
  if (file.existsSync()) {
    final bytes = ByteData.sublistView(file.readAsBytesSync());
    for (final family in ['.AppleSystemUIFont', 'Menlo']) {
      await (FontLoader(family)..addFont(Future.value(bytes))).load();
    }
  }
  await run();
}
