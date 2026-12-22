/// Pure algebraic contracts and sum types for `fp_signal`.
///
/// Import this entrypoint in architectural contract boundaries, domain modules,
/// custom rank-0 sources, and fake signals that depend on [Signal],
/// [WritableSignal], [SignalBridge], [BatchSignalNotifiable], or
/// [SignalChoice] without importing runtime combinators or `SignalBatch`.
library;

export 'package:fp_key/contract.dart';

export 'src/model/signal.dart' hide ConstantSignal, Signals;
export 'src/model/signal_identity.dart' show SignalIdentityKeyBridge;
