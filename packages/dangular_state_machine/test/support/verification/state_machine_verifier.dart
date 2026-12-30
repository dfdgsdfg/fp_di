import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/src/machine/command_state_machine.dart'
    show stateMachineCoordinationTopology, stateMachineHasPendingWork;
import 'package:dangular_state_machine/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

import 'direct_finite_model.dart';
import 'event_probe.dart';
import 'state_machine_pbt_config.dart';
import 'temporal_model_binding.dart';

/// Result type returned by [StateMachineVerifier.checkProperties].
typedef PropertyCheckResult = TemporalGeneratorRunResult;

/// Aggregated verification report returned by [StateMachineVerifier.verifyAll].
final class VerificationReport<M> {
  /// Creates a [VerificationReport].
  const VerificationReport({
    this.modelCheck,
    this.counterexampleReplay,
    this.refinement,
    required this.properties,
  });

  /// Stage 1 exhaustive model-checking result, when Track A or Track B runs.
  final ModelCheckResult<M>? modelCheck;

  /// Stage 2 counterexample replay result when Track B model checking failed.
  final CounterexampleReplayResult<M>? counterexampleReplay;

  /// Stage 3 step-level refinement conformance result for Track B bindings.
  final RefinementCheckResult<M>? refinement;

  /// Stage 4 command-aware Stateful PBT result.
  final PropertyCheckResult properties;

  /// Whether every executed verification stage passed.
  bool get passed =>
      (modelCheck?.passed ?? true) &&
      (refinement?.passed ?? true) &&
      properties.passed;

  /// Aggregated action guard and execution statistics from Stateful PBT.
  Map<String, PbtActionStats> get actionStats =>
      properties.report?.actionStats ??
      properties.vacuityFailure?.report?.actionStats ??
      properties.failure?.report?.actionStats ??
      const {};

  /// Property names whose triggers remained vacuous across Stateful PBT runs.
  List<String> get vacuousProperties =>
      properties.report?.vacuousProperties ??
      properties.vacuityFailure?.untriggeredProperties ??
      properties.failure?.report?.vacuousProperties ??
      const [];

  /// Formats a multi-stage human-readable verification summary.
  String formatSummary() {
    final buf = StringBuffer();
    if (modelCheck != null) {
      buf.write(modelCheck!.formatReport());
    }
    if (counterexampleReplay != null) {
      buf.write(counterexampleReplay!.formatReport());
    }
    if (refinement != null) {
      buf.write(refinement!.formatReport());
    }
    if (properties.report != null) {
      buf.write(properties.report!.formatSummary());
    } else if (properties.failure != null) {
      buf.writeln('${properties.failure}');
    } else if (properties.vacuityFailure != null) {
      buf.writeln('${properties.vacuityFailure}');
    }
    return buf.toString();
  }
}

/// Unified four-stage verifier over a spec-bound [CommandStateMachine].
final class StateMachineVerifier<
  VM extends CommandStateMachine<S, E>,
  S,
  N,
  E,
  ExtE,
  ExtN,
  M
> {
  StateMachineVerifier._({
    required VM Function(Random rng, AsyncFuzzController fuzz) create,
    required this.eventProbes,
    required this.externalProbes,
    required this.extraActions,
    required this.pbtConfig,
    this.cancelGroupsOf,
    this.spec,
    this.directConfig,
    this.binding,
    TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M> Function()? bindingFactory,
    this.dispose,
  }) : _create = create,
       _bindingFactory = bindingFactory;

  /// Creates a Track A verifier for pure synchronous finite machines.
  static StateMachineVerifier<VM, S, N, E, ExtE, ExtN, DirectMachineSnapshot<S>>
  direct<VM extends CommandStateMachine<S, E>, S, N, E, ExtE, ExtN>({
    required DirectFiniteModelConfig<VM, S, N, E, ExtE, ExtN> config,
    TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec,
    List<CancelGroup> Function(VM vm)? cancelGroupsOf,
    StateMachinePbtConfig pbtConfig = const StateMachinePbtConfig(),
    List<PbtAction<VM>> extraActions = const [],
    FutureOr<void> Function(VM vm)? dispose,
  }) =>
      StateMachineVerifier<VM, S, N, E, ExtE, ExtN, DirectMachineSnapshot<S>>._(
        create: (_, _) => config.create(),
        spec: spec,
        cancelGroupsOf: cancelGroupsOf,
        directConfig: config,
        bindingFactory: config.toModelBinding,
        eventProbes: config.probes,
        externalProbes: config.externalProbes,
        extraActions: extraActions,
        pbtConfig: pbtConfig,
        dispose: dispose,
      );

  /// Creates a Track B verifier pairing an async/IO machine with [binding].
  static StateMachineVerifier<VM, S, N, E, ExtE, ExtN, M>
  withModel<VM extends CommandStateMachine<S, E>, S, N, E, ExtE, ExtN, M>({
    required VM Function(Random rng, AsyncFuzzController fuzz) create,
    required TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M> binding,
    TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec,
    List<EventProbe<VM, E>> eventProbes = const [],
    List<ExternalEventProbe<VM, ExtE>> externalProbes = const [],
    List<PbtAction<VM>> extraActions = const [],
    List<CancelGroup> Function(VM vm)? cancelGroupsOf,
    StateMachinePbtConfig pbtConfig = const StateMachinePbtConfig(),
    FutureOr<void> Function(VM vm)? dispose,
  }) => StateMachineVerifier<VM, S, N, E, ExtE, ExtN, M>._(
    create: create,
    spec: spec,
    binding: binding,
    eventProbes: eventProbes,
    externalProbes: externalProbes,
    extraActions: extraActions,
    cancelGroupsOf: cancelGroupsOf,
    pbtConfig: pbtConfig,
    dispose: dispose,
  );

  /// Creates a PBT-only verifier when no `TemporalModel` is supplied.
  static StateMachineVerifier<VM, S, N, E, ExtE, ExtN, Never>
  pbtOnly<VM extends CommandStateMachine<S, E>, S, N, E, ExtE, ExtN>({
    required VM Function(Random rng, AsyncFuzzController fuzz) create,
    TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec,
    List<EventProbe<VM, E>> eventProbes = const [],
    List<ExternalEventProbe<VM, ExtE>> externalProbes = const [],
    List<PbtAction<VM>> extraActions = const [],
    List<CancelGroup> Function(VM vm)? cancelGroupsOf,
    StateMachinePbtConfig pbtConfig = const StateMachinePbtConfig(),
    FutureOr<void> Function(VM vm)? dispose,
  }) => StateMachineVerifier<VM, S, N, E, ExtE, ExtN, Never>._(
    create: create,
    spec: spec,
    eventProbes: eventProbes,
    externalProbes: externalProbes,
    extraActions: extraActions,
    cancelGroupsOf: cancelGroupsOf,
    pbtConfig: pbtConfig,
    dispose: dispose,
  );

  final VM Function(Random rng, AsyncFuzzController fuzz) _create;
  final TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M> Function()?
  _bindingFactory;
  TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M>? _cachedBinding;

  bool get _hasModel => binding != null || _bindingFactory != null;

  TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M>? _resolveBinding() =>
      binding ?? (_cachedBinding ??= _bindingFactory?.call());

  /// Optional external [TemporalSpec] factory overriding
  /// `StateMachineTemporalSpecifiable.temporalSpec`.
  final TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec;

  /// Optional Track A finite exploration configuration.
  final DirectFiniteModelConfig<VM, S, N, E, ExtE, ExtN>? directConfig;

  /// Optional Track B abstract model binding.
  final TemporalModelBinding<VM, S, N, E, ExtE, ExtN, M>? binding;

  /// Event probes exercised during Stateful PBT.
  final List<EventProbe<VM, E>> eventProbes;

  /// External channel probes exercised during Stateful PBT.
  final List<ExternalEventProbe<VM, ExtE>> externalProbes;

  /// Extra custom `PbtAction`s appended to Stateful PBT.
  final List<PbtAction<VM>> extraActions;

  /// Optional extra [CancelGroup] supplier merged with slot-declared groups.
  final List<CancelGroup> Function(VM vm)? cancelGroupsOf;

  /// Configuration for Stateful PBT runs.
  final StateMachinePbtConfig pbtConfig;

  /// Optional custom teardown callback replacing `vm.dispose()`.
  final FutureOr<void> Function(VM vm)? dispose;

  int _nextPlanSeq = 0;

  final _attachedObservers =
      Expando<
        StateMachineTemporalObserver<
          dynamic,
          dynamic,
          dynamic,
          dynamic,
          dynamic
        >
      >('state_machine_verifier_observer');

  final _attachedCoordObservers = Expando<CoordinationTemporalObserver>(
    'state_machine_verifier_coord_observer',
  );

  final _allCancelSources = Expando<List<CancelSource>>(
    'state_machine_verifier_all_cancel_sources',
  );

  final _openCancelSources = Expando<List<CancelSource>>(
    'state_machine_verifier_open_cancel_sources',
  );

  TemporalSpec<S, N, E, ExtE, ExtN> Function()? get _effectiveSpec =>
      spec ?? directConfig?.spec;

  VM _createAndInit(Random rng, AsyncFuzzController fuzz) {
    final overrideSpec = _effectiveSpec;
    final VM vm = _create(rng, fuzz);
    final TemporalSpec<S, dynamic, E, dynamic, dynamic>? resolvedSpec =
        overrideSpec?.call() ?? _extractHostSpec(vm);
    if (resolvedSpec == null &&
        !pbtConfig.allowMissingSpec &&
        !pbtConfig.effectiveMonitorCoordination) {
      throw StateError(
        'StateMachineVerifier requires either an explicit spec: parameter or '
        '${vm.runtimeType} to implement StateMachineTemporalSpecifiable '
        'with a non-null temporalSpec (or set '
        'StateMachinePbtConfig(allowMissingSpec: true)).',
      );
    }
    if (resolvedSpec is TemporalSpec<S, N, E, ExtE, ExtN>) {
      _attachedObservers[vm] =
          StateMachineTemporalObserver.attach<S, N, E, ExtE, ExtN>(
            vm,
            spec: resolvedSpec,
            registerInRegistry: true,
          );
    } else if (resolvedSpec != null) {
      _attachedObservers[vm] =
          StateMachineTemporalObserver.attach<S, dynamic, E, dynamic, dynamic>(
            vm,
            spec: resolvedSpec,
            registerInRegistry: true,
          );
    }
    if (pbtConfig.effectiveMonitorCoordination) {
      _attachedCoordObservers[vm] = CoordinationTemporalObserver.attach(
        vm,
        registerInRegistry: true,
        includeLiveness: pbtConfig.coordinationLiveness,
      );
    }
    if (!vm.isInitialized) {
      final result = vm.init();
      if (result is Future<void>) {
        unawaited(
          result.then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) =>
                Zone.current.handleUncaughtError(error, stack),
          ),
        );
      }
    }
    return vm;
  }

  TemporalSpec<S, dynamic, E, dynamic, dynamic>? _extractHostSpec(VM vm) {
    final Object host = vm;
    if (host
        is! StateMachineTemporalSpecifiable<
          dynamic,
          dynamic,
          dynamic,
          dynamic,
          dynamic
        >) {
      return null;
    }
    final resolved = host.temporalSpec;
    if (resolved is TemporalSpec<S, dynamic, E, dynamic, dynamic>) {
      return resolved;
    }
    return null;
  }

  FutureOr<void> _disposeVm(VM vm) {
    final result = dispose != null ? dispose!(vm) : vm.dispose();
    void cleanup() {
      _attachedCoordObservers[vm]?.dispose();
      _attachedCoordObservers[vm] = null;
      _attachedObservers[vm]?.dispose();
      _attachedObservers[vm] = null;
      final sources = _allCancelSources[vm];
      if (sources != null) {
        for (final source in sources) {
          source.dispose();
        }
        sources.clear();
        _allCancelSources[vm] = null;
      }
      _openCancelSources[vm]?.clear();
      _openCancelSources[vm] = null;
    }

    if (result is Future<void>) {
      return result.whenComplete(cleanup);
    }
    cleanup();
    return result;
  }

  TemporalSpec<S, dynamic, E, dynamic, dynamic> _extractSpecForModel() {
    final overrideSpec = _effectiveSpec;
    if (overrideSpec != null) {
      return overrideSpec();
    }
    final prevEnabled = TemporalRegistry.enabled;
    TemporalRegistry.enabled = false;
    final vm = _create(Random(0), AsyncFuzzController());
    try {
      final eagerSpec = _extractHostSpec(vm);
      if (eagerSpec != null) {
        return eagerSpec;
      }
      final initResult = vm.init();
      if (initResult is Future<void>) {
        unawaited(initResult.then<void>((_) {}, onError: (Object _) {}));
      }
      final machineSpec = _extractHostSpec(vm);
      if (machineSpec == null) {
        throw StateError(
          'checkModel() requires either an explicit spec: parameter or '
          '${vm.runtimeType} to implement StateMachineTemporalSpecifiable '
          'with a non-null temporalSpec.',
        );
      }
      return machineSpec;
    } finally {
      final d = vm.dispose();
      if (d is Future<void>) unawaited(d);
      TemporalRegistry.enabled = prevEnabled;
    }
  }

  TemporalRefinement<VM, M> _requireRefinement() {
    final b = _resolveBinding();
    if (b == null) {
      throw StateError(
        'Track A DirectFiniteModelConfig or Track B TemporalModelBinding is '
        'required for counterexample replay and refinement checks.',
      );
    }
    return TemporalRefinement<VM, M>(
      model: b.model,
      create: _createAndInit,
      abstractOf: b.abstractOf,
      actions: b.actions,
      dispose: _disposeVm,
      interleaving: pbtConfig.interleaving,
      asyncErrorProbability: pbtConfig.asyncErrorProbability,
    );
  }

  /// Stage 1: Runs Track A or Track B `ModelChecker` exploration with an
  /// explicit `spec:` or `StateMachineTemporalSpecifiable.temporalSpec`.
  ModelCheckResult<M> checkModel() {
    final b = _resolveBinding();
    if (b == null) {
      throw StateError(
        'checkModel() requires either DirectFiniteModelConfig (Track A) or '
        'TemporalModelBinding (Track B).',
      );
    }
    final rawSpec = _extractSpecForModel();
    final TemporalModel<M> lifted = rawSpec.withReifiedTypes<TemporalModel<M>>(
      <S1, N1, E1, ExtE1, ExtN1>(reifiedSpec) =>
          TemporalSpecBridge.lift<M, S1, N1, E1, ExtE1, ExtN1>(
            b.model,
            reifiedSpec,
            project: (state, {prevState, actionName}) {
              final Object base = b.project(
                state,
                prevState: prevState,
                actionName: actionName,
              );
              if (base is TemporalSnapshot<S1, N1, E1, ExtE1, ExtN1>) {
                return base;
              }
              return (base as TemporalSnapshot<S, N, E, ExtE, ExtN>)
                  .mapChannels<S1, N1, E1, ExtE1, ExtN1>(
                    state: (s) => s is S1 ? s as S1 : null,
                    notification: (n) => n is N1 ? n as N1 : null,
                    event: (e) => e is E1 ? e as E1 : null,
                    externalEvent: (ee) => ee is ExtE1 ? ee as ExtE1 : null,
                    externalNotification: (en) =>
                        en is ExtN1 ? en as ExtN1 : null,
                  );
            },
          ),
    );
    return b.checker.verify<M>(lifted);
  }

  /// Stage 2: Replays a failing [ModelCheckResult] on concrete [VM] instances
  /// inside `TemporalTestZone`.
  Future<CounterexampleReplayResult<M>> replayCounterexample(
    ModelCheckResult<M> result, {
    int lassoUnrolls = 2,
    int seed = 0,
    bool confirmOnAbstractMatch = false,
  }) => replayModelCounterexample<VM, M>(
    _requireRefinement(),
    result,
    lassoUnrolls: lassoUnrolls,
    seed: seed,
    confirmOnAbstractMatch: confirmOnAbstractMatch,
  );

  /// Stage 3: Runs step-level `TemporalRefinement` conformance with DDMin
  /// shrinking against the resolved model binding.
  Future<RefinementCheckResult<M>> checkRefinement({
    int? runs,
    int? maxSteps,
    int? seed,
    bool? allowStuttering,
    bool? checkGuards,
    bool? shrink,
  }) {
    final b = _resolveBinding();
    if (b == null) {
      throw StateError(
        'checkRefinement() requires a Track A config or Track B '
        'TemporalModelBinding.',
      );
    }
    return runRefinementCheck<VM, M>(
      _requireRefinement(),
      runs: runs ?? pbtConfig.runs,
      maxSteps: maxSteps ?? pbtConfig.maxSteps,
      seed: seed ?? pbtConfig.seed,
      allowStuttering: allowStuttering ?? b.allowStuttering,
      checkGuards: checkGuards ?? b.checkGuards,
      shrink: shrink ?? pbtConfig.shrink,
    );
  }

  /// Stage 4: Synthesizes a `TemporalGenerator<VM>` from probes and
  /// [pbtConfig], and runs Stateful PBT against the machine's attached spec.
  Future<PropertyCheckResult> checkProperties({
    int? runs,
    int? maxSteps,
    int? seed,
    bool? shrink,
  }) {
    final b = (binding != null || pbtConfig.useBfsPrefixes)
        ? _resolveBinding()
        : _cachedBinding;
    final includeRawProbes = directConfig == null || b == null;
    final probeActions = <PbtAction<VM>>[
      if (includeRawProbes) ...[
        for (final probe in eventProbes)
          eventProbeToPbtAction<VM, E>(
            probe,
            onCancelSourceCreated: _trackCancelSource,
          ),
        for (final probe in externalProbes) _externalProbeAction(probe),
      ],
      ...extraActions,
      if (pbtConfig.policyStressBurst && eventProbes.isNotEmpty)
        _policyStressBurstAction(),
      if (pbtConfig.effectiveSynthesizeCancelGroups) _cancelGroupAction(),
      if (pbtConfig.effectiveSynthesizePlans) _runPlanAction(),
      if (pbtConfig.effectiveSynthesizePlans ||
          eventProbes.any((p) => p.hasCancelBuilder))
        _cancelSynthesizedTokenAction(),
      if (pbtConfig.includeMidFlightDispose) _midFlightDisposeAction(),
    ];

    final TemporalGenerator<VM> generator;
    if (b != null && pbtConfig.useBfsPrefixes) {
      final base = _requireRefinement().toGenerator(
        name: '$VM(${b.model.name})',
        useBfsPrefixes: true,
        prefixTarget: b.prefixTarget,
        maxPrefixes: b.maxPrefixes,
        prefixChecker: b.checker,
        defaultRuns: pbtConfig.runs,
        defaultMaxSteps: pbtConfig.maxSteps,
        interleaving: pbtConfig.interleaving,
        asyncErrorProbability: pbtConfig.asyncErrorProbability,
        drainBeforeCheck: pbtConfig.drainBeforeCheck,
        checkQuiescence: pbtConfig.checkQuiescence,
        requireTriggered: pbtConfig.requireTriggered,
      );
      final existingNames = {for (final a in base.actions) a.name};
      final combinedActions = <PbtAction<VM>>[
        ...base.actions,
        for (final extra in probeActions)
          if (!existingNames.contains(extra.name)) extra,
      ];
      generator = base.copyWith(actions: combinedActions);
    } else {
      final actions = <PbtAction<VM>>[
        if (b != null) ...b.actions.values,
        for (final extra in probeActions)
          if (b == null || !b.actions.containsKey(extra.name)) extra,
      ];
      generator = TemporalGenerator<VM>(
        name: '$VM',
        create: _createAndInit,
        actions: actions,
        dispose: _disposeVm,
        interleaving: pbtConfig.interleaving,
        asyncErrorProbability: pbtConfig.asyncErrorProbability,
        defaultRuns: pbtConfig.runs,
        defaultMaxSteps: pbtConfig.maxSteps,
        drainBeforeCheck: pbtConfig.drainBeforeCheck,
        checkQuiescence: pbtConfig.checkQuiescence,
        requireTriggered: pbtConfig.requireTriggered,
      );
    }

    return runTemporalGenerator<VM>(
      generator,
      runs: runs ?? pbtConfig.runs,
      maxSteps: maxSteps ?? pbtConfig.maxSteps,
      seed: seed ?? pbtConfig.seed,
      shrink: shrink ?? pbtConfig.shrink,
    );
  }

  /// Runs the four-stage verification pipeline (`checkModel` ->
  /// `replayCounterexample` on failure -> `checkRefinement` ->
  /// `checkProperties`) and returns an aggregated [VerificationReport].
  Future<VerificationReport<M>> verifyAll({int lassoUnrolls = 2}) async {
    final ModelCheckResult<M>? modelResult = _hasModel ? checkModel() : null;
    CounterexampleReplayResult<M>? replayResult;
    if (modelResult != null && !modelResult.passed && _hasModel) {
      replayResult = await replayCounterexample(
        modelResult,
        lassoUnrolls: lassoUnrolls,
        seed: pbtConfig.seed ?? 0,
      );
    }
    final RefinementCheckResult<M>? refinementResult = _hasModel
        ? await checkRefinement()
        : null;
    final PropertyCheckResult propertyResult = await checkProperties();
    return VerificationReport<M>(
      modelCheck: modelResult,
      counterexampleReplay: replayResult,
      refinement: refinementResult,
      properties: propertyResult,
    );
  }

  PbtAction<VM> _externalProbeAction(ExternalEventProbe<VM, ExtE> probe) =>
      PbtAction<VM>.guided(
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

  void _trackCancelSource(VM vm, CancelSource source) {
    (_allCancelSources[vm] ??= <CancelSource>[]).add(source);
    if (!source.token.isCancelled) {
      (_openCancelSources[vm] ??= <CancelSource>[]).add(source);
    }
  }

  List<CancelGroup> _discoverCancelGroups(VM vm) {
    final topology = stateMachineCoordinationTopology(vm);
    final extra = cancelGroupsOf?.call(vm);
    if (extra == null || extra.isEmpty) return topology.cancelGroups;
    final merged = LinkedHashSet<CancelGroup>.identity()
      ..addAll(topology.cancelGroups)
      ..addAll(extra);
    return List<CancelGroup>.unmodifiable(merged);
  }

  E _sampleProbeEvent(EventProbe<VM, E> probe, VM vm, PbtContext ctx) {
    if (probe.hasCancelBuilder) {
      final sampled = probe.sampleWithCancel(
        vm,
        ctx,
        createSource: CancelSource.new,
      );
      final source = sampled.source;
      if (source != null) {
        _trackCancelSource(vm, source);
      }
      return sampled.event;
    }
    return probe.sample(vm, ctx);
  }

  PbtAction<VM> _cancelGroupAction() => PbtAction<VM>.guided(
    name: '__cancelGroup',
    guard: (vm) =>
        !vm.isDisposing &&
        !vm.isDisposed &&
        _discoverCancelGroups(vm).isNotEmpty,
    run: (vm, ctx) {
      final groups = _discoverCancelGroups(vm);
      if (groups.isEmpty) return;
      final group = groups[ctx.rng.nextInt(groups.length)];
      vm.cancelGroup(
        group,
        reason: const ExternalCancelReason('verifier_cancel_group'),
      );
    },
  );

  PbtAction<VM> _runPlanAction() => PbtAction<VM>.guided(
    name: '__runPlan',
    guard: (vm) =>
        !vm.isDisposing &&
        !vm.isDisposed &&
        (eventProbes.any((p) => p.isEnabled(vm)) ||
            stateMachineCoordinationTopology(vm).lanes.isNotEmpty ||
            _discoverCancelGroups(vm).isNotEmpty),
    run: (vm, ctx) {
      final enabled = [
        for (final p in eventProbes)
          if (p.isEnabled(vm)) p,
      ];
      E pickEvent() =>
          _sampleProbeEvent(enabled[ctx.rng.nextInt(enabled.length)], vm, ctx);

      final bool hasChildDispatch;
      CommandPlan<S, E> body;
      if (enabled.isEmpty) {
        hasChildDispatch = false;
        body = CommandPlan.awaitEffect<S, E, void>(
          (_) =>
              ctx.fuzz.schedule<void>('verifier_plan:${++_nextPlanSeq}', () {}),
          onCancel: () {},
        );
      } else if (ctx.rng.nextBool()) {
        final effect = CommandPlan.awaitEffect<S, E, void>(
          (_) =>
              ctx.fuzz.schedule<void>('verifier_plan:${++_nextPlanSeq}', () {}),
          onCancel: () {},
        );
        if (ctx.rng.nextBool()) {
          hasChildDispatch = true;
          body = effect.then(CommandPlan.dispatch(pickEvent()));
        } else {
          hasChildDispatch = false;
          body = effect;
        }
      } else {
        hasChildDispatch = true;
        final first = CommandPlan<S, E>.dispatch(pickEvent());
        body = ctx.rng.nextBool()
            ? first.then(CommandPlan<S, E>.dispatch(pickEvent()))
            : first;
      }

      final addEnsure = ctx.rng.nextBool();
      final CommandPlan<S, E> plan;
      if (addEnsure) {
        final ensureStep = enabled.isNotEmpty && ctx.rng.nextBool()
            ? CommandPlan<S, E>.dispatch(pickEvent())
            : CommandPlan<S, E>.empty();
        plan = body.ensure(ensureStep);
      } else {
        plan = body;
      }

      final topology = stateMachineCoordinationTopology(vm);
      final lanes = topology.lanes;
      final groups = _discoverCancelGroups(vm);
      final policies = <DispatchPolicy>[const DispatchPolicy.none()];
      for (final lane in lanes) {
        policies.add(DispatchPolicy.afterLanes([lane]));
        policies.add(DispatchPolicy.dropWhileLanes([lane]));
        if (lanes.length == 1 || !hasChildDispatch) {
          policies.add(DispatchPolicy.onLane(lane));
        }
      }
      for (final group in groups) {
        policies.add(DispatchPolicy.cancelGroups([group]));
        policies.add(DispatchPolicy.afterGroups([group]));
        policies.add(DispatchPolicy.cancelAndAwaitGroups([group]));
        policies.add(DispatchPolicy.dropWhileGroups([group]));
      }
      final chosenDispatch = policies[ctx.rng.nextInt(policies.length)];

      CancelSource? source;
      if (ctx.rng.nextDouble() < 0.6) {
        source = CancelSource();
        if (ctx.rng.nextDouble() < 0.2) {
          source.cancel(const ExternalCancelReason('verifier_plan_pre_cancel'));
        }
        _trackCancelSource(vm, source);
      }

      final future = vm.runPlan(
        plan,
        dispatch: chosenDispatch,
        cancelToken: source?.token,
      );
      if (ctx.fuzz.hasPending || stateMachineHasPendingWork(vm)) {
        unawaited(future);
        return null;
      }
      return future.then<void>((_) {});
    },
  );

  PbtAction<VM> _cancelSynthesizedTokenAction() => PbtAction<VM>.guided(
    name: '__cancelSynthesizedToken',
    guard: (vm) =>
        !vm.isDisposing &&
        !vm.isDisposed &&
        (_openCancelSources[vm]?.isNotEmpty ?? false),
    run: (vm, ctx) {
      final open = _openCancelSources[vm];
      if (open == null || open.isEmpty) return;
      final source = open.removeAt(ctx.rng.nextInt(open.length));
      if (!source.token.isCancelled) {
        source.cancel(const ExternalCancelReason('verifier_cancel_token'));
      }
    },
  );

  PbtAction<VM> _policyStressBurstAction() => PbtAction<VM>.guided(
    name: '__policyStressBurst',
    guard: (vm) =>
        !vm.isDisposing &&
        !vm.isDisposed &&
        eventProbes.any((p) => p.isEnabled(vm)),
    run: (vm, ctx) {
      final enabled = [
        for (final p in eventProbes)
          if (p.isEnabled(vm)) p,
      ];
      if (enabled.isEmpty) return;
      for (var i = 0; i < pbtConfig.burstSize; i++) {
        if (vm.isDisposing || vm.isDisposed) break;
        final chosen = enabled[ctx.rng.nextInt(enabled.length)];
        vm.add(_sampleProbeEvent(chosen, vm, ctx));
      }
    },
  );

  PbtAction<VM> _midFlightDisposeAction() => PbtAction<VM>.guided(
    name: '__midFlightDispose',
    guard: (vm) => !vm.isDisposing && !vm.isDisposed,
    run: (vm, ctx) {
      final result = vm.dispose();
      if (result is Future<void> &&
          (ctx.fuzz.hasPending || stateMachineHasPendingWork(vm))) {
        unawaited(result);
        return null;
      }
      return result;
    },
  );
}

/// Runs Track A direct finite state-space discovery and lifts [specOverride],
/// [DirectFiniteModelConfig.spec], or
/// [StateMachineTemporalSpecifiable.temporalSpec] onto the discovered
/// `TemporalModel`.
ModelCheckResult<DirectMachineSnapshot<S>> runDirectFiniteModelCheck<
  SM extends CommandStateMachine<S, E>,
  S,
  N,
  E,
  ExtE,
  ExtN
>(
  DirectFiniteModelConfig<SM, S, N, E, ExtE, ExtN> config, {
  TemporalSpec<S, N, E, ExtE, ExtN> Function()? specOverride,
}) => StateMachineVerifier.direct<SM, S, N, E, ExtE, ExtN>(
  config: config,
  spec: specOverride,
).checkModel();
