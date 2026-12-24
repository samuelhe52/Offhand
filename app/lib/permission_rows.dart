import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';
import 'glyphs.dart';
import 'rows.dart';

/// Accessibility and Microphone, with a button for each that is missing.
class PermissionSection extends StatefulWidget {
  const PermissionSection({super.key, this.title});

  final String? title;

  @override
  State<PermissionSection> createState() => _PermissionSectionState();
}

class _PermissionSectionState extends State<PermissionSection> {
  String _pending = '';

  Future<void> _grant(Desktop desktop, String kind) async {
    setState(() => _pending = kind);
    try {
      await desktop.core.call('grant', {'kind': kind});
      await desktop.refreshHealth();
      if (kind == 'microphone') await desktop.devices();
    } catch (failure) {
      desktop.error(failure);
    } finally {
      if (mounted) setState(() => _pending = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:health, :l) = desktop;
    return SettingSection(
      title: widget.title,
      rows: [
        for (final (kind, name, granted) in [
          ('accessibility', health.controlSettings, health.accessibility),
          ('microphone', 'microphone', health.microphone),
        ])
          SettingRow(
            title: l('permissions.$name.title'),
            subtitle: granted ? null : l('permissions.$name.desc'),
            trailing: AnimatedSwitcher(
              duration: context.motionDuration(
                const Duration(milliseconds: 200),
              ),
              layoutBuilder: swapsAt(Alignment.center),
              child: granted
                  ? const _Granted()
                  : FilledButton(
                      // A new button, because a press may not turn off its own.
                      key: ValueKey(_pending == kind),
                      onPressed: _pending.isEmpty
                          ? () => _grant(desktop, kind)
                          : null,
                      child: Text(
                        l(
                          _pending == kind
                              ? 'common.checking'
                              : kind == 'microphone' &&
                                    !health.askedForMicrophone
                              ? 'permissions.allowMicrophone'
                              : 'permissions.openSettings',
                        ),
                      ),
                    ),
            ),
          ),
        if (health.translocated)
          WarningRow(
            key: const ValueKey('translocated'),
            l('permissions.translocated'),
          ),
        if (health.secureInput)
          WarningRow(
            key: const ValueKey('secureInput'),
            l('permissions.secureInput'),
          )
        else if (health.accessibility && !health.keys)
          WarningRow(
            key: const ValueKey('restart'),
            l('permissions.restartHint'),
          ),
      ],
    );
  }
}

class _Granted extends StatelessWidget {
  const _Granted();

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSuccessContainer;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        GlyphIcon(AppGlyphs.checkCircle, size: 18, color: color),
        Text(
          Desktop.of(context).l('permissions.granted'),
          style: AppTextStyle.footnote.of(context).copyWith(color: color),
        ),
      ],
    );
  }
}
