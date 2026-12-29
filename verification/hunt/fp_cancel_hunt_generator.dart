import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _HuntTokenBase extends CancelTokenBase {
  int attachCount = 0;
  int detachCount = 0;
  bool isAttached = false;

  @override
  void onAttach() {
    attachCount++;
    isAttached = true;
  }

  @override
  void onDetach({required bool terminal}) {
    detachCount++;
    isAttached = false;
  }
}

/// Immutable observation snapshot of [FpCancelHuntHost] for [TemporalSpec].
final class FpCancelHuntObs {
  const FpCancelHuntObs({
    required this.latchMonotonicOk,
    required this.latticeAlgebraSound,
    required this.detachedChildIsolated,
    required this.detachedChildRaceObserved,
    required this.customBaseBalanced,
    required this.customBaseDetachObserved,
    required this.timeoutSound,
    required this.timeoutExpiredObserved,
    required this.scopeExitSound,
    required this.scopeExitObserved,
    required this.zipSiblingSound,
    required this.zipSiblingErrorObserved,
    required this.totalOps,
  });

  final bool latchMonotonicOk;
  final bool latticeAlgebraSound;
  final bool detachedChildIsolated;
  final bool detachedChildRaceObserved;
  final bool customBaseBalanced;
  final bool customBaseDetachObserved;
  final bool timeoutSound;
  final bool timeoutExpiredObserved;
  final bool scopeExitSound;
  final bool scopeExitObserved;
  final bool zipSiblingSound;
  final bool zipSiblingErrorObserved;
  final int totalOps;
}

/// First-class temporal contract governing `fp_cancel` lattice, lazy
/// attachment, timers, structured scopes, and `CancelTask.zip2` error races.
final TemporalSpec<FpCancelHuntObs, void, String, void, void> fpCancelHuntSpec =
    TemporalSpec<FpCancelHuntObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'LatchMonotonic',
        holds: (s) => s.state!.latchMonotonicOk,
      ),
      TemporalSpec.invariant(
        'LatticeAlgebraSound',
        holds: (s) => s.state!.latticeAlgebraSound,
      ),
      TemporalSpec.invariant(
        'DetachedChildSurvivesParentCancel',
        when: (s) => s.hasState && s.state!.detachedChildRaceObserved,
        holds: (s) => s.state!.detachedChildIsolated,
      ),
      TemporalSpec.invariant(
        'CustomBaseLazyDetachClean',
        when: (s) => s.hasState && s.state!.customBaseDetachObserved,
        holds: (s) => s.state!.customBaseBalanced,
      ),
      TemporalSpec.invariant(
        'TimeoutExpiryCancelsToken',
        when: (s) => s.hasState && s.state!.timeoutExpiredObserved,
        holds: (s) => s.state!.timeoutSound,
      ),
      TemporalSpec.invariant(
        'ScopeExitCancelsToken',
        when: (s) => s.hasState && s.state!.scopeExitObserved,
        holds: (s) => s.state!.scopeExitSound,
      ),
      TemporalSpec.invariant(
        'ZipSiblingCancelledOnError',
        when: (s) => s.hasState && s.state!.zipSiblingErrorObserved,
        holds: (s) => s.state!.zipSiblingSound,
      ),
      TemporalSpec.transition(
        'MonotonicOps',
        (prev, next, _) => next.totalOps >= prev.totalOps,
      ),
    ], debugLabel: 'FpCancelHunt');

/// Live [fp_cancel] host driven by shallow vs. guided Ephyra generators.
final class FpCancelHuntHost {
  FpCancelHuntHost({this.injectDetachedChildLeak = false}) {
    root = CancelSource();
    peer = CancelSource();
    child = CancelSource(parent: root.token);
    anyToken = root.token | peer.token;
    allToken = root.token & peer.token;
    _customBase = _HuntTokenBase();
    timeoutToken = CancelToken.timeout(const Duration(microseconds: 1));

    _trackedTokens = <CancelToken>[
      root.token,
      peer.token,
      child.token,
      anyToken,
      allToken,
      _customBase,
      timeoutToken,
    ];
    _latched = List<CancelReason?>.filled(_trackedTokens.length, null);

    _monitor = fpCancelHuntSpec.createMonitor(name: 'FpCancelHunt')
      ..onCreate(initialState: _observe());
  }

  final bool injectDetachedChildLeak;
  late final CancelSource root;
  late final CancelSource peer;
  late final CancelSource child;
  late final CancelToken anyToken;
  late final CancelToken allToken;
  late final _HuntTokenBase _customBase;
  late final CancelToken timeoutToken;
  late final List<CancelToken> _trackedTokens;
  late final List<CancelReason?> _latched;
  late final TemporalMonitor<FpCancelHuntObs, void, String, void, void>
  _monitor;

  CancelListener? _customDetach;
  CancelListener? _timeoutDetach;
  bool _childDisposedBeforeRootCancel = false;
  bool _detachedChildRaceObserved = false;
  bool _customDetachObserved = false;
  bool _timeoutExpiredObserved = false;
  bool _scopeExitObserved = false;
  bool _scopeExitSound = true;
  bool _zipSiblingErrorObserved = false;
  bool _zipSiblingSound = true;
  bool _latchMonotonicOk = true;
  int _totalOps = 0;

  bool get isRootCancelled => root.isCancelled;
  bool get isPeerCancelled => peer.isCancelled;
  bool get isChildDisposed => _childDisposedBeforeRootCancel;
  bool get hasCustomListener => _customDetach != null;
  bool get hasTimeoutListener => _timeoutDetach != null;

  void _refreshLatches() {
    for (var i = 0; i < _trackedTokens.length; i++) {
      final tok = _trackedTokens[i];
      final prev = _latched[i];
      if (prev != null) {
        if (!tok.isCancelled || tok.reason != prev) {
          _latchMonotonicOk = false;
        }
      } else if (tok.isCancelled) {
        if (tok.reason == null) {
          _latchMonotonicOk = false;
        } else {
          _latched[i] = tok.reason;
        }
      }
    }
  }

  FpCancelHuntObs _observe() {
    _refreshLatches();
    final anyOk =
        anyToken.isCancelled == (root.isCancelled || peer.isCancelled);
    final allOk =
        allToken.isCancelled == (root.isCancelled && peer.isCancelled);
    final detachedIsolated =
        !_childDisposedBeforeRootCancel ||
        !child.isCancelled ||
        child.reason != root.reason;
    final customBalanced =
        _customBase.isAttached ==
            (!_customBase.isCancelled && _customBase.hasObservers) &&
        _customBase.attachCount >= _customBase.detachCount &&
        (_customBase.attachCount - _customBase.detachCount) ==
            (_customBase.isAttached ? 1 : 0);
    final timeoutSound =
        !timeoutToken.isCancelled ||
        timeoutToken.reason is TimedOutCancelReason;

    return FpCancelHuntObs(
      latchMonotonicOk: _latchMonotonicOk,
      latticeAlgebraSound: anyOk && allOk,
      detachedChildIsolated: detachedIsolated,
      detachedChildRaceObserved: _detachedChildRaceObserved,
      customBaseBalanced: customBalanced,
      customBaseDetachObserved: _customDetachObserved,
      timeoutSound: timeoutSound,
      timeoutExpiredObserved: _timeoutExpiredObserved,
      scopeExitSound: _scopeExitSound,
      scopeExitObserved: _scopeExitObserved,
      zipSiblingSound: _zipSiblingSound,
      zipSiblingErrorObserved: _zipSiblingErrorObserved,
      totalOps: _totalOps,
    );
  }

  void _record(String event) {
    _totalOps++;
    _monitor.onStateChange(_observe(), event: event);
  }

  void cancelRoot(int tag) {
    final reason = ExternalCancelReason('root-$tag');
    root.cancel(reason);
    if (_childDisposedBeforeRootCancel) {
      if (injectDetachedChildLeak) {
        child.cancel(reason);
      }
      _detachedChildRaceObserved = true;
    }
    _record('CancelRoot');
  }

  void cancelPeer(int tag) {
    peer.cancel(ExternalCancelReason('peer-$tag'));
    _record('CancelPeer');
  }

  void disposeChild() {
    if (!root.isCancelled && !child.isCancelled) {
      _childDisposedBeforeRootCancel = true;
    }
    child.dispose();
    _record('DisposeChild');
  }

  void attachCustom() {
    if (_customDetach != null) return;
    _customDetach = _customBase.addListener(() {});
    _record('AttachCustom');
  }

  void detachCustom() {
    final detach = _customDetach;
    if (detach == null) return;
    _customDetach = null;
    detach();
    if (!_customBase.isCancelled && !_customBase.isAttached) {
      _customDetachObserved = true;
    }
    _record('DetachCustom');
  }

  void attachTimeout() {
    if (_timeoutDetach != null) return;
    _timeoutDetach = timeoutToken.addListener(() {});
    _record('AttachTimeout');
  }

  Future<void> awaitTimeoutExpiry() async {
    for (var i = 0; i < 8 && !timeoutToken.isCancelled; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    if (timeoutToken.isCancelled) {
      _timeoutExpiredObserved = true;
    }
    _record('AwaitTimeoutExpiry');
  }

  Future<void> runAndExitScope() async {
    late CancelToken scopedToken;
    await CancelScope.run<void>((scope) async {
      scopedToken = scope.token;
      await Future<void>.delayed(Duration.zero);
    }, parent: peer.token);
    _scopeExitObserved = true;
    if (!scopedToken.isCancelled) {
      _scopeExitSound = false;
    }
    _record('RunAndExitScope');
  }

  Future<void> runZipSiblingErrorRace() async {
    CancelToken? siblingToken;
    final siblingReady = Completer<void>();
    final releaseSibling = Completer<void>();
    final first = CancelTask<int>((tok) async {
      await siblingReady.future;
      throw StateError('zip-branch-failure');
    });
    final second = CancelTask<int>((tok) async {
      siblingToken = tok;
      siblingReady.complete();
      await releaseSibling.future;
      tok.throwIfCancelled();
      return 42;
    });

    try {
      await CancelTask.zip2(first, second).run(CancelToken.never);
      _zipSiblingSound = false;
    } on StateError {
      _zipSiblingErrorObserved = true;
      if (siblingToken == null || !siblingToken!.isCancelled) {
        _zipSiblingSound = false;
      }
    } finally {
      if (!releaseSibling.isCompleted) {
        releaseSibling.complete();
      }
    }
    _record('RunZipSiblingErrorRace');
  }

  void close() {
    _customDetach?.call();
    _customDetach = null;
    _timeoutDetach?.call();
    _timeoutDetach = null;
    child.dispose();
    root.dispose();
    peer.dispose();
    _monitor.onDispose();
  }
}

/// Shallow baseline generator exercising only root/peer cancellation.
TemporalGenerator<FpCancelHuntHost> buildShallowFpCancelGenerator({
  bool injectDetachedChildLeak = false,
}) => TemporalGenerator<FpCancelHuntHost>(
  name: 'fp_cancel_hunt_shallow',
  create: (_, _) =>
      FpCancelHuntHost(injectDetachedChildLeak: injectDetachedChildLeak),
  actions: <PbtAction<FpCancelHuntHost>>[
    PbtAction.withInput<FpCancelHuntHost, int>(
      name: 'CancelRoot',
      input: Gen.integer(min: 1, max: 10),
      run: (vm, tag, ctx) {
        ctx.classify('cancel_root');
        vm.cancelRoot(tag);
      },
    ),
    PbtAction.withInput<FpCancelHuntHost, int>(
      name: 'CancelPeer',
      input: Gen.integer(min: 1, max: 10),
      run: (vm, tag, ctx) {
        ctx.classify('cancel_peer');
        vm.cancelPeer(tag);
      },
    ),
  ],
  dispose: (vm) => vm.close(),
  interleaving: AsyncInterleavingMode.sequential,
  defaultRuns: 25,
  defaultMaxSteps: 8,
  drainBeforeCheck: false,
  checkQuiescence: true,
);

/// Guided Ephyra-style generator covering detached-child isolation, lazy
/// `CancelTokenBase` detach, `CancelToken.timeout`, `CancelScope.run`, and
/// `CancelTask.zip2` sibling error cancellation.
TemporalGenerator<FpCancelHuntHost> buildGuidedFpCancelGenerator({
  bool injectDetachedChildLeak = false,
}) => TemporalGenerator<FpCancelHuntHost>(
  name: 'fp_cancel_hunt_guided',
  create: (_, _) =>
      FpCancelHuntHost(injectDetachedChildLeak: injectDetachedChildLeak),
  actions: <PbtAction<FpCancelHuntHost>>[
    PbtAction<FpCancelHuntHost>.guided(
      name: 'DisposeChild',
      weight: 3,
      guard: (vm) => !vm.isChildDisposed && !vm.isRootCancelled,
      run: (vm, ctx) {
        ctx.classify('dispose_child');
        vm.disposeChild();
      },
    ),
    PbtAction.withInput<FpCancelHuntHost, int>(
      name: 'CancelRoot',
      weight: 3,
      input: Gen.integer(min: 1, max: 10),
      run: (vm, tag, ctx) {
        ctx.classify(
          vm.isChildDisposed ? 'cancel_root_after_dispose' : 'cancel_root',
        );
        vm.cancelRoot(tag);
      },
    ),
    PbtAction.withInput<FpCancelHuntHost, int>(
      name: 'CancelPeer',
      weight: 2,
      input: Gen.integer(min: 1, max: 10),
      run: (vm, tag, ctx) {
        ctx.classify('cancel_peer');
        vm.cancelPeer(tag);
      },
    ),
    PbtAction<FpCancelHuntHost>.guided(
      name: 'AttachCustom',
      weight: 2,
      guard: (vm) => !vm.hasCustomListener,
      run: (vm, ctx) {
        ctx.classify('attach_custom');
        vm.attachCustom();
      },
    ),
    PbtAction<FpCancelHuntHost>.guided(
      name: 'DetachCustom',
      weight: 3,
      guard: (vm) => vm.hasCustomListener,
      run: (vm, ctx) {
        ctx.classify('detach_custom');
        vm.detachCustom();
      },
    ),
    PbtAction<FpCancelHuntHost>.guided(
      name: 'AttachTimeout',
      weight: 2,
      guard: (vm) => !vm.hasTimeoutListener,
      run: (vm, ctx) {
        ctx.classify('attach_timeout');
        vm.attachTimeout();
      },
    ),
    PbtAction<FpCancelHuntHost>.guided(
      name: 'AwaitTimeoutExpiry',
      weight: 3,
      guard: (vm) => vm.hasTimeoutListener && !vm.timeoutToken.isCancelled,
      run: (vm, ctx) async {
        ctx.classify('timeout_expiry');
        await vm.awaitTimeoutExpiry();
      },
    ),
    PbtAction<FpCancelHuntHost>.guided(
      name: 'RunAndExitScope',
      weight: 2,
      run: (vm, ctx) async {
        ctx.classify('scope_exit');
        await vm.runAndExitScope();
      },
    ),
    PbtAction<FpCancelHuntHost>.guided(
      name: 'RunZipSiblingErrorRace',
      weight: 2,
      run: (vm, ctx) async {
        ctx.classify('zip_sibling_error');
        await vm.runZipSiblingErrorRace();
      },
    ),
  ],
  dispose: (vm) => vm.close(),
  interleaving: AsyncInterleavingMode.mixed,
  defaultRuns: 25,
  defaultMaxSteps: 14,
  drainBeforeCheck: true,
  checkQuiescence: true,
);
