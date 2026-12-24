import '../core.dart';
import '../desktop.dart';
import 'lists.dart';

/// What a style is when none was chosen, as in `crates/app/src/styles.rs`.
const defaultStyle = 'clean';

/// A cleanup style: one of ours, perhaps with the person's own prompt, or one
/// they wrote.
class Style {
  const Style({
    required this.id,
    required this.name,
    required this.prompt,
    this.original,
    this.outdated = false,
  });

  final String id;
  final String name;
  final String prompt;

  /// Our prompt, when this is one of our styles.
  final String? original;

  /// The person changed our prompt, and we have changed it since.
  final bool outdated;

  bool get builtIn => original != null;
  bool get modified => builtIn && prompt != original;
}

/// The language of our own prompts, `en` or `zh-CN`. Each language keeps its
/// own changes.
String promptLanguage(Prefs prefs) =>
    _language(prefs.json['ai.builtinPromptLanguage']);

/// Before there were two languages, every saved prompt was Chinese.
String _language(Object? saved) => saved == 'en' ? 'en' : 'zh-CN';

bool _isChange(Json saved, String id, String language) =>
    saved['id'] == id && _language(saved['builtinPromptLanguage']) == language;

/// Tells whether our prompt is still the one the person started from. Saved
/// profiles hold these values, so the calculation cannot change.
String fingerprint(String text) {
  var value = 2166136261;
  for (final unit in text.codeUnits) {
    value = ((value ^ unit) * 16777619) & 0xFFFFFFFF;
  }
  return value.toRadixString(36);
}

extension Prompts on Desktop {
  List<Json> _ours(String language) =>
      ((library['presets']! as Json)[language]! as List).cast<Json>();

  /// Our styles, and then the person's in their order.
  List<Style> get styles {
    final language = promptLanguage(prefs);
    final saved = prefs.list('promptPresets');
    final ours = _ours(language);
    final ids = {for (final style in ours) '${style['id']}'};
    return [
      for (final style in ours)
        () {
          final original = style['systemPrompt']! as String;
          final change = saved
              .where((row) => _isChange(row, '${style['id']}', language))
              .firstOrNull;
          final prompt = change?['systemPrompt'] as String? ?? original;
          final base = change?['builtinPromptBaseHash'];
          return Style(
            id: '${style['id']}',
            name: l('builtinPreset.${style['id']}'),
            prompt: prompt,
            original: original,
            outdated:
                prompt != original &&
                base is String &&
                base.isNotEmpty &&
                base != fingerprint(original),
          );
        }(),
      for (final row in saved)
        if (ids.add('${row['id']}'))
          Style(
            id: '${row['id']}',
            name: '${row['name'] ?? ''}',
            prompt: '${row['systemPrompt'] ?? ''}',
          ),
    ];
  }

  /// Saves a style in the prompt [language] it was edited in. Our own prompt
  /// is not saved, so that it follows our updates.
  Future<bool> saveStyle(
    Style style, {
    required String language,
    required String shortcut,
  }) => edit((prefs) {
    final saved = prefs.list('promptPresets');
    final id = style.id;
    final Json row;
    final List<Json> rows;
    if (style.original case final original?) {
      row = {
        'id': id,
        'name': _ours(language).firstWhere((ours) => ours['id'] == id)['name'],
        'systemPrompt': style.prompt,
        'builtin': true,
        'builtinPromptLanguage': language,
        'builtinPromptBaseHash': fingerprint(original),
      };
      rows = [
        for (final old in saved)
          if (!_isChange(old, id, language)) old,
        if (style.modified) row,
      ];
    } else {
      row = {'id': id, 'name': style.name, 'systemPrompt': style.prompt};
      rows = [
        for (final old in saved) old['id'] == id ? row : old,
        if (!saved.any((old) => old['id'] == id)) row,
      ];
    }
    final shortcuts = styleShortcuts(prefs);
    return {
      'promptPresets': rows,
      if (shortcut != (shortcuts[id] ?? ''))
        'presetShortcuts': {
          // One shortcut chooses one style. The last one to ask for it wins.
          for (final MapEntry(:key, :value) in shortcuts.entries)
            if (key != id && value != shortcut) key: value,
          if (shortcut.isNotEmpty) id: shortcut,
        },
    };
  });

  /// Deletes a style the person wrote, with its shortcut. App rules that used
  /// it go back to the style for everything else.
  Future<bool> deleteStyle(String id) => edit((prefs) {
    final rules = appRules;
    return {
      'promptPresets': [
        for (final row in prefs.list('promptPresets'))
          if (row['id'] != id) row,
      ],
      'presetShortcuts': {...styleShortcuts(prefs)}..remove(id),
      if (prefs.text('activePresetId') == id) 'activePresetId': defaultStyle,
      if (rules.any((rule) => rule['presetId'] == id))
        'appPromptRules': [
          for (final rule in rules)
            rule['presetId'] == id ? withStyle(rule, '') : rule,
        ],
    };
  });

  Future<bool> sortStyles(List<String> ids) => edit((prefs) {
    final ours = {
      for (final style in _ours(promptLanguage(prefs))) style['id'],
    };
    final saved = prefs.list('promptPresets');
    return {
      'promptPresets': [
        for (final row in saved)
          if (ours.contains(row['id'])) row,
        ...inOrder([
          for (final row in saved)
            if (!ours.contains(row['id'])) row,
        ], ids),
      ],
    };
  });

  List<Json> get _ourRules => (library['rules']! as List).cast<Json>();

  /// The app rules in the order they are tried. Rules of ours that were added
  /// since the list was saved come last.
  List<Json> get appRules {
    final missing = {for (final rule in _ourRules) rule['id']: rule};
    if (prefs.json['appPromptRules'] == null) return _ourRules;
    final seen = <Object?>{null, ''};
    return [
      for (final rule in prefs.list('appPromptRules'))
        if (seen.add(rule['id'])) _completed(rule, missing.remove(rule['id'])),
      ...missing.values,
    ];
  }

  Json? ourRule(String id) =>
      _ourRules.where((rule) => rule['id'] == id).firstOrNull;

  String ruleName(Json rule) {
    if (rule['builtin'] != true) return '${rule['name']}';
    final mac = rule['appId'] == 'notepad' && health.mac;
    return l('builtinApp.${mac ? 'notepadMac' : rule['appId']}');
  }

  /// Saves one rule where it stands, or at the top when it is [first].
  Future<bool> saveRule(Json rule, {bool first = false}) => edit((_) {
    final rules = appRules;
    final known = rules.any((old) => old['id'] == rule['id']);
    return {
      'appPromptRules': [
        if (first || !known) rule,
        for (final old in rules)
          if (old['id'] != rule['id']) old else if (!first) rule,
      ],
    };
  });

  /// Only the first rule that matches is used, so a rule that is turned on
  /// moves to the top.
  Future<bool> enableRule(String id, bool on) => edit((_) {
    final rules = appRules;
    return {
      'appPromptRules': [
        if (on)
          for (final rule in rules)
            if (rule['id'] == id) {...rule, 'enabled': true},
        for (final rule in rules)
          if (rule['id'] != id) rule else if (!on) {...rule, 'enabled': false},
      ],
    };
  });

  Future<bool> deleteRule(String id) => edit(
    (_) => {
      'appPromptRules': [
        for (final rule in appRules)
          if (rule['id'] != id) rule,
      ],
    },
  );

  Future<bool> sortRules(List<String> ids) =>
      edit((_) => {'appPromptRules': inOrder(appRules, ids)});
}

/// The rule with another style, or with none, which uses the style chosen for
/// everything else. A backup with an empty value here could not be restored.
Json withStyle(Json? rule, String style) => {
  ...{...?rule}..remove('presetId'),
  if (style.isNotEmpty) 'presetId': style,
};

/// A saved rule, with what it lacks filled in from [ours]. Its style is not:
/// a rule without one was saved that way.
Json _completed(Json rule, Json? ours) => {
  ...withStyle(ours, ''),
  ...rule,
  'builtin': ours != null,
  'matcher':
      rule['matcher'] ?? ours?['matcher'] ?? const {'processNames': <String>[]},
  'enabled': rule['enabled'] ?? ours?['enabled'] ?? false,
  'promptAppend': rule['promptAppend'] ?? ours?['promptAppend'] ?? '',
};

/// The shortcut that chooses each style.
Map<String, String> styleShortcuts(Prefs prefs) =>
    (prefs.json['presetShortcuts'] as Json?)?.cast<String, String>() ??
    const {};
