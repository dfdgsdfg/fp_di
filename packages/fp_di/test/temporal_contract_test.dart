import 'dart:io';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/temporal.dart';
import 'package:temporal_prop_core/runtime.dart'
    show TemporalSpecRuntime, TemporalTestZone;
import 'package:test/test.dart';

const _authKey = TypedIdentityKey<String>.named('auth');
const _repoKey = TypedIdentityKey<String>.named('repo');
const _leftKey = TypedIdentityKey<int>.named('left');
const _rightKey = TypedIdentityKey<int>.named('right');

final class _SessionHost implements DiTemporalSpecifiable {
  @override
  DiTemporalSpec get temporalSpec => DiTemporalSpecs.lifecycle();
}

final class _AppVmState {
  const _AppVmState(this.di);

  final ScopeState di;
}

TemporalSnapshot<_AppVmState, String, String, Never, Never> _vmSnap(
  int stepIndex,
  _AppVmState state, {
  _AppVmState? prevState,
  String? event,
  TemporalStepKind kind = TemporalStepKind.stateChange,
}) => TemporalSnapshot<_AppVmState, String, String, Never, Never>(
  stepIndex: stepIndex,
  kind: kind,
  prevState: prevState,
  hasPrevState: prevState != null,
  state: state,
  hasState: true,
  event: event,
);

List<String> _runTrace(
  DiTemporalSpec spec,
  List<(ScopeState? state, ScopeTemporalEvent? event)> steps,
) {
  final monitor = spec.createMonitor(name: 'trace');
  final violations = <String>[];
  try {
    for (var i = 0; i < steps.length; i++) {
      final (nextState, event) = steps[i];
      try {
        if (i == 0 && event == null) {
          monitor.onCreate(initialState: nextState);
        } else if (nextState != null) {
          monitor.onStateChange(nextState, event: event);
        } else if (event != null) {
          monitor.onEvent(event);
        }
      } on TemporalViolation catch (v) {
        violations.add(v.propertyName);
      }
    }
    try {
      monitor.checkQuiescence();
    } on TemporalViolation catch (v) {
      violations.add(v.propertyName);
    }
  } finally {
    monitor.disposeMonitor();
  }
  return violations;
}

void main() {
  group('V-T-DI-TMP-001 Contract-only temporal.dart & event equality', () {
    test('temporal.dart exports contract-only types and excludes runtime', () {
      // Type checks prove contract exports exist publicly.
      final spec = DiTemporalSpecs.empty();
      expect(
        spec,
        isA<TemporalSpec<dynamic, dynamic, dynamic, dynamic, dynamic>>(),
      );
      expect(TemporalStepKind.create.name, 'create');
      expect(TemporalTransitionStatus.idle.name, 'idle');
      expect(_SessionHost().temporalSpec.propertyNames, isNotEmpty);

      final barrel = _findTemporalBarrel().readAsStringSync();
      expect(barrel, contains('package:temporal_prop_core/contract.dart'));
      expect(barrel, contains('show'));
      expect(barrel, isNot(contains('runtime.dart')));
      expect(barrel, isNot(contains('TemporalMonitor')));
      expect(barrel, isNot(contains('TemporalRegistry')));
    });

    test('ScopeTemporalEvent variants support structural equality', () {
      final nodeA = NodeState(id: 1, label: 'a', phase: NodePhase.active);
      final nodeB = NodeState(id: 1, label: 'a', phase: NodePhase.inactive);
      final sourceList = <(NodeState?, NodeState?)>[(nodeA, nodeB)];
      final tr1 = ScopeTransitioned(3, sourceList);
      final tr2 = ScopeTransitioned(3, [(nodeA, nodeB)]);
      sourceList.clear();

      expect(tr1, equals(tr2));
      expect(tr1.hashCode, equals(tr2.hashCode));
      expect(tr1.changed, hasLength(1));

      expect(
        const ScopeInitializeRequested(),
        const ScopeInitializeRequested(),
      );
      expect(const ScopeInitialized(), const ScopeInitialized());
      expect(
        const ScopeInitializeFailed('e'),
        const ScopeInitializeFailed('e'),
      );
      expect(const ScopeHoldOpened('h', 1), const ScopeHoldOpened('h', 1));
      expect(const ScopeHoldClosed('h', 0), const ScopeHoldClosed('h', 0));
      expect(
        const ScopeDisposalRequested(true),
        const ScopeDisposalRequested(true),
      );
      expect(const ScopeDisposed(), const ScopeDisposed());
      expect(const ScopeChildCreated('m'), const ScopeChildCreated('m'));
    });

    test('constructing DiTemporalSpec allocates zero monitors', () async {
      final managed = await TemporalTestZone.runManaged<void>(() {
        final spec =
            DiTemporalSpecs.lifecycle() +
            DiTemporalSpecs.nodeActiveRequiresKey(_repoKey, _authKey);
        expect(spec.propertyNames, isNotEmpty);
      });
      expect(managed.session.monitors, isEmpty);
    });
  });

  group('V-T-DI-TMP-002 DiTemporalSpecs algebra & liftTo', () {
    test('lifecycle spec detects conforming and violating traces', () {
      final spec = DiTemporalSpecs.lifecycle(disposalWithinSteps: 3);
      final nodeInit = NodeState(
        id: 1,
        label: 'auth',
        key: _authKey,
        phase: NodePhase.active,
        commits: 1,
      );
      final nodeDisposed = NodeState(
        id: 1,
        label: 'auth',
        key: _authKey,
        phase: NodePhase.disposed,
        commits: 1,
      );
      final disposedScope = ScopeState(
        phase: ScopePhase.disposed,
        nodeStates: [nodeDisposed],
      );

      final ok = _runTrace(spec, [
        (ScopeState(phase: ScopePhase.declared), null),
        (
          ScopeState(phase: ScopePhase.initialized, nodeStates: [nodeInit]),
          const ScopeInitialized(),
        ),
        (null, const ScopeHoldOpened('nav', 1)),
        (null, const ScopeHoldClosed('nav', 0)),
        (null, const ScopeDisposalRequested(false)),
        (disposedScope, const ScopeDisposed()),
      ]);
      expect(ok, isEmpty);

      // Violates disposalMonotonic + noActivationAfterDisposed (active child).
      final childActive = ScopeState(
        phase: ScopePhase.initialized,
        nodeStates: [nodeInit],
      );
      final badDisposed = ScopeState(
        phase: ScopePhase.disposed,
        nodeStates: [nodeDisposed],
        childStates: [childActive],
      );
      final bad = _runTrace(spec, [
        (badDisposed, null),
        (
          ScopeState(phase: ScopePhase.initialized, nodeStates: [nodeInit]),
          const ScopeInitialized(),
        ),
      ]);
      expect(bad, contains('noActivationAfterDisposed'));
      expect(bad, contains('disposalMonotonic'));

      // Violates commitsMonotonic across nested childStates.
      final prevChild = ScopeState(
        phase: ScopePhase.initialized,
        nodeStates: [nodeInit],
      );
      final regressedChild = ScopeState(
        phase: ScopePhase.initialized,
        nodeStates: [
          NodeState(
            id: 1,
            label: 'auth',
            key: _authKey,
            phase: NodePhase.active,
            commits: 0,
          ),
        ],
      );
      final commitFail = _runTrace(
        DiTemporalSpecs.lifecycle().where((p) => p.name == 'commitsMonotonic'),
        [
          (
            ScopeState(phase: ScopePhase.initialized, childStates: [prevChild]),
            null,
          ),
          (
            ScopeState(
              phase: ScopePhase.initialized,
              childStates: [regressedChild],
            ),
            ScopeTransitioned(2, const []),
          ),
        ],
      );
      expect(commitFail, ['commitsMonotonic']);

      // Holds open -> closed -> reopened fails without ignoreHolds, passes
      // when ignoreHolds is true.
      final holdFail = _runTrace(spec, [
        (ScopeState(phase: ScopePhase.declared), null),
        (null, const ScopeHoldOpened('a', 1)),
        (null, const ScopeHoldOpened('b', 2)),
        (null, const ScopeHoldClosed('a', 1)),
        (null, const ScopeHoldClosed('b', 0)),
        (null, const ScopeHoldOpened('c', 1)),
        (null, const ScopeDisposalRequested(false)),
        (disposedScope, const ScopeDisposed()),
      ]);
      expect(holdFail, ['holdsCloseBeforeDisposed']);

      final ignoreHoldPass = _runTrace(spec, [
        (ScopeState(phase: ScopePhase.declared), null),
        (null, const ScopeHoldOpened('c', 1)),
        (null, const ScopeDisposalRequested(true)),
        (disposedScope, const ScopeDisposed()),
      ]);
      expect(ignoreHoldPass, isEmpty);
    });

    test('domain helpers respect includeChildren and composition', () {
      final authActive = NodeState(
        id: 1,
        label: 'auth',
        key: _authKey,
        phase: NodePhase.active,
      );
      final repoActive = NodeState(
        id: 2,
        label: 'repo',
        key: _repoKey,
        phase: NodePhase.active,
      );
      final leftActive = NodeState(
        id: 3,
        label: 'left',
        key: _leftKey,
        phase: NodePhase.active,
      );
      final rightActive = NodeState(
        id: 4,
        label: 'right',
        key: _rightKey,
        phase: NodePhase.active,
      );

      final childWithLeft = ScopeState(
        phase: ScopePhase.initialized,
        nodeStates: [leftActive],
      );
      final rootOnlyRepo = ScopeState(
        phase: ScopePhase.initialized,
        nodeStates: [repoActive, rightActive],
        childStates: [
          ScopeState(phase: ScopePhase.initialized, nodeStates: [authActive]),
          childWithLeft,
        ],
      );

      // includeChildren: false catches missing auth in root, true finds it.
      expect(
        _runTrace(DiTemporalSpecs.nodeActiveRequiresKey(_repoKey, _authKey), [
          (rootOnlyRepo, null),
        ]),
        hasLength(1),
      );
      expect(
        _runTrace(
          DiTemporalSpecs.nodeActiveRequiresKey(
            _repoKey,
            _authKey,
            includeChildren: true,
          ),
          [(rootOnlyRepo, null)],
        ),
        isEmpty,
      );

      // Mutual exclusion with includeChildren: true catches cross-scope pair.
      expect(
        _runTrace(DiTemporalSpecs.nodesMutuallyExclusive(_leftKey, _rightKey), [
          (rootOnlyRepo, null),
        ]),
        isEmpty,
      );
      expect(
        _runTrace(
          DiTemporalSpecs.nodesMutuallyExclusive(
            _leftKey,
            _rightKey,
            includeChildren: true,
          ),
          [(rootOnlyRepo, null)],
        ),
        hasLength(1),
      );

      final combined =
          (DiTemporalSpecs.empty() +
                  DiTemporalSpecs.nodeEventuallyActive(
                    _authKey,
                    withinSteps: 2,
                  ) +
                  DiTemporalSpecs.scopeEventuallyDisposed(withinSteps: 3))
              .without({'nodeEventuallyActive($_authKey)'});
      expect(
        combined
            .overriddenBy(
              DiTemporalSpecs.scopeEventuallyDisposed(withinSteps: 4),
            )
            .propertyNames,
        contains('scopeEventuallyDisposed'),
      );
    });

    test('DiTemporalSpecLift.liftTo projects 3 channels to 5 channels', () {
      final diSpec = DiTemporalSpecs.all([
        DiTemporalSpecs.nodeActiveRequiresKey(_repoKey, _authKey),
        DiTemporalSpecs.always(
          'initBeforeDispose',
          (t) => t
              .prop((s) => s.event is ScopeDisposed, label: 'disposed')
              .implies(
                t.once((s) => s.event is ScopeInitialized, label: 'inited'),
              ),
        ),
      ]);

      final hostSpec = diSpec.liftTo<_AppVmState, String, String, Never, Never>(
        state: (vm) => vm.di,
        event: (e) => switch (e) {
          'inited' => const ScopeInitialized(),
          'disposed' => const ScopeDisposed(),
          _ => null,
        },
      );

      final monitor = hostSpec.createMonitor(name: 'liftedVm');
      try {
        monitor.onCreate(
          initialState: _AppVmState(ScopeState(phase: ScopePhase.declared)),
        );
        monitor.onStateChange(
          _AppVmState(ScopeState(phase: ScopePhase.initialized)),
          event: 'inited',
        );
        expect(
          () => monitor.onStateChange(
            _AppVmState(ScopeState(phase: ScopePhase.disposed)),
            event: 'disposed',
          ),
          returnsNormally,
        );
        // Verify direct Snapshot evaluation too.
        final evalSnap = _vmSnap(
          0,
          _AppVmState(ScopeState(phase: ScopePhase.declared)),
        );
        expect(evalSnap.hasState, isTrue);
      } finally {
        monitor.disposeMonitor();
      }
    });
  });
}

File _findTemporalBarrel() {
  var dir = Directory.current.absolute;
  while (true) {
    final standalone = File('${dir.path}/lib/temporal.dart');
    if (standalone.existsSync() &&
        File('${dir.path}/pubspec.yaml').existsSync()) {
      return standalone;
    }
    final workspace = File('${dir.path}/packages/fp_di/lib/temporal.dart');
    if (workspace.existsSync()) {
      return workspace;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Could not locate lib/temporal.dart from ${Directory.current}',
  );
}
