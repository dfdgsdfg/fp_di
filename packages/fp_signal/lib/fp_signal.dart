/// Pure algebraic composition, memoization, and glitch-free batching for
/// pure-Dart synchronous [Signal]s.
library;

export 'package:fp_key/contract.dart';

export 'src/model/signal.dart';
export 'src/model/signal_identity.dart' show SignalIdentityKeyBridge;
export 'src/runtime/engine.dart';
