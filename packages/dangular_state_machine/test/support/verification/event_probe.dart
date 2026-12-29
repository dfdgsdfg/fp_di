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
       _build = null {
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
       _build = build {
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
  }

  /// Unique probe name used in model actions and PBT statistics.
  final String name;

  /// Finite value list for [EventProbe.finite], or `null` when generated.
  final List<E>? values;

  /// Optional precondition evaluated against [VM].
  final bool Function(VM vm)? guard;

  /// Relative selection weight during Stateful PBT.
  final int weight;

  /// Whether PBT dispatches events via `addCompletable` instead of `add`.
  final bool useCompletable;

  final E Function(VM vm, PbtContext ctx)? _build;

  /// Whether this probe provides a finite deterministic value list.
  bool get isFinite => values != null;

  /// Whether [guard] permits dispatching this probe on [vm].
  bool isEnabled(VM vm) => guard?.call(vm) ?? true;

  /// Samples one concrete event [E] for Stateful PBT.
  E sample(VM vm, PbtContext ctx) {
    final finite = values;
    if (finite != null) {
      return finite[ctx.rng.nextInt(finite.length)];
    }
    return _build!(vm, ctx);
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
PbtAction<VM> eventProbeToPbtAction<
  VM extends CommandStateMachine<dynamic, E>,
  E
>(EventProbe<VM, E> probe) => PbtAction<VM>.guided(
  name: probe.name,
  weight: probe.weight,
  guard: (vm) => !vm.isDisposing && !vm.isDisposed && probe.isEnabled(vm),
  run: (vm, ctx) {
    final event = probe.sample(vm, ctx);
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
