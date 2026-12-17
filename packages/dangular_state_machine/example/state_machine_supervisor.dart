// Pure-Dart supervisor lifecycle example demonstrating SupervisorPlan algebra,
// StateMachineSupervisor atomic rollback, reboot, and fromSignal exclusive
// teardown (`disposeBeforeCreate: true`).
import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';

/// Authentication phases governed by [SupervisorPlan].
enum SessionPhase {
  /// Unauthenticated guest phase.
  guest,

  /// Interactive sign-in handshake phase.
  signingIn,

  /// Authenticated member session phase.
  member,
}

/// Orthogonal connectivity axis composed via `SupervisorPlan.product`.
enum NetworkMode {
  /// Network reachable.
  online,

  /// Network unreachable.
  offline,
}

/// Immutable state published by [SessionChildMachine].
final class SessionSnapshot {
  /// Creates a [SessionSnapshot].
  const SessionSnapshot({
    required this.phase,
    required this.generationLabel,
    this.actions = 0,
  });

  /// Active authentication phase.
  final SessionPhase phase;

  /// Label identifying the child generation.
  final String generationLabel;

  /// Number of domain actions processed by this child.
  final int actions;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SessionSnapshot &&
          other.phase == phase &&
          other.generationLabel == generationLabel &&
          other.actions == actions;

  @override
  int get hashCode => Object.hash(phase, generationLabel, actions);
}

/// Base event dispatched to [SessionChildMachine].
sealed class SessionEvent {
  const SessionEvent();
}

/// Records one user action inside the active child machine.
final class RecordSessionAction extends SessionEvent
    with CompletableEventMixin {
  /// Creates a [RecordSessionAction].
  RecordSessionAction();
}

final class _RecordActionCommand
    extends Command<SessionSnapshot, RecordSessionAction> {
  @override
  void execute(CommandContext<SessionSnapshot, RecordSessionAction> context) {
    final current = context.currentState;
    context.emit(
      SessionSnapshot(
        phase: current.phase,
        generationLabel: current.generationLabel,
        actions: current.actions + 1,
      ),
    );
  }
}

/// Single-use child machine managed by [StateMachineSupervisor].
final class SessionChildMachine
    extends CommandStateMachine<SessionSnapshot, SessionEvent> {
  /// Creates a [SessionChildMachine] for [phase] and [generationLabel].
  SessionChildMachine({
    required this.phase,
    required this.generationLabel,
    required this.lifecycleLog,
    this.failInit = false,
    super.parentCancelToken,
  }) : super(
         initialState: SessionSnapshot(
           phase: phase,
           generationLabel: generationLabel,
         ),
       ) {
    on(_RecordActionCommand());
  }

  /// Phase represented by this child.
  final SessionPhase phase;

  /// Unique label for this child instance.
  final String generationLabel;

  /// Shared lifecycle log used to verify teardown ordering.
  final List<String> lifecycleLog;

  /// Whether [onInit] fails to simulate a startup failure.
  final bool failInit;

  @override
  Future<void> onInit() async {
    lifecycleLog.add('$generationLabel:init');
    if (failInit) {
      throw StateError('$generationLabel init failed');
    }
  }

  @override
  Future<void> onDispose() async {
    await Future<void>.delayed(Duration.zero);
    lifecycleLog.add('$generationLabel:dispose_done');
  }
}

Future<void> main() async {
  // 1. Algebraic transition graph + Cartesian product + Mermaid diagram.
  final authPlan = SupervisorPlan<SessionPhase>(
    initial: SessionPhase.guest,
    transitions: {
      SessionPhase.guest: {SessionPhase.signingIn},
      SessionPhase.signingIn: {SessionPhase.member, SessionPhase.guest},
      SessionPhase.member: {SessionPhase.guest},
    },
  );
  final networkPlan = SupervisorPlan<NetworkMode>(
    initial: NetworkMode.online,
    transitions: {
      NetworkMode.online: {NetworkMode.offline},
      NetworkMode.offline: {NetworkMode.online},
    },
  );
  final composedPlan = authPlan.product(networkPlan);
  if (composedPlan.nodes.length != 6 ||
      !composedPlan.canTransition(
        (SessionPhase.guest, NetworkMode.online),
        (SessionPhase.signingIn, NetworkMode.online),
      )) {
    throw StateError('Unexpected SupervisorPlan.product topology.');
  }
  print(authPlan.toMermaid());

  // 2. Atomic swap (disposeBeforeCreate: false), rollback, and reboot.
  final atomicLog = <String>[];
  final atomicChildren = <SessionChildMachine>[];
  var failNextInit = false;
  var seq = 0;

  final atomicSupervisor =
      StateMachineSupervisor<SessionPhase, SessionSnapshot, SessionEvent>(
        plan: authPlan,
        create: (phase, cancelToken) {
          final label = '${phase.name}#${seq++}';
          atomicLog.add('$label:create');
          final child = SessionChildMachine(
            phase: phase,
            generationLabel: label,
            lifecycleLog: atomicLog,
            failInit: failNextInit,
            parentCancelToken: cancelToken,
          );
          atomicChildren.add(child);
          return child;
        },
      );

  await atomicSupervisor.init();
  await atomicSupervisor.addCompletable(RecordSessionAction());
  if (atomicSupervisor.state.value.actions != 1 ||
      atomicSupervisor.generation != 1) {
    throw StateError('Expected initial guest child at generation 1.');
  }

  // Illegal direct edge guest -> member returns false cleanly.
  if (await atomicSupervisor.tryTransitionTo(SessionPhase.member)) {
    throw StateError('Expected guest -> member to be rejected.');
  }

  await atomicSupervisor.transitionTo(SessionPhase.signingIn);
  await atomicSupervisor.transitionTo(SessionPhase.member);
  if (atomicSupervisor.currentKey != SessionPhase.member ||
      atomicSupervisor.generation != 3 ||
      !atomicChildren[0].isDisposed ||
      !atomicChildren[1].isDisposed) {
    throw StateError('Expected healthy member child and disposed ancestors.');
  }

  // Failed swap rolls back incoming child and preserves healthy member.
  failNextInit = true;
  var caughtRollback = false;
  try {
    await atomicSupervisor.transitionTo(SessionPhase.guest);
  } on StateError {
    caughtRollback = true;
  }
  failNextInit = false;
  if (!caughtRollback ||
      atomicSupervisor.currentKey != SessionPhase.member ||
      atomicSupervisor.generation != 3 ||
      atomicChildren[2].isDisposed ||
      !atomicChildren[3].isDisposed) {
    throw StateError('Expected atomic rollback to preserve member#2.');
  }

  await atomicSupervisor.reboot();
  if (atomicSupervisor.generation != 4 || !atomicChildren[2].isDisposed) {
    throw StateError('Expected reboot to advance generation and dispose old.');
  }
  await atomicSupervisor.dispose();

  // 3. Signal-driven exclusive teardown (disposeBeforeCreate: true).
  final exclusiveLog = <String>[];
  final keySource = StateMachinePlanKeySource<SessionPhase>(plan: authPlan);
  var exclSeq = 0;

  final exclusiveSupervisor =
      StateMachineSupervisor<
        SessionPhase,
        SessionSnapshot,
        SessionEvent
      >.fromSignal(
        keySignal: keySource.keySignal,
        plan: authPlan,
        disposeBeforeCreate: true,
        create: (phase, cancelToken) {
          final label = '${phase.name}#${exclSeq++}';
          exclusiveLog.add('$label:create');
          return SessionChildMachine(
            phase: phase,
            generationLabel: label,
            lifecycleLog: exclusiveLog,
            parentCancelToken: cancelToken,
          );
        },
      );

  await exclusiveSupervisor.init();
  keySource.transitionTo(SessionPhase.signingIn);
  await exclusiveSupervisor.settled;

  final disposeIndex = exclusiveLog.indexOf('guest#0:dispose_done');
  final createIndex = exclusiveLog.indexOf('signingIn#1:create');
  if (disposeIndex == -1 || createIndex == -1 || disposeIndex >= createIndex) {
    throw StateError(
      'Expected guest#0:dispose_done before signingIn#1:create: $exclusiveLog',
    );
  }
  print('exclusiveLog=$exclusiveLog');

  await exclusiveSupervisor.dispose();
  keySource.dispose();
}
