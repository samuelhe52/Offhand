import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../app_page.dart';
import '../desktop.dart';

/// The places of the app, with Settings by itself at the foot.
class Sidebar extends StatefulWidget {
  const Sidebar({
    super.key,
    required this.current,
    required this.top,
    required this.onSelected,
  });

  static const width = 216.0;

  final AppPage current;

  /// Where the first place starts, below the window's own buttons.
  final double top;
  final ValueChanged<AppPage> onSelected;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  static const _inset = 12.0;
  static const _stride = _Item.height + 4;
  static final _places = [...AppPage.places]..remove(AppPage.general);

  /// Where the highlight is, or was when it left for Settings.
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final index = _places.indexOf(widget.current);
    if (index >= 0) _index = index;
    return SizedBox(
      width: Sidebar.width,
      child: Padding(
        padding: EdgeInsets.fromLTRB(_inset, widget.top, _inset, _inset),
        child: FocusTraversalGroup(
          child: Column(
            children: [
              Stack(
                children: [
                  // One highlight that moves, so the eye follows it.
                  AnimatedPositioned(
                    duration: context.motionDuration(_Item.duration),
                    curve: Curves.easeOutCubic,
                    left: 0,
                    right: 0,
                    top: _index * _stride,
                    height: _Item.height,
                    child: _Highlight(shown: index >= 0),
                  ),
                  Column(
                    spacing: _stride - _Item.height,
                    children: [for (final place in _places) _item(place)],
                  ),
                ],
              ),
              const Spacer(),
              Stack(
                children: [
                  Positioned.fill(child: _Highlight(shown: index < 0)),
                  _item(AppPage.general),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(AppPage place) => _Item(
    place: place,
    selected: place == widget.current,
    onTap: () => widget.onSelected(place),
  );
}

class _Highlight extends StatelessWidget {
  const _Highlight({required this.shown});

  final bool shown;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    duration: context.motionDuration(_Item.duration),
    opacity: shown ? 1 : 0,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: context.colorScheme.onSurface.withValues(alpha: 0.09),
        shape: _Item.shape,
      ),
    ),
  );
}

class _Item extends StatelessWidget {
  const _Item({
    required this.place,
    required this.selected,
    required this.onTap,
  });

  static const duration = Duration(milliseconds: 220);
  static const height = 40.0;
  static final shape = AppShape.all(10);

  final AppPage place;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: FocusRing(
        shape: shape,
        child: PressRegion(
          onTap: onTap,
          shape: shape,
          mouseCursor: SystemMouseCursors.basic,
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                spacing: 12,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(
                      size: 22,
                      color: selected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                    child: AnimatedGlyph(glyph: place.glyph, filled: selected),
                  ),
                  Expanded(
                    child: Text(
                      Desktop.of(context).l(place.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.callout
                          .of(context, emphasized: selected)
                          .copyWith(color: colors.onSurface),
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
