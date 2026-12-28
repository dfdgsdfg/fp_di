import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';

/// Exposes a nullable [Scope] binding as a [StateSource].
final class ScopeKeyStateSource<T> implements StateSource<T?> {
  /// Creates a state source observing [key] (or `T`) within [scope].
  ScopeKeyStateSource(this.scope, {this.key}) {
    _emitter = SeededStateEmitter<T?>(
      initialState: scope.isDisposed ? null : scope.maybeGet<T>(key: key),
    );
    if (scope.isDisposed) {
      close();
    } else {
      scope.addListener(_onTransition);
    }
  }

  /// Scope whose transitions this source observes.
  final Scope scope;

  /// Optional binding key observed inside [scope].
  final TypedIdentityKey<T>? key;
  late final StateEmitter<T?> _emitter;
  bool _closed = false;

  void _onTransition() {
    if (_closed) return;
    if (scope.isDisposed) {
      close();
      return;
    }
    final next = scope.maybeGet<T>(key: key);
    if (!identical(next, _emitter.valueOrNull) &&
        next != _emitter.valueOrNull) {
      _emitter.emit(next);
    }
  }

  @override
  T? get value => _emitter.value;
  @override
  T? get valueOrNull => _emitter.valueOrNull;
  @override
  bool get hasValue => _emitter.hasValue;
  @override
  Signal<T?> get signal => _emitter.signal;
  @override
  Stream<T?> get stream => _emitter.stream;
  @override
  Signal<R> selectBy<R>(StateSelector<T?, R> selector) =>
      _emitter.selectBy(selector);
  @override
  VoidCallback listen(void Function(T?) listener) => _emitter.listen(listener);

  /// Detaches the scope listener and closes the underlying state emitter.
  void close() {
    if (_closed) return;
    _closed = true;
    scope.removeListener(_onTransition);
    _emitter.close();
  }
}
