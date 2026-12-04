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
        SignalEquals,
        SignalListener;

export 'src/adapter.dart' hide ValueGraphNode, ValueGraphShape;
export 'src/selector.dart';
