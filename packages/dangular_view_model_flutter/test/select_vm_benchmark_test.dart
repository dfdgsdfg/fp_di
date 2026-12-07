import 'package:dangular_view_model_flutter/dangular_view_model_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class _ScalingVm extends FakeViewModel<List<int>, int, int> {
  _ScalingVm() : super(initialState: List<int>.filled(100, 0));

  void updateTarget(int value) {
    final next = List<int>.of(state.value)..[99] = value;
    emitState(List<int>.unmodifiable(next));
  }
}

void main() {
  testWidgets('V-T-VR-QL-004: 100 selectors rebuild only the changed slice', (
    tester,
  ) async {
    final vm = _ScalingVm();
    addTearDown(vm.dispose);
    final builds = List<int>.filled(100, 0);
    final selected = List<int>.filled(100, -1);
    await tester.pumpWidget(
      ViewModelScope<_ScalingVm>.value(
        viewModel: vm,
        child: Column(
          children: [
            for (var index = 0; index < 100; index++)
              Builder(
                builder: (context) {
                  selected[index] = context.selectVm<_ScalingVm, int>(
                    (vm) => vm.state.value[index],
                  );
                  builds[index]++;
                  return const SizedBox.shrink();
                },
              ),
          ],
        ),
      ),
    );
    expect(builds, everyElement(1));
    final initialBuilds = List<int>.of(builds);
    for (var update = 1; update <= 50; update++) {
      vm.updateTarget(update);
      await tester.pump();
      expect(selected[99], update);
      expect(builds[99] - initialBuilds[99], update);
      for (var index = 0; index < 99; index++) {
        expect(
          builds[index] - initialBuilds[index],
          0,
          reason: 'Unrelated selector $index at update $update',
        );
      }
    }
    expect(builds[99] - initialBuilds[99], 50);
    await tester.pumpWidget(const SizedBox.shrink());
    final detachedBuilds = List<int>.of(builds);
    vm.updateTarget(51);
    vm.emitTransition(TransitionStatus.busy);
    vm.emitNotification(51);
    await tester.pump();
    expect(builds, detachedBuilds);
    expect(tester.takeException(), isNull);
  });
}
