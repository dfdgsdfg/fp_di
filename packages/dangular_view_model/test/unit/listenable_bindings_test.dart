import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _countToken = StateSelector<(int, String)?, int>(
  (s) => s.map((v) => v?.$1 ?? 0),
);

final _busyToken = StateSelector<TransitionStatus, bool>(
  (s) => s.map((status) => status.isBusy),
);

final class _CountingVm extends FakeViewModel<(int, String), String, String> {
  _CountingVm({super.selectorOverrides}) : super(initialState: (0, 'a'));

  late final counter = MutableSignal<int>(0);

  @override
  Future<void> dispose() {
    counter.dispose();
    return super.dispose();
  }
}

void main() {
  testWidgets(
    'V-T-VM-CORE-004: listenable, derived, ValueListenableSelector, cleanup',
    (tester) async {
      final vm = _CountingVm();
      var stateBuilds = 0;
      var derivedBuilds = 0;
      var selectorBuilds = 0;
      var customBuilds = 0;
      var busyBuilds = 0;

      final derived = vm.state.selectListenable(_countToken);
      final busy = vm.transition.selectSeededListenable(_busyToken);

      await tester.pumpWidget(
        Column(
          children: [
            ValueListenableBuilder<(int, String)?>(
              valueListenable: vm.state.listenable,
              builder: (_, value, _) {
                stateBuilds++;
                return Text('$value', textDirection: TextDirection.ltr);
              },
            ),
            ValueListenableBuilder<int>(
              valueListenable: derived,
              builder: (_, count, _) {
                derivedBuilds++;
                return Text('$count', textDirection: TextDirection.ltr);
              },
            ),
            ValueListenableSelector<(int, String)?, int>(
              valueListenable: vm.state.listenable,
              selector: (value) => value?.$1 ?? 0,
              builder: (_, count, _) {
                selectorBuilds++;
                return Text('$count', textDirection: TextDirection.ltr);
              },
            ),
            ValueListenableSelector<(int, String)?, int>(
              valueListenable: vm.state.listenable,
              selector: (value) => value?.$1 ?? 0,
              equals: (a, b) => a ~/ 10 == b ~/ 10,
              builder: (_, count, _) {
                customBuilds++;
                return Text('$count', textDirection: TextDirection.ltr);
              },
            ),
            ValueListenableBuilder<bool>(
              valueListenable: busy,
              builder: (_, isBusy, _) {
                busyBuilds++;
                return Text('$isBusy', textDirection: TextDirection.ltr);
              },
            ),
          ],
        ),
      );

      expect(
        (stateBuilds, derivedBuilds, selectorBuilds, customBuilds),
        (1, 1, 1, 1),
      );
      expect(busyBuilds, 1);

      // Unselected field mutation rebuilds only state listener, 0 selector/derived.
      vm.emitState((0, 'b'));
      await tester.pump();
      expect(
        (stateBuilds, derivedBuilds, selectorBuilds, customBuilds),
        (2, 1, 1, 1),
      );

      // Selected count changes: derived + exact selector rebuild, coarse skips.
      vm.emitState((1, 'b'));
      await tester.pump();
      expect(
        (stateBuilds, derivedBuilds, selectorBuilds, customBuilds),
        (3, 2, 2, 1),
      );

      // Crossing 10 triggers custom equality selector too.
      vm.emitState((10, 'b'));
      await tester.pump();
      expect(
        (stateBuilds, derivedBuilds, selectorBuilds, customBuilds),
        (4, 3, 3, 2),
      );

      // Transition updates via SeededStateSource.selectSeededListenable.
      vm.emitTransition(TransitionStatus.busy);
      await tester.pump();
      expect(busyBuilds, 2);

      // Unmount detaches listeners synchronously in State.dispose().
      await tester.pumpWidget(const SizedBox());
      vm.emitState((99, 'after'));
      vm.emitTransition(TransitionStatus.idle);
      await tester.pump();
      expect(
        (stateBuilds, derivedBuilds, selectorBuilds, customBuilds),
        (4, 3, 3, 2),
      );
      expect(busyBuilds, 2);
      expect((vm.state.signal as ReadOnlySignal<(int, String)?>), isNotNull);
      await vm.dispose();
    },
  );

  testWidgets(
    'overrideWithListenable and ListenableBatch work with multi-channel zip',
    (tester) async {
      final replacement = ValueNotifier<int>(777);
      final vm = _CountingVm(
        selectorOverrides: [_countToken.overrideWithListenable(replacement)],
      );
      final zipped = (
        vm.state.listenable,
        vm.transition.listenable,
      ).zip.mapN((state, status) => '${state?.$1}:${status.name}');
      var zipBuilds = 0;

      await tester.pumpWidget(
        Column(
          children: [
            ValueListenableBuilder<int>(
              valueListenable: vm.state.selectListenable(_countToken),
              builder: (_, value, _) =>
                  Text('override:$value', textDirection: TextDirection.ltr),
            ),
            ValueListenableBuilder<String>(
              valueListenable: zipped,
              builder: (_, text, _) {
                zipBuilds++;
                return Text(text, textDirection: TextDirection.ltr);
              },
            ),
          ],
        ),
      );
      expect(find.text('override:777'), findsOneWidget);
      expect(find.text('0:init'), findsOneWidget);
      expect(zipBuilds, 1);

      replacement.value = 888;
      ListenableBatch.run(() {
        vm.emitState((5, 'x'));
        vm.emitTransition(TransitionStatus.busy);
      });
      await tester.pump();
      expect(find.text('override:888'), findsOneWidget);
      expect(find.text('5:busy'), findsOneWidget);
      expect(zipBuilds, 2);

      await tester.pumpWidget(const SizedBox());
      replacement.dispose();
      await vm.dispose();
    },
  );
}
