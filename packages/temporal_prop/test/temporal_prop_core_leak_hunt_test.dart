import 'dart:async';
import 'dart:typed_data';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _TrackedPayload {
  final String id;
  final Uint8List buffer;

  _TrackedPayload(this.id, {int bytes = 1024}) : buffer = Uint8List(bytes);

  @override
  String toString() => 'Payload($id)';
}

typedef _HuntSpec =
    TemporalSpec<
      _TrackedPayload,
      _TrackedPayload,
      _TrackedPayload,
      _TrackedPayload,
      _TrackedPayload
    >;

typedef _HuntMonitor =
    TemporalMonitor<
      _TrackedPayload,
      _TrackedPayload,
      _TrackedPayload,
      _TrackedPayload,
      _TrackedPayload
    >;

final class _HuntHost
    with
        TemporalHostMixin<
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload
        > {
  final String tag;
  final bool captureSelfInSpec;
  final Duration? livenessWithin;
  final bool allowDispose;
  bool selfFlag = true;

  _HuntHost({
    required this.tag,
    this.captureSelfInSpec = false,
    this.livenessWithin,
    this.allowDispose = true,
  });

  @override
  int get temporalMaxTraceHistory => 16;

  @override
  String get temporalMonitorName => 'HuntHost($tag)';

  @override
  _HuntSpec get temporalSpec {
    var spec = _HuntSpec.invariant(
      'self_guard',
      holds: (s) => !captureSelfInSpec || selfFlag || s.state != null,
    );
    if (livenessWithin != null) {
      spec =
          spec +
          _HuntSpec.leadsTo(
            'open_leads_to_resolve',
            trigger: (s) => s.event?.id.startsWith('open') ?? false,
            target: (s) => s.event?.id.startsWith('resolve') ?? false,
            within: livenessWithin,
            allowDispose: allowDispose,
          );
    }
    return spec;
  }

  void initHost(_TrackedPayload initialState) {
    initTemporalMonitor(initialState: initialState);
  }

  void emitEvent(_TrackedPayload event) {
    recordTemporal((m) => m.onEvent(event));
  }

  void emitState(_TrackedPayload state, {_TrackedPayload? event}) {
    recordTemporal((m) => m.onStateChange(state, event: event));
  }

  void emitNotification(_TrackedPayload note) {
    recordTemporal((m) => m.onNotification(note));
  }

  void disposeHost() {
    disposeTemporalMonitor();
  }
}

final class _SharedNamedHuntHost extends _HuntHost {
  _SharedNamedHuntHost({required super.tag, super.captureSelfInSpec});

  @override
  String get temporalMonitorName => 'SharedHuntHost';
}

void _runOneManagedHostCycle(
  DisposalLeakTracker tracker,
  int index, {
  bool sharedName = false,
}) {
  final state = _TrackedPayload('p1_state_$index');
  final event = _TrackedPayload('p1_event_$index');
  final host = sharedName
      ? (_SharedNamedHuntHost(tag: 'p1_$index', captureSelfInSpec: true)
          ..initHost(state))
      : (_HuntHost(tag: 'p1_$index', captureSelfInSpec: true)..initHost(state));
  final monitor =
      TemporalRegistry.monitorOf<
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload
      >(host);

  tracker.markStep(index + 1, 'cycle_$index');
  tracker.trackCreated(host, label: 'host_$index');
  if (monitor != null) {
    tracker.trackCreated(monitor, label: 'monitor_$index');
  }
  tracker.trackCreated(state, label: 'state_$index');
  tracker.trackCreated(event, label: 'event_$index');

  host.emitEvent(event);
  host.disposeHost();

  tracker.trackDisposed(host);
  if (monitor != null) {
    tracker.trackDisposed(monitor);
  }
  tracker.trackDisposed(state);
  tracker.trackDisposed(event);
}

final class _ZoneGrowthVm {
  int _counter = 0;

  void createAndDisposeHost() {
    final i = _counter++;
    final state = _TrackedPayload('pbt_state_$i', bytes: 256);
    final event = _TrackedPayload('pbt_event_$i', bytes: 256);
    final host = _SharedNamedHuntHost(tag: 'pbt_$i', captureSelfInSpec: true)
      ..initHost(state);
    host.emitEvent(event);
    host.disposeHost();
  }

  void noop() {}
}

void _populateAndDisposeInsideSession(DisposalLeakTracker tracker) {
  final state = _TrackedPayload('p2_state', bytes: 4096);
  final event = _TrackedPayload('p2_event', bytes: 4096);
  final notif = _TrackedPayload('p2_notif', bytes: 4096);
  final host = _HuntHost(tag: 'p2', captureSelfInSpec: true)..initHost(state);
  final monitor =
      TemporalRegistry.monitorOf<
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload
      >(host);

  tracker.markStep(1, 'create_and_emit');
  tracker.trackCreated(host, label: 'p2_host');
  if (monitor != null) {
    tracker.trackCreated(monitor, label: 'p2_monitor');
  }
  tracker.trackCreated(state, label: 'p2_state');
  tracker.trackCreated(event, label: 'p2_event');
  tracker.trackCreated(notif, label: 'p2_notif');

  host.emitEvent(event);
  host.emitNotification(notif);

  tracker.markStep(2, 'dispose_host_and_session');
  host.disposeHost();

  tracker.trackDisposed(host);
  if (monitor != null) {
    tracker.trackDisposed(monitor);
  }
  tracker.trackDisposed(state);
  tracker.trackDisposed(event);
  tracker.trackDisposed(notif);
}

Future<TemporalZoneSession> _createAndDisposeSession(
  DisposalLeakTracker tracker,
) async {
  late _TrackedPayload zoneSecret;
  void allocateSecret() {
    zoneSecret = _TrackedPayload('p2_zone_secret', bytes: 4096);
    tracker.markStep(0, 'enter_zone');
    tracker.trackCreated(zoneSecret, label: 'p2_zone_secret');
  }

  allocateSecret();
  final managed = await runZoned(
    () => TemporalTestZone.runManaged<void>(() {
      _populateAndDisposeInsideSession(tracker);
    }),
    zoneValues: <Object?, Object?>{#probe2_secret: zoneSecret},
  );
  managed.session.disposeAllMonitors();
  tracker.trackDisposed(zoneSecret);
  return managed.session;
}

void _overwriteAttachSpec(
  _HuntHost host,
  DisposalLeakTracker tracker,
  String prefix,
) {
  final p1 = _TrackedPayload('${prefix}_p1', bytes: 2048);
  final p2 = _TrackedPayload('${prefix}_p2', bytes: 2048);

  TemporalRegistry.attachSpec<
    _TrackedPayload,
    _TrackedPayload,
    _TrackedPayload,
    _TrackedPayload,
    _TrackedPayload
  >(
    host,
    spec: () => _HuntSpec.invariant('first', holds: (s) => s.state != null),
    name: '${prefix}_first',
    initialState: p1,
  );
  final m1 =
      TemporalRegistry.monitorOf<
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload
      >(host)!;

  tracker.markStep(1, '${prefix}_attach_first');
  tracker.trackCreated(m1, label: '${prefix}_m1');
  tracker.trackCreated(p1, label: '${prefix}_p1');

  TemporalRegistry.attachSpec<
    _TrackedPayload,
    _TrackedPayload,
    _TrackedPayload,
    _TrackedPayload,
    _TrackedPayload
  >(
    host,
    spec: () => _HuntSpec.invariant('second', holds: (s) => s.state != null),
    name: '${prefix}_second',
    initialState: p2,
  );

  tracker.markStep(2, '${prefix}_overwrite_second');
  tracker.trackDisposed(m1);
  tracker.trackDisposed(p1);
}

void _runOutsideZoneCleanCycle(DisposalLeakTracker tracker, int index) {
  final state1 = _TrackedPayload('p4a_s1_$index', bytes: 1024);
  final state2 = _TrackedPayload('p4a_s2_$index', bytes: 1024);
  final host = _HuntHost(tag: 'p4a_$index', captureSelfInSpec: true)
    ..initHost(state1);
  final monitor =
      TemporalRegistry.monitorOf<
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload
      >(host)!;

  tracker.markStep(index * 2 + 1, 'outside_create_$index');
  tracker.trackCreated(host, label: 'p4a_host_$index');
  tracker.trackCreated(monitor, label: 'p4a_monitor_$index');
  tracker.trackCreated(state1, label: 'p4a_s1_$index');
  tracker.trackCreated(state2, label: 'p4a_s2_$index');

  host.emitState(state2);
  tracker.markStep(index * 2 + 2, 'outside_dispose_$index');
  host.disposeHost();

  tracker.trackDisposed(host);
  tracker.trackDisposed(monitor);
  tracker.trackDisposed(state1);
  tracker.trackDisposed(state2);
}

WeakReference<_HuntMonitor> _allocateAbandonedHost({
  required DisposalLeakTracker tracker,
  required String tag,
  Duration? livenessWithin,
}) {
  final s1 = _TrackedPayload('${tag}_s1', bytes: 2048);
  final s2 = _TrackedPayload('${tag}_s2', bytes: 2048);
  final openEvt = _TrackedPayload('open_$tag', bytes: 2048);
  final host = _HuntHost(
    tag: tag,
    captureSelfInSpec: true,
    livenessWithin: livenessWithin,
  )..initHost(s1);
  final monitor =
      TemporalRegistry.monitorOf<
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload
      >(host)!;

  tracker.markStep(1, 'abandoned_$tag');
  tracker.trackCreated(host, label: '${tag}_host');
  tracker.trackCreated(monitor, label: '${tag}_monitor');
  tracker.trackCreated(s1, label: '${tag}_s1');
  tracker.trackCreated(s2, label: '${tag}_s2');
  tracker.trackCreated(openEvt, label: '${tag}_openEvt');

  host.emitState(s2, event: openEvt);

  tracker.trackDisposed(host);
  tracker.trackDisposed(monitor);
  tracker.trackDisposed(s1);
  tracker.trackDisposed(s2);
  tracker.trackDisposed(openEvt);

  return WeakReference<_HuntMonitor>(monitor);
}

void _cancelMonitorFromWeakRef(WeakReference<_HuntMonitor> ref) {
  ref.target?.disposeMonitor();
}

bool _isWeakAlive(WeakReference<Object> ref) => ref.target != null;

void _runLateHostInDisposedZone(
  Zone disposedZone,
  DisposalLeakTracker tracker,
) {
  disposedZone.run(() {
    final init = _TrackedPayload('p7_init', bytes: 2048);
    final openEvt = _TrackedPayload('open_p7', bytes: 2048);
    final host = _HuntHost(
      tag: 'p7_late',
      captureSelfInSpec: true,
      livenessWithin: const Duration(hours: 1),
    )..initHost(init);
    final monitor =
        TemporalRegistry.monitorOf<
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload
        >(host)!;

    tracker.markStep(1, 'late_attach_after_disposeAll');
    tracker.trackCreated(host, label: 'p7_host');
    tracker.trackCreated(monitor, label: 'p7_monitor');
    tracker.trackCreated(init, label: 'p7_init');
    tracker.trackCreated(openEvt, label: 'p7_openEvt');

    host.emitEvent(openEvt);

    tracker.trackDisposed(host);
    tracker.trackDisposed(monitor);
    tracker.trackDisposed(init);
    tracker.trackDisposed(openEvt);
  });
}

void _pumpLateEventAfterDisposeMonitor(DisposalLeakTracker tracker) {
  final init = _TrackedPayload('p7b_init', bytes: 2048);
  final openEvt = _TrackedPayload('open_p7b', bytes: 2048);
  final host = _HuntHost(
    tag: 'p7b_disposed',
    captureSelfInSpec: true,
    livenessWithin: const Duration(hours: 1),
  )..initHost(init);
  final monitor =
      TemporalRegistry.monitorOf<
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload,
        _TrackedPayload
      >(host)!;

  tracker.markStep(2, 'late_event_after_disposeMonitor');
  tracker.trackCreated(monitor, label: 'p7b_monitor');
  tracker.trackCreated(openEvt, label: 'p7b_openEvt');

  monitor.disposeMonitor();
  monitor.onEvent(openEvt);
  TemporalRegistry.detach(host);

  tracker.trackDisposed(monitor);
  tracker.trackDisposed(openEvt);
}

List<WeakReference<_HuntMonitor>> _exerciseTimerTeardownPaths(
  DisposalLeakTracker tracker,
) {
  final refs = <WeakReference<_HuntMonitor>>[];
  const longWithin = Duration(hours: 1);

  // (a) open -> resolve -> onDispose()
  {
    final init = _TrackedPayload('p5a_init');
    final open = _TrackedPayload('open_p5a');
    final resolve = _TrackedPayload('resolve_p5a');
    final host = _HuntHost(
      tag: 'p5a',
      livenessWithin: longWithin,
      allowDispose: false,
    )..initHost(init);
    final mon =
        TemporalRegistry.monitorOf<
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload
        >(host)!;
    refs.add(WeakReference<_HuntMonitor>(mon));
    tracker.markStep(1, 'p5a_resolve_then_dispose');
    tracker.trackCreated(mon, label: 'p5a_mon');
    tracker.trackCreated(open, label: 'p5a_open');
    host.emitEvent(open);
    host.emitEvent(resolve);
    host.disposeHost();
    tracker.trackDisposed(mon);
    tracker.trackDisposed(open);
  }

  // (b) open -> onDispose() with allowDispose: true
  {
    final init = _TrackedPayload('p5b_init');
    final open = _TrackedPayload('open_p5b');
    final host = _HuntHost(
      tag: 'p5b',
      livenessWithin: longWithin,
      allowDispose: true,
    )..initHost(init);
    final mon =
        TemporalRegistry.monitorOf<
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload
        >(host)!;
    refs.add(WeakReference<_HuntMonitor>(mon));
    tracker.markStep(2, 'p5b_allowDispose_true');
    tracker.trackCreated(mon, label: 'p5b_mon');
    tracker.trackCreated(open, label: 'p5b_open');
    host.emitEvent(open);
    host.disposeHost();
    tracker.trackDisposed(mon);
    tracker.trackDisposed(open);
  }

  // (c) open -> onDispose() with allowDispose: false (throws TemporalViolation)
  {
    final init = _TrackedPayload('p5c_init');
    final open = _TrackedPayload('open_p5c');
    final host = _HuntHost(
      tag: 'p5c',
      livenessWithin: longWithin,
      allowDispose: false,
    )..initHost(init);
    final mon =
        TemporalRegistry.monitorOf<
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload
        >(host)!;
    refs.add(WeakReference<_HuntMonitor>(mon));
    tracker.markStep(3, 'p5c_allowDispose_false');
    tracker.trackCreated(mon, label: 'p5c_mon');
    tracker.trackCreated(open, label: 'p5c_open');
    host.emitEvent(open);
    try {
      host.disposeHost();
    } on TemporalViolation {
      // Expected liveness failure at dispose boundary.
    }
    tracker.trackDisposed(mon);
    tracker.trackDisposed(open);
  }

  // (d) open -> TemporalRegistry.detach(host) without onDispose()
  {
    final init = _TrackedPayload('p5d_init');
    final open = _TrackedPayload('open_p5d');
    final host = _HuntHost(
      tag: 'p5d',
      livenessWithin: longWithin,
      allowDispose: false,
    )..initHost(init);
    final mon =
        TemporalRegistry.monitorOf<
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload,
          _TrackedPayload
        >(host)!;
    refs.add(WeakReference<_HuntMonitor>(mon));
    tracker.markStep(4, 'p5d_detach_without_onDispose');
    tracker.trackCreated(mon, label: 'p5d_mon');
    tracker.trackCreated(open, label: 'p5d_open');
    host.emitEvent(open);
    TemporalRegistry.detach(host);
    tracker.trackDisposed(mon);
    tracker.trackDisposed(open);
  }

  return refs;
}

void _pumpManyStepsAndTrackEvicted(
  _HuntMonitor monitor,
  DisposalLeakTracker tracker,
) {
  for (var i = 0; i < 40; i++) {
    final s = _TrackedPayload('s_$i', bytes: 512);
    final e = _TrackedPayload('e_$i', bytes: 512);
    final n = _TrackedPayload('n_$i', bytes: 512);
    final extE = _TrackedPayload('extE_$i', bytes: 512);
    final extN = _TrackedPayload('extN_$i', bytes: 512);
    final fail = _TrackedPayload('fail_$i', bytes: 512);

    monitor.onStateChange(s, event: e);
    monitor.onNotification(n);
    monitor.onExternalEvent(extE);
    monitor.onExternalNotification(extN);
    monitor.onFailure(fail);

    if (i < 30) {
      tracker.markStep(i + 1, 'step_$i');
      tracker.trackCreated(s, label: 'evicted_s_$i');
      tracker.trackCreated(e, label: 'evicted_e_$i');
      tracker.trackCreated(n, label: 'evicted_n_$i');
      tracker.trackCreated(extE, label: 'evicted_extE_$i');
      tracker.trackCreated(extN, label: 'evicted_extN_$i');
      tracker.trackCreated(fail, label: 'evicted_fail_$i');

      tracker.trackDisposed(s);
      tracker.trackDisposed(e);
      tracker.trackDisposed(n);
      tracker.trackDisposed(extE);
      tracker.trackDisposed(extN);
      tracker.trackDisposed(fail);
    }
  }
}

void main() {
  late bool savedEnabled;

  setUpAll(() {
    savedEnabled = TemporalRegistry.enabled;
  });

  tearDownAll(() {
    TemporalRegistry.enabled = savedEnabled;
  });

  group('temporal_prop_core memory leak regression suite', () {
    test('Probe 1: Long-lived TemporalTestZone releases disposed hosts, '
        'monitors, states, and trace snapshots immediately', () async {
      TemporalRegistry.enabled = false;
      final tracker = DisposalLeakTracker();
      await TemporalTestZone.runManaged<void>(() async {
        final session = TemporalTestZone.current!;
        try {
          for (var i = 0; i < 5; i++) {
            _runOneManagedHostCycle(tracker, i);
          }
          final report = await tracker.collectLeaks(
            autoConnectVmService: false,
            gcCycles: 3,
          );
          expect(report.createdCount, 20);
          expect(report.disposedCount, 20);
          expect(report.hasLeaks, isFalse, reason: report.formatSummary());
          expect(report.finalizedCount, 20);
          expect(session.monitors, hasLength(5));
        } finally {
          session.disposeAllMonitors();
          tracker.reset();
        }
      });

      // Shared monitor name folds into 1 archived summary -> 0 monitor growth.
      await memoryRetentionPropertyTest<_ZoneGrowthVm>(
        generator: TemporalGenerator<_ZoneGrowthVm>(
          name: 'ZoneSessionMonitorsBounded',
          create: (_, _) => _ZoneGrowthVm(),
          actions: [
            PbtAction.sync(
              'createAndDisposeHost',
              (vm) => vm.createAndDisposeHost(),
            ),
            PbtAction.sync('noop', (vm) => vm.noop()),
          ],
        ),
        measure: (_) => TemporalTestZone.current?.monitors.length ?? 0,
        metricName: 'session.monitors.length',
        unit: 'monitors',
        runs: 10,
        maxSteps: 6,
        warmupCycles: 1,
        measureCycles: 3,
        maxGrowth: 0,
        seed: 42,
      );
    });

    test('Probe 2: Holding TemporalZoneSession after disposeAllMonitors '
        'retains coverage without pinning Zone or payloads', () async {
      TemporalRegistry.enabled = false;
      final tracker = DisposalLeakTracker();
      final session = await _createAndDisposeSession(tracker);
      try {
        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.createdCount, 6);
        expect(report.disposedCount, 6);
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, 6);
        expect(session.monitors, hasLength(1));
        expect(session.coverageByMonitor(), isNotEmpty);
        expect(session.aggregateCoverage()['self_guard']?.evaluations, 4);
      } finally {
        tracker.reset();
      }
    });

    test(
      'Probe 3: TemporalRegistry.attachSpec overwrite releases replaced '
      'monitor and payload both outside and inside TemporalTestZone',
      () async {
        // 3a: Outside TemporalTestZone
        TemporalRegistry.enabled = true;
        final trackerOutside = DisposalLeakTracker();
        final hostOutside = _HuntHost(tag: 'p3_outside');
        try {
          _overwriteAttachSpec(hostOutside, trackerOutside, 'outside');
          final reportOutside = await trackerOutside.collectLeaks(
            autoConnectVmService: false,
            gcCycles: 3,
          );
          expect(
            reportOutside.hasLeaks,
            isFalse,
            reason: reportOutside.formatSummary(),
          );
          expect(reportOutside.finalizedCount, 2);
          expect(hostOutside.tag, 'p3_outside');
        } finally {
          TemporalRegistry.detach(hostOutside);
          trackerOutside.reset();
          TemporalRegistry.enabled = savedEnabled;
        }

        // 3b: Inside TemporalTestZone
        TemporalRegistry.enabled = false;
        final trackerInside = DisposalLeakTracker();
        final hostInside = _HuntHost(tag: 'p3_inside');
        await TemporalTestZone.runManaged<void>(() async {
          final session = TemporalTestZone.current!;
          try {
            _overwriteAttachSpec(hostInside, trackerInside, 'inside');
            final reportInside = await trackerInside.collectLeaks(
              autoConnectVmService: false,
              gcCycles: 3,
            );
            expect(
              reportInside.hasLeaks,
              isFalse,
              reason: reportInside.formatSummary(),
            );
            expect(reportInside.finalizedCount, 2);
            expect(hostInside.tag, 'p3_inside');
          } finally {
            TemporalRegistry.detach(hostInside);
            session.disposeAllMonitors();
            trackerInside.reset();
          }
        });
      },
    );

    test('Probe 4: TemporalRegistry outside TemporalTestZone collects '
        'clean and abandoned hosts without leaks', () async {
      TemporalRegistry.enabled = true;
      try {
        // 4a: Normal create/emit/dispose lifecycle outside zone
        final tracker4a = DisposalLeakTracker();
        for (var i = 0; i < 20; i++) {
          _runOutsideZoneCleanCycle(tracker4a, i);
        }
        final report4a = await tracker4a.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report4a.createdCount, 80);
        expect(report4a.hasLeaks, isFalse, reason: report4a.formatSummary());
        expect(report4a.finalizedCount, 80);
        tracker4a.reset();

        // 4b-1: Abandoned host (self-capturing spec, NO liveness timer)
        final tracker4bNoTimer = DisposalLeakTracker();
        final weakNoTimer = _allocateAbandonedHost(
          tracker: tracker4bNoTimer,
          tag: 'p4b_no_timer',
        );
        final report4bNoTimer = await tracker4bNoTimer.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(_isWeakAlive(weakNoTimer), isFalse);
        expect(
          report4bNoTimer.hasLeaks,
          isFalse,
          reason: report4bNoTimer.formatSummary(),
        );
        tracker4bNoTimer.reset();

        // 4b-2: Abandoned host WITH active 1h timer stays alive until timer is
        // cancelled, then releases cleanly once cancelled.
        final tracker4bWithTimer = DisposalLeakTracker();
        final weakWithTimer = _allocateAbandonedHost(
          tracker: tracker4bWithTimer,
          tag: 'p4b_with_timer',
          livenessWithin: const Duration(hours: 1),
        );
        try {
          final activeReport = await tracker4bWithTimer.collectLeaks(
            autoConnectVmService: false,
            gcCycles: 3,
          );
          expect(_isWeakAlive(weakWithTimer), isTrue);
          expect(activeReport.notGced, hasLength(5));

          _cancelMonitorFromWeakRef(weakWithTimer);
          await DisposalLeakTracker.forceGc(cycles: 3);
          expect(_isWeakAlive(weakWithTimer), isFalse);
        } finally {
          _cancelMonitorFromWeakRef(weakWithTimer);
          tracker4bWithTimer.reset();
        }
      } finally {
        TemporalRegistry.enabled = savedEnabled;
      }
    });

    test('Probe 5: Liveness within: Duration timers cancel cleanly across all '
        'teardown paths', () async {
      TemporalRegistry.enabled = true;
      final tracker = DisposalLeakTracker();
      final refs = _exerciseTimerTeardownPaths(tracker);
      try {
        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.createdCount, 8);
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, 8);
      } finally {
        for (final ref in refs) {
          ref.target?.disposeMonitor();
        }
        tracker.reset();
        TemporalRegistry.enabled = savedEnabled;
      }
    });

    test('Probe 6: Long-lived TemporalMonitor steady-state TraceRingBuffer + '
        'PastEvaluator releases evicted snapshots', () async {
      TemporalRegistry.enabled = false;
      final tracker = DisposalLeakTracker();
      final spec = _HuntSpec.all([
        _HuntSpec.always(
          'past_combo',
          (t) => t
              .once((s) => s.event?.id == 'e_0', label: 'saw_e0')
              .implies(
                t.historically(
                  (s) => s.state != null || s.stepIndex >= 0,
                  label: 'has_state',
                ),
              ),
        ),
        _HuntSpec.always(
          'prev_and_since',
          (t) => t
              .since(
                t.prop((s) => s.stepIndex >= 0, label: 'nonneg'),
                t.previously((s) => s.notification != null, label: 'notif'),
              )
              .or(t.literal(true)),
        ),
        _HuntSpec.transition(
          'transition_ok',
          (prev, next, _) => prev.id != next.id || prev.id.isNotEmpty,
        ),
        _HuntSpec.leadsTo(
          'leads_to_ok',
          trigger: (s) => s.event?.id == 'e_5',
          target: (s) => s.notification?.id == 'n_5',
        ),
        _HuntSpec.eventually(
          'eventually_ok',
          (s) => s.externalNotification?.id == 'extN_10',
        ),
      ], maxTraceHistory: 4);
      final monitor = spec.createMonitor(name: 'SteadyStateMonitor')
        ..onCreate(initialState: _TrackedPayload('init'));
      try {
        _pumpManyStepsAndTrackEvicted(monitor, tracker);
        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(monitor.currentStepIndex, 201);
        expect(report.createdCount, 180);
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, 180);
      } finally {
        monitor.disposeMonitor();
        tracker.reset();
      }
    });

    test('Probe 7: Late attach after disposeAllMonitors and late event after '
        'disposeMonitor schedule zero timers and release objects', () async {
      TemporalRegistry.enabled = false;
      final tracker = DisposalLeakTracker();
      late Zone capturedZone;
      final managed = await TemporalTestZone.runManaged<void>(() {
        capturedZone = Zone.current;
        _HuntMonitor(name: 'seed', properties: const []).onCreate();
      });
      final session = managed.session;
      session.disposeAllMonitors();

      try {
        _runLateHostInDisposedZone(capturedZone, tracker);
        final reportLateZone = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(reportLateZone.createdCount, 4);
        expect(
          reportLateZone.hasLeaks,
          isFalse,
          reason: reportLateZone.formatSummary(),
        );
        expect(reportLateZone.finalizedCount, 4);
        expect(session.monitors, hasLength(1));

        tracker.reset();
        TemporalRegistry.enabled = true;
        _pumpLateEventAfterDisposeMonitor(tracker);
        final reportLateEvent = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(reportLateEvent.createdCount, 2);
        expect(
          reportLateEvent.hasLeaks,
          isFalse,
          reason: reportLateEvent.formatSummary(),
        );
        expect(reportLateEvent.finalizedCount, 2);
      } finally {
        TemporalRegistry.enabled = savedEnabled;
        tracker.reset();
      }
    });
  });
}
