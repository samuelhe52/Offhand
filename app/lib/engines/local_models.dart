import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../editor.dart';
import '../shell/panel.dart';

/// Runs work during which nothing else about the speech engine may change.
typedef Hold = Future<void> Function(Future<void> Function() work);

/// How each model compares, out of ten, and whether the short list has it.
const _ratings = {
  'parakeet-unified-en-0.6b-gguf': (
    name: 'parakeetEn',
    speed: 9.0,
    accuracy: 9.0,
    listed: false,
  ),
  'sensevoice-small-gguf': (
    name: 'sensevoice',
    speed: 8.5,
    accuracy: 7.0,
    listed: true,
  ),
  'nemotron-asr-streaming-0.6b-gguf': (
    name: 'nemotron',
    speed: 8.0,
    accuracy: 7.5,
    listed: false,
  ),
  'funasr-nano-2512-gguf': (
    name: 'funasr',
    speed: 7.5,
    accuracy: 8.8,
    listed: true,
  ),
  'qwen3-asr-0.6b-gguf': (
    name: 'qwen06',
    speed: 7.0,
    accuracy: 8.5,
    listed: false,
  ),
  'qwen3-asr-1.7b-q4-gguf': (
    name: 'qwen17Fast',
    speed: 4.5,
    accuracy: 8.8,
    listed: false,
  ),
  'qwen3-asr-1.7b-gguf': (
    name: 'qwen17Accurate',
    speed: 4.0,
    accuracy: 9.0,
    listed: true,
  ),
};

const _mirror = 'HuggingFace Mirror';
const _sources = [_mirror, 'HuggingFace'];

String _sourceName(Desktop desktop, String source) =>
    source == _mirror ? desktop.l('local.source.mirror') : source;

String _modelText(Desktop desktop, Json model, String part) {
  final rating = _ratings[model['id']];
  return rating == null
      ? (part == 'name' ? '${model['name']}' : '')
      : desktop.l('localModel.${rating.name}.$part');
}

String modelName(Desktop desktop, Json model) =>
    _modelText(desktop, model, 'name');

String _size(num megabytes) => megabytes >= 1024
    ? '${(megabytes / 1024).toStringAsFixed(1)} GB'
    : '${megabytes.round()} MB';

String modelSize(Object? bytes) => _size((bytes! as num) / (1024 * 1024));

Future<void> openModelFolder(Desktop desktop) async {
  try {
    await desktop.core.call('model_folder', {'action': 'open'});
  } catch (failure) {
    desktop.error(failure);
  }
}

/// The speech models that run on this computer.
class LocalModels extends StatefulWidget {
  const LocalModels({super.key, required this.locked, required this.hold});

  final bool locked;
  final Hold hold;

  @override
  State<LocalModels> createState() => _LocalModelsState();
}

class _LocalModelsState extends State<LocalModels> {
  late Desktop _desktop;
  bool _more = false;

  /// The model being read into memory or removed from it.
  Object? _working;

  /// The model whose download failed, and why.
  Object? _failed;
  String _problem = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktop = Desktop.of(context);
  }

  String get _source => _desktop.prefs.text('localAsr.downloadSource');
  String get _otherSource => _sources.firstWhere((source) => source != _source);

  Future<void> _download(Json model, String source) async {
    final desktop = _desktop;
    if (source != _source &&
        !await desktop.save({'localAsr.downloadSource': source})) {
      return;
    }
    if (!mounted) return;
    setState(() => _failed = null);
    final problem = await desktop.model('download', model['id']! as String);
    if (problem.isEmpty || !mounted) return;
    setState(() {
      _failed = model['id'];
      _problem = problem;
    });
  }

  /// `select`, `load` or `unload`. A model that never stays in memory is only
  /// loaded once it is needed.
  Future<void> _load(Json model, String action) => widget.hold(() async {
    final desktop = _desktop;
    final id = model['id']! as String;
    setState(() => _working = id);
    if (action != 'select' ||
        await desktop.save({
          'localAsr.modelId': id,
          'localAsr.language': 'auto',
        })) {
      if (action == 'unload' ||
          desktop.prefs['localAsr.unloadIdleSeconds'] != 0) {
        await desktop.model(action == 'unload' ? 'unload' : 'load', id);
      } else {
        await desktop.refreshHealth().catchError(desktop.error);
      }
    }
    if (mounted) setState(() => _working = null);
  });

  Future<void> _delete(Json model) async {
    final Desktop(:l) = _desktop;
    final agreed = await confirm(
      context,
      title: l('local.deleteModelTitle'),
      message: l('local.deleteModelBody', {'name': modelName(_desktop, model)}),
      action: l('common.delete'),
    );
    // A dictation may have started in the meantime.
    if (!agreed || !mounted || widget.locked) return;
    await _desktop.model('delete', model['id']! as String);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _desktop.download,
    builder: (context, download, _) => _build(download),
  );

  Widget _build(Json? download) {
    final Desktop(:l, :models, :localModel) = _desktop;
    // The one in use is never out of sight.
    bool listed(Json model) =>
        model == localModel || (_ratings[model['id']]?.listed ?? true);
    final hidden = models.where((model) => !listed(model)).length;
    return SettingSection(
      title: l('local.modelTitle'),
      rows: [
        if (models.isEmpty) WarningRow(l('local.catalogEmpty')),
        for (final model in models)
          if (_more || listed(model)) ..._rows(model, download),
        if (hidden > 0)
          SettingRow(
            key: const ValueKey('more'),
            leading: const RowCheck(shown: false),
            end: Glyphs.chevronDown,
            turned: _more,
            title: _more
                ? l('common.collapse')
                : l('local.moreModels', {'count': hidden}),
            onTap: () => setState(() => _more = !_more),
          ),
      ],
    );
  }

  List<Widget> _rows(Json model, Json? download) {
    final Desktop(:l, :t, :health, :prefs) = _desktop;
    final id = model['id'];
    final progress = download?['id'] == id ? download : null;
    final installed = model['installed'] == true;
    final partial = model['partial'] as num? ?? 0;
    final selected = prefs.text('localAsr.modelId') == id;
    final loaded = health.json['loaded'] == id;
    final loading = _working == id && !loaded;
    final idle = widget.locked || download != null;
    return [
      SettingRow(
        key: ValueKey(id),
        leading: RowCheck(shown: selected),
        title: modelName(_desktop, model),
        problem: selected && !installed && progress == null,
        subtitle: loading
            ? l('local.preloadingNote')
            : progress != null
            ? l('local.downloadProgressBytes', {
                'downloaded': modelSize(progress['bytes']),
                'total': modelSize(progress['total']),
              })
            : partial > 0 && !installed
            ? l('local.paused', {'downloaded': modelSize(partial)})
            : selected && !installed
            ? l('modeStatus.modelNotDownloaded')
            : _modelText(_desktop, model, 'description'),
        // A click on a model that is here uses it.
        onTap: installed && !selected && !widget.locked
            ? () => _load(model, 'select')
            : null,
        trailingInset: loading
            ? 0
            : progress != null
            ? blankAfterButton(context, AppGlyphs.pause)
            : blankAfterButton(
                context,
                installed ? AppGlyphs.delete : AppGlyphs.download,
              ),
        trailing: Row(
          // New buttons when they turn off, because prism_ui 0.2.0 fails when
          // a press disables its own button.
          key: ValueKey((installed, progress != null, idle, loading)),
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (progress != null) ...[
              SizedBox(
                width: 120,
                child: LinearProgressIndicator(
                  value:
                      (progress['bytes']! as num) / (progress['total']! as num),
                ),
              ),
              IconButton(
                tooltip: t('Pause', '暂停'),
                onPressed: () => _desktop.model('pause', id! as String),
                icon: const GlyphIcon(AppGlyphs.pause),
              ),
            ] else if (loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: ActivityIndicator(size: 20),
              )
            else ...[
              // Before the rating, so that the ratings line up.
              if (!installed && partial > 0)
                IconButton(
                  tooltip: l('common.delete'),
                  onPressed: idle ? null : () => _delete(model),
                  icon: const GlyphIcon(AppGlyphs.delete),
                ),
              _Rating(model),
              if (installed)
                IconButton(
                  tooltip:
                      '${l('common.delete')} (${modelSize(model['bytes'])})',
                  onPressed: idle ? null : () => _delete(model),
                  icon: const GlyphIcon(AppGlyphs.delete),
                )
              else
                IconButton(
                  tooltip:
                      '${partial > 0 ? t('Resume', '继续') : l('local.download')}'
                      ' (${modelSize(model['bytes'])})',
                  onPressed: idle ? null : () => _download(model, _source),
                  icon: GlyphIcon(
                    AppGlyphs.download,
                    color: idle ? null : context.colorScheme.primary,
                  ),
                ),
            ],
          ],
        ),
      ),
      if (_failed == id && !installed && progress == null)
        WarningRow(
          key: ValueKey((id, 'failed')),
          _problem,
          action: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              TextButton(
                onPressed: () => showDownloadGuide(context, _desktop),
                child: Text(l('local.manualGuide')),
              ),
              FilledButton(
                key: ValueKey(idle),
                onPressed: idle ? null : () => _download(model, _otherSource),
                child: Text(
                  l('local.switchSourceRetry', {
                    'source': _sourceName(_desktop, _otherSource),
                  }),
                ),
              ),
            ],
          ),
        ),
    ];
  }
}

/// How quick and how accurate a model is.
class _Rating extends StatelessWidget {
  const _Rating(this.model);

  final Json model;

  @override
  Widget build(BuildContext context) {
    final l = Desktop.of(context).l;
    final rating = _ratings[model['id']];
    if (rating == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: DefaultTextStyle.merge(
        style: context.listCaptionStyle,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 2,
          children: [
            _Meter(l('local.speed'), rating.speed),
            _Meter(l('local.accuracy'), rating.accuracy),
          ],
        ),
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter(this.label, this.value);

  final String label;

  /// Out of ten.
  final double value;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Text(label),
      // Gray, so that it does not look like the progress of a download.
      SizedBox(
        // A row gives half of its width to what is at its end.
        width: MediaQuery.widthOf(context) < 640 ? 20 : 48,
        height: 4,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: context.colorScheme.surfaceContainerHighest,
            shape: const StadiumBorder(),
          ),
          child: FractionallySizedBox(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: value / 10,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: context.colorScheme.onSurfaceVariant,
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Shows where to get the files of the models without the app's help, and
/// looks for them afterwards.
Future<void> showDownloadGuide(BuildContext context, Desktop desktop) async {
  await showPanel<void>(context, const _DownloadGuide());
  await desktop.weights().catchError(desktop.error);
}

class _DownloadGuide extends StatelessWidget {
  const _DownloadGuide();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    return EditorPanel(
      title: l('local.manualGuide'),
      description: l('local.offlineGuide'),
      side: TextButton(
        onPressed: () => openModelFolder(desktop),
        child: Text(l('local.openModelFolder')),
      ),
      save: desktop.t('Done', '完成'),
      onSave: () => Navigator.of(context).pop(),
      children: [
        for (final model in desktop.models)
          if (model['installed'] != true)
            SettingSection(
              title: modelName(desktop, model),
              rows: [
                for (final source in _sources)
                  _link(context, desktop, model, source),
              ],
            ),
      ],
    );
  }

  Widget _link(
    BuildContext context,
    Desktop desktop,
    Json model,
    String source,
  ) {
    final host = source == _mirror ? 'hf-mirror.com' : 'huggingface.co';
    final url =
        'https://$host/${model['repo']}/resolve/${model['revision']}/'
        '${model['file']}';
    return SettingRow(
      title: _sourceName(desktop, source),
      subtitle: '${model['file']}',
      onTap: () => desktop.openLink(url),
      trailingInset: blankAfterButton(context, Glyphs.copy),
      trailing: CopyButton(() => url, tooltip: desktop.l('common.copyLink')),
    );
  }
}

/// Where models are downloaded from.
class DownloadSourceRow extends StatelessWidget {
  const DownloadSourceRow({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return ValueListenableBuilder(
      valueListenable: desktop.download,
      builder: (context, download, _) => OptionsRow(
        title: desktop.l('local.downloadSource'),
        options: [
          for (final source in _sources) (source, _sourceName(desktop, source)),
        ],
        value: desktop.prefs.text('localAsr.downloadSource'),
        onChanged: download != null
            ? null
            : (source) => desktop.save({'localAsr.downloadSource': source}),
      ),
    );
  }
}
