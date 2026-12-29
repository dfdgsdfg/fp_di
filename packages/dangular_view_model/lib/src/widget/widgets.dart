import 'dart:async';

import 'package:flutter/widgets.dart';

import '../view_model/contract.dart';

/// Listens to notifications from a [NotificationReadable] (such as a
/// [ViewModel]) or [Stream] and invokes [onNotification].
final class ViewModelNotificationListener<N> extends StatefulWidget {
  /// Creates a [ViewModelNotificationListener] from [viewModel] or [stream].
  const ViewModelNotificationListener({
    super.key,
    NotificationReadable<N>? viewModel,
    Stream<N>? stream,
    required this.onNotification,
    required this.child,
  }) : assert(viewModel != null || stream != null),
       _viewModel = viewModel,
       _stream = stream;
  final NotificationReadable<N>? _viewModel;
  final Stream<N>? _stream;

  /// Callback invoked with the current [BuildContext] and each notification.
  final void Function(BuildContext context, N notification) onNotification;

  /// Child widget rendered directly by this listener.
  final Widget child;
  Stream<N> get _source => _stream ?? _viewModel!.notification;
  @override
  State<ViewModelNotificationListener<N>> createState() =>
      _NotificationListenerState<N>();
}

class _NotificationListenerState<N>
    extends State<ViewModelNotificationListener<N>> {
  StreamSubscription<N>? _subscription;
  void _subscribe() {
    _subscription = widget._source.listen((notification) {
      if (mounted) widget.onNotification(context, notification);
    });
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(ViewModelNotificationListener<N> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged = (oldWidget._stream != null || widget._stream != null)
        ? oldWidget._stream != widget._stream
        : !identical(oldWidget._viewModel, widget._viewModel);
    if (sourceChanged) {
      unawaited(_subscription?.cancel());
      _subscribe();
    }
  }

  @override
  void dispose() {
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

enum _Transform { debounce, throttle, distinct, debounceDistinct }

/// Builder callback receiving an `emit` trigger for transformed view events.
typedef ViewEventWidgetBuilder<T> =
    Widget Function(BuildContext context, void Function(T event) emit);

/// Applies debounce, throttle, or distinct filtering to emitted UI events.
final class ViewEventTransformBuilder<T> extends StatefulWidget {
  /// Creates a debounced event transformer delaying delivery by [duration].
  const ViewEventTransformBuilder.debounce({
    super.key,
    required this.duration,
    required this.onEvent,
    required this.builder,
  }) : _mode = _Transform.debounce,
       equals = null;

  /// Creates a throttled event transformer limiting delivery to once per
  /// [duration].
  const ViewEventTransformBuilder.throttle({
    super.key,
    required this.duration,
    required this.onEvent,
    required this.builder,
  }) : _mode = _Transform.throttle,
       equals = null;

  /// Creates a distinct event transformer suppressing consecutive equal
  /// events.
  const ViewEventTransformBuilder.distinct({
    super.key,
    this.equals,
    required this.onEvent,
    required this.builder,
  }) : _mode = _Transform.distinct,
       duration = Duration.zero;

  /// Creates an event transformer combining debounce and distinct filtering.
  const ViewEventTransformBuilder.debounceDistinct({
    super.key,
    required this.duration,
    this.equals,
    required this.onEvent,
    required this.builder,
  }) : _mode = _Transform.debounceDistinct;
  final _Transform _mode;

  /// Window used for debounce or throttle timing.
  final Duration duration;

  /// Optional equality predicate used by distinct and debounceDistinct modes.
  final bool Function(T previous, T next)? equals;

  /// Callback invoked with events that pass the configured transformation.
  final void Function(T event) onEvent;

  /// Builder producing the child widget with the wrapped `emit` callback.
  final ViewEventWidgetBuilder<T> builder;
  @override
  State<ViewEventTransformBuilder<T>> createState() => _TransformState<T>();
}

class _TransformState<T> extends State<ViewEventTransformBuilder<T>> {
  Timer? _timer;
  T? _previous;
  bool _hasPrevious = false;
  void _deliver(T event) {
    if (!mounted) return;
    if (widget._mode == _Transform.distinct ||
        widget._mode == _Transform.debounceDistinct) {
      if (_hasPrevious &&
          (widget.equals?.call(_previous as T, event) ??
              (_previous == event))) {
        return;
      }
      _previous = event;
      _hasPrevious = true;
    }
    widget.onEvent(event);
  }

  void _emit(T event) {
    if (!mounted) return;
    switch (widget._mode) {
      case _Transform.debounce:
      case _Transform.debounceDistinct:
        _timer?.cancel();
        _timer = Timer(widget.duration, () => _deliver(event));
      case _Transform.throttle:
        if (_timer?.isActive ?? false) return;
        _timer = Timer(widget.duration, () {});
        _deliver(event);
      case _Transform.distinct:
        _deliver(event);
    }
  }

  @override
  void didUpdateWidget(ViewEventTransformBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget._mode != widget._mode ||
        oldWidget.duration != widget.duration) {
      _timer?.cancel();
      _hasPrevious = false;
      _previous = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _previous = null;
    _hasPrevious = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _emit);
}
