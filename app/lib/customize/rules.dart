import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../desktop.dart';
import '../editor.dart';
import '../fields.dart';
import '../glyphs.dart';
import '../rows.dart';
import '../shell/page.dart';
import 'lists.dart';
import 'prompts.dart';
import 'sortable.dart';
import '../shell/panel.dart';

List<String> _names(Json rule, String kind) =>
    ((rule['matcher'] as Json?)?[kind] as List?)?.cast<String>() ?? const [];

/// Changes how AI edits in some apps.
class RulesPage extends StatelessWidget {
  const RulesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :appRules, :ruleName, :styles) = desktop;
    final rules = {for (final rule in appRules) '${rule['id']}': rule};
    return AppPageView(
      AppPage.rules,
      sections: [
        SortableSection(
          title: l('appPrompt.orderHint'),
          actions: [
            IconButtonData(
              glyph: AppGlyphs.add,
              tooltip: l('appPrompt.newRule'),
              onPressed: () => showPanel<void>(context, const RuleEditor()),
            ),
          ],
          ids: rules.keys.toList(),
          row: (id) {
            final rule = rules[id]!;
            final style = styles
                .where((style) => style.id == rule['presetId'])
                .firstOrNull;
            return SettingRow(
              title: ruleName(rule),
              subtitle: style?.name,
              trailingInset: Switch.edgeInset,
              trailing: Switch(
                value: rule['enabled'] == true,
                semanticLabel: ruleName(rule),
                onChanged: (on) => desktop.enableRule(id, on),
              ),
              onTap: () => showPanel<void>(context, RuleEditor(rule: rule)),
            );
          },
          onSort: desktop.sortRules,
        ),
      ],
    );
  }
}

/// Makes a rule for another app, or changes [rule].
class RuleEditor extends StatefulWidget {
  const RuleEditor({super.key, this.rule});

  final Json? rule;

  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> with SavesAndCloses {
  /// Seconds to switch to the other app.
  static const _wait = 5;

  final _name = TextEditingController();
  final _apps = TextEditingController();
  final _extra = TextEditingController();
  String _style = '';

  /// What the fields change: the saved rule, or our own version of it.
  late Json? _base = widget.rule;

  Timer? _timer;
  int _left = 0;
  bool _detecting = false;
  String _hint = '';

  static String _styleOf(Json? rule) => rule?['presetId'] as String? ?? '';
  static String _extraOf(Json? rule) => '${rule?['promptAppend'] ?? ''}';
  static String _appsOf(Json? rule) =>
      rule == null ? '' : _names(rule, 'processNames').join(', ');

  @override
  void initState() {
    super.initState();
    _fill();
  }

  void _fill() {
    _name.text = '${_base?['name'] ?? ''}';
    _apps.text = _appsOf(_base);
    _extra.text = _extraOf(_base);
    _style = _styleOf(_base);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _name.dispose();
    _apps.dispose();
    _extra.dispose();
    super.dispose();
  }

  /// Gives the person time to switch to the other app.
  void _detect(Desktop desktop) {
    setState(() {
      _hint = '';
      _left = _wait;
      _detecting = true;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _left--);
      if (_left > 0) return;
      timer.cancel();
      unawaited(_ask(desktop));
    });
  }

  Future<void> _ask(Desktop desktop) async {
    final Desktop(:l, :health, :core) = desktop;
    final mac = health.mac ? 'Mac' : '';
    String hint;
    String? found;
    try {
      final app = await core.call('active_app') as Json?;
      final bundle = health.mac ? '${app?['bundleId'] ?? ''}' : '';
      final process = '${app?['processName'] ?? ''}';
      final id = (bundle.isEmpty ? process : bundle).trim();
      if (id.isEmpty) {
        hint = l('appPrompt.detectMissing$mac');
      } else if (_ourselves.hasMatch(id)) {
        hint = l('appPrompt.detectSelf');
      } else {
        found = id;
        hint = '';
      }
    } catch (_) {
      hint = l('appPrompt.detectFailed$mac');
    }
    if (!mounted) return;
    if (found != null) _apps.text = found;
    setState(() {
      _hint = hint;
      _detecting = false;
    });
  }

  static final _ourselves = RegExp(
    r'^(offhand(\.exe)?|io\.github\.samuelhe52\.offhand.*)$',
    caseSensitive: false,
  );

  Future<void> _save(Desktop desktop, List<String> apps) {
    final id = '${widget.rule?['id'] ?? 'custom_${newId()}'}';
    return saveAndClose(
      () => desktop.saveRule({
        'id': id,
        'appId': id,
        'builtin': false,
        ...withStyle(_base, _style),
        'enabled': widget.rule?['enabled'] ?? true,
        'name': _name.text.trim(),
        'matcher': {...?_base?['matcher'] as Json?, 'processNames': apps},
        'promptAppend': _extra.text.trim(),
      }, first: widget.rule == null),
    );
  }

  Future<void> _delete(Desktop desktop, Json rule) async {
    if (await confirm(
          context,
          title: desktop.t(
            'Delete the rule for ${rule['name']}?',
            '删除「${rule['name']}」的规则？',
          ),
          action: desktop.l('appPrompt.confirmDelete'),
        ) &&
        mounted) {
      await saveAndClose(() => desktop.deleteRule('${rule['id']}'));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_name, _apps, _extra]),
    builder: (context, _) => _build(context, Desktop.of(context)),
  );

  Widget _build(BuildContext context, Desktop desktop) {
    final Desktop(:l, :health, :styles) = desktop;
    final mac = health.mac ? 'Mac' : '';
    final rule = widget.rule;
    final builtIn = rule?['builtin'] == true;
    final apps = [
      for (final app in _apps.text.split(RegExp('[,，\n]')))
        if (app.trim().isNotEmpty) app.trim(),
    ];
    // Old rules could recognize a window instead of an app.
    final byWindow =
        rule != null &&
        _names(rule, 'processNames').isEmpty &&
        const [
          'windowTitleIncludes',
          'windowClasses',
          'automationIds',
        ].any((kind) => _names(rule, kind).isNotEmpty);
    final valid = _name.text.trim().isNotEmpty && (apps.isNotEmpty || byWindow);
    return EditorPanel(
      title: rule == null ? l('appPrompt.newRule') : desktop.ruleName(rule),
      busy: busy,
      dirty:
          _name.text != '${rule?['name'] ?? ''}' ||
          _apps.text != _appsOf(rule) ||
          _extra.text != _extraOf(rule) ||
          _style != _styleOf(rule),
      side: rule == null
          ? null
          : builtIn
          ? RestoreButton(
              onPressed: () => setState(() {
                _base = desktop.ourRule('${rule['id']}');
                _fill();
              }),
            )
          : DeleteButton(
              label: l('common.delete'),
              onPressed: () => _delete(desktop, rule),
            ),
      save: l('common.save'),
      onSave: valid && !_detecting ? () => _save(desktop, apps) : null,
      children: [
        if (!builtIn) ...[
          NamedField(
            name: l('appPrompt.appName'),
            text: _name,
            hint: l('appPrompt.appNamePlaceholder'),
            autofocus: rule == null,
          ),
          NamedField(
            name: l('appPrompt.processName$mac'),
            text: _apps,
            hint: l('appPrompt.processPlaceholder$mac'),
            enabled: !_detecting,
          ),
          SettingSection(
            rows: [
              SettingRow(
                title: l('appPrompt.detectCurrent'),
                subtitle: _left > 0 ? l('appPrompt.switchHint') : _hint,
                problem: _left == 0,
                trailing: _left > 0
                    ? Text(l('appPrompt.detectCountdown', {'seconds': _left}))
                    : null,
                onTap: _detecting ? null : () => _detect(desktop),
              ),
            ],
          ),
        ],
        SettingSection(
          rows: [
            OptionsRow(
              title: l('appPrompt.basePreset'),
              options: [
                ('', l('appPrompt.inheritGlobal')),
                for (final style in styles) (style.id, style.name),
              ],
              value: styles.any((style) => style.id == _style) ? _style : '',
              onChanged: (style) => setState(() => _style = style),
            ),
          ],
        ),
        NamedField(name: l('appPrompt.appendPrompt'), text: _extra, lines: 4),
      ],
    );
  }
}
