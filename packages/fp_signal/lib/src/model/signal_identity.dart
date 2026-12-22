import 'package:fp_key/contract.dart';

import 'signal.dart';

/// Resolves the backing scheduler identity object for a [Signal]. Not public
/// API.
typedef SignalBackingResolver = Object Function(Signal<Object?> signal);

SignalBackingResolver? _backingResolver;

/// Registers runtime backing resolution for [SignalIdentityKeyBridge]. Not
/// public API.
void registerSignalBackingResolver(SignalBackingResolver resolver) {
  _backingResolver = resolver;
}

final Expando<UniqueIdentityKey> _identityKeys = Expando<UniqueIdentityKey>(
  'fp_signal.identityKey',
);

/// Returns the canonical nominal [UniqueIdentityKey] for [backing]. Not public
/// API.
UniqueIdentityKey identityKeyForSignalBacking(
  Object backing, [
  String? debugLabel,
]) {
  if (backing is UniqueIdentityKey) return backing;
  return _identityKeys[backing] ??= UniqueIdentityKey(debugLabel);
}

/// Resolves the canonical nominal [UniqueIdentityKey] for [signal]. Not public
/// API.
UniqueIdentityKey signalIdentityKeyOf(Signal<Object?> signal) {
  final resolved = _backingResolver?.call(signal);
  final backing =
      resolved ??
      (signal is SignalBridge<Object?> ? signal.sourceIdentity : signal);
  final labelTarget = backing is Signal<Object?> ? backing : signal;
  final label = switch (labelTarget) {
    final ConstantSignal<Object?> c =>
      c.debugLabel ?? 'constant<${c.value.runtimeType}>',
    final BatchSignalNotifiable<Object?> b =>
      b.debugLabel ?? '${b.runtimeType}',
    final SignalBridge<Object?> bridge =>
      bridge.debugLabel ?? '${bridge.runtimeType}',
    _ => '${labelTarget.runtimeType}',
  };
  return identityKeyForSignalBacking(backing, label);
}

/// Projects any [Signal] onto an opaque nominal [UniqueIdentityKey].
extension SignalIdentityKeyBridge<T> on Signal<T> {
  /// Opaque nominal [UniqueIdentityKey] identifying the backing source or
  /// derived node of this signal without exposing writable handles.
  ///
  /// A `MutableSignal` and its `readOnly` view return the identical key, and
  /// covariant [SignalBridge] views sharing one [SignalBridge.sourceIdentity]
  /// return the identical key.
  UniqueIdentityKey get identityKey => signalIdentityKeyOf(this);
}
