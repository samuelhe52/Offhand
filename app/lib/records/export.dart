import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../files.dart';

/// Asks where to save [which] of History, and tells where it went. A click on
/// that shows the file. False when the person cancels.
Future<bool> exportRecords(
  BuildContext context, {
  required String title,
  required String name,
  required String format,
  required Json which,
}) async {
  final desktop = Desktop.of(context);
  final banners = BannerHost.maybeOf(context);
  final path = await Files.save(
    title: title,
    name: '$name.$format',
    extensions: [format],
  );
  if (path == null) return false;
  await desktop.core.call('export_records', {
    'path': path,
    'format': format,
    ...which,
  });
  banners?.show(
    '${desktop.l('history.savedTo', {'path': path})}\n'
    '${desktop.l('record.openFolder')}',
    level: BannerLevel.success,
    onTap: () => desktop.core
        .call('reveal_file_in_folder', {'filePath': path})
        .catchError(desktop.error),
  );
  return true;
}
