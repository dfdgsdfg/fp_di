import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import 'contract.dart';

final class _StateBackingSignal<T> extends MutableSignal<T> {
  _StateBackingSignal(
    super.initialValue, {
    required bool hasInitialValue,
    super.equals,
    super.debugLabel,
  }) : _committedHasValue = hasInitialValue,
       _committedRaw = initialValue;

  late final void Function(T value) onCommitNotify;
  late final bool Function() hasDirectObservers;

  bool _committedHasValue;
  T _committedRaw;
  T? _stagedRaw;
  bool _hasStagedEmit = false;
  int _extraVersion = 0;

  T? _pendingEmit;
  bool _hasPendingEmit = false;
  bool _pendingSignalNotify = false;

  // A staged emit can remain pending either inside an explicit SignalBatch or
  // during a re-entrant listener flush wave; reading effectiveValue must see
  // the staged state so back-to-back commands inside listeners never lose an
  // update.
  bool get effectiveHasValue => _hasStagedEmit || _committedHasValue;

  T get effectiveValue => _hasStagedEmit ? _stagedRaw as T : _committedRaw;

  bool get committedHasValue => _committedHasValue;
  T get committedRaw => _committedRaw;

  @override
  int get version => super.version + _extraVersion;

  void stageEmit(T next) {
    if (isDisposed) return;
    _stagedRaw = next;
    _hasStagedEmit = true;
    super.value = next;
    // `MutableSignal.value=` skips identical writes, whereas StateEmitter must
    // still commit equal writes for stream/listen delivery and unseeded nulls.
    if (_hasStagedEmit) {
      SignalBatch.schedule(this);
    }
  }

  @override
  bool commitBatch() {
    if (isDisposed || !_hasStagedEmit) return false;
    final wasUnseeded = !_committedHasValue;
    final next = _stagedRaw as T;
    _stagedRaw = null;
    _hasStagedEmit = false;
    _committedHasValue = true;
    _committedRaw = next;
    final signalChanged = super.commitBatch();
    if (wasUnseeded && !signalChanged) {
      _extraVersion++;
    }
    if (hasDirectObservers()) {
      _pendingEmit = next;
      _hasPendingEmit = true;
    } else {
      _pendingEmit = null;
      _hasPendingEmit = false;
    }
    _pendingSignalNotify = signalChanged || (wasUnseeded && hasListeners);
    return _pendingSignalNotify || _hasPendingEmit;
  }

  @override
  void notifyBatchListeners() {
    if (isDisposed) return;
    final emitPending = _hasPendingEmit;
    final pendingValue = _pendingEmit;
    final notifySignal = _pendingSignalNotify;
    _hasPendingEmit = false;
    _pendingEmit = null;
    _pendingSignalNotify = false;
    try {
      if (emitPending) {
        onCommitNotify(pendingValue as T);
      }
    } finally {
      if (notifySignal && !isDisposed) {
        super.notifyBatchListeners();
      }
    }
  }

  @override
  void discardStaged() {
    _hasStagedEmit = false;
    _stagedRaw = null;
    super.discardStaged();
  }

  @override
  void dispose() {
    _stagedRaw = null;
    _hasStagedEmit = false;
    _pendingEmit = null;
    _hasPendingEmit = false;
    _pendingSignalNotify = false;
    super.dispose();
  }
}

/// Mutable [StateSource] backed by `fp_signal` with lazy async-replay
/// streams, two-phase batching, and lazy [StateSelector] caching.
final class StateEmitter<S> implements MutableStateSource<S> {
  /// Creates a [StateEmitter] with optional [initialState] and selector
  /// [overrides].
  StateEmitter({
    S? initialState,
    SignalEquals<S?>? equals,
    String? debugLabel,
    List<StateSelectorOverride<S?, Object?>> overrides = const [],
  }) {
    final backing = _StateBackingSignal<S?>(
      initialState,
      hasInitialValue: initialState != null,
      equals: equals,
      debugLabel: debugLabel,
    );
    _attachBacking(backing);
    for (final entry in overrides) {
      _applyOverride(entry.selector, entry.replacement);
    }
  }

  StateEmitter._seeded(
    _StateBackingSignal<S> backing,
    List<StateSelectorOverride<S, Object?>> overrides,
  ) {
    _attachBacking(backing);
    for (final entry in overrides) {
      _applyOverride(entry.selector, entry.replacement);
    }
  }

  void _attachBacking(_StateBackingSignal<dynamic> backing) {
    _backing = backing;
    backing.onCommitNotify = _deliverCommitted;
    backing.hasDirectObservers = _hasDirectObservers;
  }

  late final _StateBackingSignal<dynamic> _backing;
  final _listeners = LinkedHashSet<void Function(S)>.identity();
  LinkedHashSet<MultiStreamController<S>>? _streamControllers;
  Stream<S>? _stream;
  Expando<Signal<Object?>>? _selectorCache;
  Expando<bool>? _resolvedSelectors;
  bool _closed = false;

  bool _hasDirectObservers() =>
      _listeners.isNotEmpty ||
      (_streamControllers != null && _streamControllers!.isNotEmpty);

  void _deliverCommitted(dynamic raw) {
    if (_closed) return;
    final next = raw as S;
    final controllers = _streamControllers;
    if (controllers != null && controllers.isNotEmpty) {
      for (final controller in List<MultiStreamController<S>>.of(controllers)) {
        if (!controller.isClosed) {
          controller.add(next);
        }
      }
    }
    for (final listener in List<void Function(S)>.of(_listeners)) {
      if (_closed) break;
      if (!_listeners.contains(listener)) continue;
      try {
        listener(next);
      } catch (error, stack) {
        Zone.current.handleUncaughtError(error, stack);
      }
    }
  }

  @override
  S? get valueOrNull =>
      _backing.effectiveHasValue ? _backing.effectiveValue as S? : null;

  @override
  bool get hasValue => _backing.effectiveHasValue;

  @override
  S get value {
    if (!hasValue) throw StateError('No state has been emitted.');
    return _backing.effectiveValue as S;
  }

  @override
  Signal<S?> get signal => _backing.readOnly as Signal<S?>;

  @override
  Stream<S> get stream => _stream ??= Stream<S>.multi((controller) {
    if (_closed) {
      controller.close();
      return;
    }
    final controllers = _streamControllers ??=
        LinkedHashSet<MultiStreamController<S>>.identity();
    controllers.add(controller);
    controller.onCancel = () => controllers.remove(controller);
    if (_backing.committedHasValue) {
      controller.add(_backing.committedRaw as S);
    }
  }, isBroadcast: true);

  @override
  VoidCallback listen(void Function(S state) listener) {
    if (_closed) return () {};
    void registered(S state) => listener(state);
    _listeners.add(registered);
    return () => _listeners.remove(registered);
  }

  @override
  void emit(S nextState) {
    if (_closed) return;
    _backing.stageEmit(nextState);
  }

  Signal<R> _lookupSelector<TArg, R>(
    StateSelector<TArg, R> selector,
    Signal<TArg> sourceSignal,
  ) {
    if (_closed) {
      return selector.build(sourceSignal);
    }
    final cache = _selectorCache ??= Expando<Signal<Object?>>(
      'state_emitter_selector_cache',
    );
    (_resolvedSelectors ??= Expando<bool>(
      'state_emitter_resolved_selectors',
    ))[selector] = true;
    final existing = cache[selector];
    if (existing != null) {
      return existing as Signal<R>;
    }
    final created = selector.build(sourceSignal);
    cache[selector] = created;
    return created;
  }

  void _applyOverride(Object selector, Signal<Object?> replacement) {
    if (_closed) return;
    final alreadyResolved = _resolvedSelectors?[selector] ?? false;
    assert(
      !alreadyResolved,
      'Cannot override StateSelector after it has already been read.',
    );
    if (alreadyResolved) return;
    (_selectorCache ??= Expando<Signal<Object?>>(
      'state_emitter_selector_cache',
    ))[selector] = replacement;
  }

  @override
  Signal<R> selectBy<R>(StateSelector<S?, R> selector) =>
      _lookupSelector<S?, R>(selector, signal);

  @override
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) => _applyOverride(selector, replacement);

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _listeners.clear();
    final controllers = _streamControllers;
    if (controllers != null) {
      for (final controller in List<MultiStreamController<S>>.of(controllers)) {
        if (!controller.isClosed) {
          unawaited(controller.close());
        }
      }
      controllers.clear();
    }
    _streamControllers = null;
    _stream = null;
    _selectorCache = null;
    _resolvedSelectors = null;
    _backing.dispose();
  }
}

/// Seeded [StateEmitter] guaranteeing an initial state and non-null [signal].
final class SeededStateEmitter<S> extends StateEmitter<S>
    implements MutableSeededStateSource<S> {
  /// Creates a [SeededStateEmitter] seeded with [initialState].
  SeededStateEmitter({
    required S initialState,
    SignalEquals<S>? equals,
    String? debugLabel,
    List<StateSelectorOverride<S, Object?>> overrides = const [],
  }) : super._seeded(
         _StateBackingSignal<S>(
           initialState,
           hasInitialValue: true,
           equals: equals,
           debugLabel: debugLabel,
         ),
         overrides,
       );

  _StateBackingSignal<S> get _seededBacking =>
      _backing as _StateBackingSignal<S>;

  @override
  Signal<S> get signal => _seededBacking.readOnly;

  @override
  Signal<R> selectSeeded<R>(StateSelector<S, R> selector) =>
      _lookupSelector<S, R>(selector, signal);

  @override
  void overrideSelectorSeeded<R>(
    StateSelector<S, R> selector,
    Signal<R> replacement,
  ) => _applyOverride(selector, replacement);
}
