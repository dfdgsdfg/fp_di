import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';

final class _CartTotalHost implements SignalTemporalSpecifiable<int> {
  final BatchValueNotifier<int> _total = BatchValueNotifier<int>(0);
  SignalValueListenable<int> get total => _total.readOnly;
  set total(int next) => _total.value = next;
  void dispose() => _total.dispose();

  @override
  SignalTemporalSpec<int> get temporalSpec =>
      SignalTemporalSpecs.invariant<int>(
        'nonNegativeTotal',
        holds: (v) => v >= 0,
      );
}

void main() {
  group('V-T-SG-TMP-004 fp_listenable temporal contracts & observer', () {
    test(
      'ListenableTemporalObserver captures ListenableBatch.run and attachHost',
      () async {
        final a = BatchValueNotifier<int>(1);
        final b = BatchValueNotifier<int>(1);
        final sum = (a, b).zip.mapN((x, y) => x + y);
        final spec = SignalTemporalSpecs.invariant<int>(
          'evenSum',
          holds: (v) => v.isEven,
        );

        final violations = await TemporalTestZone.capture(() {
          final obs = ListenableTemporalObserver.attach<int>(sum, spec: spec);
          ListenableBatch.run(() {
            a.value = 2;
            b.value = 3;
            b.value = 4;
          });
          expect(obs.monitor.trace.length, 2);

          ListenableBatch.run(() {
            a.value = 3;
          });
          obs.dispose();
          expect(a.hasListeners, isFalse);
          expect(b.hasListeners, isFalse);
        });

        expect(violations.single.propertyName, 'evenSum');

        final host = _CartTotalHost();
        final hostViolations = await TemporalTestZone.capture(() {
          final obs = ListenableTemporalObserver.attachHost<int>(
            host,
            host.total,
          )!;
          host.total = 10;
          host.total = -1;
          host.total = 0;
          host.dispose();
          obs.recordDispose();
          obs.dispose();
        });
        expect(hostViolations.single.propertyName, 'nonNegativeTotal');
      },
    );

    test('plain ValueNotifier surfaces violations via TemporalTestZone '
        '(zero FlutterError) and onTemporalViolation', () async {
      final plain = ValueNotifier<int>(1);
      final spec = SignalTemporalSpecs.invariant<int>(
        'stayPositive',
        holds: (v) => v > 0,
      );

      final previousOnError = FlutterError.onError;
      final flutterErrors = <FlutterErrorDetails>[];
      FlutterError.onError = flutterErrors.add;
      try {
        final captured = await TemporalTestZone.capture(() {
          final obs = ListenableTemporalObserver.attach<int>(plain, spec: spec);
          plain.value = 2;
          plain.value = 0;
          obs.dispose();
        });
        expect(captured.single.propertyName, 'stayPositive');
        expect(flutterErrors, isEmpty);

        TemporalViolation? routed;
        final obs2 = ListenableTemporalObserver.attach<int>(
          plain,
          spec: SignalTemporalSpecs.invariant<int>(
            'mustBePositiveNow',
            holds: (v) => v >= 0,
          ),
          onTemporalViolation: (v, _) => routed = v,
        );
        plain.value = -5;
        expect(routed?.propertyName, 'mustBePositiveNow');
        expect(flutterErrors, isEmpty);
        obs2.dispose();
      } finally {
        FlutterError.onError = previousOnError;
      }

      plain.dispose();
    });

    testWidgets('observes ValueListenableSelector updates during testWidgets '
        'and cleans up listeners on dispose', (WidgetTester tester) async {
      final count = BatchValueNotifier<int>(0);
      final violations = await TemporalTestZone.capture(() async {
        final obs = ListenableTemporalObserver.attach<int>(
          count.readOnly,
          spec: SignalTemporalSpecs.leadsTo<int>(
            'oneLeadsToTwo',
            trigger: (v) => v == 1,
            target: (v) => v == 2,
            withinSteps: 2,
          ),
        );

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ValueListenableSelector<int, int>(
              valueListenable: count.readOnly,
              selector: (v) => v,
              builder: (_, value, _) => Text('$value'),
            ),
          ),
        );
        expect(find.text('0'), findsOneWidget);

        count.value = 1;
        await tester.pump();
        expect(find.text('1'), findsOneWidget);

        count.value = 2;
        await tester.pump();
        expect(find.text('2'), findsOneWidget);

        obs.checkQuiescence();
        obs.recordDispose();
        obs.dispose();
      });

      expect(violations, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(count.hasListeners, isFalse);
      count.dispose();
    });
  });
}
