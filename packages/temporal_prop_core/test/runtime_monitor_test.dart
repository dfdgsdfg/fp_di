import 'package:temporal_prop_core/temporal_prop_core.dart';
import 'package:test/test.dart';

typedef _Snap = TemporalSnapshot<int, String, String, String, String>;

void main() {
  group('Past-time LTL online evaluator & Runtime Monitor', () {
    test(
      'evaluates always, transition, once, historically, previously, since',
      () async {
        final violations = await TemporalTestZone.capture(() {
          final monitor = TemporalMonitor<int, String, String, String, String>(
            name: 'CounterVM',
            properties: [
              TemporalProperty.always(
                'nonNegative',
                prop<_Snap>(
                  (s) => !s.hasState || s.state! >= 0,
                  label: 's >= 0',
                ),
              ),
              TemporalProperty.transition(
                'monotonic',
                prop<_Snap>(
                  (s) => s.state! >= s.prevState!,
                  label: 'next >= prev',
                ),
              ),
              TemporalProperty.always(
                'incAfterInit',
                prop<_Snap>(
                  (s) => s.event == 'inc',
                  label: 'event==inc',
                ).implies(
                  once(
                    prop<_Snap>((s) => s.event == 'init', label: 'event==init'),
                  ),
                ),
              ),
              TemporalProperty.always(
                'historicallyValid',
                historically(
                  prop<_Snap>(
                    (s) => !s.hasState || s.state! <= 10,
                    label: 's <= 10',
                  ),
                ),
              ),
              TemporalProperty.always(
                'sinceActive',
                prop<_Snap>((s) => s.state == 2, label: 'state==2').implies(
                  since(
                    prop<_Snap>(
                      (s) => s.externalEvent != 'deactivated',
                      label: '!deactivated',
                    ),
                    prop<_Snap>(
                      (s) => s.externalEvent == 'activated',
                      label: 'activated',
                    ),
                  ),
                ),
              ),
            ],
          );

          monitor.onCreate(initialState: 0);
          monitor.onEvent('init');
          monitor.onExternalEvent('activated');
          monitor.onEvent('inc');
          monitor.onStateChange(1, event: 'inc');
          monitor.onEvent('inc');
          monitor.onStateChange(2, event: 'inc');
          monitor.onDispose();
        });

        expect(violations, isEmpty);
      },
    );

    test(
      'nested past operators stay updated even when implication antecedent is '
      'false',
      () async {
        // Previously, short-circuiting `false => once(P)` could skip
        // updating `once(P)`.
        final violations = await TemporalTestZone.capture(() {
          final monitor = TemporalMonitor<int, String, String, String, String>(
            name: 'ShortCircuitTest',
            properties: [
              TemporalProperty.always(
                'mustHaveSeenStart',
                prop<_Snap>(
                  (s) => s.event == 'finish',
                  label: 'finish',
                ).implies(
                  once(prop<_Snap>((s) => s.event == 'start', label: 'start')),
                ),
              ),
            ],
          );

          monitor.onCreate(initialState: 0);
          monitor.onEvent('start'); // antecedent ('finish') is false here!
          monitor.onEvent(
            'finish',
          ); // antecedent is true; once('start') MUST be true
          monitor.onDispose();
        });

        expect(violations, isEmpty);
      },
    );

    test(
      'catches safety & past-time violations with formatted counterexample',
      () async {
        final violations = await TemporalTestZone.capture(() {
          final monitor = TemporalMonitor<int, String, String, String, String>(
            name: 'AuthVM',
            properties: [
              TemporalProperty.always(
                'paidRequiresVerified',
                prop<_Snap>((s) => s.event == 'pay', label: 'pay').implies(
                  once(
                    prop<_Snap>((s) => s.event == 'verify', label: 'verify'),
                  ),
                ),
              ),
            ],
          );

          monitor.onCreate(initialState: 0);
          monitor.onEvent('pay'); // violated! never verified
          monitor.onDispose();
        });

        expect(violations, hasLength(1));
        expect(violations.first.propertyName, 'paidRequiresVerified');
        expect(violations.first.message.toString(), contains('AuthVM'));
        expect(violations.first.message.toString(), contains('violated here'));
      },
    );

    test('evaluates previously() accurately', () async {
      final violations = await TemporalTestZone.capture(() {
        final monitor = TemporalMonitor<int, String, String, String, String>(
          name: 'PrevTest',
          properties: [
            TemporalProperty.always(
              'commitImmediatelyAfterPrepare',
              prop<_Snap>((s) => s.event == 'commit', label: 'commit').implies(
                previously(
                  prop<_Snap>((s) => s.event == 'prepare', label: 'prepare'),
                ),
              ),
            ),
          ],
        );

        monitor.onCreate(initialState: 0);
        monitor.onEvent('prepare');
        monitor.onEvent('commit'); // ok: immediately preceded by prepare
        monitor.onEvent('other');
        monitor.onEvent('commit'); // violated: preceded by other
      });

      expect(violations, hasLength(1));
      expect(violations.first.propertyName, 'commitImmediatelyAfterPrepare');
    });
  });

  group('Liveness (LeadsTo & Eventually) at runtime', () {
    test('detects withinSteps violation for LeadsTo', () async {
      final violations = await TemporalTestZone.capture(() {
        final monitor = TemporalMonitor<int, String, String, String, String>(
          name: 'StepsVM',
          properties: [
            TemporalProperty.leadsTo(
              'busyResolvesFast',
              prop<_Snap>((s) => s.status.isBusy, label: 'busy'),
              prop<_Snap>((s) => s.status.isIdle, label: 'idle'),
              withinSteps: 2,
            ),
          ],
        );

        monitor.onCreate(initialState: 0);
        monitor.onTransitionStatus(TemporalTransitionStatus.busy); // step 1
        monitor.onEvent('tick1'); // step 2 (elapsed 1)
        monitor.onEvent('tick2'); // step 3 (elapsed 2)
        monitor.onEvent('tick3'); // step 4 (elapsed 3 > 2 -> violation!)
      });

      expect(violations, hasLength(1));
      expect(violations.first.propertyName, 'busyResolvesFast');
      expect(violations.first.reason, contains('withinSteps=2'));
    });

    test(
      'distinguishes allowDispose=true (Weak) vs allowDispose=false (Strong)',
      () async {
        final violations = await TemporalTestZone.capture(() {
          final monitor = TemporalMonitor<int, String, String, String, String>(
            name: 'DisposeLivenessVM',
            properties: [
              TemporalProperty.leadsTo(
                'weakBusy',
                prop<_Snap>((s) => s.status.isBusy, label: 'busy'),
                prop<_Snap>((s) => s.status.isIdle, label: 'idle'),
                allowDispose: true,
              ),
              TemporalProperty.leadsTo(
                'strongResourceRelease',
                prop<_Snap>((s) => s.event == 'acquire', label: 'acquire'),
                prop<_Snap>((s) => s.event == 'release', label: 'release'),
                allowDispose: false,
              ),
            ],
          );

          monitor.onCreate(initialState: 0);
          monitor.onTransitionStatus(TemporalTransitionStatus.busy);
          monitor.onEvent('acquire');
          monitor.onDispose();
        });

        expect(violations, hasLength(1));
        expect(violations.first.propertyName, 'strongResourceRelease');
      },
    );

    test('detects Zone-aware within Duration timeout', () async {
      final violations = await TemporalTestZone.capture(() async {
        final monitor = TemporalMonitor<int, String, String, String, String>(
          name: 'TimeoutVM',
          properties: [
            TemporalProperty.leadsTo(
              'busyWithin20ms',
              prop<_Snap>((s) => s.status.isBusy, label: 'busy'),
              prop<_Snap>((s) => s.status.isIdle, label: 'idle'),
              within: const Duration(milliseconds: 20),
            ),
          ],
        );

        monitor.onCreate(initialState: 0);
        monitor.onTransitionStatus(TemporalTransitionStatus.busy);
        await Future<void>.delayed(const Duration(milliseconds: 45));
      });

      expect(violations, hasLength(1));
      expect(violations.first.propertyName, 'busyWithin20ms');
      expect(violations.first.reason, contains('within=20ms'));
    });

    test(
      'TemporalRegistry attaches via Expando when enabled in debug mode',
      () {
        TemporalRegistry.enabled = true;
        addTearDown(() => TemporalRegistry.enabled = false);
        final host = Object();
        TemporalRegistry.attach<int, String, String, String, String>(
          host,
          build: () => TemporalMonitor(
            name: 'ExpandoHost',
            properties: [
              TemporalProperty.always(
                'positive',
                prop<_Snap>((s) => !s.hasState || s.state! > 0, label: 's > 0'),
              ),
            ],
          ),
        );

        expect(
          TemporalRegistry.monitorOf<int, String, String, String, String>(host),
          isNotNull,
        );

        TemporalRegistry.record<int, String, String, String, String>(
          host,
          (m) => m.onCreate(initialState: 1),
        );

        expect(
          () => TemporalRegistry.record<int, String, String, String, String>(
            host,
            (m) => m.onStateChange(-1),
          ),
          throwsA(isA<TemporalViolation>()),
        );

        TemporalRegistry.detach(host);
        expect(
          TemporalRegistry.monitorOf<int, String, String, String, String>(host),
          isNull,
        );
      },
    );

    test('TemporalRegistry.enabled defaults to false outside TemporalTestZone '
        'and auto-enables inside TemporalTestZone', () async {
      expect(TemporalRegistry.enabled, isFalse);

      var buildCalls = 0;
      var specCalls = 0;
      final host = Object();
      TemporalRegistry.attach<int, String, String, String, String>(
        host,
        build: () {
          buildCalls++;
          return TemporalMonitor(name: 'SkippedBuild', properties: const []);
        },
      );
      TemporalRegistry.attachSpec<int, String, String, String, String>(
        host,
        spec: () {
          specCalls++;
          return TemporalSpec.invariant('positive', holds: (s) => s.state! > 0);
        },
      );
      TemporalRegistry.record<int, String, String, String, String>(
        host,
        (m) => m.onStateChange(-1),
      );

      final vm = _OptOutVM();
      vm.emitInvalid();
      vm.dispose();

      expect(buildCalls, 0);
      expect(specCalls, 0);
      expect(vm.specReads, 0);
      expect(
        TemporalRegistry.monitorOf<int, String, String, String, String>(host),
        isNull,
      );

      // Inside TemporalTestZone, monitoring activates automatically even when
      // TemporalRegistry.enabled was left at its false default.
      final captured = await TemporalTestZone.capture(() {
        expect(TemporalRegistry.enabled, isTrue);
        final zoneVm = _OptOutVM();
        expect(zoneVm.specReads, 1);
        zoneVm.emitInvalid();
        zoneVm.dispose();
      });
      expect(captured, hasLength(2));
      expect(captured.every((v) => v.propertyName == 'positive'), isTrue);
      expect(TemporalRegistry.enabled, isFalse);

      // Explicit opt-in outside TemporalTestZone attaches and detaches cleanly.
      addTearDown(() => TemporalRegistry.enabled = false);
      TemporalRegistry.enabled = true;
      expect(TemporalRegistry.enabled, isTrue);
      final attachedHost = Object();
      TemporalRegistry.attachSpec<int, String, String, String, String>(
        attachedHost,
        spec: () => TemporalSpec.invariant(
          'positive',
          holds: (s) => !s.hasState || s.state! > 0,
        ),
        initialState: 1,
      );
      expect(
        TemporalRegistry.monitorOf<int, String, String, String, String>(
          attachedHost,
        ),
        isNotNull,
      );
      TemporalRegistry.enabled = false;
      TemporalRegistry.detach(attachedHost);
      TemporalRegistry.enabled = true;
      expect(
        TemporalRegistry.monitorOf<int, String, String, String, String>(
          attachedHost,
        ),
        isNull,
      );
    });

    test(
      'createMonitor preserves 5-type reification on statically widened spec',
      () {
        final typedSpec = TemporalSpec<int, dynamic, String, int, bool>.all([
          TemporalSpec<int, dynamic, String, int, bool>.invariant(
            'positiveExtEvent',
            holds: (s) => s.externalEvent == null || s.externalEvent! > 0,
          ),
        ]);
        final TemporalSpec<int, dynamic, String, dynamic, dynamic> widened =
            typedSpec;
        final monitor = widened.createMonitor(name: 'WidenedMonitor');
        expect(
          monitor,
          isA<TemporalMonitor<int, dynamic, String, int, bool>>(),
        );
        monitor.onCreate(initialState: 1);
        (monitor as TemporalMonitor<int, dynamic, String, int, bool>)
            .onExternalEvent(42);
        monitor.onDispose();
      },
    );
  });
}

final class _OptOutVM with TemporalHostMixin<int, void, String, void, void> {
  int specReads = 0;

  _OptOutVM() {
    initTemporalMonitor(initialState: 1);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec {
    specReads++;
    return TemporalSpec.invariant(
      'positive',
      holds: (s) => !s.hasState || s.state! > 0,
    );
  }

  void emitInvalid() => recordTemporal((m) => m.onStateChange(-1));

  void dispose() => disposeTemporalMonitor();
}
