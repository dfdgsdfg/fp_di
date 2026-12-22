import 'dart:async';

import 'package:flutter/widgets.dart';

import '../navigator/overlay_host_view.dart';
import 'page_overlay_state_machine.dart';

/// Place inside [OverlayHostView.child] to keep local overlays below app lanes.
class PageOverlayHost extends StatefulWidget {
  /// Creates a [PageOverlayHost] backed by [pageOverlay].
  const PageOverlayHost({
    super.key,
    required this.pageOverlay,
    required this.child,
  });

  /// State machine managing local overlays for this page subtree.
  final PageOverlayStateMachine pageOverlay;

  /// Page content rendered beneath local overlays.
  final Widget child;
  @override
  State<PageOverlayHost> createState() => _PageOverlayHostState();
}

class _PageOverlayHostState extends State<PageOverlayHost>
    with HostRebuild<PageOverlayHost> {
  VoidCallback? _unsubscribe;
  void _subscribe() {
    _unsubscribe = widget.pageOverlay.state.listen((_) => requestHostRebuild());
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(PageOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageOverlay != widget.pageOverlay) {
      _unsubscribe?.call();
      final result = oldWidget.pageOverlay.dispose();
      if (result is Future<void>) unawaited(result);
      _subscribe();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    final result = widget.pageOverlay.dispose();
    if (result is Future<void>) unawaited(result);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries =
        widget.pageOverlay.state.value.stack.asMap().entries.toList()
          ..sort((a, b) {
            final priority = b.value.priority.compareTo(a.value.priority);
            return priority == 0 ? a.key.compareTo(b.key) : priority;
          });
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        for (final entry in entries)
          OverlayRouteNavigator.scope(
            key: ObjectKey(entry.value),
            onPop: (result) =>
                widget.pageOverlay.popPageOverlay(entry.value.key, result),
            builder: entry.value.builder,
          ),
      ],
    );
  }
}
