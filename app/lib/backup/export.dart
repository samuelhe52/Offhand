import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../core.dart';
import '../desktop.dart';
import '../glyphs.dart';
import '../rows.dart';
import 'sheet.dart';

/// Asks what the settings file should hold. Answers the `selection` of
/// `backup_export`, or null.
Future<Json?> chooseExport(BuildContext context) => showFormSheet<Json>(
  context: context,
  builder: (context) => ExportSheet(desktop: Desktop.of(context)),
);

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
    return TransferSheet(
      title: l('configTransfer.exportTitle'),
      description: l('configTransfer.exportDesc'),
      status: _all
          ? l('configTransfer.singleJson')
          : count > 0
          ? l('configTransfer.selectedCount', {'count': count})
          : l('configTransfer.nothingSelected'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l('configTransfer.cancel')),
        ),
        FilledButton(
          onPressed: _all || count > 0
              ? () => Navigator.of(context).pop(_selection)
              : null,
          child: Text(l('configTransfer.export')),
        ),
      ],
      sections: [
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
    String count(String key, int count) => count > 0
        ? l('configTransfer.$key', {'count': count})
        : l('configTransfer.none');
    return [
      SettingSection(
        footer: l('configTransfer.noHistory'),
        rows: [
          for (final (glyph, title, value) in [
            (AppGlyphs.sliders, 'appSettings', null),
            (AppGlyphs.key, 'aiProviders', l('configTransfer.containsKeys')),
            (
              AppGlyphs.book,
              'hotwordGroups',
              count('groupCount', _groups.length),
            ),
            (AppGlyphs.swap, 'textReplacements', count('ruleCount', _rules)),
            (
              AppGlyphs.sparkle,
              'promptPresets',
              count('presetCount', _presets.length),
            ),
          ])
            SettingRow(
              glyph: glyph,
              title: l('configTransfer.$title'),
              subtitle: value == null
                  ? l('configTransfer.appSettingsMeta')
                  : null,
              trailing: value == null ? null : RowValue(value),
            ),
          WarningRow(l('configTransfer.keyWarning')),
        ],
      ),
    ];
  }

  List<Widget> _choices(Desktop desktop) {
    final Desktop(:l) = desktop;
    Widget section(
      String title,
      String empty,
      List<Json> items,
      Set<Object?> chosen, [
      String Function(Json item)? note,
    ]) {
      final all = chosen.length == items.length;
      return SettingSection(
        title: l('configTransfer.$title'),
        rows: [
          if (items.isEmpty) ExplanationRow(l('configTransfer.$empty')),
          if (items.length > 1)
            SettingRow(
              title: l('configTransfer.${all ? 'clear' : 'selectAll'}'),
              onTap: () => setState(
                () => all
                    ? chosen.clear()
                    : chosen.addAll(items.map((item) => item['id'])),
              ),
            ),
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
    }

    final nothing = _groups.isEmpty && _presets.isEmpty && _rules == 0;
    return [
      section(
        'hotwordGroups',
        'noHotwords',
        _groups,
        _chosenGroups,
        (group) => l('configTransfer.wordCount', {
          'count': (group['words']! as List).length,
        }),
      ),
      SettingSection(
        title: l('configTransfer.textReplacements'),
        rows: [
          if (_rules > 0)
            CheckRow(
              title: l('configTransfer.allReplacementRules'),
              trailing: RowValue(
                l('configTransfer.ruleCount', {'count': _rules}),
              ),
              value: _replacements,
              onChanged: (on) => setState(() => _replacements = on),
            )
          else
            ExplanationRow(l('configTransfer.noReplacements')),
        ],
      ),
      section('promptPresets', 'noPresets', _presets, _chosenPresets),
      ListFooter(
        text: l('configTransfer.${nothing ? 'nothingToShare' : 'safeToShare'}'),
        last: true,
      ),
    ];
  }
}
