// Port of all 7 small TLA+ models (32 scenarios) from verification/tla/ into
// pure-Dart temporal_prop ModelScenario suites:
// - FpDiSession.tla       (4/4)
// - Router.tla            (4/4)
// - StateMachine.tla      (4/4)
// - Overlay.tla           (4/4)
// - Differential.tla      (6/6)
// - AdapterLifecycle.tla  (5/5)
// - Obligation.tla        (5/5)
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

bool _intListEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

int _popcount(int mask) {
  var m = mask;
  var c = 0;
  while (m != 0) {
    c += m & 1;
    m >>= 1;
  }
  return c;
}

List<T> _replaceAt<T>(List<T> list, int idx, T value) {
  final copy = List<T>.of(list);
  copy[idx] = value;
  return copy;
}

// ===========================================================================
// Suite 1: FpDiSession.tla (4/4 scenarios)
// ===========================================================================

enum _SessPhase { idle, initializing, open, closing, closed }

enum _SessScope { absent, initializing, live, disposing, disposed }

enum _SessListenable { app, session }

final class _SessState {
  final _SessPhase phase;
  final _SessScope scope;
  final _SessListenable scopeListenable;
  final bool detached;
  final bool badRead;
  final bool lateMutation;
  final String _key;

  _SessState({
    required this.phase,
    required this.scope,
    required this.scopeListenable,
    required this.detached,
    required this.badRead,
    required this.lateMutation,
  }) : _key =
           '${phase.index}:${scope.index}:${scopeListenable.index}:'
           '${detached ? 1 : 0}:${badRead ? 1 : 0}:${lateMutation ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _SessState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Sess($_key)';
}

TemporalModel<_SessState> _buildFpDiSession({
  required String name,
  required String fault,
  required bool fair,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  final allInvariants = <AlwaysProperty<_SessState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_SessState>((_) => true, label: 'TypeOK'),
    ),
    TemporalProperty.always(
      'WidgetNeverReadsDisposingScope',
      prop<_SessState>((s) => !s.badRead, label: '~badRead'),
    ),
    TemporalProperty.always(
      'NoRouterMutationAfterSessionClose',
      prop<_SessState>((s) => !s.lateMutation, label: '~lateMutation'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_SessState>(
    name: name,
    initialStates: [
      _SessState(
        phase: _SessPhase.idle,
        scope: _SessScope.absent,
        scopeListenable: _SessListenable.app,
        detached: true,
        badRead: false,
        lateMutation: false,
      ),
    ],
    actions: [
      ModelAction<_SessState>.deterministic(
        name: 'Open',
        guard: (s) => s.phase == _SessPhase.idle,
        step: (s) => _SessState(
          phase: _SessPhase.initializing,
          scope: _SessScope.initializing,
          scopeListenable: s.scopeListenable,
          detached: s.detached,
          badRead: s.badRead,
          lateMutation: s.lateMutation,
        ),
      ),
      ModelAction<_SessState>.deterministic(
        name: 'Publish',
        guard: (s) => s.phase == _SessPhase.initializing,
        step: (s) => _SessState(
          phase: _SessPhase.open,
          scope: _SessScope.live,
          scopeListenable: _SessListenable.session,
          detached: false,
          badRead: s.badRead,
          lateMutation: s.lateMutation,
        ),
      ),
      ModelAction<_SessState>.deterministic(
        name: 'Close',
        guard: (s) => s.phase == _SessPhase.open,
        step: (s) => _SessState(
          phase: _SessPhase.closing,
          scope: _SessScope.disposing,
          scopeListenable: fault == 'DisposeBeforeSwitch'
              ? _SessListenable.session
              : _SessListenable.app,
          detached: fault != 'NoDetach',
          badRead: s.badRead,
          lateMutation: s.lateMutation,
        ),
      ),
      ModelAction<_SessState>.deterministic(
        name: 'WidgetRead',
        step: (s) => _SessState(
          phase: s.phase,
          scope: s.scope,
          scopeListenable: s.scopeListenable,
          detached: s.detached,
          badRead:
              s.badRead ||
              (s.scopeListenable == _SessListenable.session &&
                  s.scope != _SessScope.live),
          lateMutation: s.lateMutation,
        ),
      ),
      ModelAction<_SessState>.deterministic(
        name: 'ProxyDispatch',
        step: (s) => _SessState(
          phase: s.phase,
          scope: s.scope,
          scopeListenable: s.scopeListenable,
          detached: s.detached,
          badRead: s.badRead,
          lateMutation:
              s.lateMutation ||
              ((s.phase == _SessPhase.closing ||
                      s.phase == _SessPhase.closed) &&
                  !s.detached),
        ),
      ),
      ModelAction<_SessState>.deterministic(
        name: 'FinishClose',
        guard: (s) => s.phase == _SessPhase.closing,
        step: (s) => _SessState(
          phase: _SessPhase.closed,
          scope: _SessScope.disposed,
          scopeListenable: _SessListenable.app,
          detached: s.detached,
          badRead: s.badRead,
          lateMutation: s.lateMutation,
        ),
      ),
    ],
    fairness: fair
        ? [
            FairnessConstraint.weakFair('Publish'),
            FairnessConstraint.weakFair('FinishClose'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            TemporalProperty.leadsTo(
              'ClosingSessionEventuallyFinishes',
              prop<_SessState>(
                (s) => s.phase == _SessPhase.closing,
                label: 'closing',
              ),
              prop<_SessState>(
                (s) => s.phase == _SessPhase.closed,
                label: 'closed',
              ),
            ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_SessState> _sessConforming() => _buildFpDiSession(
  name: 'FpDiSessionConforming',
  fault: 'None',
  fair: false,
);

TemporalModel<_SessState> _sessProgress() => _buildFpDiSession(
  name: 'FpDiSessionProgress',
  fault: 'None',
  fair: true,
  includeProgress: true,
);

TemporalModel<_SessState> _sessNegDisposeBeforeSwitch() => _buildFpDiSession(
  name: 'FpDiSessionNegDisposeBeforeSwitch',
  fault: 'DisposeBeforeSwitch',
  fair: false,
  onlyInvariants: const {'TypeOK', 'WidgetNeverReadsDisposingScope'},
);

TemporalModel<_SessState> _sessNegNoDetach() => _buildFpDiSession(
  name: 'FpDiSessionNegNoDetach',
  fault: 'NoDetach',
  fair: false,
  onlyInvariants: const {'TypeOK', 'NoRouterMutationAfterSessionClose'},
);

// ===========================================================================
// Suite 2: Router.tla (4/4 scenarios)
// ===========================================================================

final class _RouterEvent {
  final int id;
  final int op; // 0 = push, 1 = pop
  final int path; // 0 = root, 1 = page
  final bool late;
  final String tag;

  const _RouterEvent({
    required this.id,
    required this.op,
    required this.path,
    required this.late,
  }) : tag = '$id:$op:$path:${late ? 1 : 0}';
}

final class _RouterState {
  static const int _maxEvents = 2;
  final List<int> stack; // 0 = root, 1 = page
  final List<_RouterEvent> queue;
  final int active;
  final int nextId;
  final int submittedMask;
  final int settledMask;
  final bool detached;
  final bool detachedMutation;
  final bool duplicateAdded;
  final String _key;

  _RouterState({
    required this.stack,
    required this.queue,
    required this.active,
    required this.nextId,
    required this.submittedMask,
    required this.settledMask,
    required this.detached,
    required this.detachedMutation,
    required this.duplicateAdded,
  }) : _key =
           '${stack.join(",")}|${queue.map((e) => e.tag).join(",")}|'
           '$active|$nextId|$submittedMask|$settledMask|'
           '${detached ? 1 : 0}:${detachedMutation ? 1 : 0}:'
           '${duplicateAdded ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _RouterState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Router($_key)';
}

TemporalModel<_RouterState> _buildRouter({
  required String name,
  required String fault,
  required bool fair,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  const maxEvents = _RouterState._maxEvents;
  final allInvariants = <AlwaysProperty<_RouterState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_RouterState>(
        (s) =>
            s.stack.length <= maxEvents + 1 &&
            s.queue.length <= maxEvents &&
            (s.settledMask & ~s.submittedMask) == 0,
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'StackNeverEmpty',
      prop<_RouterState>((s) => s.stack.isNotEmpty, label: 'Len(stack) > 0'),
    ),
    TemporalProperty.always(
      'DetachedProxyNeverMutatesStack',
      prop<_RouterState>(
        (s) => !s.detachedMutation,
        label: '~detachedMutation',
      ),
    ),
    TemporalProperty.always(
      'TopDuplicateSuppressed',
      prop<_RouterState>((s) => !s.duplicateAdded, label: '~duplicateAdded'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_RouterState>(
    name: name,
    initialStates: [
      _RouterState(
        stack: const [0],
        queue: const [],
        active: 0,
        nextId: 1,
        submittedMask: 0,
        settledMask: 0,
        detached: false,
        detachedMutation: false,
        duplicateAdded: false,
      ),
    ],
    actions: [
      ModelAction.nondet<_RouterState, ({int op, int path})>(
        name: 'Enqueue',
        guard: (s) => s.nextId <= maxEvents,
        choices: (_) => const [
          (op: 0, path: 0),
          (op: 0, path: 1),
          (op: 1, path: 0),
          (op: 1, path: 1),
        ],
        step: (s, choice) {
          final id = s.nextId;
          final sub = s.submittedMask | (1 << id);
          if (s.detached && fault != 'DetachedMutates') {
            return _RouterState(
              stack: s.stack,
              queue: s.queue,
              active: s.active,
              nextId: id + 1,
              submittedMask: sub,
              settledMask: s.settledMask | (1 << id),
              detached: s.detached,
              detachedMutation: s.detachedMutation,
              duplicateAdded: s.duplicateAdded,
            );
          }
          return _RouterState(
            stack: s.stack,
            queue: [
              ...s.queue,
              _RouterEvent(
                id: id,
                op: choice.op,
                path: choice.path,
                late: s.detached,
              ),
            ],
            active: s.active,
            nextId: id + 1,
            submittedMask: sub,
            settledMask: s.settledMask,
            detached: s.detached,
            detachedMutation: s.detachedMutation,
            duplicateAdded: s.duplicateAdded,
          );
        },
      ),
      ModelAction<_RouterState>.deterministic(
        name: 'Apply',
        guard: (s) => s.active == 0 && s.queue.isNotEmpty && s.stack.isNotEmpty,
        step: (s) {
          final e = s.queue.first;
          final push = e.op == 0 && s.stack.last != e.path;
          final pop = e.op == 1 && (s.stack.length > 1 || fault == 'EmptyPop');
          final updated = push
              ? [...s.stack, e.path]
              : (pop ? s.stack.sublist(0, s.stack.length - 1) : s.stack);
          final changed = !_intListEq(updated, s.stack);
          return _RouterState(
            stack: updated,
            queue: s.queue.sublist(1),
            active: e.id,
            nextId: s.nextId,
            submittedMask: s.submittedMask,
            settledMask: s.settledMask,
            detached: s.detached,
            detachedMutation: s.detachedMutation || (e.late && changed),
            duplicateAdded:
                s.duplicateAdded ||
                (e.op == 0 && e.path == s.stack.last && changed),
          );
        },
      ),
      ModelAction<_RouterState>.deterministic(
        name: 'Finish',
        guard: (s) => s.active != 0,
        step: (s) => _RouterState(
          stack: s.stack,
          queue: s.queue,
          active: 0,
          nextId: s.nextId,
          submittedMask: s.submittedMask,
          settledMask: s.settledMask | (1 << s.active),
          detached: s.detached,
          detachedMutation: s.detachedMutation,
          duplicateAdded: s.duplicateAdded,
        ),
      ),
      ModelAction<_RouterState>.deterministic(
        name: 'Detach',
        guard: (s) => !s.detached,
        step: (s) => _RouterState(
          stack: s.stack,
          queue: s.queue,
          active: s.active,
          nextId: s.nextId,
          submittedMask: s.submittedMask,
          settledMask: s.settledMask,
          detached: true,
          detachedMutation: s.detachedMutation,
          duplicateAdded: s.duplicateAdded,
        ),
      ),
    ],
    fairness: fair
        ? [
            FairnessConstraint.weakFair('Apply'),
            FairnessConstraint.weakFair('Finish'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            for (var id = 1; id <= maxEvents; id++)
              TemporalProperty.leadsTo(
                'AllQueuedRouterEventsSettle',
                prop<_RouterState>(
                  (s) => (s.submittedMask & (1 << id)) != 0,
                  label: 'submitted_$id',
                ),
                prop<_RouterState>(
                  (s) => (s.settledMask & (1 << id)) != 0,
                  label: 'settled_$id',
                ),
              ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_RouterState> _routerConforming() =>
    _buildRouter(name: 'RouterConforming', fault: 'None', fair: false);

TemporalModel<_RouterState> _routerProgress() => _buildRouter(
  name: 'RouterProgress',
  fault: 'None',
  fair: true,
  includeProgress: true,
);

TemporalModel<_RouterState> _routerNegEmptyPop() => _buildRouter(
  name: 'RouterNegEmptyPop',
  fault: 'EmptyPop',
  fair: false,
  onlyInvariants: const {'TypeOK', 'StackNeverEmpty'},
);

TemporalModel<_RouterState> _routerNegDetachedMutates() => _buildRouter(
  name: 'RouterNegDetachedMutates',
  fault: 'DetachedMutates',
  fair: false,
  onlyInvariants: const {'TypeOK', 'DetachedProxyNeverMutatesStack'},
);

// ===========================================================================
// Suite 3: StateMachine.tla (4/4 scenarios)
// ===========================================================================

enum _SmPolicy { sequential, restartable, droppable }

final class _SmState {
  static const int _maxEvents = 2;
  final _SmPolicy policy;
  final int nextId;
  final int activeMask;
  final List<int> queue;
  final int submittedMask;
  final int settledMask;
  final int cancelledMask;
  final int callbacksMask;
  final bool parentCancelled;
  final bool disposed;
  final bool staleEmit;
  final bool disposedEmit;
  final String _key;

  _SmState({
    required this.policy,
    required this.nextId,
    required this.activeMask,
    required this.queue,
    required this.submittedMask,
    required this.settledMask,
    required this.cancelledMask,
    required this.callbacksMask,
    required this.parentCancelled,
    required this.disposed,
    required this.staleEmit,
    required this.disposedEmit,
  }) : _key =
           '${policy.index}:$nextId:$activeMask:${queue.join(",")}:'
           '$submittedMask:$settledMask:$cancelledMask:$callbacksMask:'
           '${parentCancelled ? 1 : 0}:${disposed ? 1 : 0}:'
           '${staleEmit ? 1 : 0}:${disposedEmit ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _SmState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Sm($_key)';
}

TemporalModel<_SmState> _buildStateMachine({
  required String name,
  required String fault,
  required bool fair,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  const maxEvents = _SmState._maxEvents;
  final allInvariants = <AlwaysProperty<_SmState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_SmState>(
        (s) =>
            s.queue.length <= maxEvents &&
            (s.settledMask & ~s.submittedMask) == 0,
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'NoStaleEmitAfterCancelOrDispose',
      prop<_SmState>((s) => !s.staleEmit, label: '~staleEmit'),
    ),
    TemporalProperty.always(
      'AtMostOneActiveCommand',
      prop<_SmState>(
        (s) => _popcount(s.activeMask) <= 1,
        label: 'Cardinality(active) <= 1',
      ),
    ),
    TemporalProperty.always(
      'NoEmitAfterDispose',
      prop<_SmState>((s) => !s.disposedEmit, label: '~disposedEmit'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_SmState>(
    name: name,
    initialStates: [
      for (final policy in _SmPolicy.values)
        _SmState(
          policy: policy,
          nextId: 1,
          activeMask: 0,
          queue: const [],
          submittedMask: 0,
          settledMask: 0,
          cancelledMask: 0,
          callbacksMask: 0,
          parentCancelled: false,
          disposed: false,
          staleEmit: false,
          disposedEmit: false,
        ),
    ],
    actions: [
      ModelAction<_SmState>.deterministic(
        name: 'Dispatch',
        guard: (s) => s.nextId <= maxEvents,
        step: (s) {
          final id = s.nextId;
          final idBit = 1 << id;
          final inactive = s.parentCancelled || s.disposed;
          final dropping = s.activeMask != 0 && s.policy == _SmPolicy.droppable;
          final restarting =
              s.activeMask != 0 && s.policy == _SmPolicy.restartable;
          final seqQueued =
              !inactive &&
              s.policy == _SmPolicy.sequential &&
              s.activeMask != 0;
          final nextSettled =
              inactive || (dropping && fault != 'DropHangsCompleter')
              ? (s.settledMask | idBit)
              : (restarting ? (s.settledMask | s.activeMask) : s.settledMask);
          final nextCancelled = restarting
              ? (s.cancelledMask | s.activeMask)
              : s.cancelledMask;
          final nextActive = (inactive || dropping)
              ? s.activeMask
              : (s.policy == _SmPolicy.sequential && s.activeMask != 0
                    ? s.activeMask
                    : idBit);
          final nextQueue = seqQueued ? [...s.queue, id] : s.queue;
          final nextCallbacks = (inactive || dropping || seqQueued)
              ? s.callbacksMask
              : (s.callbacksMask | idBit);
          return _SmState(
            policy: s.policy,
            nextId: id + 1,
            activeMask: nextActive,
            queue: nextQueue,
            submittedMask: s.submittedMask | idBit,
            settledMask: nextSettled,
            cancelledMask: nextCancelled,
            callbacksMask: nextCallbacks,
            parentCancelled: s.parentCancelled,
            disposed: s.disposed,
            staleEmit: s.staleEmit,
            disposedEmit: s.disposedEmit,
          );
        },
      ),
      for (var id = 1; id <= maxEvents; id++)
        ModelAction<_SmState>.deterministic(
          name: 'Finish:$id',
          guard: (s) => (s.callbacksMask & (1 << id)) != 0,
          step: (s) {
            final idBit = 1 << id;
            final isAct = (s.activeMask & idBit) != 0;
            final hasQueued = s.queue.isNotEmpty;
            final nextCallbacks =
                (s.callbacksMask & ~idBit) |
                (isAct && hasQueued ? (1 << s.queue.first) : 0);
            final nextActive = isAct
                ? (hasQueued ? (1 << s.queue.first) : 0)
                : s.activeMask;
            final nextQueue = isAct && hasQueued ? s.queue.sublist(1) : s.queue;
            final stale =
                fault == 'StaleEmit' &&
                (((s.cancelledMask & idBit) != 0) ||
                    s.parentCancelled ||
                    s.disposed);
            return _SmState(
              policy: s.policy,
              nextId: s.nextId,
              activeMask: nextActive,
              queue: nextQueue,
              submittedMask: s.submittedMask,
              settledMask: s.settledMask | idBit,
              cancelledMask: s.cancelledMask,
              callbacksMask: nextCallbacks,
              parentCancelled: s.parentCancelled,
              disposed: s.disposed,
              staleEmit: s.staleEmit || stale,
              disposedEmit:
                  s.disposedEmit || (fault == 'StaleEmit' && s.disposed),
            );
          },
        ),
      ModelAction<_SmState>(
        name: 'CancelOrDispose',
        guard: (s) => !s.disposed,
        step: (s) => [
          if (!s.parentCancelled)
            _SmState(
              policy: s.policy,
              nextId: s.nextId,
              activeMask: 0,
              queue: const [],
              submittedMask: s.submittedMask,
              settledMask: s.submittedMask,
              cancelledMask: s.cancelledMask | s.activeMask,
              callbacksMask: s.callbacksMask,
              parentCancelled: true,
              disposed: false,
              staleEmit: s.staleEmit,
              disposedEmit: s.disposedEmit,
            ),
          _SmState(
            policy: s.policy,
            nextId: s.nextId,
            activeMask: 0,
            queue: const [],
            submittedMask: s.submittedMask,
            settledMask: s.submittedMask,
            cancelledMask: s.cancelledMask | s.activeMask,
            callbacksMask: s.callbacksMask,
            parentCancelled: s.parentCancelled,
            disposed: true,
            staleEmit: s.staleEmit,
            disposedEmit: s.disposedEmit,
          ),
        ],
      ),
    ],
    fairness: fair
        ? [
            FairnessConstraint.weakFair('Dispatch'),
            for (var id = 1; id <= maxEvents; id++)
              FairnessConstraint.weakFair('Finish:$id'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            for (var id = 1; id <= maxEvents; id++)
              TemporalProperty.leadsTo(
                'AllCompletableEventuallySettle',
                prop<_SmState>(
                  (s) => (s.submittedMask & (1 << id)) != 0,
                  label: 'submitted_$id',
                ),
                prop<_SmState>(
                  (s) => (s.settledMask & (1 << id)) != 0,
                  label: 'settled_$id',
                ),
              ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_SmState> _smConforming() => _buildStateMachine(
  name: 'StateMachineConforming',
  fault: 'None',
  fair: false,
);

TemporalModel<_SmState> _smProgress() => _buildStateMachine(
  name: 'StateMachineProgress',
  fault: 'None',
  fair: true,
  includeProgress: true,
);

TemporalModel<_SmState> _smNegStaleEmit() => _buildStateMachine(
  name: 'StateMachineNegStaleEmit',
  fault: 'StaleEmit',
  fair: false,
  onlyInvariants: const {'TypeOK', 'NoStaleEmitAfterCancelOrDispose'},
);

TemporalModel<_SmState> _smNegDropHangsCompleter() => _buildStateMachine(
  name: 'StateMachineNegDropHangsCompleter',
  fault: 'DropHangsCompleter',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

// ===========================================================================
// Suite 4: Overlay.tla (4/4 scenarios)
// ===========================================================================

final class _OverlayState {
  static const int _maxRoutes = 3;
  final List<int> pending;
  final int activeMask;
  final int issuedMask;
  final int settledMask;
  final int removedMask;
  final bool alive;
  final bool disposed;
  final bool persistentConsumed;
  final bool blockingMissed;
  final String _key;

  _OverlayState({
    required this.pending,
    required this.activeMask,
    required this.issuedMask,
    required this.settledMask,
    required this.removedMask,
    required this.alive,
    required this.disposed,
    required this.persistentConsumed,
    required this.blockingMissed,
  }) : _key =
           '${pending.join(",")}:$activeMask:$issuedMask:$settledMask:'
           '$removedMask:${alive ? 1 : 0}:${disposed ? 1 : 0}:'
           '${persistentConsumed ? 1 : 0}:${blockingMissed ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _OverlayState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Overlay($_key)';
}

int _overlayPriority(int id) => id == 1 ? 1 : 0;

TemporalModel<_OverlayState> _buildOverlay({
  required String name,
  required String fault,
  required bool fair,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  const maxRoutes = _OverlayState._maxRoutes;
  final allInvariants = <AlwaysProperty<_OverlayState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_OverlayState>(
        (s) =>
            s.pending.length <= maxRoutes &&
            (s.settledMask & ~s.issuedMask) == 0 &&
            (s.removedMask & ~s.issuedMask) == 0,
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'AtMostOneScheduledActive',
      prop<_OverlayState>(
        (s) => _popcount(s.activeMask) <= 1,
        label: 'Cardinality(active) <= 1',
      ),
    ),
    TemporalProperty.always(
      'PersistentNeverConsumesBack',
      prop<_OverlayState>(
        (s) => !s.persistentConsumed,
        label: '~persistentConsumed',
      ),
    ),
    TemporalProperty.always(
      'BlockingModalAlwaysConsumesBack',
      prop<_OverlayState>((s) => !s.blockingMissed, label: '~blockingMissed'),
    ),
    TemporalProperty.always(
      'NoDanglingRouteFutureAfterDismissOrDispose',
      prop<_OverlayState>(
        (s) =>
            (s.removedMask & ~s.settledMask) == 0 &&
            (!s.disposed || s.settledMask == s.issuedMask),
        label: 'removed <= settled /\\ (disposed => settled = issued)',
      ),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_OverlayState>(
    name: name,
    initialStates: [
      _OverlayState(
        pending: const [],
        activeMask: 0,
        issuedMask: 0,
        settledMask: 0,
        removedMask: 0,
        alive: true,
        disposed: false,
        persistentConsumed: false,
        blockingMissed: false,
      ),
    ],
    actions: [
      ModelAction.nondet<_OverlayState, int>(
        name: 'Enqueue',
        choices: (s) => [
          for (var id = 1; id <= maxRoutes; id++)
            if ((s.issuedMask & (1 << id)) == 0) id,
        ],
        step: (s, id) {
          final bit = 1 << id;
          final nextIssued = s.issuedMask | bit;
          if (s.disposed) {
            return _OverlayState(
              pending: s.pending,
              activeMask: s.activeMask,
              issuedMask: nextIssued,
              settledMask: s.settledMask | bit,
              removedMask: s.removedMask | bit,
              alive: s.alive,
              disposed: s.disposed,
              persistentConsumed: s.persistentConsumed,
              blockingMissed: s.blockingMissed,
            );
          }
          if (s.activeMask == 0 && s.pending.isEmpty) {
            return _OverlayState(
              pending: s.pending,
              activeMask: bit,
              issuedMask: nextIssued,
              settledMask: s.settledMask,
              removedMask: s.removedMask,
              alive: s.alive,
              disposed: s.disposed,
              persistentConsumed: s.persistentConsumed,
              blockingMissed: s.blockingMissed,
            );
          }
          return _OverlayState(
            pending: [...s.pending, id],
            activeMask: s.activeMask,
            issuedMask: nextIssued,
            settledMask: s.settledMask,
            removedMask: s.removedMask,
            alive: s.alive,
            disposed: s.disposed,
            persistentConsumed: s.persistentConsumed,
            blockingMissed: s.blockingMissed,
          );
        },
      ),
      ModelAction<_OverlayState>.deterministic(
        name: 'Promote',
        guard: (s) => s.activeMask == 0 && s.pending.isNotEmpty && !s.disposed,
        step: (s) {
          var best = 0;
          for (var i = 1; i < s.pending.length; i++) {
            if (_overlayPriority(s.pending[i]) <
                _overlayPriority(s.pending[best])) {
              best = i;
            }
          }
          final nextPending = [
            ...s.pending.sublist(0, best),
            ...s.pending.sublist(best + 1),
          ];
          return _OverlayState(
            pending: nextPending,
            activeMask: 1 << s.pending[best],
            issuedMask: s.issuedMask,
            settledMask: s.settledMask,
            removedMask: s.removedMask,
            alive: s.alive,
            disposed: s.disposed,
            persistentConsumed: s.persistentConsumed,
            blockingMissed: s.blockingMissed,
          );
        },
      ),
      ModelAction<_OverlayState>.deterministic(
        name: 'Dismiss',
        guard: (s) =>
            s.activeMask != 0 &&
            !(fault == 'DeadTargetStalls' &&
                s.activeMask == (1 << 1) &&
                !s.alive),
        step: (s) => _OverlayState(
          pending: s.pending,
          activeMask: 0,
          issuedMask: s.issuedMask,
          settledMask: s.settledMask | s.activeMask,
          removedMask: s.removedMask | s.activeMask,
          alive: s.alive,
          disposed: s.disposed,
          persistentConsumed: s.persistentConsumed,
          blockingMissed: s.blockingMissed,
        ),
      ),
      ModelAction<_OverlayState>.deterministic(
        name: 'TargetDies',
        guard: (s) => s.alive,
        step: (s) => _OverlayState(
          pending: s.pending,
          activeMask: s.activeMask,
          issuedMask: s.issuedMask,
          settledMask: s.settledMask,
          removedMask: s.removedMask,
          alive: false,
          disposed: s.disposed,
          persistentConsumed: s.persistentConsumed,
          blockingMissed: s.blockingMissed,
        ),
      ),
      ModelAction<_OverlayState>(
        name: 'ClearOrDispose',
        guard: (s) => !s.disposed,
        step: (s) => [
          for (final disp in const [false, true])
            _OverlayState(
              pending: const [],
              activeMask: 0,
              issuedMask: s.issuedMask,
              settledMask: s.issuedMask,
              removedMask: s.issuedMask,
              alive: s.alive,
              disposed: disp,
              persistentConsumed: s.persistentConsumed,
              blockingMissed: s.blockingMissed,
            ),
        ],
      ),
      ModelAction.nondet<_OverlayState, ({bool isModal, bool dismissible})>(
        name: 'Back',
        guard: (s) => !s.disposed,
        choices: (_) => const [
          (isModal: false, dismissible: false),
          (isModal: false, dismissible: true),
          (isModal: true, dismissible: false),
          (isModal: true, dismissible: true),
        ],
        step: (s, choice) {
          final consumed =
              choice.isModal ||
              (fault == 'PersistentConsumesBack' && !choice.isModal);
          return _OverlayState(
            pending: s.pending,
            activeMask: s.activeMask,
            issuedMask: s.issuedMask,
            settledMask: s.settledMask,
            removedMask: s.removedMask,
            alive: s.alive,
            disposed: s.disposed,
            persistentConsumed:
                s.persistentConsumed || (!choice.isModal && consumed),
            blockingMissed:
                s.blockingMissed ||
                (choice.isModal && !choice.dismissible && !consumed),
          );
        },
      ),
    ],
    fairness: fair
        ? [
            FairnessConstraint.weakFair('Promote'),
            FairnessConstraint.weakFair('Dismiss'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            for (var id = 1; id <= maxRoutes; id++)
              TemporalProperty.leadsTo(
                'SchedulerEventuallyDrains',
                prop<_OverlayState>(
                  (s) => (s.issuedMask & (1 << id)) != 0,
                  label: 'issued_$id',
                ),
                prop<_OverlayState>(
                  (s) => (s.settledMask & (1 << id)) != 0,
                  label: 'settled_$id',
                ),
              ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_OverlayState> _overlayConforming() =>
    _buildOverlay(name: 'OverlayConforming', fault: 'None', fair: false);

TemporalModel<_OverlayState> _overlayProgress() => _buildOverlay(
  name: 'OverlayProgress',
  fault: 'None',
  fair: true,
  includeProgress: true,
);

TemporalModel<_OverlayState> _overlayNegPersistentConsumesBack() =>
    _buildOverlay(
      name: 'OverlayNegPersistentConsumesBack',
      fault: 'PersistentConsumesBack',
      fair: false,
      onlyInvariants: const {'TypeOK', 'PersistentNeverConsumesBack'},
    );

TemporalModel<_OverlayState> _overlayNegDeadTargetStalls() => _buildOverlay(
  name: 'OverlayNegDeadTargetStalls',
  fault: 'DeadTargetStalls',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

// ===========================================================================
// Suite 5: Differential.tla (6/6 scenarios)
// ===========================================================================

TemporalModel<int> _diffBoundedCounter() => TemporalModel<int>(
  name: 'DiffBoundedCounter',
  initialStates: const [0],
  actions: [
    ModelAction<int>.deterministic(
      name: 'Inc',
      guard: (s) => s < 5,
      step: (s) => s + 1,
    ),
    ModelAction<int>.deterministic(
      name: 'Jump',
      guard: (s) => s == 1,
      step: (_) => 4,
    ),
  ],
  invariants: [
    TemporalProperty.always(
      'CounterTypeOK',
      prop<int>((s) => s >= 0 && s <= 5, label: 'CounterTypeOK'),
    ),
    TemporalProperty.always(
      'LessThan4',
      prop<int>((s) => s < 4, label: 'LessThan4'),
    ),
  ],
  checkDeadlock: false,
);

TemporalModel<String> _diffRequest({required bool weakFair}) =>
    TemporalModel<String>(
      name: weakFair ? 'DiffRequestWeakFairness' : 'DiffRequestNoFairness',
      initialStates: const ['idle'],
      actions: [
        ModelAction<String>.deterministic(
          name: 'Submit',
          guard: (s) => s == 'idle',
          step: (_) => 'busy',
        ),
        ModelAction<String>.deterministic(
          name: 'Finish',
          guard: (s) => s == 'busy',
          step: (_) => 'idle',
        ),
      ],
      fairness: weakFair ? [FairnessConstraint.weakFair('Finish')] : const [],
      invariants: [
        TemporalProperty.always(
          'RequestTypeOK',
          prop<String>(
            (s) => s == 'idle' || s == 'busy',
            label: 'RequestTypeOK',
          ),
        ),
      ],
      liveness: [
        TemporalProperty.leadsTo(
          'BusyResolves',
          prop<String>((s) => s == 'busy', label: 'busy'),
          prop<String>((s) => s == 'idle', label: 'idle'),
        ),
      ],
      checkDeadlock: false,
    );

TemporalModel<String> _diffRequestNoFairness() => _diffRequest(weakFair: false);

TemporalModel<String> _diffRequestWeakFairness() =>
    _diffRequest(weakFair: true);

TemporalModel<String> _diffOscillator({required bool strongComplete}) =>
    TemporalModel<String>(
      name: strongComplete
          ? 'DiffOscillatorStrongFairness'
          : 'DiffOscillatorWeakFairness',
      initialStates: const ['ready'],
      actions: [
        ModelAction<String>.deterministic(
          name: 'Pause',
          guard: (s) => s == 'ready',
          step: (_) => 'paused',
        ),
        ModelAction<String>.deterministic(
          name: 'Resume',
          guard: (s) => s == 'paused',
          step: (_) => 'ready',
        ),
        ModelAction<String>.deterministic(
          name: 'Complete',
          guard: (s) => s == 'ready',
          step: (_) => 'done',
        ),
      ],
      fairness: [
        strongComplete
            ? FairnessConstraint.strongFair('Complete')
            : FairnessConstraint.weakFair('Complete'),
        FairnessConstraint.weakFair('Pause'),
        FairnessConstraint.weakFair('Resume'),
      ],
      invariants: [
        TemporalProperty.always(
          'OscillatorTypeOK',
          prop<String>(
            (s) => s == 'ready' || s == 'paused' || s == 'done',
            label: 'OscillatorTypeOK',
          ),
        ),
      ],
      liveness: [
        TemporalProperty.eventually(
          'ReachesDone',
          prop<String>((s) => s == 'done', label: 'done'),
        ),
      ],
      checkDeadlock: false,
    );

TemporalModel<String> _diffOscillatorWeakFairness() =>
    _diffOscillator(strongComplete: false);

TemporalModel<String> _diffOscillatorStrongFairness() =>
    _diffOscillator(strongComplete: true);

TemporalModel<String> _diffRetrySelfLoopWeakFairness() => TemporalModel<String>(
  name: 'DiffRetrySelfLoopWeakFairness',
  initialStates: const ['busy'],
  actions: [
    ModelAction<String>(
      name: 'Retry',
      guard: (s) => s == 'busy',
      step: (_) => const ['busy', 'idle'],
    ),
  ],
  fairness: [FairnessConstraint.weakFair('Retry')],
  invariants: [
    TemporalProperty.always(
      'RetryTypeOK',
      prop<String>((s) => s == 'busy' || s == 'idle', label: 'RetryTypeOK'),
    ),
  ],
  liveness: [
    TemporalProperty.eventually(
      'ReachesIdle',
      prop<String>((s) => s == 'idle', label: 'idle'),
    ),
  ],
  checkDeadlock: false,
);

// ===========================================================================
// Suite 6: AdapterLifecycle.tla (5/5 scenarios)
// ===========================================================================

enum _AdScope { unmounted, mounted, disposed }

enum _AdLife { fresh, attached, detached }

enum _AdPhase { unmounted, initState, building, idle, disposed }

enum _AdTimer { unused, active, fired, canceled }

final class _AdapterState {
  static const int _numObs = 2;
  static const int _maxBuilds = 2;
  static const int _maxTimers = 2;

  final _AdScope scope;
  final int current; // 0 or 1.._numObs
  final int nextObs; // 1..(_numObs + 1)
  final List<_AdLife> life;
  final int registeredMask; // bits 0.._numObs-1
  final List<_AdPhase> phase;
  final List<int> callbacks;
  final int builds;
  final int param; // 0 or 1
  final List<_AdTimer> tstate;
  final int settledMask; // bits 0.._maxTimers-1
  final int activeTimers;
  final int nextTimer; // 1..(_maxTimers + 1)
  final String _key;

  _AdapterState({
    required this.scope,
    required this.current,
    required this.nextObs,
    required this.life,
    required this.registeredMask,
    required this.phase,
    required this.callbacks,
    required this.builds,
    required this.param,
    required this.tstate,
    required this.settledMask,
    required this.activeTimers,
    required this.nextTimer,
  }) : _key =
           '${scope.index}:$current:$nextObs:'
           '${life.map((e) => e.index).join(",")}:$registeredMask:'
           '${phase.map((e) => e.index).join(",")}:'
           '${callbacks.join(",")}:$builds:$param:'
           '${tstate.map((e) => e.index).join(",")}:$settledMask:'
           '$activeTimers:$nextTimer';

  bool get busy =>
      callbacks.any((c) => c > 0) || tstate.any((t) => t == _AdTimer.active);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _AdapterState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Adapter($_key)';
}

TemporalModel<_AdapterState> _buildAdapter({
  required String name,
  required String fault,
  required bool fair,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  const numObs = _AdapterState._numObs;
  const maxBuilds = _AdapterState._maxBuilds;
  const maxTimers = _AdapterState._maxTimers;
  final keepRegistered = fault == 'LeakObserverOnDetach';

  final allInvariants = <AlwaysProperty<_AdapterState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_AdapterState>(
        (s) =>
            s.builds <= maxBuilds &&
            s.nextObs <= numObs + 1 &&
            s.nextTimer <= maxTimers + 1,
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'NoObserverLeakAfterDetach',
      prop<_AdapterState>((s) {
        for (var o = 0; o < numObs; o++) {
          final reg = (s.registeredMask & (1 << o)) != 0;
          final att = s.life[o] == _AdLife.attached;
          if (reg != att) return false;
        }
        return true;
      }, label: 'registered[o] <=> attached'),
    ),
    TemporalProperty.always(
      'NoPostFrameUpdateAfterDispose',
      prop<_AdapterState>((s) {
        for (var o = 0; o < numObs; o++) {
          if (s.life[o] == _AdLife.detached &&
              s.phase[o] != _AdPhase.disposed) {
            return false;
          }
        }
        return true;
      }, label: 'detached => phase = disposed'),
    ),
    TemporalProperty.always(
      'TimerCountNonNegativeAndAccurate',
      prop<_AdapterState>((s) {
        if (s.activeTimers < 0) return false;
        var activeCount = 0;
        for (final t in s.tstate) {
          if (t == _AdTimer.active) activeCount++;
        }
        return s.activeTimers == activeCount;
      }, label: 'activeTimers >= 0 /\\ accurate'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_AdapterState>(
    name: name,
    initialStates: [
      for (final p in const [0, 1])
        _AdapterState(
          scope: _AdScope.unmounted,
          current: 0,
          nextObs: 1,
          life: const [_AdLife.fresh, _AdLife.fresh],
          registeredMask: 0,
          phase: const [_AdPhase.unmounted, _AdPhase.unmounted],
          callbacks: const [0, 0],
          builds: 0,
          param: p,
          tstate: const [_AdTimer.unused, _AdTimer.unused],
          settledMask: 0,
          activeTimers: 0,
          nextTimer: 1,
        ),
    ],
    actions: [
      ModelAction<_AdapterState>.deterministic(
        name: 'Mount',
        guard: (s) => s.scope == _AdScope.unmounted && s.nextObs <= numObs,
        step: (s) {
          final obsIdx = s.nextObs - 1;
          return _AdapterState(
            scope: _AdScope.mounted,
            current: s.nextObs,
            nextObs: s.nextObs + 1,
            life: _replaceAt(s.life, obsIdx, _AdLife.attached),
            registeredMask: s.registeredMask | (1 << obsIdx),
            phase: _replaceAt(s.phase, obsIdx, _AdPhase.initState),
            callbacks: s.callbacks,
            builds: s.builds,
            param: s.param,
            tstate: s.tstate,
            settledMask: s.settledMask,
            activeTimers: s.activeTimers,
            nextTimer: s.nextTimer,
          );
        },
      ),
      ModelAction<_AdapterState>.deterministic(
        name: 'BuildStart',
        guard: (s) => s.scope == _AdScope.mounted && s.builds < maxBuilds,
        step: (s) {
          final curIdx = s.current - 1;
          return _AdapterState(
            scope: s.scope,
            current: s.current,
            nextObs: s.nextObs,
            life: s.life,
            registeredMask: s.registeredMask,
            phase: _replaceAt(s.phase, curIdx, _AdPhase.building),
            callbacks: _replaceAt(s.callbacks, curIdx, s.callbacks[curIdx] + 1),
            builds: s.builds + 1,
            param: s.param,
            tstate: s.tstate,
            settledMask: s.settledMask,
            activeTimers: s.activeTimers,
            nextTimer: s.nextTimer,
          );
        },
      ),
      ModelAction<_AdapterState>(
        name: 'BuildEnd',
        guard: (s) =>
            s.scope == _AdScope.mounted &&
            s.phase[s.current - 1] != _AdPhase.disposed,
        step: (s) {
          final curIdx = s.current - 1;
          return [
            for (final p in const [_AdPhase.building, _AdPhase.idle])
              _AdapterState(
                scope: s.scope,
                current: s.current,
                nextObs: s.nextObs,
                life: s.life,
                registeredMask: s.registeredMask,
                phase: _replaceAt(s.phase, curIdx, p),
                callbacks: s.callbacks,
                builds: s.builds,
                param: s.param,
                tstate: s.tstate,
                settledMask: s.settledMask,
                activeTimers: s.activeTimers,
                nextTimer: s.nextTimer,
              ),
          ];
        },
      ),
      for (var o = 1; o <= numObs; o++)
        ModelAction<_AdapterState>.deterministic(
          name: 'PostFrame:$o',
          guard: (s) => s.callbacks[o - 1] > 0,
          step: (s) {
            final idx = o - 1;
            final updatePhase =
                fault == 'PostFrameAfterDispose' ||
                (s.life[idx] == _AdLife.attached &&
                    s.phase[idx] != _AdPhase.disposed);
            return _AdapterState(
              scope: s.scope,
              current: s.current,
              nextObs: s.nextObs,
              life: s.life,
              registeredMask: s.registeredMask,
              phase: updatePhase
                  ? _replaceAt(s.phase, idx, _AdPhase.idle)
                  : s.phase,
              callbacks: _replaceAt(s.callbacks, idx, s.callbacks[idx] - 1),
              builds: s.builds,
              param: s.param,
              tstate: s.tstate,
              settledMask: s.settledMask,
              activeTimers: s.activeTimers,
              nextTimer: s.nextTimer,
            );
          },
        ),
      ModelAction.nondet<_AdapterState, int>(
        name: 'UpdateParam',
        guard: (s) => s.scope == _AdScope.mounted,
        choices: (s) => [1 - s.param],
        step: (s, p) => _AdapterState(
          scope: s.scope,
          current: s.current,
          nextObs: s.nextObs,
          life: s.life,
          registeredMask: s.registeredMask,
          phase: s.phase,
          callbacks: s.callbacks,
          builds: s.builds,
          param: p,
          tstate: s.tstate,
          settledMask: s.settledMask,
          activeTimers: s.activeTimers,
          nextTimer: s.nextTimer,
        ),
      ),
      ModelAction<_AdapterState>.deterministic(
        name: 'Retarget',
        guard: (s) => s.scope == _AdScope.mounted && s.nextObs <= numObs,
        step: (s) {
          final oldIdx = s.current - 1;
          final newIdx = s.nextObs - 1;
          final nextLife = List<_AdLife>.of(s.life)
            ..[oldIdx] = _AdLife.detached
            ..[newIdx] = _AdLife.attached;
          var nextReg = s.registeredMask | (1 << newIdx);
          if (!keepRegistered) {
            nextReg &= ~(1 << oldIdx);
          }
          final nextPhase = List<_AdPhase>.of(s.phase)
            ..[oldIdx] = _AdPhase.disposed
            ..[newIdx] = _AdPhase.initState;
          return _AdapterState(
            scope: s.scope,
            current: s.nextObs,
            nextObs: s.nextObs + 1,
            life: nextLife,
            registeredMask: nextReg,
            phase: nextPhase,
            callbacks: s.callbacks,
            builds: s.builds,
            param: s.param,
            tstate: s.tstate,
            settledMask: s.settledMask,
            activeTimers: s.activeTimers,
            nextTimer: s.nextTimer,
          );
        },
      ),
      ModelAction<_AdapterState>.deterministic(
        name: 'Unmount',
        guard: (s) => s.scope == _AdScope.mounted,
        step: (s) {
          final curIdx = s.current - 1;
          final nextReg = keepRegistered
              ? s.registeredMask
              : (s.registeredMask & ~(1 << curIdx));
          return _AdapterState(
            scope: _AdScope.disposed,
            current: 0,
            nextObs: s.nextObs,
            life: _replaceAt(s.life, curIdx, _AdLife.detached),
            registeredMask: nextReg,
            phase: _replaceAt(s.phase, curIdx, _AdPhase.disposed),
            callbacks: s.callbacks,
            builds: s.builds,
            param: s.param,
            tstate: s.tstate,
            settledMask: s.settledMask,
            activeTimers: s.activeTimers,
            nextTimer: s.nextTimer,
          );
        },
      ),
      ModelAction<_AdapterState>.deterministic(
        name: 'TimerCreate',
        guard: (s) => s.nextTimer <= maxTimers,
        step: (s) {
          final idx = s.nextTimer - 1;
          return _AdapterState(
            scope: s.scope,
            current: s.current,
            nextObs: s.nextObs,
            life: s.life,
            registeredMask: s.registeredMask,
            phase: s.phase,
            callbacks: s.callbacks,
            builds: s.builds,
            param: s.param,
            tstate: _replaceAt(s.tstate, idx, _AdTimer.active),
            settledMask: s.settledMask,
            activeTimers: s.activeTimers + 1,
            nextTimer: s.nextTimer + 1,
          );
        },
      ),
      for (var t = 1; t <= maxTimers; t++)
        ModelAction<_AdapterState>.deterministic(
          name: 'TimerFire:$t',
          guard: (s) => s.tstate[t - 1] == _AdTimer.active,
          step: (s) {
            final idx = t - 1;
            final already = (s.settledMask & (1 << idx)) != 0;
            return _AdapterState(
              scope: s.scope,
              current: s.current,
              nextObs: s.nextObs,
              life: s.life,
              registeredMask: s.registeredMask,
              phase: s.phase,
              callbacks: s.callbacks,
              builds: s.builds,
              param: s.param,
              tstate: _replaceAt(s.tstate, idx, _AdTimer.fired),
              settledMask: s.settledMask | (1 << idx),
              activeTimers: already ? s.activeTimers : s.activeTimers - 1,
              nextTimer: s.nextTimer,
            );
          },
        ),
      for (var t = 1; t <= maxTimers; t++)
        ModelAction<_AdapterState>.deterministic(
          name: 'TimerCancel:$t',
          guard: (s) => s.tstate[t - 1] != _AdTimer.unused,
          step: (s) {
            final idx = t - 1;
            final already = (s.settledMask & (1 << idx)) != 0;
            final dec = !(already && fault != 'DoubleCancelTimer');
            return _AdapterState(
              scope: s.scope,
              current: s.current,
              nextObs: s.nextObs,
              life: s.life,
              registeredMask: s.registeredMask,
              phase: s.phase,
              callbacks: s.callbacks,
              builds: s.builds,
              param: s.param,
              tstate: s.tstate[idx] == _AdTimer.active
                  ? _replaceAt(s.tstate, idx, _AdTimer.canceled)
                  : s.tstate,
              settledMask: s.settledMask | (1 << idx),
              activeTimers: dec ? s.activeTimers - 1 : s.activeTimers,
              nextTimer: s.nextTimer,
            );
          },
        ),
    ],
    fairness: fair
        ? [
            for (var o = 1; o <= numObs; o++)
              FairnessConstraint.weakFair('PostFrame:$o'),
            for (var t = 1; t <= maxTimers; t++)
              FairnessConstraint.weakFair('TimerFire:$t'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            TemporalProperty.leadsTo(
              'AdapterSettles',
              prop<_AdapterState>((s) => s.busy, label: 'Busy'),
              prop<_AdapterState>((s) => !s.busy, label: '~Busy'),
            ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_AdapterState> _adapterConforming() =>
    _buildAdapter(name: 'AdapterConforming', fault: 'none', fair: false);

TemporalModel<_AdapterState> _adapterProgress() => _buildAdapter(
  name: 'AdapterProgress',
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_AdapterState> _adapterNegPostFrameAfterDispose() =>
    _buildAdapter(
      name: 'AdapterNegPostFrameAfterDispose',
      fault: 'PostFrameAfterDispose',
      fair: false,
      onlyInvariants: const {'TypeOK', 'NoPostFrameUpdateAfterDispose'},
    );

TemporalModel<_AdapterState> _adapterNegDoubleCancelTimer() => _buildAdapter(
  name: 'AdapterNegDoubleCancelTimer',
  fault: 'DoubleCancelTimer',
  fair: false,
  onlyInvariants: const {'TypeOK', 'TimerCountNonNegativeAndAccurate'},
);

TemporalModel<_AdapterState> _adapterNegLeakObserverOnDetach() => _buildAdapter(
  name: 'AdapterNegLeakObserverOnDetach',
  fault: 'LeakObserverOnDetach',
  fair: false,
  onlyInvariants: const {'TypeOK', 'NoObserverLeakAfterDetach'},
);

// ===========================================================================
// Suite 7: Obligation.tla (5/5 scenarios)
// ===========================================================================

enum _ObKind { leadsTo, eventually }

const int _repSteps = 1 << 0;
const int _repTimer = 1 << 1;
const int _repDispose = 1 << 2;
const int _repQuiescence = 1 << 3;

final class _ObRecord {
  final bool pending;
  final int openedAt;
  final int timers;
  final bool satisfied;

  const _ObRecord({
    required this.pending,
    required this.openedAt,
    required this.timers,
    required this.satisfied,
  });

  _ObRecord clear() =>
      _ObRecord(pending: false, openedAt: -1, timers: 0, satisfied: satisfied);

  _ObRecord open(int i, bool timed) => pending
      ? this
      : _ObRecord(
          pending: true,
          openedAt: i,
          timers: timed ? 1 : timers,
          satisfied: satisfied,
        );

  _ObRecord resolve(String fault) {
    if (!pending) return this;
    if (fault == 'LeakTimerOnResolve') {
      return _ObRecord(
        pending: false,
        openedAt: -1,
        timers: timers,
        satisfied: satisfied,
      );
    }
    return clear();
  }

  _ObRecord withSatisfied(bool value) => _ObRecord(
    pending: pending,
    openedAt: openedAt,
    timers: timers,
    satisfied: value,
  );

  _ObRecord withTimers(int value) => _ObRecord(
    pending: pending,
    openedAt: openedAt,
    timers: value,
    satisfied: satisfied,
  );

  String get tag => '${pending ? 1 : 0}:$openedAt:$timers:${satisfied ? 1 : 0}';
}

final class _ObligationState {
  static const int _maxSteps = 3;
  static const int _withinSteps = 1;

  final _ObKind kind;
  final bool bounded;
  final bool timed;
  final bool allowDispose;
  final _ObRecord ob;
  final int step;
  final bool disposed;
  final int reportsMask;
  final bool pendingAtDispose;
  final String _key;

  _ObligationState({
    required this.kind,
    required this.bounded,
    required this.timed,
    required this.allowDispose,
    required this.ob,
    required this.step,
    required this.disposed,
    required this.reportsMask,
    required this.pendingAtDispose,
  }) : _key =
           '${kind.index}:${bounded ? 1 : 0}:${timed ? 1 : 0}:'
           '${allowDispose ? 1 : 0}:${ob.tag}:$step:${disposed ? 1 : 0}:'
           '$reportsMask:${pendingAtDispose ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _ObligationState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Ob($_key)';
}

({_ObRecord o, bool report}) _stepBound(_ObRecord o, int i, bool bounded) {
  if (o.pending &&
      bounded &&
      (i - o.openedAt) > _ObligationState._withinSteps) {
    return (o: o.clear(), report: true);
  }
  return (o: o, report: false);
}

({_ObRecord o, bool report}) _evalLeadsTo({
  required _ObRecord o,
  required int i,
  required bool trig,
  required bool reach,
  required bool isDisposed,
  required bool bounded,
  required bool timed,
  required bool allowDispose,
  required String fault,
}) {
  if (isDisposed && allowDispose) return (o: o, report: false);
  final sb = _stepBound(o, i, bounded);
  final o1 = sb.o;
  if (trig) {
    if (reach) {
      return (o: o1.resolve(fault), report: sb.report);
    }
    if (!isDisposed && !sb.report) {
      return (o: o1.open(i, timed), report: false);
    }
    return (o: o1, report: sb.report);
  }
  if (reach && o1.pending) {
    return (o: o1.resolve(fault), report: sb.report);
  }
  return (o: o1, report: sb.report);
}

({_ObRecord o, bool report}) _evalEventually({
  required _ObRecord o,
  required int i,
  required bool reach,
  required bool isDisposed,
  required bool bounded,
  required bool timed,
  required bool allowDispose,
  required String fault,
}) {
  if (isDisposed && allowDispose) return (o: o, report: false);
  final sb = _stepBound(o, i, bounded);
  final o1 = sb.o;
  if (sb.report) return sb;
  if (o1.satisfied) return (o: o1, report: false);
  if (!o1.pending) {
    if (isDisposed) return (o: o1, report: false);
    if (reach) return (o: o1.withSatisfied(true), report: false);
    return (o: o1.open(i, timed), report: false);
  }
  if (reach) {
    return (o: o1.withSatisfied(true).resolve(fault), report: false);
  }
  return (o: o1, report: false);
}

({_ObRecord o, bool report}) _evalObligation({
  required _ObKind kind,
  required _ObRecord o,
  required int i,
  required bool trig,
  required bool reach,
  required bool isDisposed,
  required bool bounded,
  required bool timed,
  required bool allowDispose,
  required String fault,
}) => kind == _ObKind.leadsTo
    ? _evalLeadsTo(
        o: o,
        i: i,
        trig: trig,
        reach: reach,
        isDisposed: isDisposed,
        bounded: bounded,
        timed: timed,
        allowDispose: allowDispose,
        fault: fault,
      )
    : _evalEventually(
        o: o,
        i: i,
        reach: reach,
        isDisposed: isDisposed,
        bounded: bounded,
        timed: timed,
        allowDispose: allowDispose,
        fault: fault,
      );

TemporalModel<_ObligationState> _buildObligation({
  required String name,
  required String fault,
  required bool fair,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  const maxSteps = _ObligationState._maxSteps;

  final allInvariants = <AlwaysProperty<_ObligationState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_ObligationState>(
        (s) =>
            s.ob.openedAt >= -1 &&
            s.ob.openedAt <= maxSteps + 1 &&
            s.ob.timers >= 0 &&
            s.ob.timers <= 2 &&
            s.step >= 0 &&
            s.step <= maxSteps + 1,
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'NoDanglingTimerAfterResolveOrDispose',
      prop<_ObligationState>(
        (s) => s.ob.timers <= 0 || (s.ob.pending && !s.disposed),
        label: 'ob.timers > 0 => (ob.pending /\\ ~disposed)',
      ),
    ),
    TemporalProperty.always(
      'AtMostOneActiveTimer',
      prop<_ObligationState>((s) => s.ob.timers <= 1, label: 'ob.timers <= 1'),
    ),
    TemporalProperty.always(
      'TimerOnlyWhenTimed',
      prop<_ObligationState>(
        (s) => s.ob.timers <= 0 || s.timed,
        label: 'ob.timers > 0 => timed',
      ),
    ),
    TemporalProperty.always(
      'NoFalsePositiveOnWeakDispose',
      prop<_ObligationState>(
        (s) => !s.allowDispose || (s.reportsMask & _repDispose) == 0,
        label: 'allowDispose => "dispose" \\notin reports',
      ),
    ),
    TemporalProperty.always(
      'StrongDisposeDetectsOpenObligation',
      prop<_ObligationState>(
        (s) =>
            !(s.disposed && !s.allowDispose && s.pendingAtDispose) ||
            (s.reportsMask & _repDispose) != 0,
        label: '(disposed /\\ ~allowDispose /\\ pendingAtDispose) => report',
      ),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_ObligationState>(
    name: name,
    initialStates: [
      for (final kind in _ObKind.values)
        for (final bounded in const [true, false])
          for (final timed in const [true, false])
            for (final allowDispose in const [true, false])
              _ObligationState(
                kind: kind,
                bounded: bounded,
                timed: timed,
                allowDispose: allowDispose,
                ob: const _ObRecord(
                  pending: false,
                  openedAt: -1,
                  timers: 0,
                  satisfied: false,
                ),
                step: 0,
                disposed: false,
                reportsMask: 0,
                pendingAtDispose: false,
              ),
    ],
    actions: [
      ModelAction.nondet<_ObligationState, ({bool trig, bool reach})>(
        name: 'Record',
        guard: (s) => !s.disposed && s.step < maxSteps,
        choices: (_) => const [
          (trig: false, reach: false),
          (trig: false, reach: true),
          (trig: true, reach: false),
          (trig: true, reach: true),
        ],
        step: (s, choice) {
          final r = _evalObligation(
            kind: s.kind,
            o: s.ob,
            i: s.step,
            trig: choice.trig,
            reach: choice.reach,
            isDisposed: false,
            bounded: s.bounded,
            timed: s.timed,
            allowDispose: s.allowDispose,
            fault: fault,
          );
          return _ObligationState(
            kind: s.kind,
            bounded: s.bounded,
            timed: s.timed,
            allowDispose: s.allowDispose,
            ob: r.o,
            step: s.step + 1,
            disposed: s.disposed,
            reportsMask: r.report ? (s.reportsMask | _repSteps) : s.reportsMask,
            pendingAtDispose: s.pendingAtDispose,
          );
        },
      ),
      ModelAction<_ObligationState>.deterministic(
        name: 'TimerFire',
        guard: (s) => s.ob.timers > 0,
        step: (s) => _ObligationState(
          kind: s.kind,
          bounded: s.bounded,
          timed: s.timed,
          allowDispose: s.allowDispose,
          ob: s.ob.pending ? s.ob.clear() : s.ob.withTimers(s.ob.timers - 1),
          step: s.step,
          disposed: s.disposed,
          reportsMask: s.ob.pending
              ? (s.reportsMask | _repTimer)
              : s.reportsMask,
          pendingAtDispose: s.pendingAtDispose,
        ),
      ),
      ModelAction.nondet<_ObligationState, ({bool trig, bool reach})>(
        name: 'Dispose',
        guard: (s) => !s.disposed,
        choices: (_) => const [
          (trig: false, reach: false),
          (trig: false, reach: true),
          (trig: true, reach: false),
          (trig: true, reach: true),
        ],
        step: (s, choice) {
          final pre =
              (s.ob.pending && s.allowDispose && fault != 'LeakTimerOnDispose')
              ? s.ob.clear()
              : s.ob;
          final r = _evalObligation(
            kind: s.kind,
            o: pre,
            i: s.step,
            trig: choice.trig,
            reach: choice.reach,
            isDisposed: true,
            bounded: s.bounded,
            timed: s.timed,
            allowDispose: s.allowDispose,
            fault: fault,
          );
          final o = r.o;
          final strong = !s.allowDispose && fault != 'IgnoreStrongDispose';
          final nextOb = !o.pending
              ? o
              : (fault == 'LeakTimerOnDispose'
                    ? _ObRecord(
                        pending: false,
                        openedAt: -1,
                        timers: o.timers,
                        satisfied: o.satisfied,
                      )
                    : o.clear());
          var nextReports = r.report
              ? (s.reportsMask | _repSteps)
              : s.reportsMask;
          if (o.pending && strong) {
            nextReports |= _repDispose;
          }
          return _ObligationState(
            kind: s.kind,
            bounded: s.bounded,
            timed: s.timed,
            allowDispose: s.allowDispose,
            ob: nextOb,
            step: s.step + 1,
            disposed: true,
            reportsMask: nextReports,
            pendingAtDispose: o.pending,
          );
        },
      ),
      ModelAction<_ObligationState>.deterministic(
        name: 'Quiescence',
        guard: (s) => s.ob.pending,
        step: (s) => _ObligationState(
          kind: s.kind,
          bounded: s.bounded,
          timed: s.timed,
          allowDispose: s.allowDispose,
          ob: s.ob.clear(),
          step: s.step,
          disposed: s.disposed,
          reportsMask: s.reportsMask | _repQuiescence,
          pendingAtDispose: s.pendingAtDispose,
        ),
      ),
    ],
    fairness: fair
        ? [
            FairnessConstraint.weakFair('Record'),
            FairnessConstraint.weakFair('TimerFire'),
            FairnessConstraint.weakFair('Dispose'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            TemporalProperty.leadsTo(
              'ObligationEventuallySettles',
              prop<_ObligationState>((s) => s.ob.pending, label: 'pending'),
              prop<_ObligationState>((s) => !s.ob.pending, label: '~pending'),
            ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_ObligationState> _obConforming() =>
    _buildObligation(name: 'ObligationConforming', fault: 'none', fair: false);

TemporalModel<_ObligationState> _obProgress() => _buildObligation(
  name: 'ObligationProgress',
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_ObligationState> _obNegLeakTimerOnResolve() => _buildObligation(
  name: 'ObligationNegLeakTimerOnResolve',
  fault: 'LeakTimerOnResolve',
  fair: false,
  onlyInvariants: const {'TypeOK', 'NoDanglingTimerAfterResolveOrDispose'},
);

TemporalModel<_ObligationState> _obNegLeakTimerOnDispose() => _buildObligation(
  name: 'ObligationNegLeakTimerOnDispose',
  fault: 'LeakTimerOnDispose',
  fair: false,
  onlyInvariants: const {'TypeOK', 'NoDanglingTimerAfterResolveOrDispose'},
);

TemporalModel<_ObligationState> _obNegIgnoreStrongDispose() => _buildObligation(
  name: 'ObligationNegIgnoreStrongDispose',
  fault: 'IgnoreStrongDispose',
  fair: false,
  onlyInvariants: const {'TypeOK', 'StrongDisposeDetectsOpenObligation'},
);

// ===========================================================================
// Test entry points
// ===========================================================================

void main() {
  group('TLA+ Port — 7 Small Models (32 scenarios)', () {
    test('FpDiSession.tla — 4/4 scenarios', () async {
      final scenarios = <ModelScenario<_SessState>>[
        ModelScenario.pass(
          name: 'FpDiSessionConforming',
          buildModel: _sessConforming,
        ),
        ModelScenario.pass(
          name: 'FpDiSessionProgress',
          buildModel: _sessProgress,
        ),
        ModelScenario.negative(
          name: 'FpDiSessionNegDisposeBeforeSwitch',
          buildModel: _sessNegDisposeBeforeSwitch,
          expectation: ModelExpectation.violatesInvariant(
            'WidgetNeverReadsDisposingScope',
          ),
        ),
        ModelScenario.negative(
          name: 'FpDiSessionNegNoDetach',
          buildModel: _sessNegNoDetach,
          expectation: ModelExpectation.violatesInvariant(
            'NoRouterMutationAfterSessionClose',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 50000, maxDepth: 50);
      final report = await checker.verifySuiteParallel(
        'FpDiSession',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[FpDiSession.tla] 4/4 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('Router.tla — 4/4 scenarios', () async {
      final scenarios = <ModelScenario<_RouterState>>[
        ModelScenario.pass(
          name: 'RouterConforming',
          buildModel: _routerConforming,
        ),
        ModelScenario.pass(name: 'RouterProgress', buildModel: _routerProgress),
        ModelScenario.negative(
          name: 'RouterNegEmptyPop',
          buildModel: _routerNegEmptyPop,
          expectation: ModelExpectation.violatesInvariant('StackNeverEmpty'),
        ),
        ModelScenario.negative(
          name: 'RouterNegDetachedMutates',
          buildModel: _routerNegDetachedMutates,
          expectation: ModelExpectation.violatesInvariant(
            'DetachedProxyNeverMutatesStack',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 100000, maxDepth: 50);
      final report = await checker.verifySuiteParallel(
        'Router',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[Router.tla] 4/4 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('StateMachine.tla — 4/4 scenarios', () async {
      final scenarios = <ModelScenario<_SmState>>[
        ModelScenario.pass(
          name: 'StateMachineConforming',
          buildModel: _smConforming,
        ),
        ModelScenario.pass(
          name: 'StateMachineProgress',
          buildModel: _smProgress,
        ),
        ModelScenario.negative(
          name: 'StateMachineNegStaleEmit',
          buildModel: _smNegStaleEmit,
          expectation: ModelExpectation.violatesInvariant(
            'NoStaleEmitAfterCancelOrDispose',
          ),
        ),
        ModelScenario.negative(
          name: 'StateMachineNegDropHangsCompleter',
          buildModel: _smNegDropHangsCompleter,
          expectation: ModelExpectation.violatesLiveness(
            'AllCompletableEventuallySettle',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 100000, maxDepth: 50);
      final report = await checker.verifySuiteParallel(
        'StateMachine',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[StateMachine.tla] 4/4 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('Overlay.tla — 4/4 scenarios', () async {
      final scenarios = <ModelScenario<_OverlayState>>[
        ModelScenario.pass(
          name: 'OverlayConforming',
          buildModel: _overlayConforming,
        ),
        ModelScenario.pass(
          name: 'OverlayProgress',
          buildModel: _overlayProgress,
        ),
        ModelScenario.negative(
          name: 'OverlayNegPersistentConsumesBack',
          buildModel: _overlayNegPersistentConsumesBack,
          expectation: ModelExpectation.violatesInvariant(
            'PersistentNeverConsumesBack',
          ),
        ),
        ModelScenario.negative(
          name: 'OverlayNegDeadTargetStalls',
          buildModel: _overlayNegDeadTargetStalls,
          expectation: ModelExpectation.violatesLiveness(
            'SchedulerEventuallyDrains',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 100000, maxDepth: 50);
      final report = await checker.verifySuiteParallel(
        'Overlay',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[Overlay.tla] 4/4 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('Differential.tla — 6/6 scenarios', () async {
      final intScenarios = <ModelScenario<int>>[
        ModelScenario.negative(
          name: 'DiffBoundedCounter',
          buildModel: _diffBoundedCounter,
          expectation: ModelExpectation.violatesInvariant('LessThan4'),
        ),
      ];
      final strScenarios = <ModelScenario<String>>[
        ModelScenario.negative(
          name: 'DiffRequestNoFairness',
          buildModel: _diffRequestNoFairness,
          expectation: ModelExpectation.violatesLiveness('BusyResolves'),
        ),
        ModelScenario.pass(
          name: 'DiffRequestWeakFairness',
          buildModel: _diffRequestWeakFairness,
        ),
        ModelScenario.negative(
          name: 'DiffOscillatorWeakFairness',
          buildModel: _diffOscillatorWeakFairness,
          expectation: ModelExpectation.violatesLiveness('ReachesDone'),
        ),
        ModelScenario.pass(
          name: 'DiffOscillatorStrongFairness',
          buildModel: _diffOscillatorStrongFairness,
        ),
        ModelScenario.pass(
          name: 'DiffRetrySelfLoopWeakFairness',
          buildModel: _diffRetrySelfLoopWeakFairness,
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 10000, maxDepth: 50);
      final intReport = await checker.verifySuiteParallel(
        'Differential_Int',
        intScenarios,
        workers: 1,
      );
      final strReport = await checker.verifySuiteParallel(
        'Differential_String',
        strScenarios,
        workers: 4,
      );
      sw.stop();
      print(intReport.formatSummary());
      print(strReport.formatSummary());
      intReport.assertAllMatched();
      strReport.assertAllMatched();
      final totalStates =
          intReport.totalStatesExplored + strReport.totalStatesExplored;
      final totalTrans =
          intReport.totalTransitionsExplored +
          strReport.totalTransitionsExplored;
      print(
        '[Differential.tla] 6/6 matched in ${sw.elapsedMilliseconds}ms '
        '(states=$totalStates, transitions=$totalTrans)',
      );
    });

    test('AdapterLifecycle.tla — 5/5 scenarios', () async {
      final scenarios = <ModelScenario<_AdapterState>>[
        ModelScenario.pass(
          name: 'AdapterConforming',
          buildModel: _adapterConforming,
        ),
        ModelScenario.pass(
          name: 'AdapterProgress',
          buildModel: _adapterProgress,
        ),
        ModelScenario.negative(
          name: 'AdapterNegPostFrameAfterDispose',
          buildModel: _adapterNegPostFrameAfterDispose,
          expectation: ModelExpectation.violatesInvariant(
            'NoPostFrameUpdateAfterDispose',
          ),
        ),
        ModelScenario.negative(
          name: 'AdapterNegDoubleCancelTimer',
          buildModel: _adapterNegDoubleCancelTimer,
          expectation: ModelExpectation.violatesInvariant(
            'TimerCountNonNegativeAndAccurate',
          ),
        ),
        ModelScenario.negative(
          name: 'AdapterNegLeakObserverOnDetach',
          buildModel: _adapterNegLeakObserverOnDetach,
          expectation: ModelExpectation.violatesInvariant(
            'NoObserverLeakAfterDetach',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 200000, maxDepth: 80);
      final report = await checker.verifySuiteParallel(
        'AdapterLifecycle',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[AdapterLifecycle.tla] 5/5 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('Obligation.tla — 5/5 scenarios', () async {
      final scenarios = <ModelScenario<_ObligationState>>[
        ModelScenario.pass(
          name: 'ObligationConforming',
          buildModel: _obConforming,
        ),
        ModelScenario.pass(name: 'ObligationProgress', buildModel: _obProgress),
        ModelScenario.negative(
          name: 'ObligationNegLeakTimerOnResolve',
          buildModel: _obNegLeakTimerOnResolve,
          expectation: ModelExpectation.violatesInvariant(
            'NoDanglingTimerAfterResolveOrDispose',
          ),
        ),
        ModelScenario.negative(
          name: 'ObligationNegLeakTimerOnDispose',
          buildModel: _obNegLeakTimerOnDispose,
          expectation: ModelExpectation.violatesInvariant(
            'NoDanglingTimerAfterResolveOrDispose',
          ),
        ),
        ModelScenario.negative(
          name: 'ObligationNegIgnoreStrongDispose',
          buildModel: _obNegIgnoreStrongDispose,
          expectation: ModelExpectation.violatesInvariant(
            'StrongDisposeDetectsOpenObligation',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 100000, maxDepth: 50);
      final report = await checker.verifySuiteParallel(
        'Obligation',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[Obligation.tla] 5/5 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });
  });
}
