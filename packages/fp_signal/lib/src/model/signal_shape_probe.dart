import 'signal.dart';

/// Static inspection metadata returned by a registered runtime probe.
/// Not part of the public API.
typedef SignalShapeProbe =
    ({
      Object backing,
      List<Signal<Object?>> inputs,
      int rank,
      String label,
      bool isDerived,
      bool isSelective,
    })?
    Function(Signal<Object?> node);

SignalShapeProbe? _runtimeProbe;

/// Returns the currently registered runtime shape probe, if any.
SignalShapeProbe? get signalShapeProbe => _runtimeProbe;

/// Registers runtime node inspection for [signalShapeProbe]. Not public API.
void registerSignalShapeProbe(SignalShapeProbe probe) {
  _runtimeProbe = probe;
}
