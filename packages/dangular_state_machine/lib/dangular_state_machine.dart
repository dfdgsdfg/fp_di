/// Command-driven pure-Dart state machine engine and contracts.
library;

export 'package:fp_signal/fp_signal.dart';

export 'contract.dart';
export 'src/command/command_algebra.dart';
export 'src/command/completable_event_mixin.dart';
export 'src/machine/command_state_machine.dart'
    hide
        CoordinationTap,
        attachCoordinationTap,
        attachMachineChannelTap,
        isCapabilityLookupClosed,
        notifyRegisteredObservers,
        stateMachineCoordinationTopology,
        stateMachineHasPendingWork;
export 'src/mixins/external_channel_mixin.dart'
    hide attachExternalNotificationTap;
export 'src/mixins/periodic_event_mixin.dart';
export 'src/mixins/shadow_state_mixin.dart';
export 'src/state/state_emitter.dart';
export 'src/supervisor/state_machine_plan_key_source.dart';
export 'src/supervisor/state_machine_supervisor.dart';
