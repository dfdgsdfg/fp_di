import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Bridges Flutter's widget rendering phase, `AppLifecycleState`, and route
/// visibility into a ViewModel's [TemporalMonitor] inside `assert(...)` blocks
/// (release zero-cost).
final class TemporalWidgetObserver<S, N, E, ExtE, ExtN>
    with WidgetsBindingObserver {
  /// Target host object registered in [TemporalRegistry].
  final Object host;
  WidgetLifecycleSnapshot _snapshot;
  bool _attached = false;
  bool _postFrameScheduled = false;

  /// Creates a [TemporalWidgetObserver] bound to [host].
  TemporalWidgetObserver({required this.host, Object? initialParamKey})
    : _snapshot = WidgetLifecycleSnapshot(
        renderPhase: WidgetRenderPhase.unmounted,
        appLifecycle: _currentAppLifecycle(),
        routePhase: RouteLifecyclePhase.top,
        paramKey: initialParamKey,
      );

  /// Most recently recorded widget lifecycle snapshot.
  WidgetLifecycleSnapshot get snapshot => _snapshot;

  static AppLifecyclePhase _currentAppLifecycle() {
    var phase = AppLifecyclePhase.resumed;
    assert(() {
      final state = WidgetsBinding.instance.lifecycleState;
      phase = mapAppLifecycleState(state ?? AppLifecycleState.resumed);
      return true;
    }());
    return phase;
  }

  /// Maps Flutter's [AppLifecycleState] to [AppLifecyclePhase].
  static AppLifecyclePhase mapAppLifecycleState(AppLifecycleState state) {
    return switch (state) {
      AppLifecycleState.resumed => AppLifecyclePhase.resumed,
      AppLifecycleState.inactive => AppLifecyclePhase.inactive,
      AppLifecycleState.hidden => AppLifecyclePhase.hidden,
      AppLifecycleState.paused => AppLifecyclePhase.paused,
      AppLifecycleState.detached => AppLifecyclePhase.detached,
    };
  }

  /// Registers this observer with [WidgetsBinding] in debug/test mode only.
  void attach() {
    assert(() {
      if (_attached) return true;
      _attached = true;
      WidgetsBinding.instance.addObserver(this);
      try {
        _update(
          _snapshot.copyWith(renderPhase: WidgetRenderPhase.initState),
          label: 'widget.initState',
        );
      } catch (_) {
        _attached = false;
        WidgetsBinding.instance.removeObserver(this);
        rethrow;
      }
      return true;
    }());
  }

  /// Marks the start of a Flutter `build()` call.
  void onBuildStart() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(renderPhase: WidgetRenderPhase.building),
        label: 'widget.buildStart',
      );
      if (!_postFrameScheduled) {
        _postFrameScheduled = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _postFrameScheduled = false;
          if (!_attached || _snapshot.isDisposed) return;
          _update(
            _snapshot.copyWith(renderPhase: WidgetRenderPhase.postFrame),
            label: 'widget.postFrame',
          );
          if (!_attached || _snapshot.isDisposed) return;
          _update(
            _snapshot.copyWith(renderPhase: WidgetRenderPhase.idle),
            label: 'widget.idle',
          );
        });
      }
      return true;
    }());
  }

  /// Marks the synchronous exit of a Flutter `build()` call.
  void onBuildEnd() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      final phase =
          SchedulerBinding.instance.schedulerPhase ==
              SchedulerPhase.persistentCallbacks
          ? WidgetRenderPhase.building
          : WidgetRenderPhase.idle;
      _update(_snapshot.copyWith(renderPhase: phase), label: 'widget.buildEnd');
      return true;
    }());
  }

  /// Records a `didUpdateWidget` parameter/target change (e.g. in-place hop).
  void onDidUpdateWidget(Object? paramKey) {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(paramKey: paramKey),
        label: 'widget.didUpdateWidget($paramKey)',
      );
      return true;
    }());
  }

  /// Marks the observed widget's route as covered by another route.
  void onRouteCovered() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(routePhase: RouteLifecyclePhase.covered),
        label: 'route.covered',
      );
      return true;
    }());
  }

  /// Marks the observed widget's route as revealed on top again.
  void onRouteRevealed() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(routePhase: RouteLifecyclePhase.top),
        label: 'route.revealed',
      );
      return true;
    }());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      final mapped = mapAppLifecycleState(state);
      _update(
        _snapshot.copyWith(appLifecycle: mapped),
        label: 'appLifecycle.${mapped.name}',
      );
      return true;
    }());
  }

  /// Records widget disposal and unregisters from [WidgetsBinding].
  void detach() {
    assert(() {
      if (!_attached) return true;
      _attached = false;
      _postFrameScheduled = false;
      WidgetsBinding.instance.removeObserver(this);
      _update(
        _snapshot.copyWith(
          renderPhase: WidgetRenderPhase.disposed,
          routePhase: RouteLifecyclePhase.popped,
        ),
        label: 'widget.dispose',
      );
      return true;
    }());
  }

  void _update(WidgetLifecycleSnapshot next, {required String label}) {
    _snapshot = next;
    TemporalRegistry.record<S, N, E, ExtE, ExtN>(
      host,
      (m) => m.onWidgetLifecycle(next, label: label),
    );
  }
}

/// Convenience widget that automatically binds a [TemporalWidgetObserver] to
/// [host] across `initState`, `build`, `didUpdateWidget`, `AppLifecycleState`,
/// and `dispose`.
///
/// In release builds, all observer hooks are compiled out via `assert(...)` and
/// [TemporalWidgetScope] becomes a zero-overhead pass-through builder.
class TemporalWidgetScope<S, N, E, ExtE, ExtN> extends StatefulWidget {
  /// Target host object registered in [TemporalRegistry].
  final Object host;

  /// Optional parameter key tracked across `didUpdateWidget` updates.
  final Object? paramKey;

  /// Builder invoked to produce the child widget subtree.
  final WidgetBuilder builder;

  /// Whether disposing this widget also calls `onDispose` on [host]'s monitor.
  final bool disposeHostMonitorOnUnmount;

  /// Creates a [TemporalWidgetScope] bound to [host].
  const TemporalWidgetScope({
    super.key,
    required this.host,
    required this.builder,
    this.paramKey,
    this.disposeHostMonitorOnUnmount = false,
  });

  @override
  State<TemporalWidgetScope<S, N, E, ExtE, ExtN>> createState() =>
      _TemporalWidgetScopeState<S, N, E, ExtE, ExtN>();
}

class _TemporalWidgetScopeState<S, N, E, ExtE, ExtN>
    extends State<TemporalWidgetScope<S, N, E, ExtE, ExtN>> {
  TemporalWidgetObserver<S, N, E, ExtE, ExtN>? _observer;

  @override
  void initState() {
    super.initState();
    assert(() {
      final observer = TemporalWidgetObserver<S, N, E, ExtE, ExtN>(
        host: widget.host,
        initialParamKey: widget.paramKey,
      );
      _observer = observer;
      observer.attach();
      return true;
    }());
  }

  @override
  void didUpdateWidget(
    covariant TemporalWidgetScope<S, N, E, ExtE, ExtN> oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    assert(() {
      if (!identical(oldWidget.host, widget.host)) {
        final oldObserver = _observer;
        _observer = null;
        try {
          try {
            oldObserver?.detach();
          } finally {
            if (oldWidget.disposeHostMonitorOnUnmount) {
              TemporalRegistry.record<S, N, E, ExtE, ExtN>(
                oldWidget.host,
                (m) => m.onDispose(),
              );
            }
          }
        } finally {
          final observer = TemporalWidgetObserver<S, N, E, ExtE, ExtN>(
            host: widget.host,
            initialParamKey: widget.paramKey,
          );
          _observer = observer;
          observer.attach();
        }
      } else if (oldWidget.paramKey != widget.paramKey) {
        _observer?.onDidUpdateWidget(widget.paramKey);
      }
      return true;
    }());
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      _observer?.onBuildStart();
      return true;
    }());
    try {
      return widget.builder(context);
    } finally {
      assert(() {
        _observer?.onBuildEnd();
        return true;
      }());
    }
  }

  @override
  void dispose() {
    assert(() {
      final observer = _observer;
      _observer = null;
      try {
        observer?.detach();
      } finally {
        if (widget.disposeHostMonitorOnUnmount) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            widget.host,
            (m) => m.onDispose(),
          );
        }
      }
      return true;
    }());
    super.dispose();
  }
}
