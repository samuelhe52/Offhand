import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../rows.dart';

/// The microphones to choose from, and whether the chosen one is missing.
({List<(String, String)> options, bool gone}) microphones(Desktop desktop) {
  final Desktop(:prefs, :mics, :l) = desktop;
  final chosen = prefs.text('selectedMic');
  final system = mics.where((mic) => mic['default'] == true).firstOrNull;
  final gone = chosen.isNotEmpty && !mics.any((mic) => mic['id'] == chosen);
  return (
    gone: gone,
    options: [
      (
        '',
        system == null
            ? l('mic.systemDefault')
            : l('mic.systemDefaultWith', {'device': system['name']!}),
      ),
      if (gone) (chosen, l('mic.unavailable')),
      for (final mic in mics)
        (
          mic['id']! as String,
          mic['name'] == ''
              ? l('mic.unnamed', {
                  'id': '${mic['id']}'.padRight(8).substring(0, 8),
                })
              : '${mic['name']}',
        ),
    ],
  );
}

/// Chooses the microphone, and shows how loud it hears the person.
class MicrophoneRow extends StatefulWidget {
  const MicrophoneRow({super.key});

  @override
  State<MicrophoneRow> createState() => _MicrophoneRowState();
}

class _MicrophoneRowState extends State<MicrophoneRow> {
  bool _testing = false;
  double? _peak;
  String _problem = '';

  Future<void> _test(Desktop desktop) async {
    if (_testing || desktop.busy) return;
    setState(() {
      _testing = true;
      _peak = null;
      _problem = '';
    });
    try {
      final peak = await desktop.core.call('test_microphone') as num;
      _peak = peak.toDouble();
    } catch (failure) {
      _problem = '$failure';
    }
    if (mounted) setState(() => _testing = false);
    // The test may have asked for the permission.
    await desktop.refreshHealth().catchError(desktop.error);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:prefs, :l, :t) = desktop;
    final chosen = prefs.text('selectedMic');
    final (:options, :gone) = microphones(desktop);
    final peak = _peak;
    return OptionsRow(
      title: l('mic.select'),
      problem: _problem.isNotEmpty || gone || peak != null && peak < 0.02,
      subtitle: _problem.isNotEmpty
          ? _problem
          : _testing
          ? t('Say something…', '请说句话…')
          : peak != null
          ? peak < 0.02
                ? t('It heard nothing', '没有听到声音')
                : t('It hears you', '能听到你的声音')
          : gone
          ? l('mic.unavailable')
          : null,
      before: TextButton(
        // A new button when it turns off, because a press may not turn
        // off its own.
        key: ValueKey(_testing),
        onPressed: _testing || desktop.busy ? null : () => _test(desktop),
        child: _testing
            ? const ActivityIndicator(size: 16)
            : Text(l('common.test')),
      ),
      options: options,
      value: chosen,
      onChanged: _testing
          ? null
          : (mic) {
              setState(() {
                _peak = null;
                _problem = '';
              });
              desktop.save({'selectedMic': mic});
            },
    );
  }
}
