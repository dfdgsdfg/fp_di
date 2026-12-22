import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/src/runtime/runtime_faults.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Immutable observation snapshot of [FpDiHuntHost] for [TemporalSpec].
final class FpDiHuntObs {
  const FpDiHuntObs({
    required this.rootPhase,
    required this.childCreated,
    required this.childPhase,
    required this.openHolds,
    required this.disposeRequested,
    required this.ignoredHoldsCalled,
    required this.valueVisible,
    required this.lazyRead,
    required this.lazyMatches,
    required this.disposingWhileHeldWithoutIgnore,
    required this.dependentOrderViolated,
  });

  final ScopePhase rootPhase;
  final bool childCreated;
  final ScopePhase? childPhase;
  final int openHolds;
  final bool disposeRequested;
  final bool ignoredHoldsCalled;
  final bool valueVisible;
  final bool lazyRead;
  final bool lazyMatches;
  final bool disposingWhileHeldWithoutIgnore;
  final bool dependentOrderViolated;
}

/// First-class temporal contract governing real [Scope] + [DisposeHold] runs.
final TemporalSpec<FpDiHuntObs, void, String, void, void>
fpDiHuntSpec = TemporalSpec<FpDiHuntObs, void, String, void, void>.all([
  TemporalSpec.invariant(
    'NoDisposalWhileHeld',
    when: (s) => s.hasState && s.state!.openHolds > 0,
    holds: (s) => !s.state!.disposingWhileHeldWithoutIgnore,
  ),
  TemporalSpec.invariant(
    'ValueVisibleOnlyWhenActive',
    holds: (s) =>
        !s.state!.valueVisible || s.state!.rootPhase == ScopePhase.initialized,
  ),
  TemporalSpec.invariant(
    'ChildScopeActiveRequiresRoot',
    when: (s) => s.hasState && s.state!.childPhase == ScopePhase.initialized,
    holds: (s) => s.state!.rootPhase == ScopePhase.initialized,
  ),
  TemporalSpec.invariant(
    'LazyReadConsistent',
    when: (s) => s.event == 'ReadLazy',
    holds: (s) => s.state!.lazyMatches,
  ),
  TemporalSpec.invariant(
    'DependentReleasedBeforePublisher',
    holds: (s) => !s.state!.dependentOrderViolated,
  ),
  TemporalSpec.transition(
    'DisposedIsAbsorbing',
    (prev, next, _) =>
        prev.rootPhase != ScopePhase.disposed ||
        next.rootPhase == ScopePhase.disposed,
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
    'DisposeCompletesAfterHoldsClose',
    trigger: (s) =>
        (s.state?.disposeRequested ?? false) && (s.state?.openHolds ?? 0) == 0,
    target: (s) => s.state?.rootPhase == ScopePhase.disposed,
    allowDispose: true,
  ),
], debugLabel: 'FpDiHunt');

final TypedIdentityKey<int> _baseKey = TypedIdentityKey<int>.named('base');
final TypedIdentityKey<int> _derivedKey = TypedIdentityKey<int>.named(
  'derived',
);
final TypedIdentityKey<Lazy<int>> _lazyKey = TypedIdentityKey<Lazy<int>>.named(
  'lazy',
);
final TypedIdentityKey<int> _childKey = TypedIdentityKey<int>.named('child');

/// Live [Scope] host driven by Ephyra-style shallow vs. guided generators.
final class FpDiHuntHost {
  FpDiHuntHost({this.defect = RuntimeDefect.none}) {
    if (defect != RuntimeDefect.none) {
      RuntimeFaults.defect = defect;
    }
    _root = Scope(
      module: Module(
        components: [
          Component<int>(
            key: _baseKey,
            dependency: Dependency<int>(
              create: () => _baseVal,
              dispose: (_) => _releaseOrder.add('base'),
            ),
          ),
          Component<int>(
            key: _derivedKey,
            dependency: Dependency.require<int>(key: _baseKey).map<int>(
              (b) => b + 10,
              dispose: (_) => _releaseOrder.add('derived'),
            ),
          ),
          Component<Lazy<int>>(
            key: _lazyKey,
            dependency: Dependency.require<int>(
              key: _baseKey,
            ).map<int>((b) => b + 100).lazy(),
          ),
        ],
      ),
    );
    _root.addListener(_onRootTransition);
    _monitor = fpDiHuntSpec.createMonitor(name: 'FpDiHunt')
      ..onCreate(initialState: _observe());
  }

  final RuntimeDefect defect;
  late final Scope _root;
  late final TemporalMonitor<FpDiHuntObs, void, String, void, void> _monitor;

  Scope? _child;
  int _baseVal = 7;
  bool _lazyRead = false;
  bool _lazyMatches = true;
  bool _disposeRequested = false;
  bool _ignoredHoldsCalled = false;
  bool _disposingWhileHeldWithoutIgnore = false;
  final List<DisposeHold> _holds = [];
  final List<String> _releaseOrder = [];
  Future<void>? _pendingDispose;

  void _onRootTransition() {
    if (_root.state.phase == ScopePhase.disposing &&
        _holds.isNotEmpty &&
        !_ignoredHoldsCalled) {
      _disposingWhileHeldWithoutIgnore = true;
    }
  }

  bool get _dependentOrderViolated {
    final baseIdx = _releaseOrder.indexOf('base');
    final derivedIdx = _releaseOrder.indexOf('derived');
    if (baseIdx < 0 || derivedIdx < 0) return false;
    return derivedIdx > baseIdx;
  }

  bool get _valueVisible {
    if (_root.state.phase != ScopePhase.initialized) return false;
    try {
      return _root.get<int>(key: _derivedKey) == _baseVal + 10;
    } catch (_) {
      return false;
    }
  }

  FpDiHuntObs _observe() => FpDiHuntObs(
    rootPhase: _root.state.phase,
    childCreated: _child != null,
    childPhase: _child?.state.phase,
    openHolds: _holds.length,
    disposeRequested: _disposeRequested,
    ignoredHoldsCalled: _ignoredHoldsCalled,
    valueVisible: _valueVisible,
    lazyRead: _lazyRead,
    lazyMatches: _lazyMatches,
    disposingWhileHeldWithoutIgnore: _disposingWhileHeldWithoutIgnore,
    dependentOrderViolated: _dependentOrderViolated,
  );

  void _record(String event) {
    _monitor.onStateChange(_observe(), event: event);
  }

  bool get isRootDeclared => _root.state.phase == ScopePhase.declared;
  bool get isRootActive => _root.state.phase == ScopePhase.initialized;
  bool get isRootDisposed => _root.state.phase == ScopePhase.disposed;
  bool get hasOpenHolds => _holds.isNotEmpty;
  bool get canCreateChild =>
      isRootActive && _child == null && !_disposeRequested;
  bool get canInitChild =>
      isRootActive &&
      _child != null &&
      _child!.state.phase == ScopePhase.declared &&
      !_disposeRequested;
  bool get canReadLazy => isRootActive;
  bool get canOpenHold =>
      _root.state.phase != ScopePhase.disposeRequested &&
      _root.state.phase != ScopePhase.disposing &&
      _root.state.phase != ScopePhase.disposed;

  Future<void> initRoot(int value) async {
    _baseVal = value;
    await _root.initialize();
    _record('InitRoot');
  }

  void createChild() {
    _child = _root.child(
      module: Module(
        components: [
          Component<int>(
            key: _childKey,
            dependency: Dependency.require<int>(key: _derivedKey).map<int>(
              (v) => v * 2,
              dispose: (_) => _releaseOrder.add('child'),
            ),
          ),
        ],
      ),
    );
    _record('CreateChild');
  }

  Future<void> initChild() async {
    await _child!.initialize();
    _record('InitChild');
  }

  Future<void> readLazy() async {
    _lazyRead = true;
    final actual = await _root.get<Lazy<int>>(key: _lazyKey).force();
    _lazyMatches = actual == _baseVal + 100;
    _record('ReadLazy');
  }

  void openHold() {
    _holds.add(_root.disposeHold(debugLabel: 'hunt-hold-${_holds.length}'));
    _record('OpenHold');
  }

  Future<void> requestDispose() async {
    _disposeRequested = true;
    final fut = _root.dispose();
    if (_holds.isEmpty || _ignoredHoldsCalled) {
      await fut;
    } else {
      _pendingDispose = fut;
      // Flush microtasks so an illegal held disposal (e.g. queueWithHolds)
      // transitions to ScopePhase.disposing immediately while holds stay open.
      await Future<void>.delayed(Duration.zero);
    }
    _record('RequestDispose');
  }

  Future<void> closeHold() async {
    if (_holds.isEmpty) return;
    _holds.removeLast().close();
    if (_holds.isEmpty && _pendingDispose != null) {
      await _pendingDispose;
      _pendingDispose = null;
    }
    _record('CloseHold');
  }

  Future<void> disposeIgnoringHolds() async {
    _disposeRequested = true;
    _ignoredHoldsCalled = true;
    await _root.dispose(ignoreHolds: true);
    for (final hold in _holds) {
      hold.close();
    }
    _holds.clear();
    _pendingDispose = null;
    _record('DisposeIgnoringHolds');
  }

  Future<void> disposeHost() async {
    try {
      for (final hold in _holds.toList()) {
        hold.close();
      }
      _holds.clear();
      if (_pendingDispose != null) {
        await _pendingDispose;
        _pendingDispose = null;
      }
      if (!_root.isDisposed) {
        await _root.dispose(ignoreHolds: true);
      }
      _record('DisposeHost');
      _monitor.onDispose();
    } finally {
      _root.removeListener(_onRootTransition);
    }
  }
}

/// Shallow baseline generator exercising only basic init + dispose.
TemporalGenerator<FpDiHuntHost> buildShallowFpDiGenerator({
  RuntimeDefect defect = RuntimeDefect.none,
}) => TemporalGenerator<FpDiHuntHost>(
  name: 'fp_di_hunt_shallow',
  create: (_, _) => FpDiHuntHost(defect: defect),
  actions: [
    PbtAction.withInput<FpDiHuntHost, int>(
      name: 'InitRoot',
      input: Gen.integer(min: 1, max: 50),
      guard: (vm) => vm.isRootDeclared,
      run: (vm, v, ctx) async {
        ctx.classify('init_root');
        await vm.initRoot(v);
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'RequestDispose',
      guard: (vm) => vm.isRootActive && !vm.disposeRequestedGuard,
      run: (vm, ctx) async {
        ctx.classify('dispose_root');
        await vm.requestDispose();
      },
    ),
  ],
  dispose: (vm) => vm.disposeHost(),
  interleaving: AsyncInterleavingMode.sequential,
  defaultRuns: 25,
  defaultMaxSteps: 10,
  drainBeforeCheck: false,
  checkQuiescence: true,
);

/// Guided Ephyra-style generator covering child scopes, lazy reads, and holds.
TemporalGenerator<FpDiHuntHost> buildGuidedFpDiGenerator({
  RuntimeDefect defect = RuntimeDefect.none,
}) => TemporalGenerator<FpDiHuntHost>(
  name: 'fp_di_hunt_guided',
  create: (_, _) => FpDiHuntHost(defect: defect),
  actions: [
    PbtAction.withInput<FpDiHuntHost, int>(
      name: 'InitRoot',
      weight: 3,
      input: Gen.integer(min: 1, max: 50),
      guard: (vm) => vm.isRootDeclared,
      run: (vm, v, ctx) async {
        ctx.classify('init_root');
        await vm.initRoot(v);
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'CreateChild',
      weight: 2,
      guard: (vm) => vm.canCreateChild,
      run: (vm, ctx) {
        ctx.classify('child_created');
        vm.createChild();
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'InitChild',
      weight: 2,
      guard: (vm) => vm.canInitChild,
      run: (vm, ctx) async {
        ctx.classify('child_initialized');
        await vm.initChild();
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'ReadLazy',
      weight: 2,
      guard: (vm) => vm.canReadLazy && !vm.disposeRequestedGuard,
      run: (vm, ctx) async {
        ctx.classify('lazy_read');
        await vm.readLazy();
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'OpenHold',
      weight: 3,
      guard: (vm) => vm.canOpenHold,
      run: (vm, ctx) {
        ctx.classify('hold_opened');
        vm.openHold();
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'RequestDispose',
      weight: 2,
      guard: (vm) => !vm.isRootDisposed && !vm.disposeRequestedGuard,
      run: (vm, ctx) async {
        ctx.classify(vm.hasOpenHolds ? 'dispose_while_held' : 'dispose_unheld');
        await vm.requestDispose();
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'CloseHold',
      weight: 3,
      guard: (vm) => vm.hasOpenHolds,
      run: (vm, ctx) async {
        ctx.classify('hold_closed');
        await vm.closeHold();
      },
    ),
    PbtAction<FpDiHuntHost>.guided(
      name: 'DisposeIgnoringHolds',
      weight: 1,
      guard: (vm) => !vm.isRootDisposed && vm.hasOpenHolds,
      run: (vm, ctx) async {
        ctx.classify('dispose_ignore_holds');
        await vm.disposeIgnoringHolds();
      },
    ),
  ],
  dispose: (vm) => vm.disposeHost(),
  initialPrefixes: const [
    [0, 4, 5, 6],
    [0, 1, 2, 3],
  ],
  interleaving: AsyncInterleavingMode.sequential,
  defaultRuns: 25,
  defaultMaxSteps: 14,
  drainBeforeCheck: false,
  checkQuiescence: true,
);

extension on FpDiHuntHost {
  bool get disposeRequestedGuard => _disposeRequested;
}
