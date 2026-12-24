import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../player.dart';

/// Plays the recording of one dictation at a time.
class Playback extends ChangeNotifier {
  Playback() {
    _ended = Player.ended.listen((_) {
      if (!playing) return;
      _hold();
      seek(0);
    });
  }

  late final StreamSubscription<void> _ended;
  Timer? _polling;

  /// Grows with every start and stop, so that a late answer changes nothing.
  int _request = 0;
  int _asked = 0;

  /// The dictation that is open in the player, or none.
  String id = '';
  bool loading = false;
  bool playing = false;

  /// Its length in seconds, or null until it is loaded.
  double? length;
  double rate = 1;
  String error = '';

  /// Seconds from the start. It has its own listeners because it changes a few
  /// times a second.
  final position = ValueNotifier(0.0);

  Future<void> toggle(String dictation, Desktop desktop) async {
    if (dictation != id) {
      stop();
      id = dictation;
    }
    if (loading) return;
    if (playing) {
      _hold();
      return Player.pause();
    }
    final request = ++_request;
    loading = true;
    error = '';
    notifyListeners();
    String? failure;
    try {
      if (length == null) {
        final loaded = await Player.load(dictation);
        if (request != _request) return;
        length = loaded;
      }
      if (length == null || !await Player.play()) {
        failure = desktop.l('record.audioMissing');
      }
    } on PlatformException catch (problem) {
      failure = problem.message ?? problem.code;
    }
    if (request != _request) return;
    loading = false;
    if (failure == null) {
      playing = true;
      _polling = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => _ask(),
      );
    } else {
      length = null;
      error = desktop.l('debug.playbackFailed', {'message': failure});
    }
    notifyListeners();
  }

  Future<void> _ask() async {
    final asked = ++_asked;
    final seconds = await Player.position();
    if (asked == _asked && playing) position.value = seconds;
  }

  void _hold() {
    _polling?.cancel();
    playing = false;
    notifyListeners();
  }

  void seek(double seconds) {
    // An answer already on its way is from before the jump.
    _asked++;
    position.value = seconds;
    unawaited(Player.seek(seconds));
  }

  void speed(double rate) {
    this.rate = rate;
    notifyListeners();
    unawaited(Player.rate(rate));
  }

  void stop() {
    if (id.isEmpty) return;
    _request++;
    unawaited(Player.stop());
    id = error = '';
    loading = false;
    length = null;
    rate = 1;
    position.value = 0;
    _hold();
  }

  @override
  void dispose() {
    stop();
    unawaited(_ended.cancel());
    position.dispose();
    super.dispose();
  }
}

String _clock(double seconds) {
  final whole = seconds.floor();
  return '${whole ~/ 60}:${'${whole % 60}'.padLeft(2, '0')}';
}

/// Where the recording is, with a slider to move in it, and how fast it plays.
class PlaybackBar extends StatelessWidget {
  const PlaybackBar({super.key, required this.player, required this.length});

  static const _rates = [0.75, 1.0, 1.5, 2.0, 2.5];

  final Playback player;
  final double length;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    String name(double rate) =>
        '${rate == rate.roundToDouble() ? rate.round() : rate}×';
    return ValueListenableBuilder(
      valueListenable: player.position,
      builder: (context, position, speeds) => Row(
        spacing: 12,
        children: [
          Text(
            '${_clock(position)} / ${_clock(length)}',
            style: context.listCaptionStyle.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Expanded(
            child: Semantics(
              label: desktop.t('Recording position', '播放进度'),
              child: Slider(
                value: position.clamp(0, length),
                max: length,
                onChanged: player.seek,
              ),
            ),
          ),
          speeds!,
        ],
      ),
      child: PopupAnchor(
        targetBuilder: (open) => Tooltip(
          message: desktop.t('Playback speed', '播放速度'),
          child: TextButton(onPressed: open, child: Text(name(player.rate))),
        ),
        popupBuilder: (_) => PopupMenu(
          items: [
            for (final rate in _rates)
              PopupMenuItem(
                label: name(rate),
                checked: rate == player.rate,
                onPressed: () => player.speed(rate),
              ),
          ],
        ),
      ),
    );
  }
}
