import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';

/// Reader (`local`) and Lens (`focus`) projections over [ViewCommandContext]
/// that preserve [ViewCommandContext] transition and notification channels.
extension ViewCommandContextAlgebra<S, N, E> on ViewCommandContext<S, N, E> {
  /// Returns a scoped view adding [token] to `cancelToken`, `emit`,
  /// [ViewCommandContext.emitTransition], and
  /// [ViewCommandContext.emitNotification].
  ViewCommandContext<S, N, E> withCancel(CancelToken token) {
    final projected = CommandContextAlgebra<S, E>(this).withCancel(token);
    if (identical(projected, this)) return this;
    return _ProjectedViewCommandContext<S, N, E>(projected, this);
  }

  /// Returns a view replacing `event` with [event] while preserving all view
  /// channels.
  ViewCommandContext<S, N, E2> withEvent<E2>(E2 event) =>
      _ProjectedViewCommandContext<S, N, E2>(
        CommandContextAlgebra<S, E>(this).withEvent<E2>(event),
        this,
      );

  /// Returns a view overriding local capability lookup for [T] while
  /// preserving all view channels.
  ViewCommandContext<S, N, E> withCapability<T extends Object>(T value) =>
      _ProjectedViewCommandContext<S, N, E>(
        CommandContextAlgebra<S, E>(this).withCapability<T>(value),
        this,
      );

  /// Projects this context onto sub-state [SubS] using a `(get, set)` lens
  /// while preserving all view channels.
  ViewCommandContext<SubS, N, E> focus<SubS>({
    required SubS Function(S state) get,
    required S Function(S current, SubS next) set,
  }) => _ProjectedViewCommandContext<SubS, N, E>(
    CommandContextAlgebra<S, E>(this).focus<SubS>(get: get, set: set),
    this,
  );
}

final class _ProjectedViewCommandContext<S, N, E>
    implements ViewCommandContext<S, N, E> {
  const _ProjectedViewCommandContext(this._source, this._viewSource);

  final CommandContext<S, E> _source;
  final ViewCommandContext<dynamic, N, dynamic> _viewSource;

  @override
  E get event => _source.event;

  @override
  S get currentState => _source.currentState;

  @override
  S? get currentStateOrNull => _source.currentStateOrNull;

  @override
  bool get hasState => _source.hasState;

  @override
  CommandEmitter<S> get emit => _source.emit;

  @override
  CancelToken get cancelToken => _source.cancelToken;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _source.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => _source.capability<T>();

  @override
  TransitionStatus get currentTransition => _viewSource.currentTransition;

  @override
  bool get isBusy => _viewSource.isBusy;

  @override
  void emitTransition(TransitionStatus status) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      _viewSource.emitTransition(status);
    }
  }

  @override
  void emitNotification(N notification) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      _viewSource.emitNotification(notification);
    }
  }

  @override
  bool resetBusyIfOwned([TransitionStatus status = TransitionStatus.idle]) =>
      _viewSource.resetBusyIfOwned(status);
}
