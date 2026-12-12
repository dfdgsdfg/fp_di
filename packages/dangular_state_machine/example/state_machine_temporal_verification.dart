// Pure-Dart CommandStateMachine verified against an external TemporalSpec
// without embedding specification code in the production machine class.
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/verification.dart';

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

Future<void> main() async {
  // Exhaustive Track A model checking + Stateful PBT with external spec.
  final verifier =
      StateMachineVerifier.direct<
        CheckoutStepperMachine,
        int,
        dynamic,
        CheckoutEvent,
        dynamic,
        dynamic
      >(
        spec: checkoutStepperSpec,
        config:
            DirectFiniteModelConfig<
              CheckoutStepperMachine,
              int,
              dynamic,
              CheckoutEvent,
              dynamic,
              dynamic
            >(
              create: CheckoutStepperMachine.new,
              probes: <EventProbe<CheckoutStepperMachine, CheckoutEvent>>[
                EventProbe.finite(
                  name: 'dispatch',
                  values: const <CheckoutEvent>[
                    NextStep(),
                    PrevStep(),
                    ResetCheckout(),
                  ],
                ),
              ],
              fairness: <FairnessConstraint>[
                FairnessConstraint.weakFair('dispatch(reset)'),
              ],
            ),
        pbtConfig: const StateMachinePbtConfig(
          runs: 25,
          maxSteps: 15,
          seed: 42,
          checkQuiescence: false,
        ),
      );

  final report = await verifier.verifyAll();
  print(report.formatSummary());
  if (!report.passed) {
    throw StateError('Verification failed:\n${report.formatSummary()}');
  }
}
