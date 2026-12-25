import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'app_page.dart';
import 'desktop.dart';
import 'glyphs.dart';

/// Gives every child a key, by its order unless it has one. A child that comes
/// and goes needs a key of its own, or the ones after it would trade places.
List<Widget> _keyed(List<Widget> children) {
  var index = 0;
  return [
    for (final child in children)
      child.key != null
          ? child
          : KeyedSubtree(key: ValueKey(index++), child: child),
  ];
}

/// Sections that grow in and shrink away while the rest makes room.
class AnimatedSections extends StatelessWidget {
  const AnimatedSections({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      AnimatedEntries(children: _keyed(children));
}

/// The ListHeader of prism_ui 0.2.0 stretches its actions into the space above
/// and below the title. In its trailing slot, their hover stays round and
/// centered on the glyph.
Widget sectionHeader(
  BuildContext context, {
  required String title,
  String? caption,
  required List<IconButtonData> actions,
}) {
  if (actions.isEmpty) return ListHeader(title: title, caption: caption);

  const size = IconButton.minimumSize;
  const glyph = 22.0;
  final padding = listHeaderPaddingOf(context);
  final inset =
      (size - glyph) / 2 + blankAfter(actions.last.glyph, size: glyph);
  return ListHeader(
    title: title,
    caption: caption,
    padding: padding.copyWith(right: padding.right - inset),
    trailing: ButtonTheme(
      data: ButtonThemeData(
        icon: ButtonStyle.from(
          foregroundColor: context.colorScheme.primary,
          iconSize: glyph,
          shape: AppShape.circle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: appBarActionSpace,
        children: [
          for (final action in actions)
            SizedBox.square(
              dimension: size,
              child: AppBarActionButton(data: action),
            ),
        ],
      ),
    ),
  );
}

/// A titled group of rows. The rows that come and go have a key, and do so
/// with motion. Each row draws its own shape, so without the card behind them
/// the window shows through as faint lines where two rows meet.
class SettingSection extends StatelessWidget {
  const SettingSection({
    super.key,
    this.title,
    this.header,
    this.actions = const [],
    this.footer,
    required this.rows,
  });

  final String? title;

  /// Instead of a [title].
  final Widget? header;

  /// Buttons at the end of the title.
  final List<IconButtonData> actions;
  final String? footer;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (header case final header?)
        header
      else if (title case final title?)
        sectionHeader(context, title: title, actions: actions)
      else
        const ListSectionGap(),
      DecoratedBox(
        decoration: ShapeDecoration(
          color: context.raisedSurfaceLevel.colorOf(context.colorScheme),
          shape: AppShape.all(AppCorner.listGroup),
        ),
        child: AnimatedEntries(grouped: true, children: _keyed(rows)),
      ),
      if (footer case final footer? when footer.isNotEmpty)
        ListFooter(text: footer, last: true),
    ],
  );
}

/// Turns [child] half around, as the arrow of what opens and closes.
class Turning extends StatelessWidget {
  const Turning({super.key, required this.turned, required this.child});

  final bool turned;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: turned ? 0.5 : 0,
    duration: context.motionDuration(const Duration(milliseconds: 220)),
    curve: Curves.easeOutCubic,
    child: child,
  );
}

/// For an [AnimatedSwitcher] whose child can come back while it still fades
/// out. Two with one key would be an error, so only the latest is drawn.
AnimatedSwitcherLayoutBuilder swapsAt(AlignmentGeometry alignment) =>
    (current, previous) {
      final drawn = {current?.key};
      final leaving = [
        for (final child in previous.reversed)
          if (drawn.add(child.key)) child,
      ];
      return Stack(
        alignment: alignment,
        children: [...leaving.reversed, ?current],
      );
    };

/// Grows and shrinks with its [child]. An [AnimatedSize] fails when it is to
/// take no time, so with less motion there is none.
class Growing extends StatefulWidget {
  const Growing({
    super.key,
    this.alignment = Alignment.topCenter,
    required this.child,
  });

  final AlignmentGeometry alignment;
  final Widget child;

  @override
  State<Growing> createState() => _GrowingState();
}

class _GrowingState extends State<Growing> {
  /// Keeps what is inside when the system's choice changes.
  final _child = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _child, child: widget.child);
    return context.disableAnimations
        ? child
        : AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: widget.alignment,
            child: child,
          );
  }
}

/// Fades from one text to the next in place.
class SwapText extends StatelessWidget {
  const SwapText(this.text, {super.key, this.style, this.maxLines});

  final String text;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: context.motionDuration(const Duration(milliseconds: 160)),
    layoutBuilder: swapsAt(AlignmentDirectional.topStart),
    child: Text(
      text,
      key: ValueKey(text),
      style: style,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
    ),
  );
}

/// The empty space between what [glyph] draws and the end of its box. Rows
/// place an icon by what it draws, so that everything at their end lines up.
double blankAfter(Glyph glyph, {double size = _iconSize}) {
  final end = glyph.shapes
      .map((shape) => shape.path.getBounds().right)
      .reduce(math.max);
  return (Glyph.size - end - Glyph.strokeWidth / 2) * size / Glyph.size;
}

/// How large the theme draws an icon in a row.
const _iconSize = 20.0;

/// The same for an [IconButton] with [glyph].
double blankAfterButton(BuildContext context, Glyph glyph) =>
    IconButton.edgeInsetOf(context, glyphSize: _iconSize) + blankAfter(glyph);

/// The same for a [TextButton].
const blankAfterText = 12.0;

/// Marks the row that is in use, in the column where other rows have an icon.
class RowCheck extends StatelessWidget implements ListLeadingSpace {
  const RowCheck({super.key, required this.shown});

  final bool shown;

  @override
  ListLeadingFit leadingFitIn(BuildContext context) =>
      listLeadingFitOf(const GlyphIcon(Glyphs.check), context);

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: shown ? 1 : 0,
    duration: context.motionDuration(const Duration(milliseconds: 180)),
    child: GlyphIcon(Glyphs.check, color: context.colorScheme.primary),
  );
}

/// One setting or thing. Below its title stands what it is set to or how it
/// is, never what the title already says.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    this.glyph,
    this.leading,
    required this.title,
    this.hint = '',
    this.subtitle,
    this.subtitleLines,
    this.problem = false,
    this.end,
    this.turned,
    this.trailing,
    this.trailingInset = 0,
    this.roomy = false,
    this.selected,
    this.onTap,
  }) : assert(end == null || trailing == null);

  /// Only for rows that lead somewhere else.
  final Glyph? glyph;
  final Widget? leading;
  final String title;

  /// What the title cannot say by itself, shown when the pointer rests on it.
  final String hint;
  final String? subtitle;
  final int? subtitleLines;

  /// [subtitle] says what is wrong.
  final bool problem;

  /// An icon at the end that says what a click does.
  final Glyph? end;

  /// For a row that opens and closes something: whether [end] is upside down.
  final bool? turned;
  final Widget? trailing;

  /// The empty space the control already has around what it draws.
  final double trailingInset;

  /// For a control that would otherwise touch the lines around the row.
  final bool roomy;
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final insets = context.listInsets;
    final subtitle = this.subtitle;
    final end = this.end;
    final trailing = end == null
        ? this.trailing
        : turned == null
        ? GlyphIcon(end)
        : Turning(turned: turned!, child: GlyphIcon(end));
    final blank = end == null ? trailingInset : blankAfter(end);
    return DecorationListItem(
      leading: leading ?? (glyph == null ? null : GlyphIcon(glyph!)),
      title: hint.isEmpty
          ? Text(title)
          : Row(
              spacing: 6,
              children: [
                Flexible(child: Text(title)),
                Hint(hint),
              ],
            ),
      subtitle: subtitle == null || subtitle.isEmpty
          ? null
          : SwapText(
              subtitle,
              maxLines: subtitleLines,
              style: problem
                  ? TextStyle(color: context.colorScheme.onWarningContainer)
                  : null,
            ),
      trailing: trailing,
      isSelected: selected,
      minHeight: roomy ? 54 : null,
      contentPadding: EdgeInsetsDirectional.only(
        start: insets.leading,
        end: trailing == null
            ? insets.leading
            : math.max(0, insets.leading - blank),
      ),
      onPressed: onTap,
    );
  }
}

/// A small mark that explains the title before it.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Note(
    text,
    child: GlyphIcon(
      AppGlyphs.info,
      size: 17,
      color: context.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
    ),
  );
}

/// Shows [text] while the pointer rests on [child], or after a click. Unlike
/// the kit's tooltip it can hold a few sentences.
class Note extends StatelessWidget {
  const Note(this.text, {super.key, required this.child});

  final String text;
  final Widget child;

  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return RawTooltip(
      semanticsTooltip: text,
      triggerMode: TooltipTriggerMode.tap,
      hoverDelay: const Duration(milliseconds: 120),
      tooltipBuilder: (context, animation) => FadeTransition(
        opacity: animation,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.inverseSurface,
              shape: AppShape.all(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: BoldText(
                text,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: colors.onInverseSurface),
              ),
            ),
          ),
        ),
      ),
      positionDelegate: (place) => positionDependentBox(
        size: place.overlaySize,
        childSize: place.tooltipSize,
        target: place.target,
        verticalOffset: place.targetSize.height / 2 + _gap,
        preferBelow: false,
      ),
      ignorePointer: true,
      child: child,
    );
  }
}

/// Opens another page of the app.
class PageRow extends StatelessWidget {
  const PageRow(
    this.page, {
    super.key,
    this.title,
    this.subtitle,
    this.problem = false,
  });

  final AppPage page;
  final String? title;
  final String? subtitle;
  final bool problem;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return SettingRow(
      glyph: page.glyph,
      title: title ?? desktop.l(page.title),
      subtitle: subtitle,
      problem: problem,
      end: Glyphs.chevronForward,
      onTap: () => desktop.open(page),
    );
  }
}

/// Copies [text], and says so by turning into a check mark.
class CopyButton extends StatefulWidget {
  const CopyButton(this.text, {super.key, this.tooltip, this.style});

  final String Function() text;
  final String? tooltip;
  final ButtonStyle? style;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  Timer? _done;

  @override
  void dispose() {
    _done?.cancel();
    super.dispose();
  }

  Future<void> _copy(Desktop desktop) async {
    if (!await desktop.copy(widget.text()) || !mounted) return;
    _done?.cancel();
    setState(() {
      _done = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _done = null);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final done = _done != null;
    return IconButton(
      style: widget.style,
      tooltip: done
          ? desktop.t('Copied', '已复制')
          : widget.tooltip ?? desktop.l('record.copy'),
      onPressed: () => _copy(desktop),
      icon: AnimatedSwitcher(
        duration: context.motionDuration(const Duration(milliseconds: 180)),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation.drive(_visible),
          child: ScaleTransition(scale: animation, child: child),
        ),
        child: GlyphIcon(
          done ? Glyphs.check : Glyphs.copy,
          key: ValueKey(done),
          color: done ? context.colorScheme.onSuccessContainer : null,
        ),
      ),
    );
  }

  /// The curve above goes past 1, which an opacity cannot.
  static final _visible = Animatable<double>.fromCallback(
    (value) => value.clamp(0, 1),
  );
}

/// A click anywhere on the row flips the switch.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.title,
    this.hint = '',
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String hint;
  final String? subtitle;
  final bool value;

  /// Null while something else has to be turned on first.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return SettingRow(
      title: title,
      hint: hint,
      subtitle: subtitle,
      trailingInset: Switch.edgeInset,
      trailing: Switch(
        value: value,
        semanticLabel: title,
        onChanged: onChanged,
      ),
      onTap: onChanged == null ? null : () => onChanged(!value),
    );
  }
}

/// A switch for one saved setting.
class PrefToggle extends StatelessWidget {
  const PrefToggle(
    this.name, {
    super.key,
    required this.title,
    this.hint = '',
    this.subtitle,
  });

  final String name;
  final String title;
  final String hint;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    return ToggleRow(
      title: title,
      hint: hint,
      subtitle: subtitle,
      value: desktop.prefs.flag(name),
      onChanged: (on) => desktop.save({name: on}),
    );
  }
}

/// A switch for something that only AI cleanup does. While that is off, it says
/// so.
class NeedsCleanup extends StatelessWidget {
  const NeedsCleanup(this.name, {super.key, required this.title});

  final String name;
  final String title;

  @override
  Widget build(BuildContext context) {
    final Desktop(:prefs, :t) = Desktop.of(context);
    return PrefToggle(
      name,
      title: title,
      subtitle: prefs.flag(name) && !prefs.flag('aiEnabled')
          ? t('Waits for AI cleanup, which is off', 'AI 整理已关闭，暂不生效')
          : null,
    );
  }
}

/// The choices, with [value] ticked. A click on that one only closes the menu.
/// Taken as a change, it could reset the form around it.
PopupMenu optionsMenu<T>(
  List<(T, String)> options,
  T value,
  ValueChanged<T>? onChanged,
) => PopupMenu(
  items: [
    for (final (option, label) in options)
      PopupMenuItem(
        label: label,
        checked: option == value,
        onPressed: () {
          if (option != value) onChanged?.call(option);
        },
      ),
  ],
);

/// Shows `**text**` in bold.
class BoldText extends StatelessWidget {
  const BoldText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, part) in text.split('**').indexed)
          TextSpan(
            text: part,
            style: index.isOdd ? AppTextStyle.emphasis : null,
          ),
      ],
    ),
    style: style,
  );
}

/// A line of a card: what is chosen, and a menu to change it.
class MenuField<T> extends StatelessWidget {
  const MenuField({
    super.key,
    required this.title,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  static const _space = 8.0;
  static const _arrows = 16.0;

  final String title;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(title, style: context.listCaptionStyle)),
      // Its arrows end where everything else in the card does.
      Transform.translate(
        offset: Offset(_space + blankAfter(Glyphs.picker, size: _arrows), 0),
        child: PopupAnchor(
          bare: true,
          targetBuilder: (open) => TextButton(
            onPressed: open,
            style: ButtonStyle.from(
              foregroundColor: context.colorScheme.onSurfaceVariant,
              textStyle: AppTextStyle.footnote.of(context),
              padding: const EdgeInsets.symmetric(horizontal: _space),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                PopupValueText(
                  options.where((option) => option.$1 == value).first.$2,
                ),
                const GlyphIcon(Glyphs.picker, size: _arrows),
              ],
            ),
          ),
          popupBuilder: (_) => optionsMenu(options, value, onChanged),
        ),
      ),
    ],
  );
}

/// A click anywhere on the row opens a menu of the choices.
class OptionsRow<T> extends StatelessWidget {
  static const _pickerSize = 18.0;

  const OptionsRow({
    super.key,
    this.glyph,
    required this.title,
    this.hint = '',
    this.subtitle,
    this.problem = false,
    this.before,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final Glyph? glyph;
  final String title;
  final String hint;
  final String? subtitle;
  final bool problem;

  /// Another control, in front of the menu.
  final Widget? before;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    PopupOpen? openMenu;
    final onChanged = this.onChanged;
    final menu = PopupAnchor(
      bare: true,
      targetBuilder: (open) {
        openMenu = open;
        return TextButton(
          onPressed: onChanged == null ? null : open,
          style: ButtonStyle.from(
            foregroundColor: context.colorScheme.onSurfaceVariant,
            textStyle: context.listTitleStyle,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Flexible(
                child: PopupValueText(
                  options
                          .where((option) => option.$1 == value)
                          .firstOrNull
                          ?.$2 ??
                      '',
                  alignment: AlignmentDirectional.centerEnd,
                ),
              ),
              const GlyphIcon(Glyphs.picker, size: _pickerSize),
            ],
          ),
        );
      },
      popupBuilder: (_) => optionsMenu(options, value, onChanged),
    );
    return SettingRow(
      glyph: glyph,
      title: title,
      hint: hint,
      subtitle: subtitle,
      problem: problem,
      trailingInset: 8 + blankAfter(Glyphs.picker, size: _pickerSize),
      onTap: onChanged == null ? null : () => openMenu?.call(),
      trailing: before == null
          ? menu
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                before!,
                Flexible(child: menu),
              ],
            ),
    );
  }
}

/// A few choices side by side. A row measures its trailing widget, so the
/// control needs a fixed width.
class SegmentsRow<T> extends StatelessWidget {
  const SegmentsRow({
    super.key,
    required this.title,
    required this.width,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.blocked = '',
  });

  final String title;
  final double width;
  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;

  /// Why nothing else can be chosen right now, or nothing.
  final String blocked;

  @override
  Widget build(BuildContext context) => SettingRow(
    title: title,
    subtitle: blocked,
    roomy: true,
    trailing: SizedBox(
      width: width,
      child: AnimatedOpacity(
        duration: context.motionDuration(const Duration(milliseconds: 180)),
        opacity: blocked.isEmpty ? 1 : 0.45,
        child: IgnorePointer(
          ignoring: blocked.isNotEmpty,
          child: SegmentedControl<T>(
            segments: segments,
            value: value,
            onChanged: (value) {
              if (blocked.isEmpty) onChanged(value);
            },
          ),
        ),
      ),
    ),
  );
}

/// What people type or press into within a row: a field, a shortcut.
Color insetColor(BuildContext context) =>
    context.colorScheme.onSurface.withValues(alpha: 0.05);

/// Something the person has to know or do before the page works.
class WarningRow extends StatelessWidget {
  const WarningRow(this.text, {super.key, this.action, this.onDismiss});

  final String text;

  /// The button that solves it.
  final Widget? action;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    leading: GlyphIcon(
      AppGlyphs.error,
      color: context.colorScheme.onWarningContainer,
    ),
    title: Text(
      text,
      style: AppTextStyle.subheadline
          .of(context)
          .copyWith(color: context.colorScheme.onWarningContainer),
    ),
    trailing:
        action ??
        (onDismiss == null
            ? null
            : IconButton(
                tooltip: Desktop.of(context).l('common.close'),
                onPressed: onDismiss,
                icon: const GlyphIcon(Glyphs.close),
              )),
  );
}

/// More about the row above it, in small print.
class ExplanationRow extends StatelessWidget {
  const ExplanationRow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => DecorationListItem(
    title: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SelectableText(
        text,
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    ),
  );
}
