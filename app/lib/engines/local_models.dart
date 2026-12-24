import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'forms.dart';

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
  const LocalModels({
    super.key,
    required this.devices,
    required this.locked,
    required this.hold,
  });

  /// The graphics cards found, or null while that is unknown.
  final List<String>? devices;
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

  String get _source => _desktop.prefs.text('localAsr.downloadSource', _mirror);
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
          desktop.prefs.json['localAsr.unloadIdleSeconds'] != 0) {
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

  Future<void> _guide() async {
    await showFormSheet<void>(
      context: context,
      builder: (_) => const _DownloadGuide(),
    );
    await _desktop.weights().catchError(_desktop.error);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _desktop.download,
    builder: (context, download, _) => _build(download),
  );

  Widget _build(Json? download) {
    final Desktop(:l, :models, :localModel, :health) = _desktop;
    final devices = widget.devices;
    // The one in use is never out of sight.
    bool listed(Json model) =>
        model == localModel || (_ratings[model['id']]?.listed ?? true);
    final hidden = models.where((model) => !listed(model)).length;
    return SettingSection(
      title: l('local.modelTitle'),
      rows: [
        if (devices != null)
          ExplanationRow(
            devices.isEmpty
                ? l('local.noGpu')
                : l(health.mac ? 'local.gpuDetectedMac' : 'local.gpuDetected', {
                    'gpu': devices.join(l('common.listSeparator')),
                  }),
          ),
        if (models.isEmpty) WarningRow(l('local.catalogEmpty')),
        if (models.isNotEmpty && localModel?['installed'] != true)
          WarningRow(l('local.notDownloadedWarning')),
        for (final model in models)
          if (_more || listed(model)) ..._rows(model, download),
        if (hidden > 0)
          SettingRow(
            leading: RotatedBox(
              quarterTurns: _more ? 2 : 0,
              child: const GlyphIcon(Glyphs.chevronDown),
            ),
            title: _more
                ? l('common.collapse')
                : l('local.moreModels', {'count': hidden}),
            onTap: () => setState(() => _more = !_more),
          ),
        OptionsRow(
          glyph: AppGlyphs.cloudDownload,
          title: l('local.downloadSource'),
          options: [
            for (final source in _sources)
              (source, _sourceName(_desktop, source)),
          ],
          value: _source,
          onChanged: download != null
              ? null
              : (source) => _desktop.save({'localAsr.downloadSource': source}),
        ),
        SettingRow(
          glyph: AppGlyphs.folder,
          title: l('local.openModelDir'),
          onTap: () => openModelFolder(_desktop),
        ),
        SettingRow(
          glyph: AppGlyphs.info,
          title: l('local.slowDownloadHint'),
          onTap: _guide,
        ),
      ],
    );
  }

  List<Widget> _rows(Json model, Json? download) {
    final Desktop(:l, :t, :health, :prefs) = _desktop;
    final id = model['id'];
    final name = modelName(_desktop, model);
    final progress = download?['id'] == id ? download : null;
    final installed = model['installed'] == true;
    final partial = model['partial'] as num? ?? 0;
    final selected = prefs.text('localAsr.modelId') == id;
    final loaded = health.json['loaded'] == id;
    final locked = widget.locked;
    final idle = locked || download != null;
    final (label, action) = progress != null
        ? (l('asrTest.pause'), () => _desktop.model('pause', id! as String))
        : _working == id
        ? (l('local.loadingModel'), null)
        : !installed
        ? (
            partial > 0 ? t('Resume', '继续') : l('local.download'),
            idle ? null : () => _download(model, _source),
          )
        : !selected
        ? (l('local.select'), locked ? null : () => _load(model, 'select'))
        : loaded
        ? (t('Unload', '卸载内存'), locked ? null : () => _load(model, 'unload'))
        : prefs.json['localAsr.unloadIdleSeconds'] != 0
        ? (t('Preload', '预加载'), locked ? null : () => _load(model, 'load'))
        : ('', null);
    return [
      DecorationListItem(
        key: ValueKey(id),
        leading: SelectionCheck(visible: selected),
        title: Text(name),
        subtitle: _Facts(
          model: model,
          progress: progress,
          states: [
            if (_ratings[id]?.name == 'sensevoice') l('local.recommended'),
            if (installed) l('local.downloaded'),
            if (loaded) t('In memory', '已加载'),
          ],
        ),
        trailing: Row(
          // New buttons when they turn off, as in `FormFrame`.
          key: ValueKey((label, action == null)),
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (label.isNotEmpty)
              Flexible(
                child: !installed && progress == null
                    ? FilledButton(onPressed: action, child: Text(label))
                    : TextButton(onPressed: action, child: Text(label)),
              ),
            if (progress == null && (installed || partial > 0))
              IconButton(
                tooltip: l('common.delete'),
                onPressed: idle ? null : () => _delete(model),
                icon: const GlyphIcon(AppGlyphs.delete),
              ),
          ],
        ),
      ),
      if (_working == id && !loaded)
        ExplanationRow(
          '${l('local.preloading', {'name': name})} '
          '${l('local.preloadingNote')}',
        ),
      if (_failed == id && !installed && progress == null) ...[
        WarningRow(_problem),
        SettingRow(
          glyph: AppGlyphs.sync,
          title: l('local.switchSourceRetry', {
            'source': _sourceName(_desktop, _otherSource),
          }),
          onTap: idle ? null : () => _download(model, _otherSource),
        ),
        SettingRow(
          glyph: AppGlyphs.folder,
          title: l('local.manualGuide'),
          onTap: _guide,
        ),
      ],
    ];
  }
}

/// What a model is good at and what it costs, and how its download goes.
class _Facts extends StatelessWidget {
  const _Facts({
    required this.model,
    required this.progress,
    required this.states,
  });

  final Json model;
  final Json? progress;
  final List<String> states;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t) = desktop;
    final rating = _ratings[model['id']];
    final partial = model['partial'] as num? ?? 0;
    final progress = this.progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(_modelText(desktop, model, 'description')),
        Text(
          [
            modelSize(model['bytes']),
            l('local.memoryUsage', {
              'size': '~${_size(model['memoryMb']! as num)}',
            }),
            _modelText(desktop, model, 'languages'),
          ].join(' · '),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            if (rating != null) ...[
              _Meter(l('local.speed'), rating.speed),
              _Meter(l('local.accuracy'), rating.accuracy),
            ],
            for (final state in states)
              Text(
                state,
                style: TextStyle(color: context.colorScheme.onSuccessContainer),
              ),
          ],
        ),
        if (progress != null) ...[
          LinearProgressIndicator(
            value: (progress['bytes']! as num) / (progress['total']! as num),
          ),
          Text(
            l('local.downloading') +
                l('local.downloadProgressBytes', {
                  'downloaded': modelSize(progress['bytes']),
                  'total': modelSize(progress['total']),
                }),
          ),
        ] else if (partial > 0 && model['installed'] != true)
          Text(
            t('Paused', '已暂停') +
                l('local.downloadedBytes', {'downloaded': modelSize(partial)}),
          ),
      ],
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
        width: 48,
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

/// Where to get the files of the models without the app's help.
class _DownloadGuide extends StatelessWidget {
  const _DownloadGuide();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    return FormFrame(
      title: l('local.offlineGuideTitle'),
      actions: [
        FilledButton(
          onPressed: Navigator.of(context).pop,
          child: Text(l('local.reload')),
        ),
      ],
      children: [
        SettingSection(
          rows: [
            ExplanationRow(
              [
                for (final step in const ['1', '2', '3'])
                  l('local.offlineStep$step'),
              ].join('\n'),
            ),
          ],
        ),
        for (final model in desktop.models)
          SettingSection(
            title: modelName(desktop, model),
            rows: [
              SettingRow(
                title: '${model['file']}',
                trailingInset: 8,
                trailing: IconButton(
                  tooltip: l('local.openModelFolder'),
                  onPressed: () => openModelFolder(desktop),
                  icon: const GlyphIcon(AppGlyphs.folder),
                ),
              ),
              for (final source in _sources) _link(desktop, model, source),
            ],
          ),
      ],
    );
  }

  Widget _link(Desktop desktop, Json model, String source) {
    final host = source == _mirror ? 'hf-mirror.com' : 'huggingface.co';
    final url =
        'https://$host/${model['repo']}/resolve/${model['revision']}/'
        '${model['file']}';
    return SettingRow(
      title: _sourceName(desktop, source),
      onTap: () => desktop.openLink(url),
      trailingInset: 8,
      trailing: IconButton(
        tooltip: desktop.l('common.copyLink'),
        onPressed: () => desktop.copy(url),
        icon: const GlyphIcon(Glyphs.copy),
      ),
    );
  }
}
