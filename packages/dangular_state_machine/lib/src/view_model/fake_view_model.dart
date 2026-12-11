import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../command/contract.dart';
import '../machine/contract.dart';
import '../state/contract.dart';
import '../state/state_emitter.dart';
import 'contract.dart';

/// An imperative view model without a command registry or dependency container.
class FakeViewModel<S, N, E> implements ViewModel<S, N, E> {
  /// Creates a [FakeViewModel] with optional [initialState], [observers], and
  /// selector overrides.
  FakeViewModel({
    S? initialState,
    Iterable<StateMachineObserver> observers = const [],
    List<StateSelectorOverride<S?, Object?>> selectorOverrides = const [],
    List<StateSelectorOverride<TransitionStatus, Object?>>
        transitionSelectorOverrides =
        const [],
  }) : _state = StateEmitter<S>(
         initialState: initialState,
         overrides: selectorOverrides,
       ),
       _transition = SeededStateEmitter<TransitionStatus>(
         initialState: TransitionStatus.init,
         overrides: transitionSelectorOverrides,
       ) {
    for (final observer in observers) {
      registerObserver(observer);
    }
  }

  final StateEmitter<S> _state;
  final SeededStateEmitter<TransitionStatus> _transition;
  final _notifications = StreamController<N>.broadcast();
  final _observers = LinkedHashSet<StateMachineObserver>.identity();

  /// Recorded events passed to [add].
  final List<E> events = [];
  bool _initialized = false;
  bool _disposing = false;
  bool _disposed = false;
  Future<void>? _disposal;

  @override
  StateSource<S> get state => _state;
  @override
  SeededStateSource<TransitionStatus> get transition => _transition;
  @override
  Stream<N> get notification => _notifications.stream;
  @override
  bool get isBusy => transition.value.isBusy;
  @override
  bool get isInitialized => _initialized;
  @override
  bool get isDisposing => _disposing;
  @override
  bool get isDisposed => _disposed;
  bool get _inactive => _disposing || _disposed;

  /// Registers a replacement [Signal] for state [selector] before its first
  /// lookup.
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) => _state.overrideSelector(selector, replacement);

  /// Registers a replacement [Signal] for transition [selector] before its
  /// first lookup.
  void overrideTransitionSelector<R>(
    StateSelector<TransitionStatus, R> selector,
    Signal<R> replacement,
  ) => _transition.overrideSelectorSeeded(selector, replacement);

  @override
  void init() {
    if (!_inactive) _initialized = true;
  }

  @override
  void add(E event) {
    if (_inactive) return;
    events.add(event);
    if (event != null) {
      _notify((observer) => observer.onEvent(this, event as Object));
    }
    if (event is CompletableEvent && !event.completer.isCompleted) {
      event.completer.complete();
    }
  }

  @override
  Future<void> addCompletable(E event) {
    add(event);
    return Future<void>.value();
  }

  /// Emits a new state [value] and notifies registered observers.
  void emitState(S value) {
    if (_inactive) return;
    final previous = state.valueOrNull;
    _state.emit(value);
    _notify((observer) => observer.onChange(this, previous, value));
  }

  /// Emits a new transition [status] and notifies registered view observers.
  void emitTransition(TransitionStatus status) {
    if (_inactive) return;
    _transition.emit(status);
    _notify((observer) {
      if (observer is ViewModelObserver) observer.onTransition(this, status);
    });
  }

  /// Emits a [notification] event and notifies registered view observers.
  void emitNotification(N notification) {
    if (_inactive) return;
    _notifications.add(notification);
    if (notification != null) {
      _notify((observer) {
        if (observer is ViewModelObserver) {
          observer.onNotification(this, notification as Object);
        }
      });
    }
  }

  @override
  void registerObserver(StateMachineObserver observer) {
    if (!_inactive && _observers.add(observer)) {
      _notifyOne(observer, (o) => o.onCreate(this));
    }
  }

  @override
  void unregisterObserver(StateMachineObserver observer) =>
      _observers.remove(observer);

  void _notify(void Function(StateMachineObserver) callback) {
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      _notifyOne(observer, callback);
    }
  }

  void _notifyOne(
    StateMachineObserver observer,
    void Function(StateMachineObserver) callback,
  ) {
    try {
      callback(observer);
    } catch (error, stack) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        try {
          observer.onError(this, error, stack);
        } catch (_) {
          /* Observer errors cannot interrupt lifecycle. */
        }
      }
    }
  }

  @override
  Future<void> dispose() {
    if (_disposal != null) return _disposal!;
    final done = Completer<void>();
    _disposal = done.future;
    _disposing = true;
    _state.close();
    _transition.close();
    unawaited(
      _notifications.close().then((_) {
        _disposed = true;
        _disposing = false;
        _notify((observer) => observer.onDispose(this));
        _observers.clear();
        done.complete();
      }),
    );
    return done.future;
  }
}
