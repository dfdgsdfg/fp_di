import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

const String _profile = String.fromEnvironment(
  'HUNT_PROFILE',
  defaultValue: 'shallow',
);

final class _HuntHost with TemporalHostMixin<int, void, String, void, void> {
  final TemporalNavigatorObserver observer = TemporalNavigatorObserver();
  int count = 0;

  _HuntHost() {
    initTemporalMonitor(initialState: count);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      FlutterTemporalSpecs.standard<int, void, String, void, void>() +
      TemporalSpec<int, void, String, void, void>.invariant(
        'ReachedHighCount',
        when: (s) => (s.state ?? 0) >= 3,
        holds: (s) => (s.state ?? 0) >= 3,
      );

  void bump() {
    count++;
    recordTemporal((m) => m.onStateChange(count, event: 'Bump'));
  }

  void dispose() => disposeTemporalMonitor();
}

void main() {
  testWidgets('flutter hunt fixture', (tester) async {
    final actions = <WidgetPbtAction<_HuntHost>>[
      WidgetPbtAction<_HuntHost>.guided(
        name: 'Bump',
        run: (h, ctx) async {
          h.bump();
          if (_profile == 'deep') {
            ctx.classify('deep_profile');
            TemporalWidgetScope.schedulePostFrame(
              tester.element(find.text('HuntPage')),
              () {},
            );
          }
          await tester.pump();
        },
      ),
    ];

    final result = await runWidgetPropertyTest<_HuntHost>(
      name: 'FlutterCounterHunt($_profile)',
      setup: (_, _) async {
        final h = _HuntHost();
        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [h.observer],
            home: TemporalWidgetScope<int, void, String, void, void>(
              host: h,
              navigatorObserver: h.observer,
              disposeHostMonitorOnUnmount: true,
              builder: (_) => const Text('HuntPage'),
            ),
          ),
        );
        return h;
      },
      pump: ([d]) => tester.pump(d),
      teardown: (h) async {
        h.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      },
      actions: actions,
      runs: _profile == 'deep' ? 5 : 2,
      maxSteps: _profile == 'deep' ? 5 : 2,
      seed: 2026,
    );

    // Emit delimited JSON report so `temporal_hunt run --flutter` extracts it.
    print(result.formatHuntOutput());
    expect(result.passed, isTrue);
  });
}
