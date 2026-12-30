import 'dart:async';

import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

bool _isOverlayNavOpen(OverlayNavigator nav) {
  if (nav.isDisposed) return false;
  if (nav is LifecycleManageable) {
    return !(nav as LifecycleManageable).isDisposing;
  }
  return true;
}

void _handleOverlayAsyncFailure<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  unawaited(
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (onError != null) {
          onError(host, error, stack);
          return;
        }
        Error.throwWithStackTrace(error, stack);
      },
    ),
  );
}

Future<void> _guardOverlayVoidFuture<H>(
  H host,
  Future<void> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  if (onError == null) return future;
  return future.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {
      onError(host, error, stack);
    },
  );
}

bool _runOverlaySync<H>(
  H host,
  void Function() action,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  try {
    action();
    return true;
  } catch (error, stack) {
    if (onError != null) {
      onError(host, error, stack);
      return false;
    }
    rethrow;
  }
}

/// Reusable one-operation [PbtAction] builders for [OverlayNavigator],
/// [OverlayNavigatorProxy], [OverlayScheduler], [RouterOverlayMediator], and
/// [PageOverlayTarget] harnesses under [TemporalGenerator].
abstract final class OverlayPbtActions {
  /// Builds an atomic action starting `navigator.init()` without blocking.
  static PbtAction<H> initNavigator<H>({
    String name = 'overlay_init_navigator',
    int weight = 1,
    required OverlayNavigatorStateMachine Function(H host) navigatorOf,
    bool allowInitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final nav = navigatorOf(host);
      return (allowInitialized || !nav.isInitialized) &&
          (allowClosed || _isOverlayNavOpen(nav));
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = navigatorOf(host).init();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardOverlayVoidFuture(host, result, onError));
        } else {
          _handleOverlayAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action starting `pageTarget.init()` without blocking.
  static PbtAction<H> initPageTarget<H>({
    String name = 'overlay_init_page_target',
    int weight = 1,
    required PageOverlayStateMachine Function(H host, PbtContext ctx) targetOf,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = targetOf(host, ctx).init();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardOverlayVoidFuture(host, result, onError));
        } else {
          _handleOverlayAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action dispatching an arbitrary [OverlayNavigatorEvent]
  /// via `add` or `addCompletable`.
  static PbtAction<H> dispatchNavigator<H>({
    String name = 'overlay_dispatch_navigator',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required OverlayNavigatorEvent Function(H host, PbtContext ctx) eventOf,
    bool useCompletable = true,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, OverlayNavigatorEvent event, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, OverlayNavigatorEvent event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final event = eventOf(host, ctx);
      final nav = navigatorOf(host);
      if (useCompletable) {
        final future = nav.addCompletable(event);
        if (onPending != null) {
          onPending(
            host,
            event,
            _guardOverlayVoidFuture(host, future, onError),
          );
        } else {
          _handleOverlayAsyncFailure(host, future, onError);
        }
      } else {
        final ok = _runOverlaySync(host, () => nav.add(event), onError);
        if (!ok) return;
      }
      onAfter?.call(host, event);
    },
  );

  /// Builds an atomic action dispatching an arbitrary [PageOverlayEvent] via
  /// `add` or `addCompletable`.
  static PbtAction<H> dispatchPageTarget<H>({
    String name = 'overlay_dispatch_page_target',
    int weight = 1,
    required PageOverlayStateMachine Function(H host, PbtContext ctx) targetOf,
    required PageOverlayEvent Function(H host, PbtContext ctx) eventOf,
    bool useCompletable = true,
    bool Function(H host)? guard,
    void Function(H host, PageOverlayEvent event, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, PageOverlayEvent event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final target = targetOf(host, ctx);
      final event = eventOf(host, ctx);
      if (useCompletable) {
        final future = target.addCompletable(event);
        if (onPending != null) {
          onPending(
            host,
            event,
            _guardOverlayVoidFuture(host, future, onError),
          );
        } else {
          _handleOverlayAsyncFailure(host, future, onError);
        }
      } else {
        final ok = _runOverlaySync(host, () => target.add(event), onError);
        if (!ok) return;
      }
      onAfter?.call(host, event);
    },
  );

  /// Builds an atomic action dispatching a [CancelGuardedOverlayEvent] onto
  /// [navigatorOf].
  static PbtAction<H> dispatchGuardedNavigator<H>({
    String name = 'overlay_dispatch_guarded_navigator',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required OverlayNavigatorEvent Function(H host, PbtContext ctx) eventOf,
    CancelToken Function(H host, PbtContext ctx)? cancelTokenOf,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(
      H host,
      CancelGuardedOverlayEvent event,
      Future<void> future,
      CancelSource? source,
    )?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, CancelGuardedOverlayEvent event)? onAfter,
  }) {
    assert(
      cancelTokenOf != null || createCancelSource != null,
      'Provide cancelTokenOf or createCancelSource.',
    );
    return PbtAction<H>.guided(
      name: name,
      weight: weight,
      guard: (host) =>
          (guard?.call(host) ?? true) &&
          (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
      run: (host, ctx) {
        if (label != null) ctx.classify(label);
        final source = createCancelSource?.call(host, ctx);
        if (source != null && (preCancel?.call(host, ctx) ?? false)) {
          source.cancel(
            preCancelReasonOf?.call(host, ctx) ??
                ExternalCancelReason('pbt_pre_cancel:$name'),
          );
        }
        final token = cancelTokenOf?.call(host, ctx) ?? source!.token;
        final wrapped = CancelGuardedOverlayEvent(
          eventOf(host, ctx),
          cancelToken: token,
        );
        final future = navigatorOf(host).addCompletable(wrapped);
        if (onPending != null) {
          onPending(
            host,
            wrapped,
            _guardOverlayVoidFuture(host, future, onError),
            source,
          );
        } else {
          _handleOverlayAsyncFailure(host, future, onError);
        }
        onAfter?.call(host, wrapped);
      },
    );
  }

  /// Builds an atomic action dispatching a [CancelGuardedPageOverlayEvent]
  /// onto [targetOf].
  static PbtAction<H> dispatchGuardedPageTarget<H>({
    String name = 'overlay_dispatch_guarded_page_target',
    int weight = 1,
    required PageOverlayStateMachine Function(H host, PbtContext ctx) targetOf,
    required PageOverlayEvent Function(H host, PbtContext ctx) eventOf,
    CancelToken Function(H host, PbtContext ctx)? cancelTokenOf,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool Function(H host)? guard,
    void Function(
      H host,
      CancelGuardedPageOverlayEvent event,
      Future<void> future,
      CancelSource? source,
    )?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, CancelGuardedPageOverlayEvent event)? onAfter,
  }) {
    assert(
      cancelTokenOf != null || createCancelSource != null,
      'Provide cancelTokenOf or createCancelSource.',
    );
    return PbtAction<H>.guided(
      name: name,
      weight: weight,
      guard: guard,
      run: (host, ctx) {
        if (label != null) ctx.classify(label);
        final source = createCancelSource?.call(host, ctx);
        if (source != null && (preCancel?.call(host, ctx) ?? false)) {
          source.cancel(
            preCancelReasonOf?.call(host, ctx) ??
                ExternalCancelReason('pbt_pre_cancel:$name'),
          );
        }
        final token = cancelTokenOf?.call(host, ctx) ?? source!.token;
        final wrapped = CancelGuardedPageOverlayEvent(
          eventOf(host, ctx),
          cancelToken: token,
        );
        final future = targetOf(host, ctx).addCompletable(wrapped);
        if (onPending != null) {
          onPending(
            host,
            wrapped,
            _guardOverlayVoidFuture(host, future, onError),
            source,
          );
        } else {
          _handleOverlayAsyncFailure(host, future, onError);
        }
        onAfter?.call(host, wrapped);
      },
    );
  }

  /// Builds an atomic action starting a [CommandPlan] on an
  /// [OverlayNavigatorStateMachine] (defaulting to its shared `commandLane`).
  static PbtAction<H> runNavigatorPlan<H>({
    String name = 'overlay_run_navigator_plan',
    int weight = 1,
    required OverlayNavigatorStateMachine Function(H host) navigatorOf,
    required CommandPlan<OverlayNavigatorState, OverlayNavigatorEvent> Function(
      H host,
      PbtContext ctx,
    )
    buildPlan,
    DispatchPolicy Function(H host, PbtContext ctx)? dispatchOf,
    bool useCommandLane = true,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<PlanOutcome> future, CancelSource? source)?
    onStarted,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, CancelSource? source)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final nav = navigatorOf(host);
      return (allowUninitialized || nav.isInitialized) &&
          (allowClosed || _isOverlayNavOpen(nav));
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final nav = navigatorOf(host);
      final source = createCancelSource?.call(host, ctx);
      if (source != null && (preCancel?.call(host, ctx) ?? false)) {
        source.cancel(
          preCancelReasonOf?.call(host, ctx) ??
              ExternalCancelReason('pbt_pre_cancel:$name'),
        );
      }
      final dispatch =
          dispatchOf?.call(host, ctx) ??
          (useCommandLane
              ? DispatchPolicy.onLane(nav.commandLane)
              : const DispatchPolicy.none());
      Future<PlanOutcome> future;
      try {
        future = nav.runPlan(
          buildPlan(host, ctx),
          dispatch: dispatch,
          cancelToken: source?.token,
        );
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (onStarted != null) {
        if (onError != null) {
          unawaited(
            future.then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                if (error is TemporalViolation) {
                  Error.throwWithStackTrace(error, stack);
                }
                onError(host, error, stack);
              },
            ),
          );
        }
        onStarted(host, future, source);
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, source);
    },
  );

  /// Builds an atomic action starting a [CommandPlan] on a
  /// [PageOverlayStateMachine] (defaulting to its shared `commandLane`).
  static PbtAction<H> runPagePlan<H>({
    String name = 'overlay_run_page_plan',
    int weight = 1,
    required PageOverlayStateMachine Function(H host, PbtContext ctx) targetOf,
    required CommandPlan<PageOverlayState, PageOverlayEvent> Function(
      H host,
      PbtContext ctx,
    )
    buildPlan,
    DispatchPolicy Function(H host, PbtContext ctx)? dispatchOf,
    bool useCommandLane = true,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<PlanOutcome> future, CancelSource? source)?
    onStarted,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, CancelSource? source)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      return true;
    },
    run: (host, ctx) {
      final target = targetOf(host, ctx);
      if ((!allowUninitialized && !target.isInitialized) ||
          (!allowClosed && (target.isDisposed || target.isDisposing))) {
        return;
      }
      if (label != null) ctx.classify(label);
      final source = createCancelSource?.call(host, ctx);
      if (source != null && (preCancel?.call(host, ctx) ?? false)) {
        source.cancel(
          preCancelReasonOf?.call(host, ctx) ??
              ExternalCancelReason('pbt_pre_cancel:$name'),
        );
      }
      final dispatch =
          dispatchOf?.call(host, ctx) ??
          (useCommandLane
              ? DispatchPolicy.onLane(target.commandLane)
              : const DispatchPolicy.none());
      Future<PlanOutcome> future;
      try {
        future = target.runPlan(
          buildPlan(host, ctx),
          dispatch: dispatch,
          cancelToken: source?.token,
        );
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (onStarted != null) {
        if (onError != null) {
          unawaited(
            future.then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                if (error is TemporalViolation) {
                  Error.throwWithStackTrace(error, stack);
                }
                onError(host, error, stack);
              },
            ),
          );
        }
        onStarted(host, future, source);
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, source);
    },
  );

  /// Builds an atomic action cancelling a single active [CancelSource].
  static PbtAction<H> cancelToken<H>({
    String name = 'overlay_cancel_token',
    int weight = 1,
    required CancelSource? Function(H host, PbtContext ctx) selectSource,
    CancelReason Function(H host, PbtContext ctx)? reasonOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, CancelSource source)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final source = selectSource(host, ctx);
      if (source == null || source.token.isCancelled) return;
      if (label != null) ctx.classify(label);
      source.cancel(
        reasonOf?.call(host, ctx) ?? ExternalCancelReason('pbt_cancel:$name'),
      );
      onAfter?.call(host, source);
    },
  );

  /// Builds an atomic action pushing an [OverlayRoute] onto [navigatorOf].
  static PbtAction<H> push<H>({
    String name = 'overlay_push',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required OverlayRoute<dynamic> Function(H host, PbtContext ctx) routeOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, OverlayRoute<dynamic> route, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, OverlayRoute<dynamic> route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      final future = navigatorOf(host).push(route);
      if (onPending != null) {
        onPending(host, route, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action popping an overlay by [keyOf] with optional
  /// [resultOf].
  static PbtAction<H> pop<H>({
    String name = 'overlay_pop',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required IdentityKey Function(H host, PbtContext ctx) keyOf,
    Object? Function(H host, PbtContext ctx)? resultOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, IdentityKey key, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, IdentityKey key)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final key = keyOf(host, ctx);
      final future = navigatorOf(host).pop(key, resultOf?.call(host, ctx));
      if (onPending != null) {
        onPending(host, key, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, key);
    },
  );

  /// Builds an atomic action popping overlays matching [prefixOf].
  static PbtAction<H> popByPrefix<H>({
    String name = 'overlay_pop_by_prefix',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required IdentityKey Function(H host, PbtContext ctx) prefixOf,
    bool includePinned = false,
    bool includePersistent = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, IdentityKey prefix, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, IdentityKey prefix)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final prefix = prefixOf(host, ctx);
      final future = navigatorOf(host).popByPrefix(
        prefix,
        includePinned: includePinned,
        includePersistent: includePersistent,
      );
      if (onPending != null) {
        onPending(host, prefix, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, prefix);
    },
  );

  /// Builds an atomic action popping all overlays on [navigatorOf].
  static PbtAction<H> popAll<H>({
    String name = 'overlay_pop_all',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    bool includePinned = false,
    bool includePersistent = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = navigatorOf(host).popAll(
        includePinned: includePinned,
        includePersistent: includePersistent,
      );
      if (onPending != null) {
        onPending(host, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action replacing the overlay stack via `setStack`.
  static PbtAction<H> setStack<H>({
    String name = 'overlay_set_stack',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required List<OverlayRoute<dynamic>> Function(H host, PbtContext ctx)
    routesOf,
    bool preservePinned = true,
    bool preservePersistent = true,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(
      H host,
      List<OverlayRoute<dynamic>> routes,
      Future<void> future,
    )?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, List<OverlayRoute<dynamic>> routes)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final routes = routesOf(host, ctx);
      final future = navigatorOf(host).setStack(
        routes,
        preservePinned: preservePinned,
        preservePersistent: preservePersistent,
      );
      if (onPending != null) {
        onPending(host, routes, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, routes);
    },
  );

  /// Builds an atomic action updating `currentPatternPath` on [navigatorOf].
  static PbtAction<H> routeChanged<H>({
    String name = 'overlay_route_changed',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required PatternPath<Object?>? Function(H host, PbtContext ctx)
    patternPathOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, PatternPath<Object?>? path, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, PatternPath<Object?>? path)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final path = patternPathOf(host, ctx);
      final future = navigatorOf(host).setCurrentPatternPath(path);
      if (onPending != null) {
        onPending(host, path, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, path);
    },
  );

  /// Builds an atomic action switching an [OverlayNavigatorProxy] to a target
  /// navigator.
  static PbtAction<H> switchNavigator<H>({
    String name = 'overlay_proxy_switch',
    int weight = 1,
    required OverlayNavigatorProxy Function(H host) proxyOf,
    required OverlayNavigator Function(H host, PbtContext ctx) nextNavigatorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, OverlayNavigator next)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !proxyOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final next = nextNavigatorOf(host, ctx);
      final ok = _runOverlaySync(
        host,
        () => proxyOf(host).switchNavigator(next),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, next);
    },
  );

  /// Builds an atomic action disposing an [OverlayNavigatorStateMachine]
  /// (including externally disposing an inner navigator behind a proxy).
  static PbtAction<H> disposeNavigator<H>({
    String name = 'overlay_dispose_navigator',
    int weight = 1,
    required OverlayNavigatorStateMachine Function(H host) navigatorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = navigatorOf(host).dispose();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardOverlayVoidFuture(host, result, onError));
        } else {
          _handleOverlayAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing an [OverlayNavigatorProxy].
  static PbtAction<H> disposeProxy<H>({
    String name = 'overlay_proxy_dispose',
    int weight = 1,
    required OverlayNavigatorProxy Function(H host) proxyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !proxyOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = proxyOf(host).dispose();
      if (onPending != null) {
        onPending(host, _guardOverlayVoidFuture(host, future, onError));
      } else {
        _handleOverlayAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action enqueuing an [AppOverlaySchedulerRoute].
  static PbtAction<H> enqueueApp<H>({
    String name = 'overlay_enqueue_app',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    required AppOverlaySchedulerRoute Function(H host, PbtContext ctx) entryOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, AppOverlaySchedulerRoute entry)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final entry = entryOf(host, ctx);
      schedulerOf(host).enqueue(entry);
      onAfter?.call(host, entry);
    },
  );

  /// Builds an atomic action enqueuing a [PageOverlaySchedulerRoute].
  static PbtAction<H> enqueuePage<H>({
    String name = 'overlay_enqueue_page',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    required PageOverlaySchedulerRoute Function(H host, PbtContext ctx) entryOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, PageOverlaySchedulerRoute entry)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final entry = entryOf(host, ctx);
      schedulerOf(host).enqueue(entry);
      onAfter?.call(host, entry);
    },
  );

  /// Builds an atomic action cancelling a pending [OverlaySchedulerRoute].
  static PbtAction<H> cancelPending<H>({
    String name = 'overlay_scheduler_cancel',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    required OverlaySchedulerRoute Function(H host, PbtContext ctx) entryOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, OverlaySchedulerRoute entry, bool cancelled)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final entry = entryOf(host, ctx);
      final cancelled = schedulerOf(host).cancel(entry);
      onAfter?.call(host, entry, cancelled);
    },
  );

  /// Builds an atomic action removing entries matching [predicateOf] from
  /// [schedulerOf].
  static PbtAction<H> removeWhere<H>({
    String name = 'overlay_scheduler_remove_where',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    required bool Function(OverlaySchedulerRoute entry) Function(
      H host,
      PbtContext ctx,
    )
    predicateOf,
    bool includeActive = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final predicate = predicateOf(host, ctx);
      final ok = _runOverlaySync(
        host,
        () => schedulerOf(
          host,
        ).removeWhere(predicate, includeActive: includeActive),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action clearing [schedulerOf].
  static PbtAction<H> clearScheduler<H>({
    String name = 'overlay_scheduler_clear',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      schedulerOf(host).clear();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action notifying [schedulerOf] that its active overlay
  /// dismissed.
  static PbtAction<H> notifyActiveDismissed<H>({
    String name = 'overlay_scheduler_notify_dismissed',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      schedulerOf(host).notifyActiveDismissed();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action re-evaluating pending entries on a
  /// [PriorityOverlayScheduler].
  static PbtAction<H> evaluateScheduler<H>({
    String name = 'overlay_scheduler_evaluate',
    int weight = 1,
    required PriorityOverlayScheduler Function(H host) schedulerOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      schedulerOf(host).evaluate();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing [schedulerOf].
  static PbtAction<H> disposeScheduler<H>({
    String name = 'overlay_scheduler_dispose',
    int weight = 1,
    required OverlayScheduler Function(H host) schedulerOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      schedulerOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action initializing an [OverlayMediator].
  static PbtAction<H> initializeMediator<H>({
    String name = 'overlay_mediator_initialize',
    int weight = 1,
    required OverlayMediator Function(H host) mediatorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final snap = mediatorOf(host).snapshot;
      return allowClosed || !snap.isDisposed;
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final ok = _runOverlaySync(host, mediatorOf(host).initialize, onError);
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action invoking `mediator.handleSystemBack()`.
  static PbtAction<H> handleSystemBack<H>({
    String name = 'overlay_mediator_back',
    int weight = 1,
    required OverlayMediator Function(H host) mediatorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<bool> future)? onPending,
    void Function(H host, bool consumed)? onResult,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !mediatorOf(host).snapshot.isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = mediatorOf(host).handleSystemBack();
      if (onPending != null) {
        onPending(host, future);
      } else {
        unawaited(
          future.then<void>(
            (consumed) => onResult?.call(host, consumed),
            onError: (Object error, StackTrace stack) {
              if (onError != null) {
                onError(host, error, stack);
                return;
              }
              Error.throwWithStackTrace(error, stack);
            },
          ),
        );
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action registering a [PageOverlayTarget] on [mediatorOf].
  static PbtAction<H> registerPageTarget<H>({
    String name = 'overlay_register_page_target',
    int weight = 1,
    required OverlayMediator Function(H host) mediatorOf,
    required PageOverlayTarget Function(H host, PbtContext ctx) targetOf,
    bool Function()? Function(H host, PbtContext ctx)? isVisibleOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, PageOverlayTarget target)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !mediatorOf(host).snapshot.isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final target = targetOf(host, ctx);
      mediatorOf(
        host,
      ).registerPageTarget(target, isVisible: isVisibleOf?.call(host, ctx));
      onAfter?.call(host, target);
    },
  );

  /// Builds an atomic action unregistering a [PageOverlayTarget].
  static PbtAction<H> unregisterPageTarget<H>({
    String name = 'overlay_unregister_page_target',
    int weight = 1,
    required OverlayMediator Function(H host) mediatorOf,
    required PageOverlayTarget Function(H host, PbtContext ctx) targetOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, PageOverlayTarget target)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !mediatorOf(host).snapshot.isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final target = targetOf(host, ctx);
      mediatorOf(host).unregisterPageTarget(target);
      onAfter?.call(host, target);
    },
  );

  /// Builds an atomic action pushing a [PageOverlayRoute] onto [targetOf].
  static PbtAction<H> pushPageOverlay<H>({
    String name = 'overlay_push_page',
    int weight = 1,
    required PageOverlayTarget Function(H host, PbtContext ctx) targetOf,
    required PageOverlayRoute<dynamic> Function(H host, PbtContext ctx) routeOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, PageOverlayRoute<dynamic> route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      targetOf(host, ctx).pushPageOverlay(route);
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action popping a page overlay by [keyOf].
  static PbtAction<H> popPageOverlay<H>({
    String name = 'overlay_pop_page',
    int weight = 1,
    required PageOverlayTarget Function(H host, PbtContext ctx) targetOf,
    required IdentityKey Function(H host, PbtContext ctx) keyOf,
    Object? Function(H host, PbtContext ctx)? resultOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, IdentityKey key)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final key = keyOf(host, ctx);
      targetOf(host, ctx).popPageOverlay(key, resultOf?.call(host, ctx));
      onAfter?.call(host, key);
    },
  );

  /// Builds an atomic action disposing a [PageOverlayStateMachine].
  static PbtAction<H> disposePageTarget<H>({
    String name = 'overlay_dispose_page_target',
    int weight = 1,
    required PageOverlayStateMachine Function(H host, PbtContext ctx) targetOf,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = targetOf(host, ctx).dispose();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardOverlayVoidFuture(host, result, onError));
        } else {
          _handleOverlayAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing an [OverlayMediator].
  static PbtAction<H> disposeMediator<H>({
    String name = 'overlay_mediator_dispose',
    int weight = 1,
    required OverlayMediator Function(H host) mediatorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !mediatorOf(host).snapshot.isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      mediatorOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action popping page overlays matching [prefixOf].
  static PbtAction<H> popPageOverlaysByPrefix<H>({
    String name = 'overlay_pop_page_by_prefix',
    int weight = 1,
    required PageOverlayTarget Function(H host, PbtContext ctx) targetOf,
    required IdentityKey Function(H host, PbtContext ctx) prefixOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, IdentityKey prefix)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final prefix = prefixOf(host, ctx);
      targetOf(host, ctx).popPageOverlaysByPrefix(prefix);
      onAfter?.call(host, prefix);
    },
  );

  /// Builds an atomic action popping all page overlays on [targetOf].
  static PbtAction<H> popAllPageOverlays<H>({
    String name = 'overlay_pop_all_page',
    int weight = 1,
    required PageOverlayTarget Function(H host, PbtContext ctx) targetOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      targetOf(host, ctx).popAllPageOverlays();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action updating `setDispatchFilter` on a
  /// [PriorityOverlayScheduler].
  static PbtAction<H> setDispatchFilter<H>({
    String name = 'overlay_scheduler_set_filter',
    int weight = 1,
    required PriorityOverlayScheduler Function(H host) schedulerOf,
    required bool Function(OverlaySchedulerRoute entry)? Function(
      H host,
      PbtContext ctx,
    )
    filterOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !schedulerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      schedulerOf(host).setDispatchFilter(filterOf(host, ctx));
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action updating a [MutableSignal] driving an
  /// `OverlayNavigatorProxy.fromSignal`.
  static PbtAction<H> updateNavigatorSignal<H>({
    String name = 'overlay_update_navigator_signal',
    int weight = 1,
    required MutableSignal<OverlayNavigator> Function(H host) signalOf,
    required OverlayNavigator Function(H host, PbtContext ctx) nextNavigatorOf,
    bool useSignalBatch = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, OverlayNavigator next)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final next = nextNavigatorOf(host, ctx);
      final ok = _runOverlaySync(host, () {
        if (useSignalBatch) {
          SignalBatch.run(() => signalOf(host).value = next);
        } else {
          signalOf(host).value = next;
        }
      }, onError);
      if (!ok) return;
      onAfter?.call(host, next);
    },
  );

  /// Builds a fault-injection action externally dismissing an [OverlayRoute]
  /// via `dismissDynamic(result)` (for pending-dismiss skip and stale-pop
  /// testing).
  static PbtAction<H> dismissRoute<H>({
    String name = 'overlay_dismiss_route',
    int weight = 1,
    required OverlayRoute<dynamic> Function(H host, PbtContext ctx) routeOf,
    Object? Function(H host, PbtContext ctx)? resultOf,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, OverlayRoute<dynamic> route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      final ok = _runOverlaySync(
        host,
        () => route.dismissDynamic(resultOf?.call(host, ctx)),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action attaching a state listener to `navigator.state`.
  static PbtAction<H> attachStateListener<H>({
    String name = 'overlay_attach_state_listener',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    required void Function(H host, OverlayNavigatorState state) listener,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, void Function() detach)? onAttach,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final detach = navigatorOf(
        host,
      ).state.listen((next) => listener(host, next));
      onAttach?.call(host, detach);
      onAfter?.call(host);
    },
  );

  /// Builds a fault-injection action attaching a throwing state listener to
  /// `navigator.state`.
  static PbtAction<H> attachThrowStateListener<H>({
    String name = 'overlay_attach_throw_state_listener',
    int weight = 1,
    required OverlayNavigator Function(H host) navigatorOf,
    bool single = true,
    Object Function(H host, PbtContext ctx)? buildError,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, void Function() detach)? onAttach,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isOverlayNavOpen(navigatorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final error =
          buildError?.call(host, ctx) ??
          StateError('pbt_throw_overlay_state_listener:$name');
      var fired = false;
      final detach = navigatorOf(host).state.listen((_) {
        if (single && fired) return;
        fired = true;
        Error.throwWithStackTrace(error, StackTrace.current);
      });
      onAttach?.call(host, detach);
      onAfter?.call(host);
    },
  );
}
