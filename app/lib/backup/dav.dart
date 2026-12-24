import '../core.dart';
import '../desktop.dart';
import 'transfer.dart';

const davIntervals = [(24, 'daily'), (72, 'every3Days'), (168, 'weekly')];
const davCounts = [1, 3, 5, 10];

/// What `webdav_configure` in `crates/app/src/webdav.rs` takes. The saved
/// password never arrives here. A blank one keeps it, for the same address and
/// account only.
class DavSettings {
  DavSettings.of(Prefs prefs)
    : url = prefs.text('webdav.url'),
      username = prefs.text('webdav.username'),
      history = prefs.flag('webdav.includeHistory'),
      audio = prefs.flag('webdav.includeAudio'),
      hours = prefs.number('webdav.intervalHours', 24),
      keep = prefs.number('webdav.keepCount', 5) {
    final folder = prefs.text('webdav.confirmedFolder');
    if (hasPassword(prefs) &&
        folder == destination &&
        prefs.text('webdav.confirmedUser') == username) {
      confirmed = folder;
      enabled = prefs.flag('webdav.enabled');
    }
  }

  String url;
  String username;
  String password = '';

  /// The folder the person allowed Offhand to write to and clean up.
  String? confirmed;
  bool enabled = false;
  bool history;
  bool audio;
  int hours;
  int keep;

  /// Spelled exactly as the core does, which compares it with [confirmed].
  String get destination =>
      '${url.trim().replaceFirst(RegExp(r'/+$'), '')}/Offhand/';

  bool hasPassword(Prefs prefs) =>
      prefs.flag('webdav.hasPassword') &&
      prefs.text('webdav.url') == url &&
      prefs.text('webdav.username') == username;

  Json get login => {'url': url, 'username': username, 'password': password};

  Json get json => {
    'login': login,
    'confirmed': confirmed,
    'enabled': enabled,
    'history': history,
    'audio': audio,
    'hours': hours,
    'keep': keep,
  };
}

/// Saves the settings, or with null forgets the server.
Future<void> configureDav(Desktop desktop, DavSettings? settings) async {
  await desktop.core.call('webdav_configure', {'settings': settings?.json});
  await desktop.readPrefs();
}

/// The backups on the server: a `name`, and a `size` that may be null.
Future<List<Json>> listBackups(Desktop desktop, Json login) async =>
    (await desktop.core.call('webdav_list', {'login': login}) as List)
        .cast<Json>();

String davError(Desktop desktop, Object failure, String url) {
  final Desktop(:l, :t) = desktop;
  final code = '$failure'.trim();
  return switch (code) {
    'unreachable' => l('webdav.error.unreachable', {
      'host': Uri.tryParse(url.trim())?.host ?? url,
    }),
    'invalidUrl' => t(
      'Enter a valid HTTPS folder address without credentials, query '
          'parameters or fragments.',
      '请输入有效的 HTTPS 文件夹地址，不要包含账号、密码、查询参数或片段。',
    ),
    'redirect' => t(
      'Redirects are blocked. Enter the final HTTPS address.',
      '不允许重定向，请直接填写最终的 HTTPS 地址。',
    ),
    'missingSource' => t(
      'Folder not found. Enter an existing folder address.',
      '找不到文件夹，请填写已有文件夹的地址。',
    ),
    'invalidListing' => t(
      'Invalid WebDAV directory listing.',
      '服务器返回的 WebDAV 目录列表无效。',
    ),
    'largeListing' => t(
      'This folder contains too many files to list safely.',
      '文件夹中的文件太多，无法安全列出。',
    ),
    'largeArchive' => t(
      'The backup exceeds the 16 GB limit.',
      '备份超过 16 GB 限制。',
    ),
    'downloadSize' => t(
      'The file changed or the download was incomplete. Refresh the list and '
          'try again.',
      '文件已变更或下载不完整，请刷新列表后重试。',
    ),
    'busy' => t('A WebDAV transfer is in progress.', 'WebDAV 正在传输中。'),
    'interrupted' => t('The last backup was interrupted.', '上次备份已中断。'),
    'packing' => t(
      'Could not create the backup archive. Check local storage.',
      '无法创建备份包，请检查本地存储空间。',
    ),
    'disk' => t('Could not write the temporary backup file.', '无法写入临时备份文件。'),
    'unconfirmed' => t(
      'Confirm the separate Offhand folder in Backup settings first.',
      '请先在备份设置中确认独立的 Offhand 文件夹。',
    ),
    'invalidSchedule' => t(
      'Choose a backup interval and number of copies.',
      '请选择备份间隔和保留份数。',
    ),
    _ when desktop.has('webdav.error.$code') => l('webdav.error.$code'),
    _ => transferError(desktop, code),
  };
}

/// Why an address cannot be used, or nothing.
String davUrlProblem(Desktop desktop, String url) {
  bool startsWith(String scheme) => url.toLowerCase().startsWith(scheme);
  if (url.isEmpty) return '';
  if (startsWith('http://')) return desktop.l('webdav.error.urlInsecure');
  if (!startsWith('https://')) return desktop.l('webdav.error.urlScheme');
  final parsed = Uri.tryParse(url);
  final valid =
      parsed != null &&
      parsed.host.isNotEmpty &&
      parsed.userInfo.isEmpty &&
      !url.contains(RegExp(r'[?#\\]'));
  return valid ? '' : davError(desktop, 'invalidUrl', url);
}
