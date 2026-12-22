import 'package:dangular/dangular.dart' as dangular;
import 'package:dangular/temporal.dart' as dangular_temporal;
import 'package:dangular/testing.dart' as dangular_testing;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class _CounterEvent {
  const _CounterEvent();
}

final class _IncCmd extends dangular.ViewCommand<int, String, _CounterEvent> {
  @override
  Type get eventType => _CounterEvent;

  @override
  void execute(
    dangular.ViewCommandContext<int, String, _CounterEvent> context,
  ) {
    context.emit(context.currentState + 1);
  }
}

final class _UmbrellaVm
    extends dangular.CommandViewModel<int, String, _CounterEvent>
    implements
        dangular_temporal.ViewModelTemporalSpecifiable<
          int,
          String,
          _CounterEvent,
          dynamic,
          dynamic
        > {
  _UmbrellaVm() : super(initialState: 0) {
    on(_IncCmd());
  }

  @override
  dangular_temporal.TemporalSpec<int, String, _CounterEvent, dynamic, dynamic>
  get temporalSpec => dangular_temporal.TemporalSpec.invariant(
    'non-negative',
    holds: (s) => !s.hasState || s.state! >= 0,
  );
}

void main() {
  testWidgets(
    'runtime barrel exports full-stack runtime APIs and testing barrel '
    'exports verifiers and matchers',
    (tester) async {
      final path = dangular.PatternPath.root / 'items';
      expect(path.toCanonical().segments, ['items']);

      final vmKey = dangular.TypedIdentityKey<_UmbrellaVm>.named('vm');
      final scope = dangular.Scope(
        module: dangular.Module(
          components: [
            dangular.viewModelComponent<_UmbrellaVm>(
              key: vmKey,
              dependency: dangular.Dependency(create: _UmbrellaVm.new),
            ),
          ],
        ),
      );
      await scope.initialize();

      final verifier =
          dangular_testing.StateMachineVerifier.direct<
            _UmbrellaVm,
            int,
            String,
            _CounterEvent,
            dynamic,
            dynamic
          >(
            config: dangular_testing.DirectFiniteModelConfig(
              create: _UmbrellaVm.new,
              probes: [
                dangular_testing.EventProbe.finite(
                  name: 'inc',
                  values: const [_CounterEvent()],
                  guard: (vm) => vm.state.value < 2,
                ),
              ],
            ),
          );
      expect(verifier.checkModel().passed, isTrue);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: dangular.ScopeProvider.fixed(
            scope: scope,
            child: dangular.DiViewModelScope<_UmbrellaVm>(
              key: vmKey,
              child: Builder(
                builder: (context) =>
                    Text('${context.vmOf<_UmbrellaVm>().state.value}'),
              ),
            ),
          ),
        ),
      );
      expect(find.text('0'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await scope.dispose();
    },
  );
}
