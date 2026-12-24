import '../core.dart';
import '../desktop.dart';
import 'lists.dart';

/// The core uses this many hotwords at most.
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
  Json? _map(String name) => prefs.json[name] as Json?;

  List<Json> get _saved =>
      identified(prefs.list('customHotwordThemes'), 'theme');

  List<WordGroup> get ownGroups {
    final active = _map('customThemeActive');
    return [
      for (final group in _saved)
        () {
          final words = uniqueWords(group['words'] as List? ?? const []);
          return WordGroup(
            id: '${group['id']}',
            name: '${group['name'] ?? ''}',
            words: words,
            active: words.isNotEmpty && active?[group['id']] == true,
          );
        }(),
    ];
  }

  List<WordGroup> get builtInGroups {
    final active = _map('builtinSetActive');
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
            active: words.isNotEmpty && active?[id] == true,
            defaults: defaults,
          );
        }(),
    ];
  }

  /// The saved list also holds words that have left our group since. Only the
  /// list of extra words tells which ones the person added.
  List<String> _builtInWords(String id, List<String> defaults) {
    final saved = _map('builtinSetWords')?[id];
    final known = defaults.toSet();
    return [
      ...saved is List ? uniqueWords(saved).where(known.contains) : defaults,
      ...uniqueWords(_list(_map('builtinSetExtraWords'), id))
          .where((word) => !known.contains(word)),
    ];
  }

  /// The words that count, in the core's order: ours come first.
  Set<String> get activeWords => {
    for (final group in [...builtInGroups, ...ownGroups])
      if (group.active) ...group.words,
  }.take(wordLimit).toSet();

  WordGroup? wordGroup(String key) => [
    ...ownGroups,
    ...builtInGroups,
  ].where((group) => group.key == key).firstOrNull;

  bool hasGroupNamed(String name) => ownGroups.any(
    (group) => group.name.toLowerCase() == name.trim().toLowerCase(),
  );

  /// Adds a group at the top, turned off. Answers its key.
  Future<String?> createGroup(String name, List<String> words) async {
    final id = 'theme_${newId()}';
    final saved = await edit(
      (_) => {
        'customHotwordThemes': [
          {'id': id, 'name': name.trim(), 'words': words},
          ..._saved,
        ],
        'customThemeActive': {...?_map('customThemeActive'), id: false},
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
      name: {...?_map(name), group.id: on},
    };
  }

  /// Saves what [change] makes of a group's words. An empty group turns off.
  Future<bool> changeWords(
    String key,
    List<String> Function(List<String> words) change,
  ) => edit((_) {
    final group = wordGroup(key);
    if (group == null) return {};
    final words = change(group.words);
    final WordGroup(:id, :defaults) = group;
    return {
      ..._activity(group, group.active && words.isNotEmpty),
      if (defaults == null)
        'customHotwordThemes': [
          for (final row in _saved)
            row['id'] == id ? {...row, 'words': words} : row,
        ]
      else ...{
        'builtinSetWords': {...?_map('builtinSetWords'), id: words},
        'builtinSetExtraWords': {
          ...?_map('builtinSetExtraWords'),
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
      'customThemeActive': {...?_map('customThemeActive')}..remove(id),
    },
  );

  Future<bool> sortGroups(List<String> ids) =>
      edit((_) => {'customHotwordThemes': inOrder(_saved, ids)});
}
