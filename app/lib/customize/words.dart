import '../core.dart';
import '../desktop.dart';
import 'lists.dart';

String countedWords(Desktop desktop, int count) =>
    desktop.t(count == 1 ? '1 word' : '$count words', '$count 个词');

/// Spelling and cloud requests use at most this many active words. Local
/// recognition selects its own shorter list from all eligible words.
const wordLimit = 1000;

/// A group of hotwords: the person's own, or one of ours when it has
/// [defaults].
class WordGroup {
  const WordGroup({
    required this.id,
    required this.name,
    required this.words,
    required this.active,
    this.defaults,
  });

  final String id;
  final String name;
  final List<String> words;
  final bool active;
  final List<String>? defaults;

  bool get builtIn => defaults != null;

  /// Not one of the saved IDs, since both kinds of group could share one.
  String get key => '${builtIn ? 'builtin' : 'custom'}:$id';

  bool get modified {
    final defaults = this.defaults;
    return defaults != null &&
        (defaults.length != words.length ||
            !defaults.toSet().containsAll(words));
  }
}

List<String> uniqueWords(Iterable<Object?> words) => {
  for (final word in words)
    if ('$word'.trim() case final word when word.isNotEmpty) word,
}.toList();

List<String> parseWords(String text) =>
    uniqueWords(text.split(RegExp('[，,\r\n]')));

List<Object?> _list(Json? map, String id) => map?[id] as List? ?? const [];

extension Words on Desktop {
  List<Json> get _saved =>
      identified(prefs.list('customHotwordThemes'), 'theme');

  List<WordGroup> get ownGroups {
    final active = prefs.map('customThemeActive');
    return [
      for (final group in _saved)
        () {
          final words = uniqueWords(group['words'] as List? ?? const []);
          return WordGroup(
            id: '${group['id']}',
            name: '${group['name'] ?? ''}',
            words: words,
            active: words.isNotEmpty && active[group['id']] == true,
          );
        }(),
    ];
  }

  List<WordGroup> get builtInGroups {
    final active = prefs.map('builtinSetActive');
    return [
      for (final group in (library['groups']! as List).cast<Json>())
        () {
          final id = '${group['id']}';
          final defaults = (group['words']! as List).cast<String>();
          final words = _builtInWords(id, defaults);
          return WordGroup(
            id: id,
            name: id == 'ai' ? l('dict.aiSet') : '${group['name']}',
            words: words,
            active: words.isNotEmpty && active[id] == true,
            defaults: defaults,
          );
        }(),
    ];
  }

  /// The saved list also holds words that have left our group since. Only the
  /// list of extra words tells which ones the person added.
  List<String> _builtInWords(String id, List<String> defaults) {
    final saved = prefs.map('builtinSetWords')[id];
    final known = defaults.toSet();
    return [
      ...saved is List ? uniqueWords(saved).where(known.contains) : defaults,
      ...uniqueWords(_list(prefs.map('builtinSetExtraWords'), id))
          .where((word) => !known.contains(word)),
    ];
  }

  /// All enabled words in spelling order, including those beyond its limit.
  Set<String> get activeWords => {
    for (final group in [...builtInGroups, ...ownGroups])
      if (group.active) ...group.words,
  };

  WordGroup? wordGroup(String key) => [
    ...ownGroups,
    ...builtInGroups,
  ].where((group) => group.key == key).firstOrNull;

  bool hasGroupNamed(String name) => ownGroups.any(
    (group) => group.name.toLowerCase() == name.trim().toLowerCase(),
  );

  /// Adds a group at the top, turned on unless it is empty. Answers its key.
  Future<String?> createGroup(String name, List<String> words) async {
    final id = 'theme_${newId()}';
    final saved = await edit(
      (_) => {
        'customHotwordThemes': [
          {'id': id, 'name': name.trim(), 'words': words},
          ..._saved,
        ],
        'customThemeActive': {
          ...prefs.map('customThemeActive'),
          id: words.isNotEmpty,
        },
      },
    );
    return saved ? 'custom:$id' : null;
  }

  Future<bool> enableGroup(String key, bool on) => edit((_) {
    final group = wordGroup(key);
    return {
      if (group != null) ..._activity(group, on && group.words.isNotEmpty),
    };
  });

  Json _activity(WordGroup group, bool on) {
    final name = group.builtIn ? 'builtinSetActive' : 'customThemeActive';
    return {
      name: {...prefs.map(name), group.id: on},
    };
  }

  /// Saves what [change] makes of a group's words. A group that becomes empty
  /// turns off, and one that gets its first words turns on.
  Future<bool> changeWords(
    String key,
    List<String> Function(List<String> words) change,
  ) => edit((_) {
    final group = wordGroup(key);
    if (group == null) return {};
    final words = change(group.words);
    final WordGroup(:id, :defaults) = group;
    return {
      ..._activity(
        group,
        words.isNotEmpty && (group.active || group.words.isEmpty),
      ),
      if (defaults == null)
        'customHotwordThemes': [
          for (final row in _saved)
            row['id'] == id ? {...row, 'words': words} : row,
        ]
      else ...{
        'builtinSetWords': {...prefs.map('builtinSetWords'), id: words},
        'builtinSetExtraWords': {
          ...prefs.map('builtinSetExtraWords'),
          id: [
            for (final word in words)
              if (!defaults.contains(word)) word,
          ],
        },
      },
    };
  });

  Future<bool> deleteGroup(String id) => edit(
    (_) => {
      'customHotwordThemes': [
        for (final row in _saved)
          if (row['id'] != id) row,
      ],
      'customThemeActive': {...prefs.map('customThemeActive')}..remove(id),
    },
  );

  Future<bool> sortGroups(List<String> ids) =>
      edit((_) => {'customHotwordThemes': inOrder(_saved, ids)});
}
