import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../rows.dart';
import 'editor.dart';
import 'parts.dart';

/// How many hotwords one request can carry, for services with a word list.
const _cap = 100;

/// What becomes of a model's hotwords, with live captions or without.
String _delivery(Json model, {required bool live}) =>
    _path(model, live: live) == 'none' ? 'notSent' : 'sent';

Object? _path(Json model, {required bool live}) =>
    model[live && model['live'] == true ? 'liveKeywords' : 'fileKeywords'];

bool _varies(Json model) =>
    _delivery(model, live: true) != _delivery(model, live: false);

/// Says whether the voice engine receives the hotwords, all [count] of them.
class DeliverySection extends StatefulWidget {
  const DeliverySection({super.key, required this.count});

  final int count;

  @override
  State<DeliverySection> createState() => _DeliverySectionState();
}

class _DeliverySectionState extends State<DeliverySection> {
  bool _help = false;

  @override
  Widget build(BuildContext context) {
    final Desktop(:prefs, :l) = Desktop.of(context);
    final cloud = prefs.text('workMode') == 'cloud_api';
    final live = prefs.flag('streamingDisplayEnabled');
    return ActiveModel(
      builder: (model, {required known}) {
        final status = !cloud
            ? 'notSent'
            : model == null
            ? 'undecidedQueryFailed'
            : _delivery(model, live: live);
        return SettingSection(
          rows: [
            NoteRow(
              l('dict.intro'),
              trailing: InfoButton(
                label: l('settings.helpAria', {'label': l('nav.hotwords')}),
                open: _help,
                onPressed: () => setState(() => _help = !_help),
              ),
            ),
            if (_help) NoteRow(l('dict.caveat')),
            if (known) ...[
              NoteRow(
                [
                  l('dict.delivery.$status'),
                  if (model != null && _varies(model))
                    l('dict.delivery.pathDependent'),
                  if (status == 'notSent') l('dict.delivery.fallbackHint'),
                  if (cloud && status != 'sent')
                    l('dict.delivery.spacingRestore'),
                ].join('\n'),
                warning: status == 'notSent',
              ),
              if (model != null &&
                  _path(model, live: live) == 'vocabulary' &&
                  widget.count > _cap)
                NoteRow(
                  l('dict.delivery.clientCap', {
                    'count': widget.count,
                    'cap': _cap,
                  }),
                  warning: true,
                ),
            ],
            SettingRow(
              title: l('dict.delivery.openTable'),
              trailingInset: 10,
              trailing: const DisclosureIndicator(),
              onTap: () => showEditor(context, _Table(current: model)),
            ),
          ],
        );
      },
    );
  }
}

/// What every cloud model does with hotwords.
class _Table extends StatelessWidget {
  const _Table({required this.current});

  final Json? current;

  @override
  Widget build(BuildContext context) {
    final Desktop(:catalog, :l) = Desktop.of(context);
    final models = (catalog['asr'] as List?)?.cast<Json>() ?? const [];
    final providers = <Object?, List<Json>>{};
    for (final model in models) {
      providers.putIfAbsent(model['provider'], () => []).add(model);
    }
    String state(Json model, {required bool live}) =>
        l('dict.table.${_delivery(model, live: live)}');
    String summary(Json model) => model['provider'] == 'openai_compat'
        ? l('dict.table.undecided')
        : !_varies(model)
        ? state(model, live: false)
        : '${l('dict.table.whenStreaming', {'state': state(model, live: true)})}'
              '\n'
              '${l('dict.table.whenBuffered', {'state': state(model, live: false)})}';
    int? cap(Json model) =>
        model['liveKeywords'] == 'vocabulary' ||
            model['fileKeywords'] == 'vocabulary'
        ? _cap
        : model['route'] == 'doubao_v2'
        ? 5000
        : null;
    bool inUse(Json model) =>
        current?['provider'] == model['provider'] &&
        current?['id'] == model['id'];
    return EditorCard(
      title: l('dict.table.title'),
      children: [
        SettingSection(
          rows: [
            NoteRow(l('dict.table.intro')),
            if (models.isEmpty)
              NoteRow(l('dict.table.unavailable'), warning: true),
          ],
        ),
        for (final MapEntry(:key, :value) in providers.entries)
          SettingSection(
            title: _platform(l, '$key'),
            rows: [
              for (final model in value)
                SettingRow(
                  title: '${model['id']}',
                  subtitle: [
                    summary(model),
                    if (cap(model) case final cap?)
                      l('dict.table.capNote', {'cap': cap}),
                  ].join(' · '),
                  selected: inUse(model),
                  trailing: inUse(model) ? Text(l('dict.table.current')) : null,
                ),
            ],
          ),
        SettingSection(
          rows: [
            NoteRow(l('dict.table.otherModes')),
            NoteRow(l('dict.table.footer')),
          ],
        ),
      ],
    );
  }
}

String _platform(String Function(String key) l, String provider) =>
    switch (provider) {
      'doubao' || 'qwen' || 'mimo' => l('asrPlatform.$provider'),
      'openai_compat' => l('asrPlatform.openaiCompat'),
      'openai' => 'OpenAI',
      'google' => 'Google Gemini',
      'xai' => 'xAI',
      'deepseek' => 'DeepSeek',
      _ => l('asrProvider.$provider'),
    };
