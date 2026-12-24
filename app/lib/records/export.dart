import '../core.dart';
import '../desktop.dart';
import '../files.dart';

/// Asks where to save [which] of History, and tells where it went.
Future<void> exportRecords(
  Desktop desktop, {
  required String title,
  required String name,
  required String format,
  required Json which,
}) async {
  final path = await Files.save(
    title: title,
    name: '$name.$format',
    extensions: [format],
  );
  if (path == null) return;
  await desktop.core.call('export_records', {
    'path': path,
    'format': format,
    ...which,
  });
  desktop.saved(path);
}
