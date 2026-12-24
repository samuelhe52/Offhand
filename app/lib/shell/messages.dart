import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../desktop.dart';
import '../glyphs.dart';

/// Shows what has no place on the page, in a capsule at the foot of the
/// window. An error stays until it is closed or another message comes.
class Messages extends StatefulWidget {
  const Messages({super.key, required this.child});

  final Widget child;

  @override
  State<Messages> createState() => _MessagesState();
}

class _MessagesState extends State<Messages>
    with SingleTickerProviderStateMixin {
  static const _shownFor = Duration(seconds: 4);

  /// There is something to click.
  static const _offeredFor = Duration(seconds: 8);

  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 160),
  );
  late final _shown = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeIn,
  );
  StreamSubscription<Notice>? _notices;
  Timer? _timer;
  Notice? _notice;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _notices ??= Desktop.of(context).notices.listen(_show);
  }

  void _show(Notice notice) {
    if (!mounted) return;
    _timer?.cancel();
    _timer = notice.failed
        ? null
        : Timer(notice.action == null ? _shownFor : _offeredFor, _hide);
    setState(() => _notice = notice);
    context.disableAnimations ? _controller.value = 1 : _controller.forward();
  }

  void _hide() {
    _timer?.cancel();
    if (!mounted) return;
    context.disableAnimations ? _controller.value = 0 : _controller.reverse();
  }

  @override
  void dispose() {
    unawaited(_notices?.cancel());
    _timer?.cancel();
    _shown.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      Positioned(
        left: 24,
        right: 24,
        bottom: 24,
        child: AnimatedBuilder(
          animation: _shown,
          builder: (context, child) => _controller.isDismissed
              ? const SizedBox.shrink()
              : Opacity(
                  opacity: _shown.value,
                  child: Transform.translate(
                    offset: Offset(0, 12 * (1 - _shown.value)),
                    child: child,
                  ),
                ),
          child: Center(
            heightFactor: 1,
            child: _notice == null
                ? null
                : _Capsule(notice: _notice!, onClose: _hide),
          ),
        ),
      ),
    ],
  );
}

class _Capsule extends StatelessWidget {
  const _Capsule({required this.notice, required this.onClose});

  final Notice notice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.inverseSurface,
            shape: AppShape.all(22),
            shadows: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              4,
              notice.failed || notice.action != null ? 4 : 16,
              4,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  GlyphIcon(
                    notice.failed ? AppGlyphs.error : AppGlyphs.checkCircle,
                    size: 20,
                    color: colors.onInverseSurface,
                  ),
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        notice.text,
                        style: AppTextStyle.subheadline
                            .of(context)
                            .copyWith(color: colors.onInverseSurface),
                      ),
                    ),
                  ),
                  if (notice.action case final action?)
                    TextButton(
                      onPressed: () {
                        notice.onAction?.call();
                        onClose();
                      },
                      style: ButtonStyle.from(
                        foregroundColor: colors.inversePrimary,
                      ),
                      child: Text(action),
                    ),
                  if (notice.failed)
                    Semantics(
                      label: Desktop.of(context).l('common.close'),
                      child: IconButton(
                        onPressed: onClose,
                        icon: GlyphIcon(
                          Glyphs.close,
                          size: 18,
                          color: colors.onInverseSurface,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
