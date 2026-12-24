import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../customize/words.dart';
import '../desktop.dart';
import '../rows.dart';
import '../editor.dart';
import 'rows.dart';
import '../shell/panel.dart';

/// Asks what the settings file should hold. Answers the `selection` of
/// `backup_export`, or null.
Future<Json?> chooseExport(BuildContext context) =>
    showPanel<Json>(context, ExportSheet(desktop: Desktop.of(context)));

class ExportSheet extends StatefulWidget {
  const ExportSheet({super.key, required this.desktop});

  final Desktop desktop;

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  bool _all = true;

  // What there was when the dialog opened. The core refuses an item that has
  // been deleted since.
  late final _groups = widget.desktop.prefs.list('customHotwordThemes');
  late final _rules = widget.desktop.prefs.list('textReplacements').length;
  late final _presets = [
    for (final preset in widget.desktop.prefs.list('promptPresets'))
      if (preset['builtin'] != true && !_builtin.contains(preset['id'])) preset,
  ];
  late final _builtin = {
    for (final preset
        in (widget.desktop.library['presets']! as Json)['en']! as List)
      (preset as Json)['id'],
  };

  late final _chosenGroups = {for (final group in _groups) group['id']};
  late final _chosenPresets = {for (final preset in _presets) preset['id']};
  late bool _replacements = _rules > 0;

  Json get _selection => _all
      ? {'mode': 'settings'}
      : {
          'mode': 'selected',
          'groups': _chosenGroups.toList(),
          'presets': _chosenPresets.toList(),
          'replacements': _replacements,
        };

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final count =
        _chosenGroups.length + _chosenPresets.length + (_replacements ? 1 : 0);
    return EditorPanel(
      title: l('configTransfer.exportTitle'),
      save: l('configTransfer.export'),
      onSave: _all || count > 0
          ? () => Navigator.of(context).pop(_selection)
          : null,
      children: [
        SegmentedControl(
          segments: [
            (true, l('configTransfer.fullConfig')),
            (false, l('configTransfer.selectedConfig')),
          ],
          value: _all,
          onChanged: (all) => setState(() => _all = all),
        ),
        if (_all) ..._everything(desktop) else ..._choices(desktop),
      ],
    );
  }

  List<Widget> _everything(Desktop desktop) {
    final Desktop(:l) = desktop;
    return [
      SettingSection(
        rows: [
          SettingRow(title: l('configTransfer.appSettings')),
          SettingRow(
            title: l('configTransfer.aiProviders'),
            subtitle: l('configTransfer.keyWarning'),
            problem: true,
          ),
          for (final (title, count) in [
            ('hotwordGroups', _groups.length),
            ('textReplacements', _rules),
            ('promptPresets', _presets.length),
          ])
            if (count > 0)
              SettingRow(
                title: l('configTransfer.$title'),
                trailing: RowValue('$count'),
              ),
        ],
      ),
    ];
  }

  List<Widget> _choices(Desktop desktop) {
    final Desktop(:l) = desktop;
    Widget section(
      String title,
      List<Json> items,
      Set<Object?> chosen, [
      String Function(Json item)? note,
    ]) => SettingSection(
      key: ValueKey(title),
      title: l('configTransfer.$title'),
      rows: [
        for (final item in items)
          CheckRow(
            title: '${item['name']}',
            trailing: note == null ? null : RowValue(note(item)),
            value: chosen.contains(item['id']),
            onChanged: (on) => setState(
              () => on ? chosen.add(item['id']) : chosen.remove(item['id']),
            ),
          ),
      ],
    );

    if (_groups.isEmpty && _presets.isEmpty && _rules == 0) {
      return [
        SettingSection(
          rows: [ExplanationRow(l('configTransfer.nothingToShare'))],
        ),
      ];
    }
    return [
      if (_groups.isNotEmpty)
        section(
          'hotwordGroups',
          _groups,
          _chosenGroups,
          (group) => countedWords(desktop, (group['words']! as List).length),
        ),
      if (_rules > 0)
        SettingSection(
          key: const ValueKey('rules'),
          rows: [
            CheckRow(
              title: l('configTransfer.textReplacements'),
              trailing: RowValue('$_rules'),
              value: _replacements,
              onChanged: (on) => setState(() => _replacements = on),
            ),
          ],
        ),
      if (_presets.isNotEmpty)
        section('promptPresets', _presets, _chosenPresets),
    ];
  }
}
