import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/src/machine/command_state_machine.dart'
    show stateMachineHasPendingWork;
import 'package:temporal_prop/temporal_prop.dart';

/// Event probe used by `verification.dart` for model checking and Stateful PBT.
final class EventProbe<VM, E> {
  /// Creates a deterministic finite probe sampling each element of [values].
  EventProbe.finite({
    required this.name,
    required List<E> values,
    this.guard,
    this.weight = 1,
    this.useCompletable = true,
  }) : values = List<E>.unmodifiable(values),
       cancelableProbability = 0.0,
       preCancelProbability = 0.0,
       _build = null,
       _buildWithCancel = null {
    if (values.isEmpty) {
      throw ArgumentError.value(
        values,
        'values',
        'EventProbe.finite requires at least one event value.',
      );
    }
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
  }

  /// Creates a randomized probe building events from `(vm, ctx)`.
  EventProbe.generated({
    required this.name,
    required E Function(VM vm, PbtContext ctx) build,
    this.guard,
    this.weight = 1,
    this.useCompletable = true,
  }) : values = null,
       cancelableProbability = 0.0,
       preCancelProbability = 0.0,
       _build = build,
       _buildWithCancel = null {
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
  }

  /// Creates a randomized probe that attaches an optional per-event
  /// [CancelToken] (optionally pre-cancelled before dispatch).
  EventProbe.withCancel({
    required this.name,
    required E Function(VM vm, PbtContext ctx, CancelToken? cancelToken) build,
    this.cancelableProbability = 1.0,
    this.preCancelProbability = 0.2,
    this.guard,
    this.weight = 1,
    this.useCompletable = true,
  }) : values = null,
       _build = null,
       _buildWithCancel = build {
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
    if (cancelableProbability < 0.0 || cancelableProbability > 1.0) {
      throw ArgumentError.value(
        cancelableProbability,
        'cancelableProbability',
        'must be between 0.0 and 1.0',
      );
    }
    if (preCancelProbability < 0.0 || preCancelProbability > 1.0) {
      throw ArgumentError.value(
        preCancelProbability,
        'preCancelProbability',
        'must be between 0.0 and 1.0',
      );
    }
  }

  /// Unique probe name used in model actions and PBT statistics.
  final String name;

  /// Finite value list for [EventProbe.finite], or `null` when generated.
  final List<E>? values;

  /// Probability of creating a [CancelSource] for [EventProbe.withCancel].
  final double cancelableProbability;

  /// Probability of pre-cancelling the created [CancelSource] before dispatch.
  final double preCancelProbability;

  /// Optional precondition evaluated against [VM].
  final bool Function(VM vm)? guard;

  /// Relative selection weight during Stateful PBT.
  final int weight;

  /// Whether PBT dispatches events via `addCompletable` instead of `add`.
  final bool useCompletable;

  final E Function(VM vm, PbtContext ctx)? _build;
  final E Function(VM vm, PbtContext ctx, CancelToken? cancelToken)?
  _buildWithCancel;

  /// Whether this probe provides a finite deterministic value list.
  bool get isFinite => values != null;

  /// Whether this probe was built with [EventProbe.withCancel].
  bool get hasCancelBuilder => _buildWithCancel != null;

  /// Whether [guard] permits dispatching this probe on [vm].
  bool isEnabled(VM vm) => guard?.call(vm) ?? true;

  /// Samples one concrete event [E] for Stateful PBT.
  E sample(VM vm, PbtContext ctx) {
    final finite = values;
    if (finite != null) {
      return finite[ctx.rng.nextInt(finite.length)];
    }
    final cancelBuilder = _buildWithCancel;
    if (cancelBuilder != null) {
      return cancelBuilder(vm, ctx, null);
    }
    return _build!(vm, ctx);
  }

  /// Samples one concrete event [E] along with an optional [CancelSource].
  ({E event, CancelSource? source}) sampleWithCancel(
    VM vm,
    PbtContext ctx, {
    required CancelSource Function() createSource,
  }) {
    final cancelBuilder = _buildWithCancel;
    if (cancelBuilder == null) {
      return (event: sample(vm, ctx), source: null);
    }
    final attachCancel =
        cancelableProbability >= 1.0 ||
        ctx.rng.nextDouble() < cancelableProbability;
    final source = attachCancel ? createSource() : null;
    if (source != null &&
        preCancelProbability > 0.0 &&
        (preCancelProbability >= 1.0 ||
            ctx.rng.nextDouble() < preCancelProbability)) {
      source.cancel(ExternalCancelReason('probe_pre_cancel:$name'));
    }
    return (event: cancelBuilder(vm, ctx, source?.token), source: source);
  }
}

/// External channel probe targeting [ExternalEventSink.onExternalEvent].
final class ExternalEventProbe<VM, ExtE> {
  /// Creates a deterministic finite external event probe.
  ExternalEventProbe.finite({
    required this.name,
    required List<ExtE> values,
    this.guard,
    this.weight = 1,
  }) : values = List<ExtE>.unmodifiable(values),
       _build = null {
    if (values.isEmpty) {
      throw ArgumentError.value(
        values,
        'values',
        'ExternalEventProbe.finite requires at least one event value.',
      );
    }
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
  }

  /// Creates a randomized external event probe.
  ExternalEventProbe.generated({
    required this.name,
    required ExtE Function(VM vm, PbtContext ctx) build,
    this.guard,
    this.weight = 1,
  }) : values = null,
       _build = build {
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
  }

  /// Unique probe name used in model actions and PBT statistics.
  final String name;

  /// Finite value list for [ExternalEventProbe.finite], or `null`.
  final List<ExtE>? values;

  /// Optional precondition evaluated against [VM].
  final bool Function(VM vm)? guard;

  /// Relative selection weight during Stateful PBT.
  final int weight;

  final ExtE Function(VM vm, PbtContext ctx)? _build;

  /// Whether this probe provides a finite deterministic value list.
  bool get isFinite => values != null;

  /// Whether [guard] permits dispatching this probe on [vm].
  bool isEnabled(VM vm) => guard?.call(vm) ?? true;

  /// Samples one external event [ExtE] for Stateful PBT.
  ExtE sample(VM vm, PbtContext ctx) {
    final finite = values;
    if (finite != null) {
      return finite[ctx.rng.nextInt(finite.length)];
    }
    return _build!(vm, ctx);
  }
}

/// Converts an [EventProbe] into a [PbtAction] targeting [VM].
PbtAction<VM>
eventProbeToPbtAction<VM extends CommandStateMachine<dynamic, E>, E>(
  EventProbe<VM, E> probe, {
  void Function(VM vm, CancelSource source)? onCancelSourceCreated,
}) => PbtAction<VM>.guided(
  name: probe.name,
  weight: probe.weight,
  guard: (vm) => !vm.isDisposing && !vm.isDisposed && probe.isEnabled(vm),
  run: (vm, ctx) {
    final E event;
    if (probe.hasCancelBuilder) {
      final sampled = probe.sampleWithCancel(
        vm,
        ctx,
        createSource: CancelSource.new,
      );
      event = sampled.event;
      final source = sampled.source;
      if (source != null) {
        onCancelSourceCreated?.call(vm, source);
      }
    } else {
      event = probe.sample(vm, ctx);
    }
    if (!probe.useCompletable) {
      vm.add(event);
      return null;
    }
    final future = vm.addCompletable(event);
    if (ctx.fuzz.hasPending || stateMachineHasPendingWork(vm)) {
      unawaited(future);
      return null;
    }
    return future;
  },
);

/// Converts an [ExternalEventProbe] into a [PbtAction] targeting [VM].
PbtAction<VM> externalEventProbeToPbtAction<
  VM extends ExternalEventSink<ExtE>,
  ExtE
>(ExternalEventProbe<VM, ExtE> probe) => PbtAction<VM>.guided(
  name: probe.name,
  weight: probe.weight,
  guard: (vm) {
    if (vm is LifecycleManageable) {
      final lifecycle = vm as LifecycleManageable;
      if (lifecycle.isDisposing || lifecycle.isDisposed) return false;
    }
    return probe.isEnabled(vm);
  },
  run: (vm, ctx) => vm.onExternalEvent(probe.sample(vm, ctx)),
);
