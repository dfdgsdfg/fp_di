import 'package:temporal_prop_core/contract.dart';
import 'package:test/test.dart';

typedef _OrderState = ({bool open, int pending});
typedef _OrderSpec = TemporalSpec<_OrderState, void, String, void, void>;

void main() {
  group('temporal_prop_core contract isolation', () {
    test(
      'TemporalSpec, TemporalSnapshot, and TraceRingBuffer work cleanly',
      () {
        final spec = _OrderSpec.all([
          _OrderSpec.invariant(
            'NonNegative',
            holds: (s) => s.state!.pending >= 0,
          ),
          _OrderSpec.always(
            'NoAddAfterClose',
            (t) => t
                .once((s) => s.event == 'Close')
                .implies(t.prop((s) => s.event != 'Add')),
          ),
        ]).prefixed('order.');

        expect(spec.propertyNames, {
          'order.NonNegative',
          'order.NoAddAfterClose',
        });
        expect(
          spec.properties
              .singleWhere((p) => p.name == 'order.NonNegative')
              .kindLabel,
          'Always',
        );

        final buffer =
            TraceRingBuffer<
              TemporalSnapshot<_OrderState, void, String, void, void>
            >(4);
        buffer.add(
          TemporalSnapshot<_OrderState, void, String, void, void>(
            stepIndex: 0,
            kind: TemporalStepKind.stateChange,
            state: (open: true, pending: 1),
            hasState: true,
            status: TemporalTransitionStatus.idle,
            event: 'Add',
          ),
        );
        expect(buffer.length, 1);

        final violation = TemporalViolation.fromSnapshots(
          monitorName: 'OrderMonitor',
          propertyName: 'order.NonNegative',
          propertyKind: 'Always',
          formulaDescription: 'pending >= 0',
          reason: 'pending dropped below zero',
          stepIndex: 1,
          trace: buffer.toList(),
        );
        expect(
          violation.toString(),
          contains('OrderMonitor :: order.NonNegative'),
        );
      },
    );
  });
}
