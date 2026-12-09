import 'package:dangular_state_machine/view_model_contract.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Converts [TransitionStatus] values to [TemporalTransitionStatus].
extension TemporalTransitionStatusMapper on TransitionStatus {
  /// Maps this status to its [TemporalTransitionStatus] equivalent.
  TemporalTransitionStatus toTemporalTransitionStatus() => switch (this) {
    TransitionStatus.init => TemporalTransitionStatus.init,
    TransitionStatus.busy => TemporalTransitionStatus.busy,
    TransitionStatus.idle => TemporalTransitionStatus.idle,
    TransitionStatus.failure => TemporalTransitionStatus.failure,
  };
}
