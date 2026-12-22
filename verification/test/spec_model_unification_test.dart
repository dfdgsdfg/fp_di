import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/src/runtime/runtime_faults.dart';
import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ===========================================================================
// Suite A: Unified fp_di Scope + DisposeHold Contract
// ===========================================================================

enum _DiModelFault { none, queueWithHolds, setupAfterRequest }

final class _DiModelState {
  const _DiModelState({
    required this.phase,
    required this.openHolds,
    required this.disposeRequested,
    required this.disposingWhileHeldWithoutIgnore,
    required this.setupAfterRequest,
    required this.dependentOrderViolated,
  });

  const _DiModelState.initial()
    : phase = ScopePhase.declared,
      openHolds = 0,
      disposeRequested = false,
      disposingWhileHeldWithoutIgnore = false,
      setupAfterRequest = false,
      dependentOrderViolated = false;

  final ScopePhase phase;
  final int openHolds;
  final bool disposeRequested;
  final bool disposingWhileHeldWithoutIgnore;
  final bool setupAfterRequest;
  final bool dependentOrderViolated;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _DiModelState &&
          phase == other.phase &&
          openHolds == other.openHolds &&
          disposeRequested == other.disposeRequested &&
          disposingWhileHeldWithoutIgnore ==
              other.disposingWhileHeldWithoutIgnore &&
          setupAfterRequest == other.setupAfterRequest &&
          dependentOrderViolated == other.dependentOrderViolated;

  @override
  int get hashCode => Object.hash(
    phase,
    openHolds,
    disposeRequested,
    disposingWhileHeldWithoutIgnore,
    setupAfterRequest,
    dependentOrderViolated,
  );

  @override
  String toString() =>
      'Di(${phase.name}, holds=$openHolds, req=$disposeRequested, '
      'heldViolate=$disposingWhileHeldWithoutIgnore, '
      'setupViolate=$setupAfterRequest)';
}

final TemporalSpec<_DiModelState, void, String, void, void>
_diUnifiedSpec = TemporalSpec<_DiModelState, void, String, void, void>.all([
  TemporalSpec.invariant(
    'NoDisposalWhileHeld',
    when: (s) => s.hasState && s.state!.openHolds > 0,
    holds: (s) => !s.state!.disposingWhileHeldWithoutIgnore,
  ),
  TemporalSpec.invariant(
    'NoSetupAfterRequest',
    when: (s) => s.hasState && s.state!.disposeRequested,
    holds: (s) => !s.state!.setupAfterRequest,
  ),
  TemporalSpec.invariant(
    'DependentBeforePublisher',
    holds: (s) => !s.state!.dependentOrderViolated,
  ),
  TemporalSpec.transition(
    'DisposedIsAbsorbing',
    (prev, next, _) =>
        prev.phase != ScopePhase.disposed || next.phase == ScopePhase.disposed,
  ),
  TemporalSpec.always(
    'CloseHoldImpliesOpened',
    (f) => f
        .prop((s) => s.event == 'CloseHold')
        .implies(
          f.once((s) => (s.state?.openHolds ?? 0) > 0 || s.event == 'OpenHold'),
        ),
  ),
  TemporalSpec.leadsTo(
    'DisposeCompletesWhenUnheld',
    trigger: (s) =>
        (s.state?.disposeRequested ?? false) && (s.state?.openHolds ?? 0) == 0,
    target: (s) => s.state?.phase == ScopePhase.disposed,
  ),
], debugLabel: 'DiUnified');

TemporalSnapshot<_DiModelState, void, String, void, void> _projectDiSnapshot(
  _DiModelState state, {
  _DiModelState? prevState,
  String? actionName,
}) => TemporalSnapshot<_DiModelState, void, String, void, void>(
  stepIndex: prevState == null ? 0 : 1,
  kind: prevState == null
      ? TemporalStepKind.create
      : TemporalStepKind.transition,
  prevState: prevState,
  state: state,
  hasState: true,
  event: actionName,
  status: TemporalTransitionStatus.init,
);

TemporalModel<_DiModelState> _buildDiModel({
  _DiModelFault fault = _DiModelFault.none,
}) => TemporalModel<_DiModelState>(
  name: 'DiUnified(${fault.name})',
  initialStates: const [_DiModelState.initial()],
  actions: [
    ModelAction<_DiModelState>(
      name: 'Initialize',
      guard: (s) =>
          (s.phase == ScopePhase.declared && !s.disposeRequested) ||
          (fault == _DiModelFault.setupAfterRequest &&
              s.phase == ScopePhase.disposeRequested &&
              !s.setupAfterRequest),
      step: (s) => [
        _DiModelState(
          phase: fault == _DiModelFault.setupAfterRequest && s.disposeRequested
              ? s.phase
              : ScopePhase.initialized,
          openHolds: s.openHolds,
          disposeRequested: s.disposeRequested,
          disposingWhileHeldWithoutIgnore: s.disposingWhileHeldWithoutIgnore,
          setupAfterRequest:
              s.setupAfterRequest ||
              (fault == _DiModelFault.setupAfterRequest && s.disposeRequested),
          dependentOrderViolated: s.dependentOrderViolated,
        ),
      ],
    ),
    ModelAction<_DiModelState>(
      name: 'OpenHold',
      guard: (s) =>
          s.phase != ScopePhase.disposeRequested &&
          s.phase != ScopePhase.disposing &&
          s.phase != ScopePhase.disposed &&
          !s.disposeRequested &&
          s.openHolds < 2,
      step: (s) => [
        _DiModelState(
          phase: s.phase,
          openHolds: s.openHolds + 1,
          disposeRequested: s.disposeRequested,
          disposingWhileHeldWithoutIgnore: s.disposingWhileHeldWithoutIgnore,
          setupAfterRequest: s.setupAfterRequest,
          dependentOrderViolated: s.dependentOrderViolated,
        ),
      ],
    ),
    ModelAction<_DiModelState>(
      name: 'RequestDispose',
      guard: (s) => !s.disposeRequested && s.phase != ScopePhase.disposed,
      step: (s) {
        if (s.openHolds == 0) {
          return [
            _DiModelState(
              phase: ScopePhase.disposed,
              openHolds: 0,
              disposeRequested: true,
              disposingWhileHeldWithoutIgnore:
                  s.disposingWhileHeldWithoutIgnore,
              setupAfterRequest: s.setupAfterRequest,
              dependentOrderViolated: s.dependentOrderViolated,
            ),
          ];
        }
        if (fault == _DiModelFault.queueWithHolds) {
          return [
            _DiModelState(
              phase: ScopePhase.disposed,
              openHolds: s.openHolds,
              disposeRequested: true,
              disposingWhileHeldWithoutIgnore: true,
              setupAfterRequest: s.setupAfterRequest,
              dependentOrderViolated: s.dependentOrderViolated,
            ),
          ];
        }
        return [
          _DiModelState(
            phase: ScopePhase.disposeRequested,
            openHolds: s.openHolds,
            disposeRequested: true,
            disposingWhileHeldWithoutIgnore: s.disposingWhileHeldWithoutIgnore,
            setupAfterRequest: s.setupAfterRequest,
            dependentOrderViolated: s.dependentOrderViolated,
          ),
        ];
      },
    ),
    ModelAction<_DiModelState>(
      name: 'CloseHold',
      guard: (s) => s.openHolds > 0,
      step: (s) {
        final remaining = s.openHolds - 1;
        final done = s.disposeRequested && remaining == 0;
        return [
          _DiModelState(
            phase: done ? ScopePhase.disposed : s.phase,
            openHolds: remaining,
            disposeRequested: s.disposeRequested,
            disposingWhileHeldWithoutIgnore: s.disposingWhileHeldWithoutIgnore,
            setupAfterRequest: s.setupAfterRequest,
            dependentOrderViolated: s.dependentOrderViolated,
          ),
        ];
      },
    ),
    ModelAction<_DiModelState>(
      name: 'DisposeIgnoringHolds',
      guard: (s) => s.openHolds > 0 && s.phase != ScopePhase.disposed,
      step: (s) => [
        _DiModelState(
          phase: ScopePhase.disposed,
          openHolds: 0,
          disposeRequested: true,
          disposingWhileHeldWithoutIgnore: s.disposingWhileHeldWithoutIgnore,
          setupAfterRequest: s.setupAfterRequest,
          dependentOrderViolated: s.dependentOrderViolated,
        ),
      ],
    ),
  ],
);

final TypedIdentityKey<int> _uBaseKey = TypedIdentityKey<int>.named('u_base');
final TypedIdentityKey<int> _uDerivedKey = TypedIdentityKey<int>.named(
  'u_derived',
);

final class _LiveDiUnifiedHost {
  _LiveDiUnifiedHost() {
    scope = Scope(
      module: Module(
        components: [
          Component<int>(
            key: _uBaseKey,
            dependency: Dependency<int>(
              create: () => 42,
              dispose: (_) => _releaseOrder.add('base'),
            ),
          ),
          Component<int>(
            key: _uDerivedKey,
            dependency: Dependency.require<int>(key: _uBaseKey).map<int>(
              (v) => v + 1,
              dispose: (_) => _releaseOrder.add('derived'),
            ),
          ),
        ],
      ),
    );
    scope.addListener(_onTransition);
    monitor = _diUnifiedSpec.createMonitor(name: 'LiveDiUnified')
      ..onCreate(initialState: abstractState());
  }

  late final Scope scope;
  late final TemporalMonitor<_DiModelState, void, String, void, void> monitor;

  bool _disposeRequested = false;
  bool _ignoredHolds = false;
  bool _disposingWhileHeldWithoutIgnore = false;
  final List<DisposeHold> _holds = [];
  final List<String> _releaseOrder = [];
  Future<void>? _pendingDispose;

  void _onTransition() {
    if (scope.state.phase == ScopePhase.disposing &&
        _holds.isNotEmpty &&
        !_ignoredHolds) {
      _disposingWhileHeldWithoutIgnore = true;
    }
  }

  bool get _dependentOrderViolated {
    final b = _releaseOrder.indexOf('base');
    final d = _releaseOrder.indexOf('derived');
    if (b < 0 || d < 0) return false;
    return d > b;
  }

  _DiModelState abstractState() => _DiModelState(
    phase: scope.state.phase,
    openHolds: _holds.length,
    disposeRequested: _disposeRequested,
    disposingWhileHeldWithoutIgnore: _disposingWhileHeldWithoutIgnore,
    setupAfterRequest: false,
    dependentOrderViolated: _dependentOrderViolated,
  );

  void _record(String event) {
    monitor.onStateChange(abstractState(), event: event);
  }

  Future<void> initialize() async {
    await scope.initialize();
    _record('Initialize');
  }

  void openHold() {
    _holds.add(scope.disposeHold(debugLabel: 'unified-hold-${_holds.length}'));
    _record('OpenHold');
  }

  Future<void> requestDispose() async {
    _disposeRequested = true;
    final fut = scope.dispose();
    if (_holds.isEmpty || _ignoredHolds) {
      await fut;
    } else {
      _pendingDispose = fut;
      await Future<void>.delayed(Duration.zero);
    }
    _record('RequestDispose');
  }

  Future<void> closeHold() async {
    _holds.removeLast().close();
    if (_holds.isEmpty && _pendingDispose != null) {
      await _pendingDispose;
      _pendingDispose = null;
    }
    _record('CloseHold');
  }

  Future<void> disposeIgnoringHolds() async {
    _disposeRequested = true;
    _ignoredHolds = true;
    await scope.dispose(ignoreHolds: true);
    _holds.clear();
    _pendingDispose = null;
    _record('DisposeIgnoringHolds');
  }

  Future<void> disposeHost() async {
    try {
      for (final h in _holds.toList()) {
        h.close();
      }
      _holds.clear();
      if (_pendingDispose != null) {
        await _pendingDispose;
        _pendingDispose = null;
      }
      if (!scope.isDisposed) {
        await scope.dispose(ignoreHolds: true);
      }
      monitor.onDispose();
    } finally {
      scope.removeListener(_onTransition);
    }
  }
}

TemporalRefinement<_LiveDiUnifiedHost, _DiModelState>
_buildDiRefinement() => TemporalRefinement<_LiveDiUnifiedHost, _DiModelState>(
  model: _buildDiModel().withSpec(_diUnifiedSpec, project: _projectDiSnapshot),
  create: (_, _) => _LiveDiUnifiedHost(),
  abstractOf: (vm) => vm.abstractState(),
  actions: {
    'Initialize': PbtAction<_LiveDiUnifiedHost>.guided(
      name: 'Initialize',
      weight: 3,
      guard: (vm) =>
          vm.scope.state.phase == ScopePhase.declared && !vm._disposeRequested,
      run: (vm, ctx) async {
        ctx.classify('init');
        await vm.initialize();
      },
    ),
    'OpenHold': PbtAction<_LiveDiUnifiedHost>.guided(
      name: 'OpenHold',
      weight: 3,
      guard: (vm) =>
          !vm._disposeRequested && !vm.scope.isDisposed && vm._holds.length < 2,
      run: (vm, ctx) {
        ctx.classify('open_hold');
        vm.openHold();
      },
    ),
    'RequestDispose': PbtAction<_LiveDiUnifiedHost>.guided(
      name: 'RequestDispose',
      weight: 2,
      guard: (vm) => !vm._disposeRequested && !vm.scope.isDisposed,
      run: (vm, ctx) async {
        ctx.classify(
          vm._holds.isNotEmpty ? 'req_dispose_held' : 'req_dispose_free',
        );
        await vm.requestDispose();
      },
    ),
    'CloseHold': PbtAction<_LiveDiUnifiedHost>.guided(
      name: 'CloseHold',
      weight: 3,
      guard: (vm) => vm._holds.isNotEmpty,
      run: (vm, ctx) async {
        ctx.classify('close_hold');
        await vm.closeHold();
      },
    ),
    'DisposeIgnoringHolds': PbtAction<_LiveDiUnifiedHost>.guided(
      name: 'DisposeIgnoringHolds',
      weight: 1,
      guard: (vm) => vm._holds.isNotEmpty && !vm.scope.isDisposed,
      run: (vm, ctx) async {
        ctx.classify('ignore_holds');
        await vm.disposeIgnoringHolds();
      },
    ),
  },
  dispose: (vm) => vm.disposeHost(),
  interleaving: AsyncInterleavingMode.sequential,
);

// ===========================================================================
// Suite B: Unified fp_signal Diamond Batch Contract
// ===========================================================================

enum _SignalModelFault { none, noRankOrder, noDetach }

final class _SignalModelState {
  const _SignalModelState({
    required this.s0,
    required this.s1,
    required this.attached,
    required this.writes,
    required this.glitched,
    required this.upstreamSubs,
    required this.lastReadFresh,
  });

  const _SignalModelState.initial()
    : s0 = 0,
      s1 = 0,
      attached = false,
      writes = 0,
      glitched = false,
      upstreamSubs = 0,
      lastReadFresh = true;

  final int s0;
  final int s1;
  final bool attached;
  final int writes;
  final bool glitched;
  final int upstreamSubs;
  final bool lastReadFresh;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SignalModelState &&
          s0 == other.s0 &&
          s1 == other.s1 &&
          attached == other.attached &&
          writes == other.writes &&
          glitched == other.glitched &&
          upstreamSubs == other.upstreamSubs &&
          lastReadFresh == other.lastReadFresh;

  @override
  int get hashCode => Object.hash(
    s0,
    s1,
    attached,
    writes,
    glitched,
    upstreamSubs,
    lastReadFresh,
  );

  @override
  String toString() =>
      'Sig(s=($s0,$s1), att=$attached, w=$writes, g=$glitched, '
      'subs=$upstreamSubs, fresh=$lastReadFresh)';
}

final TemporalSpec<_SignalModelState, void, String, void, void>
_signalUnifiedSpec =
    TemporalSpec<_SignalModelState, void, String, void, void>.all([
      TemporalSpec.invariant('NoGlitch', holds: (s) => !s.state!.glitched),
      TemporalSpec.invariant(
        'NoDetachedSubscriptions',
        when: (s) => s.hasState && !s.state!.attached,
        holds: (s) => s.state!.upstreamSubs == 0,
      ),
      TemporalSpec.invariant(
        'DetachedReadFresh',
        when: (s) => s.event == 'ReadDetached',
        holds: (s) => s.state!.lastReadFresh,
      ),
      TemporalSpec.transition(
        'WriteCountMonotonic',
        (prev, next, _) => next.writes >= prev.writes,
      ),
      TemporalSpec.leadsTo(
        'WriteSettlesGlitchFree',
        trigger: (s) => s.event == 'ToggleS0' || s.event == 'BatchFlipBoth',
        target: (s) => !(s.state?.glitched ?? true),
      ),
    ], debugLabel: 'SignalUnified');

TemporalSnapshot<_SignalModelState, void, String, void, void>
_projectSignalSnapshot(
  _SignalModelState state, {
  _SignalModelState? prevState,
  String? actionName,
}) => TemporalSnapshot<_SignalModelState, void, String, void, void>(
  stepIndex: prevState == null ? 0 : 1,
  kind: prevState == null
      ? TemporalStepKind.create
      : TemporalStepKind.transition,
  prevState: prevState,
  state: state,
  hasState: true,
  event: actionName,
  status: TemporalTransitionStatus.init,
);

TemporalModel<_SignalModelState> _buildSignalModel({
  _SignalModelFault fault = _SignalModelFault.none,
}) => TemporalModel<_SignalModelState>(
  name: 'SignalUnified(${fault.name})',
  initialStates: const [_SignalModelState.initial()],
  actions: [
    ModelAction<_SignalModelState>(
      name: 'Attach',
      guard: (s) => !s.attached,
      step: (s) => [
        _SignalModelState(
          s0: s.s0,
          s1: s.s1,
          attached: true,
          writes: s.writes,
          glitched: s.glitched,
          upstreamSubs: 2,
          lastReadFresh: s.lastReadFresh,
        ),
      ],
    ),
    ModelAction<_SignalModelState>(
      name: 'Detach',
      guard: (s) => s.attached,
      step: (s) => [
        _SignalModelState(
          s0: s.s0,
          s1: s.s1,
          attached: false,
          writes: s.writes,
          glitched: s.glitched,
          upstreamSubs: fault == _SignalModelFault.noDetach ? 2 : 0,
          lastReadFresh: s.lastReadFresh,
        ),
      ],
    ),
    ModelAction<_SignalModelState>(
      name: 'ToggleS0',
      step: (s) => [
        _SignalModelState(
          s0: 1 - s.s0,
          s1: s.s1,
          attached: s.attached,
          writes: s.writes < 4 ? s.writes + 1 : 4,
          glitched: s.glitched,
          upstreamSubs: s.upstreamSubs,
          lastReadFresh: s.lastReadFresh,
        ),
      ],
    ),
    ModelAction<_SignalModelState>(
      name: 'ToggleS1',
      step: (s) => [
        _SignalModelState(
          s0: s.s0,
          s1: 1 - s.s1,
          attached: s.attached,
          writes: s.writes < 4 ? s.writes + 1 : 4,
          glitched: s.glitched,
          upstreamSubs: s.upstreamSubs,
          lastReadFresh: s.lastReadFresh,
        ),
      ],
    ),
    ModelAction<_SignalModelState>(
      name: 'BatchFlipBoth',
      step: (s) => [
        _SignalModelState(
          s0: 1 - s.s0,
          s1: 1 - s.s1,
          attached: s.attached,
          writes: s.writes < 4 ? s.writes + 1 : 4,
          glitched:
              s.glitched ||
              (fault == _SignalModelFault.noRankOrder && s.attached),
          upstreamSubs: s.upstreamSubs,
          lastReadFresh: s.lastReadFresh,
        ),
      ],
    ),
    ModelAction<_SignalModelState>(
      name: 'ReadDetached',
      guard: (s) => !s.attached,
      step: (s) => [
        _SignalModelState(
          s0: s.s0,
          s1: s.s1,
          attached: s.attached,
          writes: s.writes,
          glitched: s.glitched,
          upstreamSubs: s.upstreamSubs,
          lastReadFresh: true,
        ),
      ],
    ),
  ],
);

final class _LiveSignalUnifiedHost {
  _LiveSignalUnifiedHost() {
    s0 = MutableSignal<int>(0);
    s1 = MutableSignal<int>(0);
    left = s0.map((x) {
      _evals++;
      return x * 2;
    });
    right = s1.map((x) {
      _evals++;
      return x + 3;
    });
    join = (left, right).zip.mapN((l, r) {
      _evals++;
      return l + r;
    });
    monitor = _signalUnifiedSpec.createMonitor(name: 'LiveSignalUnified')
      ..onCreate(initialState: abstractState());
  }

  late final MutableSignal<int> s0;
  late final MutableSignal<int> s1;
  late final Signal<int> left;
  late final Signal<int> right;
  late final Signal<int> join;
  late final TemporalMonitor<_SignalModelState, void, String, void, void>
  monitor;

  bool _attached = false;
  int _writes = 0;
  bool _glitched = false;
  bool _lastReadFresh = true;
  int _evals = 0;
  int _notifies = 0;

  void _listener() {
    _notifies++;
  }

  int _expectedValue() => (s0.value * 2) + (s1.value + 3);

  _SignalModelState abstractState() {
    final subs = (s0.hasListeners ? 1 : 0) + (s1.hasListeners ? 1 : 0);
    return _SignalModelState(
      s0: s0.value,
      s1: s1.value,
      attached: _attached,
      writes: _writes,
      glitched: _glitched,
      upstreamSubs: subs,
      lastReadFresh: _lastReadFresh,
    );
  }

  void _record(String event) {
    monitor.onStateChange(abstractState(), event: event);
  }

  void attach() {
    _attached = true;
    join.addListener(_listener);
    _glitched = join.value != _expectedValue();
    _record('Attach');
  }

  void detach() {
    _attached = false;
    join.removeListener(_listener);
    _record('Detach');
  }

  void toggleS0() {
    final eBefore = _evals;
    final nBefore = _notifies;
    if (_writes < 4) _writes++;
    s0.value = 1 - s0.value;
    if (_attached &&
        (join.value != _expectedValue() ||
            (_evals - eBefore) > 2 ||
            (_notifies - nBefore) > 1)) {
      _glitched = true;
    }
    _record('ToggleS0');
  }

  void toggleS1() {
    final eBefore = _evals;
    final nBefore = _notifies;
    if (_writes < 4) _writes++;
    s1.value = 1 - s1.value;
    if (_attached &&
        (join.value != _expectedValue() ||
            (_evals - eBefore) > 2 ||
            (_notifies - nBefore) > 1)) {
      _glitched = true;
    }
    _record('ToggleS1');
  }

  void batchFlipBoth() {
    final eBefore = _evals;
    final nBefore = _notifies;
    if (_writes < 4) _writes++;
    SignalBatch.run(() {
      s0.value = 1 - s0.value;
      s1.value = 1 - s1.value;
    });
    if (_attached &&
        (join.value != _expectedValue() ||
            (_evals - eBefore) > 3 ||
            (_notifies - nBefore) > 1)) {
      _glitched = true;
    }
    _record('BatchFlipBoth');
  }

  void readDetached() {
    final v = join.value;
    final eBefore = _evals;
    final vCached = join.value;
    _lastReadFresh = v == _expectedValue() && vCached == v && _evals == eBefore;
    _record('ReadDetached');
  }

  void close() {
    if (_attached) {
      join.removeListener(_listener);
      _attached = false;
    }
    s0.dispose();
    s1.dispose();
    monitor.onDispose();
  }
}

TemporalRefinement<_LiveSignalUnifiedHost, _SignalModelState>
_buildSignalRefinement() =>
    TemporalRefinement<_LiveSignalUnifiedHost, _SignalModelState>(
      model: _buildSignalModel().withSpec(
        _signalUnifiedSpec,
        project: _projectSignalSnapshot,
      ),
      create: (_, _) => _LiveSignalUnifiedHost(),
      abstractOf: (vm) => vm.abstractState(),
      actions: {
        'Attach': PbtAction<_LiveSignalUnifiedHost>.guided(
          name: 'Attach',
          weight: 2,
          guard: (vm) => !vm._attached,
          run: (vm, ctx) {
            ctx.classify('attach');
            vm.attach();
          },
        ),
        'Detach': PbtAction<_LiveSignalUnifiedHost>.guided(
          name: 'Detach',
          weight: 2,
          guard: (vm) => vm._attached,
          run: (vm, ctx) {
            ctx.classify('detach');
            vm.detach();
          },
        ),
        'ToggleS0': PbtAction<_LiveSignalUnifiedHost>.guided(
          name: 'ToggleS0',
          weight: 2,
          run: (vm, ctx) {
            ctx.classify('toggle_s0');
            vm.toggleS0();
          },
        ),
        'ToggleS1': PbtAction<_LiveSignalUnifiedHost>.guided(
          name: 'ToggleS1',
          weight: 2,
          run: (vm, ctx) {
            ctx.classify('toggle_s1');
            vm.toggleS1();
          },
        ),
        'BatchFlipBoth': PbtAction<_LiveSignalUnifiedHost>.guided(
          name: 'BatchFlipBoth',
          weight: 2,
          run: (vm, ctx) {
            ctx.classify('batch_both');
            vm.batchFlipBoth();
          },
        ),
        'ReadDetached': PbtAction<_LiveSignalUnifiedHost>.guided(
          name: 'ReadDetached',
          weight: 2,
          guard: (vm) => !vm._attached,
          run: (vm, ctx) {
            ctx.classify('read_detached');
            vm.readDetached();
          },
        ),
      },
      dispose: (vm) => vm.close(),
      interleaving: AsyncInterleavingMode.sequential,
    );

void main() {
  tearDown(RuntimeFaults.reset);

  group('Suite A — fp_di Single-Source-of-Truth Unification', () {
    test(
      'TemporalSpecBridge: ModelChecker verifies conforming & negative specs',
      () {
        const checker = ModelChecker(maxStates: 1000, maxDepth: 20);
        final ok = checker.verifyWithSpec(
          _buildDiModel(),
          _diUnifiedSpec,
          project: _projectDiSnapshot,
        );
        expect(ok.passed, isTrue, reason: ok.formatReport());

        final badHold = checker.verifyWithSpec(
          _buildDiModel(fault: _DiModelFault.queueWithHolds),
          _diUnifiedSpec,
          project: _projectDiSnapshot,
        );
        expect(badHold.passed, isFalse);
        expect(badHold.violatedProperty, equals('NoDisposalWhileHeld'));

        final badSetup = checker.verifyWithSpec(
          _buildDiModel(fault: _DiModelFault.setupAfterRequest),
          _diUnifiedSpec,
          project: _projectDiSnapshot,
        );
        expect(badSetup.passed, isFalse);
        expect(badSetup.violatedProperty, equals('NoSetupAfterRequest'));
      },
    );

    test(
      'TemporalRefinement: live fp_di Scope conforms & BFS-guided PBT passes',
      () async {
        final refinement = _buildDiRefinement();
        final refRes = await runRefinementCheck(
          refinement,
          runs: 40,
          maxSteps: 14,
          seed: 2026,
        );
        expect(refRes.passed, isTrue, reason: refRes.formatReport());

        final gen = refinement.toGenerator(
          useBfsPrefixes: true,
          defaultRuns: 40,
          defaultMaxSteps: 14,
          interleaving: AsyncInterleavingMode.sequential,
          drainBeforeCheck: false,
          checkQuiescence: true,
          requireTriggered: const [
            'NoDisposalWhileHeld',
            'NoSetupAfterRequest',
            'CloseHoldImpliesOpened',
            'DisposeCompletesWhenUnheld',
          ],
        );
        final runRes = await runTemporalGenerator(gen, seed: 2026);
        expect(runRes.passed, isTrue, reason: runRes.failure?.toString());
        expect(runRes.report!.vacuousProperties, isEmpty);
      },
    );

    test('Live negative control: RuntimeDefect.queueWithHolds caught by shared '
        'diUnifiedSpec', () async {
      RuntimeFaults.defect = RuntimeDefect.queueWithHolds;
      final gen = _buildDiRefinement().toGenerator(
        useBfsPrefixes: true,
        defaultRuns: 30,
        defaultMaxSteps: 14,
        interleaving: AsyncInterleavingMode.sequential,
        drainBeforeCheck: false,
        checkQuiescence: true,
      );
      final res = await runTemporalGenerator(
        gen,
        seed: 2026,
        throwOnFailure: false,
      );
      expect(res.passed, isFalse);
      expect(
        res.failure!.violation.propertyName,
        equals('NoDisposalWhileHeld'),
      );
    });
  });

  group('Suite B — fp_signal Single-Source-of-Truth Unification', () {
    test(
      'TemporalSpecBridge: ModelChecker verifies conforming & negative specs',
      () {
        const checker = ModelChecker(maxStates: 2000, maxDepth: 25);
        final ok = checker.verifyWithSpec(
          _buildSignalModel(),
          _signalUnifiedSpec,
          project: _projectSignalSnapshot,
        );
        expect(ok.passed, isTrue, reason: ok.formatReport());

        final badGlitch = checker.verifyWithSpec(
          _buildSignalModel(fault: _SignalModelFault.noRankOrder),
          _signalUnifiedSpec,
          project: _projectSignalSnapshot,
        );
        expect(badGlitch.passed, isFalse);
        expect(badGlitch.violatedProperty, equals('NoGlitch'));

        final badDetach = checker.verifyWithSpec(
          _buildSignalModel(fault: _SignalModelFault.noDetach),
          _signalUnifiedSpec,
          project: _projectSignalSnapshot,
        );
        expect(badDetach.passed, isFalse);
        expect(badDetach.violatedProperty, equals('NoDetachedSubscriptions'));
      },
    );

    test(
      'TemporalRefinement: live fp_signal conforms & BFS-guided PBT passes',
      () async {
        final refinement = _buildSignalRefinement();
        final refRes = await runRefinementCheck(
          refinement,
          runs: 40,
          maxSteps: 16,
          seed: 2026,
        );
        expect(refRes.passed, isTrue, reason: refRes.formatReport());

        final gen = refinement.toGenerator(
          useBfsPrefixes: true,
          defaultRuns: 40,
          defaultMaxSteps: 16,
          interleaving: AsyncInterleavingMode.sequential,
          drainBeforeCheck: false,
          checkQuiescence: true,
          requireTriggered: const [
            'NoGlitch',
            'NoDetachedSubscriptions',
            'DetachedReadFresh',
          ],
        );
        final runRes = await runTemporalGenerator(gen, seed: 2026);
        expect(runRes.passed, isTrue, reason: runRes.failure?.toString());
        expect(runRes.report!.vacuousProperties, isEmpty);
      },
    );
  });
}
