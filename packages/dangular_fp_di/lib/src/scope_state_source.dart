import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';

/// Exposes a nullable [Scope] binding as a [StateSource].
final class ScopeKeyStateSource<T> implements StateSource<T?> {
  /// Creates a state source observing [key] (or `T`) within [scope].
  ScopeKeyStateSource(this.scope, {this.key}) {
    _cell = StateCell<T?>(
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
  final DiKey<T>? key;
  late final StateCell<T?> _cell;
  bool _closed = false;

  void _onTransition() {
    if (_closed) return;
    if (scope.isDisposed) {
      close();
      return;
    }
    final next = scope.maybeGet<T>(key: key);
    if (!identical(next, _cell.valueOrNull) && next != _cell.valueOrNull) {
      _cell.emit(next);
    }
  }

  @override
  T? get value => _cell.value;
  @override
  T? get valueOrNull => _cell.valueOrNull;
  @override
  bool get hasValue => _cell.hasValue;
  @override
  Stream<T?> get stream => _cell.stream;
  @override
  VoidCallback listen(void Function(T?) listener) => _cell.listen(listener);

  /// Detaches the scope listener and closes the underlying state cell.
  void close() {
    if (_closed) return;
    _closed = true;
    scope.removeListener(_onTransition);
    _cell.close();
  }
}
