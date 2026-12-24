import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../rows.dart';
import 'editor.dart';
import 'parts.dart';
import 'prompts.dart';

/// Lets AI read the text around the cursor and change selected text.
class ContextSection extends StatefulWidget {
  const ContextSection({super.key});

  @override
  State<ContextSection> createState() => _ContextSectionState();
}

class _ContextSectionState extends State<ContextSection> {
  bool _help = false;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :health) = desktop;
    String c(String key) => desktop.l('settings.contextAware.$key');
    final ai = prefs.flag('aiEnabled');
    final on = ai && prefs.flag('contextAwareWritingEnabled');
    final chosen = prefs.text('contextSelectionAiProfileId');
    final services = prefs.list('cloudAi.profiles');
    final service = services.where((row) => row['id'] == chosen).firstOrNull;
    bool complete(Json service) => '${service['problem'] ?? ''}'.isEmpty;
    return SettingSection(
      title: c('title'),
      rows: [
        ...HelpedToggle(
          title: c('title'),
          subtitle: ai
              ? '${c('descContinue')}\n${c('descSelection')}'
              : desktop.l('aiInstructions.requiresAiCleanup'),
          help: [
            c('infoFunction${health.mac ? 'Mac' : ''}'),
            c('infoUsage'),
            c('infoPrinciple'),
          ].join('\n\n'),
          value: on,
          onChanged: ai
              ? (on) => desktop.save({'contextAwareWritingEnabled': on})
              : null,
        ).rows(
          desktop,
          open: _help,
          onHelp: () => setState(() => _help = !_help),
        ),
        SettingRow(
          title: c('promptTitle'),
          subtitle: c('promptDesc'),
          trailingInset: 10,
          trailing: const DisclosureIndicator(),
          onTap: () => showEditor(context, const SelectionPromptEditor()),
        ),
        if (on) ...[
          OptionsRow(
            title: c('model'),
            subtitle: c(services.any(complete) ? 'modelDesc' : 'modelEmpty'),
            options: [
              ('', c('sameModel')),
              if (chosen.isNotEmpty && service == null)
                (chosen, c('modelMissingOption')),
              for (final row in services)
                if (complete(row))
                  ('${row['id']}', _serviceName(desktop, row))
                else if (row['id'] == chosen)
                  (
                    chosen,
                    '${_serviceName(desktop, row)} · '
                        '${desktop.l('ai.status.incomplete')}',
                  ),
            ],
            value: chosen,
            onChanged: (id) {
              if (id != chosen) {
                desktop.save({'contextSelectionAiProfileId': id});
              }
            },
          ),
          if (chosen.isNotEmpty && (service == null || !complete(service)))
            WarningRow(c(service == null ? 'modelMissing' : 'modelIncomplete')),
        ],
      ],
    );
  }
}

/// A saved AI service as "model · provider · its own address".
String _serviceName(Desktop desktop, Json row) {
  final model = '${row['model'] ?? ''}';
  final provider = '${row['provider']}';
  final usual = (desktop.catalog['ai']! as List)
      .cast<Json>()
      .where((service) => service['id'] == provider)
      .firstOrNull?['url'];
  final uri = Uri.tryParse('${row['apiUrl'] ?? ''}');
  final base = Uri.tryParse('${usual ?? ''}');
  final name = provider == 'openai_compat' ? 'openaiCompat' : provider;
  return [
    model.isEmpty ? desktop.l('aiProvider.noModel') : model,
    provider == 'groq' ? 'Groq' : desktop.l('aiProvider.$name'),
    if (uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme != base?.scheme || uri.authority != base?.authority))
      uri.host + (uri.hasPort ? ':${uri.port}' : ''),
  ].join(' · ');
}

/// The prompt for changing selected text. Ours is saved as nothing, so that it
/// follows our updates.
class SelectionPromptEditor extends StatefulWidget {
  const SelectionPromptEditor({super.key});

  @override
  State<SelectionPromptEditor> createState() => _SelectionPromptEditorState();
}

class _SelectionPromptEditorState extends State<SelectionPromptEditor>
    with SavesAndCloses {
  static const _key = 'contextSelectionEditPrompt';

  TextEditingController? _text;
  late final String _saved;
  late final String _ours;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_text != null) return;
    final Desktop(:prefs, :library) = Desktop.of(context);
    _ours = (library['selection']! as Json)[promptLanguage(prefs)]! as String;
    final own = prefs.text(_key).trim();
    _text = TextEditingController(text: _saved = own.isEmpty ? _ours : own);
  }

  @override
  void dispose() {
    _text?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    String c(String key) => desktop.l('settings.contextAware.$key');
    return ListenableBuilder(
      listenable: _text!,
      builder: (context, _) {
        final text = _text!.text.trim();
        return EditorCard(
          title: c('promptTitle'),
          busy: busy,
          dirty: _text!.text != _saved,
          side: TextButton(
            onPressed: () => _text!.text = _ours,
            child: Text(c('resetPrompt')),
          ),
          save: desktop.l('common.save'),
          onSave: text.isEmpty
              ? null
              : () => saveAndClose(
                  () => desktop.save({_key: text == _ours ? '' : text}),
                ),
          children: [
            NamedField(
              text: _text!,
              footer: c('promptDesc'),
              autofocus: true,
              lines: 9,
            ),
          ],
        );
      },
    );
  }
}
