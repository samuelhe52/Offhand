import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'desktop.dart';
import 'glyphs.dart';
import 'rows.dart';

/// Accessibility and Microphone, with a button for each that is missing.
class PermissionSection extends StatefulWidget {
  const PermissionSection({super.key, required this.title});

  final String title;

  @override
  State<PermissionSection> createState() => _PermissionSectionState();
}

class _PermissionSectionState extends State<PermissionSection> {
  String _pending = '';

  Future<void> _grant(Desktop desktop, String kind) async {
    setState(() => _pending = kind);
    try {
      await desktop.core.call('grant', {'kind': kind});
      await desktop.refreshHealth(reconnect: true);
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
        for (final (kind, glyph, name, granted) in [
          (
            'accessibility',
            AppGlyphs.account,
            health.controlSettings,
            health.accessibility,
          ),
          ('microphone', AppGlyphs.mic, 'microphone', health.microphone),
        ])
          SettingRow(
            glyph: glyph,
            title: l('permissions.$name.title'),
            subtitle: l('permissions.$name.desc'),
            trailing: granted
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      GlyphIcon(
                        AppGlyphs.checkCircle,
                        size: 18,
                        color: context.colorScheme.onSuccessContainer,
                      ),
                      Text(
                        l('permissions.granted'),
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              color: context.colorScheme.onSuccessContainer,
                            ),
                      ),
                    ],
                  )
                : FilledButton(
                    onPressed: _pending.isEmpty
                        ? () => _grant(desktop, kind)
                        : null,
                    child: Text(
                      l(
                        _pending == kind
                            ? 'common.checking'
                            : kind == 'microphone' && !health.askedForMicrophone
                            ? 'permissions.allowMicrophone'
                            : 'permissions.openSettings',
                      ),
                    ),
                  ),
          ),
        if (health.translocated) WarningRow(l('permissions.translocated')),
        if (health.secureInput)
          WarningRow(l('permissions.secureInput'))
        else if (health.accessibility && !health.keys)
          WarningRow(l('permissions.restartHint')),
      ],
    );
  }
}
