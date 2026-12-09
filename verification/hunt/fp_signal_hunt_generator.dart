import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Immutable observation snapshot of [FpSignalHuntHost] for [TemporalSpec].
final class FpSignalHuntObs {
  const FpSignalHuntObs({
    required this.valuesMatchModel,
    required this.noGlitch,
    required this.detachedSubsClean,
    required this.hasAttached,
    required this.schedulerIdle,
    required this.lastDetachedFresh,
    required this.totalWrites,
  });

  final bool valuesMatchModel;
  final bool noGlitch;
  final bool detachedSubsClean;
  final bool hasAttached;
  final bool schedulerIdle;
  final bool lastDetachedFresh;
  final int totalWrites;
}

/// First-class temporal contract governing a diamond [fp_signal] DAG.
final TemporalSpec<FpSignalHuntObs, void, String, void, void> fpSignalHuntSpec =
    TemporalSpec<FpSignalHuntObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'ValuesMatchModel',
        holds: (s) => s.state!.valuesMatchModel,
      ),
      TemporalSpec.invariant(
        'AtMostOncePerWave',
        when: (s) =>
            s.event == 'WriteA' ||
            s.event == 'WriteB' ||
            s.event == 'BatchCoalesce' ||
            s.event == 'ReentrantWrite',
        holds: (s) => s.state!.noGlitch,
      ),
      TemporalSpec.invariant(
        'NoDetachedSubscriptions',
        when: (s) => s.hasState && !s.state!.hasAttached,
        holds: (s) => s.state!.detachedSubsClean,
      ),
      TemporalSpec.invariant(
        'DetachedReadFresh',
        when: (s) => s.event == 'ReadDetached' && !s.state!.hasAttached,
        holds: (s) => s.state!.lastDetachedFresh,
      ),
      TemporalSpec.invariant(
        'SchedulerCleanWhenIdle',
        holds: (s) => s.state!.schedulerIdle,
      ),
      TemporalSpec.transition(
        'MonotonicWriteCount',
        (prev, next, _) => next.totalWrites >= prev.totalWrites,
      ),
      TemporalSpec.always(
        'ReentrantOnlyWhenAttached',
        (f) => f
            .prop((s) => s.event == 'ReentrantWrite')
            .implies(f.once((s) => s.state?.hasAttached ?? false)),
      ),
      TemporalSpec.leadsTo(
        'AttachedWriteSettlesClean',
        trigger: (s) => (s.state?.hasAttached ?? false) && s.event == 'WriteA',
        target: (s) =>
            (s.state?.schedulerIdle ?? false) &&
            (s.state?.valuesMatchModel ?? false),
      ),
    ], debugLabel: 'FpSignalHunt');

/// Live diamond [fp_signal] host driven by shallow vs. guided generators.
final class FpSignalHuntHost {
  FpSignalHuntHost() {
    a = MutableSignal<int>(1, debugLabel: 'a');
    b = MutableSignal<int>(2, debugLabel: 'b');
    const c = ConstantSignal<int>(3, debugLabel: 'c');

    left = a.readOnly.map((x) {
      _evalCount++;
      return x * 2;
    }, debugLabel: 'left');
    right = (b, c).zip
        .mapN((x, y) => x + y, debugLabel: 'right')
        .distinct(equals: (p, n) => p.isEven == n.isEven);
    join = (left, right).zip.mapN((l, r) {
      _evalCount++;
      return l + r;
    }, debugLabel: 'join');

    _monitor = fpSignalHuntSpec.createMonitor(name: 'FpSignalHunt')
      ..onCreate(initialState: _observe());
  }

  late final MutableSignal<int> a;
  late final MutableSignal<int> b;
  late final Signal<int> left;
  late final Signal<int> right;
  late final Signal<int> join;
  late final TemporalMonitor<FpSignalHuntObs, void, String, void, void>
  _monitor;

  int _valA = 1;
  int _valB = 2;
  int _rightExpected = 5;
  int _evalCount = 0;
  int _notifyCount = 0;
  int _totalWrites = 0;
  bool _aDisposed = false;
  bool _attached = false;
  bool _noGlitch = true;
  bool _lastDetachedFresh = true;

  void _listener() {
    _notifyCount++;
  }

  int _expectedJoin() => (_valA * 2) + _rightExpected;

  void _syncRightParity() {
    final raw = _valB + 3;
    if (_rightExpected.isEven != raw.isEven) {
      _rightExpected = raw;
    }
  }

  bool get isAttached => _attached;
  bool get isADisposed => _aDisposed;

  FpSignalHuntObs _observe() => FpSignalHuntObs(
    valuesMatchModel: !_attached || join.value == _expectedJoin(),
    noGlitch: _noGlitch,
    detachedSubsClean: _attached || (!a.hasListeners && !b.hasListeners),
    hasAttached: _attached,
    schedulerIdle: !SignalBatch.isBatching,
    lastDetachedFresh: _lastDetachedFresh,
    totalWrites: _totalWrites,
  );

  void _record(String event) {
    _monitor.onStateChange(_observe(), event: event);
  }

  void writeA(int next) {
    final evalBefore = _evalCount;
    final notifyBefore = _notifyCount;
    _valA = next;
    _totalWrites++;
    a.value = next;
    _noGlitch =
        !_attached ||
        ((_evalCount - evalBefore) <= 2 && (_notifyCount - notifyBefore) <= 1);
    _record('WriteA');
  }

  void writeB(int next) {
    final evalBefore = _evalCount;
    final notifyBefore = _notifyCount;
    _valB = next;
    _totalWrites++;
    b.value = next;
    if (_attached) _syncRightParity();
    _noGlitch =
        !_attached ||
        ((_evalCount - evalBefore) <= 2 && (_notifyCount - notifyBefore) <= 1);
    _record('WriteB');
  }

  void attach() {
    if (_attached) return;
    _attached = true;
    join.addListener(_listener);
    _syncRightParity();
    _noGlitch = true;
    _record('Attach');
  }

  void detach() {
    if (!_attached) return;
    _attached = false;
    join.removeListener(_listener);
    _noGlitch = true;
    _record('Detach');
  }

  void batchCoalesce(int tempA, int nextB, {required bool coalesce}) {
    final evalBefore = _evalCount;
    final notifyBefore = _notifyCount;
    final oldA = _valA;
    _totalWrites++;
    SignalBatch.run(() {
      a.value = tempA;
      b.value = nextB;
      if (coalesce) {
        a.value = oldA;
      }
    });
    if (!coalesce) _valA = tempA;
    _valB = nextB;
    if (_attached) _syncRightParity();
    _noGlitch =
        !_attached ||
        ((_evalCount - evalBefore) <= 2 && (_notifyCount - notifyBefore) <= 1);
    _record('BatchCoalesce');
  }

  void readDetached() {
    _syncRightParity();
    final actual = join.value;
    final evalBefore = _evalCount;
    final cached = join.value;
    _lastDetachedFresh =
        actual == _expectedJoin() &&
        cached == actual &&
        _evalCount == evalBefore;
    _noGlitch = true;
    _record('ReadDetached');
  }

  void reentrantWrite(int v1, int v2) {
    if (!_attached || _aDisposed) return;
    final evalBefore = _evalCount;
    final notifyBefore = _notifyCount;
    var fired = false;
    late SignalListener hook;
    hook = () {
      if (!fired) {
        fired = true;
        b.value = v2;
      }
    };
    join.addListener(hook);
    a.value = v1;
    join.removeListener(hook);
    _valA = v1;
    if (fired) {
      _valB = v2;
    }
    _syncRightParity();
    _noGlitch =
        (_evalCount - evalBefore) <= 4 && (_notifyCount - notifyBefore) <= 2;
    _totalWrites++;
    _record('ReentrantWrite');
  }

  void disposeA() {
    if (_aDisposed) return;
    _aDisposed = true;
    a.dispose();
    _noGlitch = true;
    _record('DisposeA');
  }

  void close() {
    if (_attached) {
      join.removeListener(_listener);
      _attached = false;
    }
    a.dispose();
    b.dispose();
    _monitor.onDispose();
  }
}

/// Shallow baseline generator exercising only attached writes.
TemporalGenerator<FpSignalHuntHost> buildShallowFpSignalGenerator() =>
    TemporalGenerator<FpSignalHuntHost>(
      name: 'fp_signal_hunt_shallow',
      create: (_, _) => FpSignalHuntHost()..attach(),
      actions: [
        PbtAction.withInput<FpSignalHuntHost, int>(
          name: 'WriteA',
          input: Gen.integer(min: 1, max: 30),
          guard: (vm) => !vm.isADisposed,
          run: (vm, v, ctx) {
            ctx.classify('write_a');
            vm.writeA(v);
          },
        ),
        PbtAction.withInput<FpSignalHuntHost, int>(
          name: 'WriteB',
          input: Gen.integer(min: 1, max: 30),
          run: (vm, v, ctx) {
            ctx.classify('write_b');
            vm.writeB(v);
          },
        ),
      ],
      dispose: (vm) => vm.close(),
      interleaving: AsyncInterleavingMode.sequential,
      defaultRuns: 25,
      defaultMaxSteps: 12,
      drainBeforeCheck: false,
      checkQuiescence: true,
    );

/// Guided Ephyra-style generator covering batching, coalesce, detach, and
/// re-entrant waves.
TemporalGenerator<FpSignalHuntHost> buildGuidedFpSignalGenerator() =>
    TemporalGenerator<FpSignalHuntHost>(
      name: 'fp_signal_hunt_guided',
      create: (_, _) => FpSignalHuntHost(),
      actions: [
        PbtAction<FpSignalHuntHost>.guided(
          name: 'Attach',
          weight: 2,
          guard: (vm) => !vm.isAttached,
          run: (vm, ctx) {
            ctx.classify('attach');
            vm.attach();
          },
        ),
        PbtAction<FpSignalHuntHost>.guided(
          name: 'Detach',
          weight: 2,
          guard: (vm) => vm.isAttached,
          run: (vm, ctx) {
            ctx.classify('detach');
            vm.detach();
          },
        ),
        PbtAction.withInput<FpSignalHuntHost, int>(
          name: 'WriteA',
          weight: 2,
          input: Gen.integer(min: 1, max: 30),
          guard: (vm) => !vm.isADisposed,
          run: (vm, v, ctx) {
            ctx.classify('write_a');
            vm.writeA(v);
          },
        ),
        PbtAction.withInput<FpSignalHuntHost, int>(
          name: 'WriteB',
          weight: 2,
          input: Gen.integer(min: 1, max: 30),
          run: (vm, v, ctx) {
            ctx.classify('write_b');
            vm.writeB(v);
          },
        ),
        PbtAction.withInput<FpSignalHuntHost, (int, int, bool)>(
          name: 'BatchCoalesce',
          weight: 2,
          input: Gen.combine3(
            Gen.integer(min: 1, max: 30),
            Gen.integer(min: 1, max: 30),
            Gen.boolean(),
          ),
          guard: (vm) => !vm.isADisposed,
          run: (vm, input, ctx) {
            ctx.classify(input.$3 ? 'batch_coalesce' : 'batch_commit');
            vm.batchCoalesce(input.$1, input.$2, coalesce: input.$3);
          },
        ),
        PbtAction<FpSignalHuntHost>.guided(
          name: 'ReadDetached',
          weight: 2,
          guard: (vm) => !vm.isAttached,
          run: (vm, ctx) {
            ctx.classify('detached_read');
            vm.readDetached();
          },
        ),
        PbtAction.withInput<FpSignalHuntHost, (int, int)>(
          name: 'ReentrantWrite',
          weight: 2,
          input: Gen.combine2(
            Gen.integer(min: 1, max: 30),
            Gen.integer(min: 1, max: 30),
          ),
          guard: (vm) => vm.isAttached && !vm.isADisposed,
          run: (vm, input, ctx) {
            ctx.classify('reentrant_write');
            vm.reentrantWrite(input.$1, input.$2);
          },
        ),
        PbtAction<FpSignalHuntHost>.guided(
          name: 'DisposeA',
          weight: 1,
          guard: (vm) => !vm.isADisposed,
          run: (vm, ctx) {
            ctx.classify('dispose_a');
            vm.disposeA();
          },
        ),
      ],
      dispose: (vm) => vm.close(),
      initialPrefixes: const [
        [2, 5, 0, 6],
        [0, 4, 1, 5],
      ],
      interleaving: AsyncInterleavingMode.sequential,
      defaultRuns: 25,
      defaultMaxSteps: 14,
      drainBeforeCheck: false,
      checkQuiescence: true,
    );
