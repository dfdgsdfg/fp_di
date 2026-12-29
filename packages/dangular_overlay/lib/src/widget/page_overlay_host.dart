import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

import '../page/page_overlay_state_machine.dart';
import 'host_rebuild.dart';
import 'overlay_host_view.dart' show OverlayRouteNavigator;

/// Renders page-scoped overlays managed by [pageOverlay] above [child].
///
/// By default [pageOverlay] remains caller-owned and is not disposed when this
/// widget unmounts or updates. Use [PageOverlayHost.owned] when the host should
/// dispose [pageOverlay] automatically on unmount or replacement.
///
/// Set [useOverlayPortal] to `true` to render page overlays into the nearest
/// ancestor [Overlay] (above `AppBar` or clipped containers while still below
/// an outer [OverlayHostView]).
final class PageOverlayHost extends StatefulWidget {
  /// Creates a caller-owned [PageOverlayHost] backed by [pageOverlay].
  const PageOverlayHost({
    super.key,
    required this.pageOverlay,
    required this.child,
    this.useOverlayPortal = false,
    this.disposeOnUnmount = false,
  });

  /// Creates a [PageOverlayHost] that takes ownership of [pageOverlay] and
  /// disposes it when unmounted or replaced.
  const PageOverlayHost.owned({
    super.key,
    required this.pageOverlay,
    required this.child,
    this.useOverlayPortal = false,
  }) : disposeOnUnmount = true;

  /// State machine managing local overlays for this page subtree.
  final PageOverlayStateMachine pageOverlay;

  /// Page content rendered beneath local overlays.
  final Widget child;

  /// Whether to teleport page overlays into the nearest ancestor [Overlay] via
  /// [OverlayPortal] instead of a local [Stack].
  final bool useOverlayPortal;

  /// Whether this host disposes [pageOverlay] on unmount or widget update.
  final bool disposeOnUnmount;

  @override
  State<PageOverlayHost> createState() => _PageOverlayHostState();
}

class _PageOverlayHostState extends State<PageOverlayHost>
    with HostRebuild<PageOverlayHost> {
  VoidCallback? _unsubscribe;
  final OverlayPortalController _portalController = OverlayPortalController();
  bool _portalSyncPending = false;

  void _subscribe() {
    _unsubscribe = widget.pageOverlay.state.listen((_) {
      _schedulePortalSync();
      requestHostRebuild();
    });
  }

  void _syncPortalNow() {
    if (!mounted) return;
    final shouldShow =
        widget.useOverlayPortal &&
        widget.pageOverlay.state.value.stack.isNotEmpty;
    if (shouldShow && !_portalController.isShowing) {
      _portalController.show();
    } else if (!shouldShow && _portalController.isShowing) {
      _portalController.hide();
    }
  }

  void _schedulePortalSync() {
    if (!widget.useOverlayPortal && !_portalController.isShowing) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_portalSyncPending) return;
      _portalSyncPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _portalSyncPending = false;
        _syncPortalNow();
      });
    } else {
      _syncPortalNow();
    }
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
    if (widget.useOverlayPortal &&
        widget.pageOverlay.state.value.stack.isNotEmpty) {
      _portalController.show();
    }
  }

  @override
  void didUpdateWidget(PageOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageOverlay != widget.pageOverlay) {
      _unsubscribe?.call();
      if (oldWidget.disposeOnUnmount) {
        final result = oldWidget.pageOverlay.dispose();
        if (result is Future<void>) unawaited(result);
      }
      _subscribe();
    }
    _schedulePortalSync();
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    if (widget.disposeOnUnmount) {
      final result = widget.pageOverlay.dispose();
      if (result is Future<void>) unawaited(result);
    }
    super.dispose();
  }

  List<Widget> _buildOverlayChildren() {
    final entries =
        widget.pageOverlay.state.value.stack
            .where((r) => !r.isDismissed)
            .toList()
            .asMap()
            .entries
            .toList()
          ..sort((a, b) {
            final priority = b.value.priority.compareTo(a.value.priority);
            return priority == 0 ? a.key.compareTo(b.key) : priority;
          });
    return [
      for (final entry in entries)
        Positioned.fill(
          key: (entry.value.key / ObjectIdentityKey(entry.value)).toLocalKey(),
          child: Stack(
            children: [
              OverlayRouteNavigator.scope(
                key: (entry.value.key / ObjectIdentityKey(entry.value))
                    .toLocalKey(),
                identity: entry.value,
                onPop: (result) {
                  final route = entry.value;
                  if (route.isDismissed) return;
                  if (!widget.pageOverlay.state.value.stack.any(
                    (r) => identical(r, route),
                  )) {
                    return;
                  }
                  widget.pageOverlay.popPageOverlay(route.key, result);
                },
                builder: entry.value.builder,
              ),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.useOverlayPortal) {
      return OverlayPortal(
        controller: _portalController,
        overlayChildBuilder: (_) =>
            Stack(fit: StackFit.expand, children: _buildOverlayChildren()),
        child: widget.child,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [widget.child, ..._buildOverlayChildren()],
    );
  }
}
