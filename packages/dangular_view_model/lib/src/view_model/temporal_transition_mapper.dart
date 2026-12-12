import 'package:dangular_state_machine/contract.dart';

import 'contract.dart';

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
