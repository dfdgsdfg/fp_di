import 'package:temporal_prop/temporal_prop.dart';

import '../machine/command_state_machine.dart';
import '../mixins/contract.dart';
import 'event_probe.dart';

/// Track B binding pairing an abstract [TemporalModel] with a concrete [VM].
final class TemporalModelBinding<
  VM extends CommandStateMachine<S, E>,
  S,
  N,
  E,
  ExtE,
  ExtN,
  M
> {
  /// Creates a Track B [TemporalModelBinding].
  const TemporalModelBinding({
    required this.model,
    required this.abstractOf,
    required this.project,
    required this.actions,
    this.checker = const ModelChecker(),
    this.allowStuttering = false,
    this.checkGuards = false,
    this.prefixTarget,
    this.maxPrefixes = 32,
  });

  /// Builds a [TemporalModelBinding] by synthesizing action entries from
  /// [eventProbes], [externalProbes], and [extraActions].
  factory TemporalModelBinding.fromProbes({
    required TemporalModel<M> model,
    required M Function(VM vm) abstractOf,
    required SnapshotProjector<M, S, N, E, ExtE, ExtN> project,
    List<EventProbe<VM, E>> eventProbes = const [],
    List<ExternalEventProbe<VM, ExtE>> externalProbes = const [],
    Map<String, PbtAction<VM>> extraActions = const {},
    ModelChecker checker = const ModelChecker(),
    bool allowStuttering = false,
    bool checkGuards = false,
    bool Function(M state)? prefixTarget,
    int maxPrefixes = 32,
  }) {
    final bound = <String, PbtAction<VM>>{};
    for (final probe in eventProbes) {
      bound[probe.name] = eventProbeToPbtAction<VM, E>(probe);
    }
    for (final probe in externalProbes) {
      bound[probe.name] = PbtAction<VM>.guided(
        name: probe.name,
        weight: probe.weight,
        guard: (vm) =>
            !vm.isDisposing &&
            !vm.isDisposed &&
            vm is ExternalEventSink<ExtE> &&
            probe.isEnabled(vm),
        run: (vm, ctx) {
          (vm as ExternalEventSink<ExtE>).onExternalEvent(
            probe.sample(vm, ctx),
          );
        },
      );
    }
    bound.addAll(extraActions);
    return TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M>(
      model: model,
      abstractOf: abstractOf,
      project: project,
      actions: Map<String, PbtAction<VM>>.unmodifiable(bound),
      checker: checker,
      allowStuttering: allowStuttering,
      checkGuards: checkGuards,
      prefixTarget: prefixTarget,
      maxPrefixes: maxPrefixes,
    );
  }

  /// Abstract [TemporalModel] verified by [ModelChecker].
  final TemporalModel<M> model;

  /// Pure projection mapping a concrete [VM] onto abstract state [M].
  final M Function(VM vm) abstractOf;

  /// Edge-aware snapshot projector lifting `TemporalSpec` onto [model].
  final SnapshotProjector<M, S, N, E, ExtE, ExtN> project;

  /// Concrete `PbtAction` bindings keyed by [ModelAction.name].
  final Map<String, PbtAction<VM>> actions;

  /// `ModelChecker` configuration used for model checking and BFS prefixes.
  final ModelChecker checker;

  /// Whether stuttering steps are permitted during refinement checks.
  final bool allowStuttering;

  /// Whether refinement checks require model and concrete guards to match.
  final bool checkGuards;

  /// Optional BFS prefix target predicate for `useBfsPrefixes`.
  final bool Function(M state)? prefixTarget;

  /// Maximum number of BFS shortest prefixes seeded into PBT.
  final int maxPrefixes;
}
