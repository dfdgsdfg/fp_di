// Pure-Dart CommandViewModel verified against an external TemporalSpec
// without embedding specification code in the production ViewModel class.
import 'package:dangular_state_machine/verification.dart';
import 'package:dangular_state_machine/view_model.dart';

/// Base event for [CheckoutStepperVm].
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

final class _NextStepCommand extends ViewCommand<int, String, NextStep> {
  @override
  void execute(ViewCommandContext<int, String, NextStep> context) {
    if (context.currentState >= 2) {
      context.emitTransition(TransitionStatus.idle);
      return;
    }
    context.emitTransition(TransitionStatus.busy);
    final next = context.currentState + 1;
    context.emit(next);
    context.emitTransition(TransitionStatus.idle);
    if (next == 2) {
      context.emitNotification('completed');
    }
  }
}

final class _PrevStepCommand extends ViewCommand<int, String, PrevStep> {
  @override
  void execute(ViewCommandContext<int, String, PrevStep> context) {
    if (context.currentState <= 0) {
      context.emitTransition(TransitionStatus.idle);
      return;
    }
    context.emitTransition(TransitionStatus.busy);
    context.emit(context.currentState - 1);
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _ResetCheckoutCommand
    extends ViewCommand<int, String, ResetCheckout> {
  @override
  void execute(ViewCommandContext<int, String, ResetCheckout> context) {
    context.emit(0);
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification('reset');
  }
}

/// Production checkout stepper view model (step range 0..2), kept free of
/// temporal specification boilerplate.
final class CheckoutStepperVm
    extends CommandViewModel<int, String, CheckoutEvent> {
  /// Creates a [CheckoutStepperVm].
  CheckoutStepperVm() : super(initialState: 0);

  @override
  List<Command<int, dynamic>> get commands => <Command<int, dynamic>>[
    _NextStepCommand(),
    _PrevStepCommand(),
    _ResetCheckoutCommand(),
  ];
}

/// External temporal specification verified against [CheckoutStepperVm].
TemporalSpec<int, String, CheckoutEvent, dynamic, dynamic>
checkoutStepperSpec() => TemporalSpec.all(<
  TemporalSpec<int, String, CheckoutEvent, dynamic, dynamic>
>[
  TemporalSpec.invariant(
    'bounded-step',
    holds: (TemporalSnapshot<int, String, CheckoutEvent, dynamic, dynamic> s) =>
        s.hasState && s.state! >= 0 && s.state! <= 2,
  ),
  TemporalSpec.transition(
    'valid-step-change',
    (
      int prev,
      int next,
      TemporalSnapshot<int, String, CheckoutEvent, dynamic, dynamic> _,
    ) => (next - prev).abs() <= 1 || next == 0,
  ),
  TemporalSpec.leadsTo(
    'event-settles-idle',
    trigger:
        (TemporalSnapshot<int, String, CheckoutEvent, dynamic, dynamic> s) =>
            s.event != null,
    target:
        (TemporalSnapshot<int, String, CheckoutEvent, dynamic, dynamic> s) =>
            s.status == TemporalTransitionStatus.idle,
  ),
]);

Future<void> main() async {
  // Exhaustive Track A model checking + Stateful PBT with external spec.
  final verifier =
      StateMachineVerifier.direct<
        CheckoutStepperVm,
        int,
        String,
        CheckoutEvent,
        dynamic,
        dynamic
      >(
        spec: checkoutStepperSpec,
        config:
            DirectFiniteModelConfig<
              CheckoutStepperVm,
              int,
              String,
              CheckoutEvent,
              dynamic,
              dynamic
            >(
              create: CheckoutStepperVm.new,
              probes: <EventProbe<CheckoutStepperVm, CheckoutEvent>>[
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
        ),
      );

  final report = await verifier.verifyAll();
  print(report.formatSummary());
  if (!report.passed) {
    throw StateError('Verification failed:\n${report.formatSummary()}');
  }
}
