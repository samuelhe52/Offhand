import 'package:flutter/widgets.dart';

import '../window.dart';

/// Holds a title. Tells the native window where it and the sidebar are, because
/// a double click there is for the window and anywhere else for a control.
class FreeSpace extends StatefulWidget {
  const FreeSpace({super.key, required this.child});

  final Widget child;

  @override
  State<FreeSpace> createState() => _FreeSpaceState();
}

class _FreeSpaceState extends State<FreeSpace> {
  Animation<double>? _slide;

  /// Both change when another page or panel comes to the front.
  bool _front = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _front = TickerMode.valuesOf(context).enabled && (route?.isCurrent ?? true);
    if (route?.animation == _slide) return;
    _slide?.removeStatusListener(_arrived);
    _slide = route?.animation?..addStatusListener(_arrived);
  }

  @override
  void dispose() {
    _slide?.removeStatusListener(_arrived);
    super.dispose();
  }

  void _arrived(AnimationStatus status) => _measure();

  void _measure() {
    // On its way in, it is not yet where it will be.
    if (!mounted || !_front || !(_slide?.isCompleted ?? true)) return;
    final pages = Navigator.of(context).context.findRenderObject()!;
    final title = context.findRenderObject()! as RenderBox;
    final start = title.localToGlobal(Offset.zero).dx;
    AppWindow.setFreeSpace([
      0,
      (pages as RenderBox).localToGlobal(Offset.zero).dx,
      start,
      start + title.size.width,
    ]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
      return SizedBox(width: double.infinity, child: widget.child);
    },
  );
}
