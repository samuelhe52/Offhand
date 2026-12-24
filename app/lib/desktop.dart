import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'core.dart';

/// The app's state: settings, permissions, devices and recent dictations.
/// Pages read it with [Desktop.of] and rebuild when it changes.
class Desktop extends ChangeNotifier {
  Desktop(this.core) {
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
  Json totals = const {};
  List<Json> recent = const [];
  List<Json> mics = const [];

  /// A dictation could not be saved. It stays until the person has read it,
  /// because most dictations happen while the window is closed.
  String unsaved = '';

  /// The latest frame of the recording panel. It changes many times a second,
  /// so it has its own listeners; [busy] tells everyone else.
  final session = ValueNotifier<Json>(const {});
  bool busy = false;

  final _notices = StreamController<Notice>.broadcast();
  Stream<Notice> get notices => _notices.stream;

  bool chinese = false;
  Map<String, String> _strings = const {};

  /// A text from `ui/strings`, with its `{placeholders}` filled in.
  String l(String key, [Map<String, Object> values = const {}]) {
    final text = _strings[key] ?? key;
    return values.isEmpty
        ? text
        : text.replaceAllMapped(
            RegExp('{([^{}]+)}'),
            (match) => '${values[match[1]] ?? match[0]}',
          );
  }

  bool has(String key) => _strings.containsKey(key);

  String t(String english, String inChinese) => chinese ? inChinese : english;

  void error(Object error) => _notices.add(Notice('$error', failed: true));
  void inform(String text) => _notices.add(Notice(text));

  Future<void> load() async {
    _translate();
    problem = '';
    try {
      await Future.wait([
        readPrefs(),
        refreshHealth(),
        refreshHistory(),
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
      if (!health.keys || health.previousApp) unawaited(reconnect());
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
        unawaited(refreshHistory().catchError(error));
      case 'storage-error':
        unsaved = '${event.payload}';
        error(unsaved);
        notifyListeners();
    }
  }

  void _session(Json view) {
    session.value = view;
    final next = const {
      'preparing',
      'recording',
      'processing',
      'grace',
      'inserting',
    }.contains(view['phase']);
    if (next != busy) {
      busy = next;
      notifyListeners();
    }
  }

  Future<void> readPrefs() async =>
      _adopt(await core.call('preferences') as Json);

  void _adopt(Json next) {
    final language = prefs.text('ui.language');
    prefs = Prefs(next);
    if (prefs.text('ui.language') != language) _translate();
    notifyListeners();
  }

  void dismissUnsaved() {
    unsaved = '';
    notifyListeners();
  }

  /// Saves the changed settings. False when they were refused, which the
  /// person has then been told.
  Future<bool> save(Json patch) async {
    try {
      _adopt(await core.call('configure', {'patch': patch}) as Json);
      return true;
    } catch (failure) {
      error(failure);
      return false;
    }
  }

  Future<void> refreshHealth({bool reconnect = false}) async {
    final reply = await core.call('health', {
      'prompt': false,
      'reconnect': reconnect,
    });
    if (mapEquals(health.json, reply! as Json)) return;
    health = Health(reply as Json);
    notifyListeners();
  }

  /// Checks permissions again, and starts the shortcuts once they are allowed.
  Future<void> reconnect() async {
    try {
      await refreshHealth(reconnect: !health.keys);
    } catch (failure) {
      error(failure);
    }
  }

  /// The window is in front again. Permissions and the login item may have
  /// changed in System Settings.
  Future<void> returned() async {
    await reconnect();
    try {
      await readPrefs();
    } catch (failure) {
      error(failure);
    }
  }

  Future<void> refreshHistory() async {
    final [rows, sums] = await Future.wait([
      core.call('query_history', {'limit': 5, 'offset': 0}),
      core.call('statistics'),
    ]);
    recent = (rows! as List).cast<Json>();
    totals = sums! as Json;
    notifyListeners();
  }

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

  Future<void> copy(String text) async {
    try {
      await core.call('copy_text', {'text': text});
      inform(t('Copied', '已复制'));
    } catch (failure) {
      error(failure);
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
    unawaited(_events.cancel());
    unawaited(_notices.close());
    session.dispose();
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
  const Notice(this.text, {this.failed = false});

  final String text;
  final bool failed;
}

/// The saved settings, by the names in `crates/app/src/preferences.rs`.
extension type const Prefs(Json json) {
  bool flag(String key, {bool or = false}) => json[key] as bool? ?? or;

  String text(String key, [String or = '']) {
    final value = json[key];
    return value is String && value.isNotEmpty ? value : or;
  }

  int number(String key, int or) => (json[key] as num?)?.toInt() ?? or;
}

/// What macOS allows the app to do right now.
extension type const Health(Json json) {
  bool get mac => json['os'] == 'macos';
  String get version => json['version'] as String? ?? '';
  bool get accessibility => json['permission'] == true;
  bool get microphone => json['microphone'] == 'authorized';
  bool get askedForMicrophone => json['microphone'] != 'not_determined';

  /// Whether shortcuts are working.
  bool get keys => json['keys'] == true;
  String get keyError => json['keyError'] as String? ?? '';
  bool get secureInput => json['secureInput'] == true;
  bool get translocated => json['translocated'] == true;

  /// The app this one replaces is open and answers the same shortcuts.
  bool get previousApp => json['previousApp'] == true;

  /// The name of the setting that this version of macOS asks for.
  String get controlSettings =>
      json['controlSettings'] as String? ?? 'accessibility';
}
