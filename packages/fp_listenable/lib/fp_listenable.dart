/// Pure algebraic composition, memoization, and glitch-free batching for
/// Flutter [ValueListenable]s over [Signal].
library;

export 'package:fp_key_flutter/fp_key_flutter.dart';
export 'package:fp_signal/fp_signal.dart'
    show
        BatchSignalNotifiable,
        MutableSignal,
        ReadOnlySignal,
        Signal,
        SignalBatch,
        SignalBridge,
        SignalChoice,
        SignalEquals,
        SignalIdentityKeyBridge,
        SignalLeft,
        SignalListener,
        SignalRight,
        WritableSignal;

export 'src/runtime/adapter.dart' hide isSignalBackedValueListenable;
export 'src/widget/selector.dart';
