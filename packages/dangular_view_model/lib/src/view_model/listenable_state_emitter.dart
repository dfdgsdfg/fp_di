import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/foundation.dart';
import 'package:fp_listenable/fp_listenable.dart';

import 'contract.dart';

/// Read-only [ListenableStateSource] adapter over an underlying [StateSource].
final class ListenableStateSourceView<S> implements ListenableStateSource<S> {
  /// Wraps the underlying [StateSource] with cached [ValueListenable] views.
  ListenableStateSourceView(this._source);

  final StateSource<S> _source;
  ValueListenable<S?>? _listenable;

  @override
  S? get valueOrNull => _source.valueOrNull;

  @override
  S get value => _source.value;

  @override
  bool get hasValue => _source.hasValue;

  @override
  Signal<S?> get signal => _source.signal;

  @override
  Stream<S> get stream => _source.stream;

  @override
  Signal<R> selectBy<R>(StateSelector<S?, R> selector) =>
      _source.selectBy(selector);

  @override
  VoidCallback listen(void Function(S state) listener) =>
      _source.listen(listener);

  @override
  ValueListenable<S?> get listenable =>
      _listenable ??= _source.signal.asValueListenable();

  @override
  ValueListenable<R> selectListenable<R>(StateSelector<S?, R> selector) =>
      selectBy(selector).asValueListenable();
}

/// Mutable [ListenableStateSource] backed by [StateEmitter] and
/// `fp_listenable`.
final class ListenableStateEmitter<S>
    implements MutableListenableStateSource<S> {
  /// Creates a [ListenableStateEmitter] backed by [source] or a new
  /// [StateEmitter].
  ListenableStateEmitter({
    S? initialState,
    SignalEquals<S?>? equals,
    String? debugLabel,
    List<StateSelectorOverride<S?, Object?>> overrides = const [],
    MutableStateSource<S>? source,
  }) : _source =
           source ??
           StateEmitter<S>(
             initialState: initialState,
             equals: equals,
             debugLabel: debugLabel,
             overrides: overrides,
           ) {
    if (source != null) {
      for (final entry in overrides) {
        source.overrideSelector(entry.selector, entry.replacement);
      }
    }
  }

  final MutableStateSource<S> _source;
  ValueListenable<S?>? _listenable;

  @override
  S? get valueOrNull => _source.valueOrNull;

  @override
  S get value => _source.value;

  @override
  bool get hasValue => _source.hasValue;

  @override
  Signal<S?> get signal => _source.signal;

  @override
  Stream<S> get stream => _source.stream;

  @override
  Signal<R> selectBy<R>(StateSelector<S?, R> selector) =>
      _source.selectBy(selector);

  @override
  VoidCallback listen(void Function(S state) listener) =>
      _source.listen(listener);

  @override
  ValueListenable<S?> get listenable =>
      _listenable ??= _source.signal.asValueListenable();

  @override
  ValueListenable<R> selectListenable<R>(StateSelector<S?, R> selector) =>
      selectBy(selector).asValueListenable();

  @override
  void emit(S nextState) => _source.emit(nextState);

  @override
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) => _source.overrideSelector(selector, replacement);

  @override
  void close() {
    _listenable = null;
    _source.close();
  }
}

/// Mutable seeded [SeededListenableStateSource] backed by
/// [SeededStateEmitter] and `fp_listenable`.
final class SeededListenableStateEmitter<S>
    implements MutableSeededListenableStateSource<S> {
  /// Creates a [SeededListenableStateEmitter] backed by [source] or a new
  /// [SeededStateEmitter].
  SeededListenableStateEmitter({
    required S initialState,
    SignalEquals<S>? equals,
    String? debugLabel,
    List<StateSelectorOverride<S, Object?>> overrides = const [],
    MutableSeededStateSource<S>? source,
  }) : _source =
           source ??
           SeededStateEmitter<S>(
             initialState: initialState,
             equals: equals,
             debugLabel: debugLabel,
             overrides: overrides,
           ) {
    if (source != null) {
      for (final entry in overrides) {
        source.overrideSelectorSeeded(entry.selector, entry.replacement);
      }
    }
  }

  /// Wraps an existing [source] as a [SeededListenableStateEmitter].
  factory SeededListenableStateEmitter.from(
    MutableSeededStateSource<S> source, {
    List<StateSelectorOverride<S, Object?>> overrides = const [],
  }) => SeededListenableStateEmitter<S>(
    initialState: source.value,
    overrides: overrides,
    source: source,
  );

  final MutableSeededStateSource<S> _source;
  ValueListenable<S>? _listenable;

  @override
  S? get valueOrNull => _source.valueOrNull;

  @override
  S get value => _source.value;

  @override
  bool get hasValue => _source.hasValue;

  @override
  Signal<S> get signal => _source.signal;

  @override
  Stream<S> get stream => _source.stream;

  @override
  Signal<R> selectBy<R>(StateSelector<S?, R> selector) =>
      _source.selectBy(selector);

  @override
  Signal<R> selectSeeded<R>(StateSelector<S, R> selector) =>
      _source.selectSeeded(selector);

  @override
  VoidCallback listen(void Function(S state) listener) =>
      _source.listen(listener);

  @override
  ValueListenable<S> get listenable =>
      _listenable ??= _source.signal.asValueListenable();

  @override
  ValueListenable<R> selectListenable<R>(StateSelector<S?, R> selector) =>
      selectBy(selector).asValueListenable();

  @override
  ValueListenable<R> selectSeededListenable<R>(StateSelector<S, R> selector) =>
      selectSeeded(selector).asValueListenable();

  @override
  void emit(S nextState) => _source.emit(nextState);

  @override
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) => _source.overrideSelector(selector, replacement);

  @override
  void overrideSelectorSeeded<R>(
    StateSelector<S, R> selector,
    Signal<R> replacement,
  ) => _source.overrideSelectorSeeded(selector, replacement);

  @override
  void close() {
    _listenable = null;
    _source.close();
  }
}
