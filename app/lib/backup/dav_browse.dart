import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'dav.dart';
import 'review.dart';
import 'sheet.dart';
import 'transfer.dart';

/// Asks which backup on the server to restore, and downloads it. Answers what
/// [reviewBackup] shows, or null.
Future<Json?> chooseDavBackup(
  BuildContext context,
  Desktop desktop,
  DavSettings settings,
) => showFormSheet<Json>(
  context: context,
  builder: (_) => BrowseSheet(desktop: desktop, settings: settings),
);

class BrowseSheet extends StatefulWidget {
  const BrowseSheet({super.key, required this.desktop, required this.settings});

  final Desktop desktop;
  final DavSettings settings;

  @override
  State<BrowseSheet> createState() => _BrowseSheetState();
}

class _BrowseSheetState extends State<BrowseSheet> {
  List<Json> _files = const [];
  bool _loading = false;
  String _chosen = '';
  String _problem = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  String _explain(Object failure) =>
      davError(widget.desktop, failure, widget.settings.url);

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _files = const [];
      _problem = '';
    });
    try {
      _files = await listBackups(widget.desktop, widget.settings.login);
    } catch (failure) {
      _problem = _explain(failure);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _download(Json file) async {
    if (_loading || _chosen.isNotEmpty) return;
    setState(() {
      _chosen = '${file['name']}';
      _problem = '';
    });
    try {
      final backup = await widget.desktop.core.call('webdav_restore', {
        'login': widget.settings.login,
        'name': file['name'],
        'size': file['size'],
      }) as Json;
      if (!mounted) return await cancelBackup(widget.desktop, backup);
      Navigator.of(context).pop(backup);
    } catch (failure) {
      if (!mounted) return;
      setState(() {
        _chosen = '';
        _problem = _explain(failure);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t) = desktop;
    final busy = _loading || _chosen.isNotEmpty;
    return TransferSheet(
      phase: busy,
      title: l('webdav.restoreTitle'),
      description: widget.settings.destination,
      status: _problem,
      locked: _chosen.isNotEmpty,
      actions: [
        if (_problem.isNotEmpty)
          TextButton(
            onPressed: busy ? null : _load,
            child: Text(l('common.retry')),
          ),
        TextButton(
          onPressed: _chosen.isEmpty ? () => Navigator.of(context).pop() : null,
          child: Text(l('common.cancel')),
        ),
      ],
      sections: [
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: ActivityIndicator(size: 24)),
          )
        else if (_files.isEmpty && _problem.isEmpty)
          SettingSection(rows: [ExplanationRow(l('webdav.restoreEmpty'))])
        else
          SettingSection(
            rows: [
              for (final file in _files)
                ActionRow(
                  glyph: AppGlyphs.backupRestore,
                  title: _title(desktop, '${file['name']}'),
                  trailing: RowValue(
                    _chosen == file['name']
                        ? t('Downloading…', '正在下载…')
                        : file['size'] == null
                        ? ''
                        : readableBytes(file['size']! as int),
                  ),
                  onTap: busy ? null : () => _download(file),
                ),
            ],
          ),
      ],
    );
  }

  /// When the backup was made. The core lists only names such as
  /// `offhand-20261224T093000123Z-….zip`.
  static String _title(Desktop desktop, String name) {
    final stamp = RegExp(r'^offhand-(\d{8}T\d{6})\d{3}Z-').firstMatch(name);
    final date = DateTime.tryParse('${stamp?[1]}Z')?.toLocal();
    return date == null
        ? name
        : DateFormat.yMMMd(desktop.t('en', 'zh_CN')).add_jms().format(date);
  }
}
