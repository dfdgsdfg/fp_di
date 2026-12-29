import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';
import 'listenable_state_emitter.dart';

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
    bool requireInit = true,
  }) : _requireInit = requireInit,
       _state = ListenableStateEmitter<S>(
         initialState: initialState,
         overrides: selectorOverrides,
       ),
       _transition = SeededListenableStateEmitter<TransitionStatus>(
         initialState: TransitionStatus.init,
         overrides: transitionSelectorOverrides,
       ) {
    _lastCommittedState = _state.valueOrNull;
    _detachStateCommit = _state.listen(_onCommittedState);
    _detachTransitionCommit = _transition.listen(_onCommittedTransition);
    for (final observer in observers) {
      registerObserver(observer);
    }
  }

  final bool _requireInit;
  final ListenableStateEmitter<S> _state;
  final SeededListenableStateEmitter<TransitionStatus> _transition;
  final _notifications = StreamController<N>.broadcast();
  final _observers = LinkedHashSet<StateMachineObserver>.identity();
  S? _lastCommittedState;
  VoidCallback? _detachStateCommit;
  VoidCallback? _detachTransitionCommit;

  /// Recorded events passed to [add].
  final List<E> events = [];
  bool _initialized = false;
  bool _disposing = false;
  bool _disposed = false;
  Future<void>? _disposal;

  @override
  ListenableStateSource<S> get state => _state;

  @override
  SeededListenableStateSource<TransitionStatus> get transition => _transition;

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

  void _settleCompletable(Object? event) {
    if (event is CompletableEvent && !event.completer.isCompleted) {
      event.completer.complete();
    }
    if (event is DelegatableEvent) {
      final inner = event.event;
      if (inner is CompletableEvent && !inner.completer.isCompleted) {
        inner.completer.complete();
      }
    }
  }

  @override
  void add(E event) {
    if (_inactive) {
      _settleCompletable(event);
      return;
    }
    if (_requireInit && !_initialized) {
      throw StateError('Initialize the state machine before adding events.');
    }
    events.add(event);
    if (event != null) {
      _notify((observer) => observer.onEvent(this, event as Object));
    }
    _settleCompletable(event);
  }

  @override
  Future<void> addCompletable(E event) {
    add(event);
    return Future<void>.value();
  }

  /// Emits a new state [value] and notifies registered observers upon commit.
  void emitState(S value) {
    if (_inactive) return;
    _state.emit(value);
  }

  /// Emits a new transition [status] and notifies view observers upon commit.
  void emitTransition(TransitionStatus status) {
    if (_inactive) return;
    _transition.emit(status);
  }

  void _onCommittedState(S next) {
    if (_inactive) return;
    final previous = _lastCommittedState;
    _lastCommittedState = next;
    _notify((observer) => observer.onChange(this, previous, next));
  }

  void _onCommittedTransition(TransitionStatus status) {
    if (_inactive) return;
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
    _disposal = Future<void>.value();
    _disposing = true;
    _detachStateCommit?.call();
    _detachStateCommit = null;
    _detachTransitionCommit?.call();
    _detachTransitionCommit = null;
    _state.close();
    _transition.close();
    if (!_notifications.isClosed) {
      unawaited(_notifications.close());
    }
    _disposed = true;
    _disposing = false;
    _notify((observer) => observer.onDispose(this));
    _observers.clear();
    return _disposal!;
  }
}
