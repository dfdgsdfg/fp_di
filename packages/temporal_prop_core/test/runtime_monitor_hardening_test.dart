import 'dart:async';

import 'package:temporal_prop_core/temporal_prop_core.dart';
import 'package:test/test.dart';

typedef _Snap = TemporalSnapshot<int, String, String, String, String>;

final class _DisposalHost
    with TemporalHostMixin<int, String, String, String, String> {
  @override
  TemporalSpec<int, String, String, String, String> get temporalSpec =>
      TemporalSpec(
        properties: [
          TemporalProperty.eventually('open', prop<_Snap>((s) => false)),
        ],
      );
}

void main() {
  group('Runtime monitor & zone hardening', () {
    for (final leads in [false, true]) {
      for (final elapsed in [1, 2]) {
        test('withinSteps checks expiration before late target resolution '
            '(leads=$leads elapsed=$elapsed)', () async {
          final violations = await TemporalTestZone.capture(() {
            final target = prop<_Snap>((s) => s.event == 'ready');
            final m = TemporalMonitor<int, String, String, String, String>(
              name: 'bounds',
              properties: [
                if (leads)
                  TemporalProperty.leadsTo(
                    'p',
                    prop<_Snap>((s) => true),
                    target,
                    withinSteps: 1,
                  )
                else
                  TemporalProperty.eventually('p', target, withinSteps: 1),
              ],
            );
            m.onCreate(initialState: 0);
            if (elapsed == 2) m.onEvent('tick');
            m.onEvent('ready');
          });
          expect(violations, hasLength(elapsed == 1 ? 0 : 1));
        });
      }
    }

    test(
      'transition past-time history advances on non-transition steps',
      () async {
        final violations = await TemporalTestZone.capture(() {
          TemporalMonitor<int, String, String, String, String>(
              name: 'history',
              properties: [
                TemporalProperty.transition(
                  'seen',
                  once(prop<_Snap>((s) => s.event == 'e')),
                ),
              ],
            )
            ..onCreate(initialState: 0)
            ..onEvent('e')
            ..onStateChange(1);
        });
        expect(violations, isEmpty);
      },
    );

    test(
      'weak disposal (allowDispose=true) cancels before step bound',
      () async {
        final violations = await TemporalTestZone.capture(() {
          TemporalMonitor<int, String, String, String, String>(
              name: 'weak',
              properties: [
                TemporalProperty.eventually(
                  'p',
                  prop<_Snap>((s) => false),
                  withinSteps: 0,
                  allowDispose: true,
                ),
              ],
            )
            ..onCreate()
            ..onDispose();
        });
        expect(violations, isEmpty);
      },
    );

    for (final safety in [false, true]) {
      test(
        'throwing onDispose cancels all remaining timers (safety=$safety)',
        () {
          final timers = <Timer>[];
          runZoned(
            () {
              final m = TemporalMonitor<int, String, String, String, String>(
                name: 'cleanup',
                properties: [
                  if (safety)
                    TemporalProperty.always(
                      'safe',
                      prop<_Snap>((s) => !s.disposed),
                    ),
                  for (final name in ['first', 'second'])
                    TemporalProperty.eventually(
                      name,
                      prop<_Snap>((s) => false),
                      within: const Duration(days: 1),
                    ),
                ],
              )..onCreate();
              expect(timers.where((t) => t.isActive), hasLength(2));
              try {
                expect(m.onDispose, throwsA(isA<TemporalViolation>()));
                expect(timers.every((t) => !t.isActive), isTrue);
              } finally {
                m.disposeMonitor();
              }
            },
            zoneSpecification: ZoneSpecification(
              createTimer: (self, parent, zone, duration, callback) {
                final timer = parent.createTimer(zone, duration, callback);
                timers.add(timer);
                return timer;
              },
            ),
          );
        },
      );
    }

    test('disposeTemporalMonitor detaches host even when onDispose throws', () {
      TemporalRegistry.enabled = true;
      addTearDown(() => TemporalRegistry.enabled = false);
      final host = _DisposalHost()..initTemporalMonitor();
      try {
        expect(host.disposeTemporalMonitor, throwsA(isA<TemporalViolation>()));
        expect(
          TemporalRegistry.monitorOf<int, String, String, String, String>(host),
          isNull,
        );
      } finally {
        TemporalRegistry.detach(host);
      }
    });

    test('runManaged session retains owning zone for quiescence and cleans '
        'timers on throw', () async {
      final managed = await TemporalTestZone.runManaged<void>(() {
        TemporalMonitor<int, String, String, String, String>(
          name: 'quiescence',
          properties: [
            TemporalProperty.eventually('open', prop<_Snap>((s) => false)),
          ],
        ).onCreate();
      });
      managed.session.checkAllQuiescence();
      expect(managed.session.violations, hasLength(1));
      managed.session.disposeAllMonitors();

      final timers = <Timer>[];
      await runZoned(
        () async {
          await expectLater(
            TemporalTestZone.runManaged<void>(() {
              TemporalMonitor<int, String, String, String, String>(
                name: 'boom',
                properties: [
                  TemporalProperty.eventually(
                    'open',
                    prop<_Snap>((s) => false),
                    within: const Duration(days: 1),
                  ),
                ],
              ).onCreate();
              throw StateError('body');
            }),
            throwsStateError,
          );
          expect(timers.every((t) => !t.isActive), isTrue);
          expect(TemporalTestZone.current, isNull);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
    });

    test('unregisterMonitor archives coverage without unbounded monitor growth '
        'while keeping triggered vs vacuous signatures distinct', () async {
      final managed = await TemporalTestZone.runManaged<void>(() {
        final spec = TemporalSpec<int, void, void, void, void>.invariant(
          'non_negative',
          when: (s) => (s.state ?? 0) > 0,
          holds: (s) => (s.state ?? 0) >= 0,
        );

        // Three triggered monitors sharing the same name fold into 1 archive.
        for (var i = 0; i < 3; i++) {
          final m = spec.createMonitor(name: 'SharedVm')
            ..onCreate(initialState: 1)
            ..onStateChange(2)
            ..onDispose();
          expect(m.trace, hasLength(3));
        }

        // One vacuous monitor sharing the same name stays distinct so vacuity
        // detection still catches the untriggered instance.
        (spec.createMonitor(name: 'SharedVm')
              ..onCreate(initialState: 0)
              ..onDispose())
            .disposeMonitor();
      });

      final session = managed.session;
      expect(session.monitors, hasLength(2));

      final byMonitor = session.coverageByMonitor();
      expect(byMonitor, hasLength(2));
      final triggeredFlags = [
        for (final covMap in byMonitor.values)
          covMap['non_negative']!.wasTriggered,
      ]..sort((a, b) => a == b ? 0 : (a ? 1 : -1));
      expect(triggeredFlags, [false, true]);

      final agg = session.aggregateCoverage()['non_negative']!;
      expect(agg.evaluations, 11);
      expect(agg.triggers, 9);
      expect(agg.violations, 0);
    });

    test('double disposeMonitor and disposeAllMonitors stay idempotent without '
        'double-counting coverage', () async {
      final managed = await TemporalTestZone.runManaged<void>(() {
        final m =
            TemporalMonitor<int, void, void, void, void>(
                name: 'IdempotentVm',
                properties: [
                  TemporalProperty.always(
                    'ok',
                    prop<TemporalSnapshot<int, void, void, void, void>>(
                      (s) => (s.state ?? 0) >= 0,
                    ),
                  ),
                ],
              )
              ..onCreate(initialState: 1)
              ..onStateChange(2);
        m.disposeMonitor();
        m.disposeMonitor();
      });

      final session = managed.session;
      session.disposeAllMonitors();
      expect(session.monitors, hasLength(1));
      final agg = session.aggregateCoverage()['ok']!;
      expect(agg.evaluations, 2);
      expect(agg.triggers, 2);
    });

    test('registerMonitor after disposeAllMonitors immediately disposes late '
        'monitor and prevents new liveness timers', () async {
      late Zone capturedZone;
      final managed = await TemporalTestZone.runManaged<void>(() {
        capturedZone = Zone.current;
        TemporalMonitor<int, void, String, void, void>(
          name: 'initial',
          properties: const [],
        ).onCreate(initialState: 0);
      });

      final session = managed.session;
      session.disposeAllMonitors();
      expect(session.monitors, hasLength(1));

      final timers = <Timer>[];
      runZoned(
        () {
          capturedZone.run(() {
            final lateMonitor =
                TemporalMonitor<int, void, String, void, void>(
                    name: 'late_after_dispose',
                    properties: [
                      TemporalProperty.leadsTo(
                        'open_to_done',
                        prop<TemporalSnapshot<int, void, String, void, void>>(
                          (s) => s.event == 'open',
                        ),
                        prop<TemporalSnapshot<int, void, String, void, void>>(
                          (s) => s.event == 'done',
                        ),
                        within: const Duration(hours: 1),
                      ),
                    ],
                  )
                  ..onCreate(initialState: 0)
                  ..onEvent('open');
            expect(lateMonitor.currentStepIndex, 2);
          });
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );

      expect(timers, isEmpty);
      expect(session.monitors, hasLength(1));
      expect(
        session.monitors.every((m) => m.name != 'late_after_dispose'),
        isTrue,
      );
    });

    test('onEvent and onStateChange after disposeMonitor do not schedule new '
        'liveness timers', () {
      final timers = <Timer>[];
      runZoned(
        () {
          final monitor =
              TemporalMonitor<int, void, String, void, void>(
                  name: 'disposed_no_timer',
                  properties: [
                    TemporalProperty.leadsTo(
                      'open_to_done',
                      prop<TemporalSnapshot<int, void, String, void, void>>(
                        (s) => s.event == 'open',
                      ),
                      prop<TemporalSnapshot<int, void, String, void, void>>(
                        (s) => s.event == 'done',
                      ),
                      within: const Duration(hours: 1),
                    ),
                  ],
                )
                ..onCreate(initialState: 0)
                ..disposeMonitor();

          monitor.onStateChange(1, event: 'open');
          expect(timers, isEmpty);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
    });
  });
}
