// Pure-Dart CommandStateMachine verified against an external TemporalSpec
// without embedding specification code in the production machine class.
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Base event for [CheckoutStepperMachine].
sealed class CheckoutEvent {
  const CheckoutEvent();
}

/// Advances the checkout flow by one step, clamped at step 2.
final class NextStep extends CheckoutEvent {
  /// Creates a [NextStep] event.
  const NextStep();

  @override
  String toString() => 'next';
}

/// Moves the checkout flow back one step, clamped at step 0.
final class PrevStep extends CheckoutEvent {
  /// Creates a [PrevStep] event.
  const PrevStep();

  @override
  String toString() => 'prev';
}

/// Resets the checkout flow to step 0.
final class ResetCheckout extends CheckoutEvent {
  /// Creates a [ResetCheckout] event.
  const ResetCheckout();

  @override
  String toString() => 'reset';
}

final class _NextStepCommand extends Command<int, NextStep> {
  @override
  void execute(CommandContext<int, NextStep> context) {
    if (context.currentState >= 2) return;
    context.emit(context.currentState + 1);
  }
}

final class _PrevStepCommand extends Command<int, PrevStep> {
  @override
  void execute(CommandContext<int, PrevStep> context) {
    if (context.currentState <= 0) return;
    context.emit(context.currentState - 1);
  }
}

final class _ResetCheckoutCommand extends Command<int, ResetCheckout> {
  @override
  void execute(CommandContext<int, ResetCheckout> context) => context.emit(0);
}

/// Production checkout stepper state machine (step range 0..2), kept free of
/// temporal specification boilerplate.
final class CheckoutStepperMachine
    extends CommandStateMachine<int, CheckoutEvent> {
  /// Creates a [CheckoutStepperMachine].
  CheckoutStepperMachine() : super(initialState: 0) {
    on(_NextStepCommand());
    on(_PrevStepCommand());
    on(_ResetCheckoutCommand());
  }
}

/// External temporal specification verified against [CheckoutStepperMachine].
TemporalSpec<int, dynamic, CheckoutEvent, dynamic, dynamic>
checkoutStepperSpec() => TemporalSpec.all(
  <TemporalSpec<int, dynamic, CheckoutEvent, dynamic, dynamic>>[
    TemporalSpec.invariant(
      'bounded-step',
      holds:
          (TemporalSnapshot<int, dynamic, CheckoutEvent, dynamic, dynamic> s) =>
              s.hasState && s.state! >= 0 && s.state! <= 2,
    ),
    TemporalSpec.transition(
      'valid-step-change',
      (
        int prev,
        int next,
        TemporalSnapshot<int, dynamic, CheckoutEvent, dynamic, dynamic> _,
      ) => (next - prev).abs() <= 1 || next == 0,
    ),
    TemporalSpec.leadsTo(
      'can-reset-from-complete',
      trigger:
          (TemporalSnapshot<int, dynamic, CheckoutEvent, dynamic, dynamic> s) =>
              s.state == 2,
      target:
          (TemporalSnapshot<int, dynamic, CheckoutEvent, dynamic, dynamic> s) =>
              s.state == 0,
      allowDispose: true,
    ),
  ],
);

typedef _ObservedStepper = (
  CheckoutStepperMachine,
  StateMachineTemporalObserver<int, dynamic, CheckoutEvent, dynamic, dynamic>,
);

Future<void> main() async {
  // 1. Exhaustive finite-state model check of the checkout stepper transition
  //    system (bounded invariant + weak-fair reset liveness).
  final model = TemporalModel<int>(
    name: 'CheckoutStepperModel',
    initialStates: const <int>[0],
    actions: <ModelAction<int>>[
      ModelAction<int>.deterministic(
        name: 'dispatch(next)',
        step: (int s) => s < 2 ? s + 1 : s,
      ),
      ModelAction<int>.deterministic(
        name: 'dispatch(prev)',
        step: (int s) => s > 0 ? s - 1 : s,
      ),
      ModelAction<int>.deterministic(
        name: 'dispatch(reset)',
        step: (int _) => 0,
      ),
    ],
    fairness: <FairnessConstraint>[
      FairnessConstraint.weakFair('dispatch(reset)'),
    ],
    invariants: <AlwaysProperty<int>>[
      TemporalProperty.always(
        'bounded-step',
        prop<int>((int s) => s >= 0 && s <= 2, label: '0 <= step <= 2'),
      ),
    ],
    liveness: <TemporalProperty<int>>[
      TemporalProperty.leadsTo(
        'can-reset-from-complete',
        prop<int>((int s) => s == 2, label: 'step == 2'),
        prop<int>((int s) => s == 0, label: 'step == 0'),
      ),
    ],
  );

  final modelResult = const ModelChecker().verify(model);
  if (!modelResult.passed) {
    throw StateError('ModelCheck failed:\n${modelResult.formatReport()}');
  }

  // 2. Stateful PBT over the live CheckoutStepperMachine + external observer.
  final generator = TemporalGenerator<_ObservedStepper>(
    name: 'checkout_stepper_pbt',
    create: (_, _) {
      final machine = CheckoutStepperMachine();
      final observer =
          StateMachineTemporalObserver.attach<
            int,
            dynamic,
            CheckoutEvent,
            dynamic,
            dynamic
          >(machine, spec: checkoutStepperSpec());
      return (machine, observer);
    },
    actions: <PbtAction<_ObservedStepper>>[
      PbtAction.withInput<_ObservedStepper, CheckoutEvent>(
        name: 'dispatch',
        input: Gen.constantFrom(const <CheckoutEvent>[
          NextStep(),
          PrevStep(),
          ResetCheckout(),
        ]),
        run: (pair, event, _) async {
          if (!pair.$1.isInitialized) {
            await pair.$1.init();
          }
          pair.$1.add(event);
        },
      ),
    ],
    dispose: (pair) async {
      pair.$2.dispose();
      await pair.$1.dispose();
    },
    defaultRuns: 25,
    defaultMaxSteps: 15,
    checkQuiescence: false,
  );

  final pbtResult = await runTemporalGenerator(generator, seed: 42);
  if (!pbtResult.passed) {
    throw StateError('PBT failed:\n${pbtResult.failure}');
  }
  print(
    'CheckoutStepperMachine verified: '
    '${modelResult.statesExplored} model states, '
    'PBT passed=${pbtResult.passed}.',
  );
}
