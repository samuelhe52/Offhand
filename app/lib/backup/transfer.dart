import '../desktop.dart';

/// What a failed export or import says, for the codes in
/// `crates/app/src/backup.rs`.
String transferError(Desktop desktop, Object failure) {
  final t = desktop.t;
  return switch ('$failure') {
    'invalid_backup' => t(
      'Invalid, damaged or unsupported Offhand file. Choose a different '
          'backup.',
      'Offhand 文件无效、损坏或不受支持，请选择其他备份。',
    ),
    'original_backup' => t(
      'This backup is from the original SayIt, which this app does not '
          'support.',
      '此备份来自原版 SayIt，本应用不支持导入。',
    ),
    'backup_changed' => t(
      'The backup or local data has changed. Select the file again to review '
          'it.',
      '备份文件或本机数据已更改，请重新选择文件并预览。',
    ),
    'backup_busy' => t(
      'Wait for recording and other operations to finish, then preview again.',
      '请等待录音及其他操作完成，然后重新预览。',
    ),
    'backup_expired' => desktop.l('configTransfer.missingConfirmation'),
    final other => other,
  };
}

String readableBytes(num bytes) {
  var unit = 0;
  while (bytes >= 1024 && unit < 3) {
    bytes /= 1024;
    unit++;
  }
  return '${bytes.toStringAsFixed(unit == 0 ? 0 : 1)} '
      '${const ['B', 'KB', 'MB', 'GB'][unit]}';
}
