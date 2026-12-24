import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../core.dart';
import '../customize/prompts.dart';
import '../desktop.dart';
import '../engines/local_models.dart';
import '../engines/microphone.dart';
import '../engines/services.dart';
import '../permission_rows.dart';
import '../records/dictation.dart';
import '../records/figures.dart';
import '../rows.dart';
import '../shell/page.dart';
import '../shortcut_row.dart';
import '../shortcuts.dart';

/// What the next dictation will use, and what the last ones were.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:health, :totals, :l, :t) = desktop;
    final blocked = health.mac && (!health.accessibility || !health.microphone);
    final characters = (totals['characters'] as num?)?.toInt() ?? 0;
    final seconds = (totals['seconds'] as num?)?.toDouble() ?? 0;
    final recent = [
      for (final row in desktop.recent)
        if (Entry(row).words.trim().isNotEmpty) row,
    ];
    final warnings = [
      if (health.previousApp case final name when name.isNotEmpty)
        t('Quit $name. It answers the same shortcut.', '请退出 $name，它会响应同一个快捷键。'),
      if (!blocked && !health.keys && health.keyError.isNotEmpty)
        health.mac
            ? l('permissions.restartHint')
            : t('Shortcuts are not working: ', '快捷键无法使用：') + health.keyError,
    ];
    return AppPageView(
      AppPage.home,
      sections: [
        SettingSection(
          rows: [
            const _Microphone(),
            const _Speech(),
            if (desktop.prefs.flag('aiEnabled'))
              const _Cleanup(key: ValueKey('cleanup')),
          ],
        ),
        if (blocked)
          PermissionSection(
            key: const ValueKey('permissions'),
            title: t('Offhand needs your permission', '请授予 Offhand 权限'),
          ),
        if (warnings.isNotEmpty || desktop.unsaved.isNotEmpty)
          SettingSection(
            key: const ValueKey('warnings'),
            rows: [
              if (desktop.unsaved.isNotEmpty)
                WarningRow(
                  key: const ValueKey('unsaved'),
                  desktop.unsaved,
                  onDismiss: desktop.dismissUnsaved,
                ),
              for (final warning in warnings)
                WarningRow(key: ValueKey(warning), warning),
            ],
          ),
        if (characters == 0 && !blocked)
          const _FirstTime(key: ValueKey('first')),
        if (characters > 0)
          Column(
            key: const ValueKey('numbers'),
            children: [
              ListHeader(title: l('nav.usage')),
              Figures(
                columns: 4,
                onTap: () => desktop.page.value = AppPage.usage,
                [
                  (
                    'totalChars',
                    NumberFormat.decimalPattern(desktop.locale)
                        .format(characters),
                  ),
                  ('dictationTime', readableTime(desktop, seconds)),
                  (
                    'savedTime',
                    readableTime(desktop, typingSeconds(characters)),
                  ),
                  ('avgSpeed', readableSpeed(desktop, characters, seconds)),
                ],
              ),
            ],
          ),
        if (recent.isNotEmpty)
          SettingSection(
            key: const ValueKey('recent'),
            title: t('Recent', '最近'),
            rows: [
              for (final row in recent)
                _RecentRow(key: ValueKey(row['id']), row: row),
            ],
          ),
      ],
    );
  }
}

class _Microphone extends StatelessWidget {
  const _Microphone();

  @override
  Widget build(BuildContext context) => const MicrophoneRow(testable: false);
}

/// A choice that cannot work yet, and a button to where that is solved.
class _Unready extends StatelessWidget {
  const _Unready(this.page, {required this.title, required this.problem});

  final AppPage page;
  final String title;
  final String problem;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return SettingRow(
      title: title,
      subtitle: problem,
      problem: true,
      trailingInset: blankAfterText,
      trailing: TextButton(
        onPressed: () => desktop.page.value = page,
        child: Text(desktop.t('Set up', '去设置')),
      ),
    );
  }
}

/// Which model or service recognizes speech, on this computer or not.
class _Speech extends StatelessWidget {
  const _Speech();

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :prefs, :localModel, speechService: service) = desktop;
    final local = prefs.text('workMode') == 'local';
    final installed = localModel != null && localModel['installed'] == true;
    final problem = local
        ? (installed ? '' : l('modeStatus.modelNotDownloaded'))
        : service == null
        ? l('modeStatus.noAsrService')
        : desktop.missing(service);
    if (problem.isNotEmpty) {
      return _Unready(AppPage.speech, title: l('nav.speech'), problem: problem);
    }
    return OptionsRow<(String, Object?)>(
      title: l('nav.speech'),
      options: [
        for (final model in desktop.models)
          if (model['installed'] == true)
            (('local', model['id']), modelName(desktop, model)),
        for (final row in desktop.services(ServiceKind.asr))
          if (desktop.missing(row).isEmpty)
            (('cloud_api', row['id']), desktop.titleOf(ServiceKind.asr, row)),
      ],
      value: local
          ? ('local', localModel!['id'])
          : ('cloud_api', service!['id']),
      onChanged: desktop.busy
          ? null
          : (choice) => desktop.save({
              'workMode': choice.$1,
              if (choice.$1 == 'cloud_api')
                ServiceKind.asr.active: choice.$2
              else if (choice.$2 != prefs.text('localAsr.modelId')) ...{
                'localAsr.modelId': choice.$2,
                'localAsr.language': 'auto',
              },
            }),
    );
  }
}

/// How AI edits the next dictation. The title bar has the switch for it.
class _Cleanup extends StatelessWidget {
  const _Cleanup({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l, :t, :prefs, :styles, aiService: service) = desktop;
    if (!desktop.speechCleansUp &&
        (service == null || desktop.missing(service).isNotEmpty)) {
      return _Unready(
        AppPage.ai,
        title: l('titleBar.aiCleanup'),
        problem: service == null
            ? t('No AI service is set up', '还没有设置 AI 服务')
            : desktop.missing(service),
      );
    }
    final style = prefs.text('activePresetId');
    return OptionsRow(
      title: l('titleBar.aiCleanup'),
      options: [for (final style in styles) (style.id, style.name)],
      value: styles.any((each) => each.id == style) ? style : defaultStyle,
      onChanged: (style) => desktop.save({'activePresetId': style}),
    );
  }
}

/// How to start, until the person has done it once.
class _FirstTime extends StatelessWidget {
  const _FirstTime({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final shortcut = desktop.prefs.text('shortcutHandsFree');
    if (shortcut.isEmpty) return const SizedBox.shrink();
    final [before, ...after] = desktop.l('home.newUserHint').split('{key}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: before),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  for (final key in shortcutKeys(desktop, shortcut))
                    KeyCap(key),
                ],
              ),
            ),
            TextSpan(text: after.join()),
          ],
        ),
        textAlign: TextAlign.center,
        style: AppTextStyle.headline.of(context).copyWith(height: 1.7),
      ),
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({super.key, required this.row});

  final Json row;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final entry = Entry(row);
    final time = entry.time;
    String day(DateTime time) => DateFormat('yyyyMMdd').format(time);
    final today = day(time) == day(DateTime.now());
    return DecorationListItem(
      title: Text(entry.words, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(
            (today
                    ? DateFormat.jm(desktop.locale)
                    : DateFormat.MMMd(desktop.locale).add_jm())
                .format(time),
            style: context.listCaptionStyle,
          ),
          CopyButton(() => entry.words),
        ],
      ),
      contentPadding: EdgeInsetsDirectional.only(
        start: context.listInsets.leading,
        end: math.max(
          0,
          context.listInsets.leading - blankAfterButton(context, Glyphs.copy),
        ),
      ),
    );
  }
}
