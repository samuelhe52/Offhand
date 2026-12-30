import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_page.dart';
import 'core.dart';
import 'records/statistics.dart';

/// The app's state: settings, permissions, devices and recent dictations.
/// Pages read it with [Desktop.of] and rebuild when it changes.
class Desktop extends ChangeNotifier {
  Desktop(this.core, {this._now = DateTime.now}) {
    _events = core.events.listen(_hear);
  }

  static Desktop of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopScope>()!.notifier!;

  final Core core;
  late final StreamSubscription<Object?> _events;
  Timer? _retry;

  /// False until everything below has a value.
  bool ready = false;

  /// Why loading failed. The window may not be listening for notices yet.
  String problem = '';
  Prefs prefs = const Prefs({});
  Health health = const Health({});
  Statistics totals = const Statistics({});
  List<Json> recent = const [];
  List<Json> mics = const [];

  /// The built-in styles, app rules and word groups.
  Json library = const {};

  /// The speech and AI services on offer.
  Json catalog = const {};

  /// The local speech models, installed or not.
  List<Json> models = const [];

  /// The model being downloaded: `id`, `bytes` and `total`.
  final download = ValueNotifier<Json?>(null);

  /// The model whose download failed last, and why, until the next one starts.
  ({String id, String problem})? failedDownload;

  /// The backup file being written: its `kind`, and how far it is. It goes on
  /// when the person closes the page.
  final export = ValueNotifier<({String kind, Json? progress})?>(null);

  /// The page on screen.
  final page = ValueNotifier(AppPage.home);

  /// Goes to another page. The window decides how, because a panel there can
  /// hold text that is not saved.
  late void Function(AppPage page) open = _show;

  void _show(AppPage page) => this.page.value = page;

  /// The window with the pages is gone.
  void closed() => open = _show;

  /// Grows whenever History changed, and [historyReplaced] when a restore
  /// replaced it.
  int historyVersion = 0;
  int historyReplaced = 0;

  /// A dictation could not be saved. It stays until the person has read it,
  /// because most dictations happen while the window is closed.
  String unsaved = '';

  /// A dictation is running.
  bool busy = false;

  /// It is listening to the person, or about to.
  bool listening = false;

  final _notices = StreamController<Notice>.broadcast();
  Stream<Notice> get notices => _notices.stream;

  bool chinese = false;
  Map<String, String> _strings = const {};

  /// A text from `crates/bridge/strings`, with its `{placeholders}` filled in.
  String l(String key, [Map<String, Object> values = const {}]) {
    assert(_strings.containsKey(key), 'No text is called $key');
    final text = _strings[key] ?? key;
    return values.isEmpty
        ? text
        : text.replaceAllMapped(
            RegExp('{([^{}]+)}'),
            (match) => '${values[match[1]] ?? match[0]}',
          );
  }

  bool has(String key) => _strings.containsKey(key);

  /// What a saved error says. New ones arrive in words, but History keeps the
  /// code: see `worded` in `crates/bridge/src/lib.rs`.
  String worded(String error) {
    final [code, ...about] = error.split(':');
    final key = 'error.$code';
    return has(key) ? l(key, {'it': about.join(':')}) : error;
  }

  String t(String english, String inChinese) => chinese ? inChinese : english;

  /// For writing dates and numbers.
  String get locale => t('en', 'zh_CN');

  void error(Object error) => _notices.add(Notice('$error', failed: true));
  void inform(String text) => _notices.add(Notice(text));

  /// Tells that a file was saved, with a button that shows it.
  void saved(String path) => _notices.add(
    Notice(
      l('history.saved', {'name': path.split(RegExp(r'[\\/]')).last}),
      action: l('history.show'),
      onAction: () => reveal(path),
    ),
  );

  void reveal(String path) => unawaited(
    core.call('reveal_file_in_folder', {'filePath': path}).catchError(error),
  );

  bool _broke = false;

  /// A page failed in a way nobody handled. The log gets the fact, once, and
  /// not the message, which can hold dictated words.
  void broke() {
    if (_broke) return;
    _broke = true;
    core.call('interface_error').ignore();
  }

  Future<void> load() async {
    _translate();
    problem = '';
    try {
      await Future.wait([
        readPrefs(),
        refreshHealth(),
        refreshHistory(),
        weights(),
        core.call('library').then((data) => library = data! as Json),
        core.call('catalog').then((data) => catalog = data! as Json),
        core.call('session').then((view) => _session(view! as Json)),
      ]);
      ready = true;
    } catch (failure) {
      problem = '$failure';
    }
    notifyListeners();
    unawaited(devices().catchError(error));
    // Permission can be granted, and another app closed, at any time.
    _retry ??= Timer.periodic(const Duration(seconds: 2), (_) {
      if (!health.keys || health.previousApp.isNotEmpty) {
        unawaited(refreshHealth().catchError(error));
      }
      // The figures of today and of the last days. A timer until midnight
      // would stand still while the computer sleeps.
      if (!ready || _readingHistory != null || _zoneDelay != null) return;
      final now = _now();
      if ((now.timeZoneName, now.timeZoneOffset) != _zone) {
        timeChanged();
      } else if (_retryOnce ||
          (now.year, now.month, now.day) != _attemptedDay) {
        unawaited(refreshHistory());
      } else if (usageProblem.isEmpty && hour != now.hour) {
        hour = now.hour;
        if (prefs.json['usageRange'] == 'today') notifyListeners();
      }
    });
  }

  void _translate() {
    chinese = core.inChinese;
    _strings = core.strings(chinese: chinese);
  }

  void _hear(({String name, Object? payload}) event) {
    switch (event.name) {
      case 'session':
        _session(event.payload! as Json);
      case 'preferences-changed':
        unawaited(readPrefs().catchError(error));
      case 'history-changed':
        if (event.payload case {'replaced': true}) historyReplaced++;
        unawaited(refreshHistory().catchError(error));
      case 'download':
        download.value = event.payload! as Json;
      case 'storage-error':
        unsaved = '${event.payload}';
        // Home shows it by itself.
        if (page.value != AppPage.home) error(unsaved);
        notifyListeners();
    }
  }

  void _session(Json view) {
    final next = view['busy'] == true;
    final listens = const {'preparing', 'recording'}.contains(view['phase']);
    if (next != busy || listens != listening) {
      busy = next;
      listening = listens;
      notifyListeners();
    }
  }

  Future<void> readPrefs() async =>
      _adopt(await core.call('preferences') as Json);

  void _adopt(Json next) {
    final language = prefs.json['ui.language'];
    prefs = Prefs(next);
    if (next['ui.language'] != language) _translate();
    notifyListeners();
  }

  void dismissUnsaved() {
    unsaved = '';
    notifyListeners();
  }

  /// Saves the changed settings. False when they were refused, which the
  /// person has then been told.
  Future<bool> save(Json patch) async {
    final refused = await attempt(patch);
    if (refused.isNotEmpty) error(refused);
    return refused.isEmpty;
  }

  /// Saves the changed settings, or answers why they were refused.
  Future<String> attempt(Json patch) async {
    try {
      _adopt(await core.call('configure', {'patch': patch}) as Json);
      return '';
    } catch (failure) {
      return '$failure';
    }
  }

  Future<void> _edits = Future.value();

  /// Saves what [patch] makes of the settings, once every edit asked for
  /// before it is saved, so that two of them never undo each other.
  Future<bool> edit(Json Function(Prefs prefs) patch) {
    final saved = _edits.then((_) => save(patch(prefs)));
    _edits = saved.then((_) {}, onError: (_) {});
    return saved;
  }

  Future<void> refreshHealth() async {
    final reply = await core.call('health');
    if (mapEquals(health.json, reply! as Json)) return;
    health = Health(reply as Json);
    notifyListeners();
  }

  /// The window is in front again. Permissions and the login item may have
  /// changed in System Settings, and a microphone may have been plugged in.
  Future<void> returned() => Future.wait([
    refreshHealth().catchError(error),
    readPrefs().catchError(error),
    devices().catchError(error),
    if (_historyFailed && _readingHistory == null) refreshHistory(),
  ]);

  final DateTime Function() _now;
  // Compare with the last attempt, not the last successful snapshot. A
  // failure must neither hide the next midnight nor force reads every tick.
  // Copy the zone values: a local DateTime can report a different offset later.
  (int, int, int)? _attemptedDay;
  (String, Duration)? _zone;
  Timer? _zoneDelay;

  /// Two zones can agree now but place past dictations on different days.
  /// Chrono caches zone rules per worker for one second. Drop any read in
  /// flight and fold edits during that second into the fresh read.
  void timeChanged() {
    _readingHistory = null;
    _zoneDelay?.cancel();
    _zoneDelay = Timer(const Duration(milliseconds: 1100), () {
      _zoneDelay = null;
      unawaited(refreshHistory().catchError(error));
    });
  }

  /// Local calendar components in UTC, never converted as an instant.
  late DateTime today = _now();
  late int hour = today.hour;
  Future<(Object?, Object?)>? _readingHistory;

  /// Keep the last snapshot on screen. Retry once on the next tick, then
  /// when the window returns or the person asks from Usage.
  String usageProblem = '';
  bool _historyFailed = false;
  bool _retryOnce = false;

  Future<void> refreshHistory() async {
    if (_zoneDelay != null && ready) return;
    final now = _now();
    _attemptedDay = (now.year, now.month, now.day);
    _zone = (now.timeZoneName, now.timeZoneOffset);
    final request = _readingHistory = (
      core.call('query_history', {'limit': 5, 'offset': 0}),
      core.call('statistics'),
    ).wait;

    // Publish one update, but keep either successful answer if the other
    // failed. Recent cannot prevent Usage from updating, or vice versa.
    (Object?, Object?) replies;
    AsyncError? recentError;
    AsyncError? usageError;
    try {
      replies = await request;
    } on ParallelWaitError<
      (Object?, Object?),
      (AsyncError?, AsyncError?)
    > catch (failure) {
      replies = failure.values;
      (recentError, usageError) = failure.errors;
    }
    if (request != _readingHistory) return;
    _readingHistory = null;
    final failure = usageError ?? recentError;
    if (failure != null && !ready) throw failure.error;

    final (rows, sums) = replies;
    if (recentError == null) recent = (rows! as List).cast<Json>();
    if (usageError == null) {
      totals = Statistics(sums! as Json);
      today = DateTime.parse('${totals.json['today']}T00:00:00Z');
      hour = now.hour;
    }
    usageProblem = usageError?.error.toString() ?? '';
    _retryOnce = failure != null && !_historyFailed;
    _historyFailed = failure != null;
    if (_retryOnce && page.value != AppPage.usage) error(failure!.error);
    if (recentError == null || usageError == null) historyVersion++;
    notifyListeners();
  }

  Future<void> weights() async {
    models = (await core.call('weights') as List).cast<Json>();
    notifyListeners();
  }

  /// `download`, `pause`, `delete` or another action of
  /// `crates/app/src/models.rs`, on one local model. The row of a model says by
  /// itself that its download failed. Everything else that goes wrong is told
  /// here.
  Future<void> model(String action, String id) async {
    final loading = action == 'download';
    if (loading) {
      failedDownload = null;
      final size = models.where((row) => row['id'] == id).firstOrNull?['bytes'];
      download.value = {'id': id, 'bytes': 0, 'total': size ?? 1};
    }
    try {
      await core.call('model', {'action': action, 'id': id});
    } catch (failure) {
      if ('$failure' != 'download_paused') {
        if (loading) failedDownload = (id: id, problem: '$failure');
        final inRow =
            page.value == AppPage.speech && prefs.text('workMode') == 'local';
        if (!loading || !inRow) error(failure);
      }
    } finally {
      if (loading) download.value = null;
      try {
        await Future.wait([weights(), refreshHealth()]);
      } catch (failure) {
        error(failure);
      }
    }
  }

  /// The local model in use.
  Json? get localModel => models
      .where((row) => row['id'] == prefs.text('localAsr.modelId'))
      .firstOrNull;

  /// The cloud speech service in use.
  Json? get speechService =>
      _active('cloudAsr.profiles', 'cloudAsr.activeProfileId');

  /// The AI service in use.
  Json? get aiService => _active('cloudAi.profiles', 'cloudAi.activeProfileId');

  Json? _active(String list, String chosen) => prefs
      .list(list)
      .where((row) => row['id'] == prefs.text(chosen))
      .firstOrNull;

  Future<void> devices() async {
    mics = (await core.call('devices') as List).cast<Json>();
    notifyListeners();
  }

  Future<void> command(String action) async {
    try {
      await core.call('command', {'action': action});
    } catch (failure) {
      error(failure);
    }
  }

  /// Whether [text] was copied. The person has been told if not.
  Future<bool> copy(String text) async {
    try {
      await core.call('copy_text', {'text': text});
      return true;
    } catch (failure) {
      error(failure);
      return false;
    }
  }

  Future<void> openLink(String url) async {
    try {
      await core.call('open_link', {'url': url});
    } catch (failure) {
      error(failure);
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    _zoneDelay?.cancel();
    _readingHistory = null;
    unawaited(_events.cancel());
    unawaited(_notices.close());
    download.dispose();
    export.dispose();
    page.dispose();
    super.dispose();
  }
}

class DesktopScope extends InheritedNotifier<Desktop> {
  const DesktopScope({
    super.key,
    required Desktop desktop,
    required super.child,
  }) : super(notifier: desktop);
}

class Notice {
  const Notice(this.text, {this.failed = false, this.action, this.onAction});

  final String text;
  final bool failed;

  /// The label of a button beside the text.
  final String? action;
  final VoidCallback? onAction;
}

/// The saved settings, by the names in `crates/app/src/preferences.rs`.
extension type const Prefs(Json json) {
  bool flag(String name) => this[name] as bool? ?? false;
  String text(String name) => this[name] as String? ?? '';
  int number(String name) => (this[name] as num?)?.toInt() ?? 0;
  List<Json> list(String name) =>
      (this[name] as List?)?.cast<Json>() ?? const [];

  /// A setting with named parts.
  Json map(String name) => this[name] as Json? ?? const {};

  /// The core sends every setting, with its default from `preferences.rs`
  /// until it is saved. So one that is missing here is misspelled.
  Object? operator [](String name) {
    assert(json.containsKey(name), 'No setting is called $name');
    return json[name];
  }
}

/// Another record from the core, such as a service or a reply. It may leave
/// fields out, which then count as [or].
extension type const Fields(Json json) {
  bool flag(String name) => json[name] as bool? ?? false;
  int number(String name) => (json[name] as num?)?.toInt() ?? 0;

  String text(String name, [String or = '']) {
    final value = json[name];
    return value is String && value.isNotEmpty ? value : or;
  }
}

/// What the system allows the app to do right now.
extension type const Health(Json json) {
  bool get mac => json['os'] == 'macos';
  bool get windows => json['os'] == 'windows';
  String get version => json['version'] as String? ?? '';
  bool get accessibility => json['permission'] == true;
  bool get microphone => json['microphone'] == 'authorized';
  bool get askedForMicrophone => json['microphone'] != 'not_determined';

  /// Whether shortcuts are working.
  bool get keys => json['keys'] == true;
  String get keyError => json['keyError'] as String? ?? '';
  bool get secureInput => json['secureInput'] == true;
  bool get translocated => json['translocated'] == true;

  /// The name of the app this one replaces, while it is open and answers the
  /// same shortcuts.
  String get previousApp => json['previousApp'] as String? ?? '';

  /// The name of the setting that this version of macOS asks for.
  String get controlSettings =>
      json['controlSettings'] as String? ?? 'accessibility';
}
