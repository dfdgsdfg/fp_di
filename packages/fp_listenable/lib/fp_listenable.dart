/// Pure algebraic composition, memoization, and glitch-free batching for
/// Flutter [ValueListenable]s over [Signal].
library;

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
        SignalLeft,
        SignalListener,
        SignalRight,
        WritableSignal;

export 'src/adapter.dart' hide ValueShapeNode, ValueShapeGraph;
export 'src/selector.dart';
