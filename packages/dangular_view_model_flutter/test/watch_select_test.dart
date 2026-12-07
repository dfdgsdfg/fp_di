import 'package:dangular_view_model_flutter/dangular_view_model_flutter.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' hide VoidCallback;
import 'package:flutter_test/flutter_test.dart';

class CountingSource<T> implements StateSource<T> {
  CountingSource(this.source);
  final StateSource<T> source;
  int listeners = 0;
  @override
  T get value => source.value;
  @override
  T? get valueOrNull => source.valueOrNull;
  @override
  bool get hasValue => source.hasValue;
  @override
  Stream<T> get stream => source.stream;
  @override
  VoidCallback listen(void Function(T) listener) {
    listeners++;
    final cancel = source.listen(listener);
    var active = true;
    return () {
      if (active) {
        active = false;
        listeners--;
        cancel();
      }
    };
  }
}

class CountVm extends FakeViewModel<(int, String), String, String> {
  CountVm() : super(initialState: (0, 'a'));
  late final countedState = CountingSource(super.state);
  late final countedTransition = CountingSource(super.transition);
  @override
  StateSource<(int, String)> get state => countedState;
  @override
  StateSource<TransitionStatus> get transition => countedTransition;
}

void main() {
  testWidgets('V-T-VM-CORE-004: watch and select filter state and transition', (
    tester,
  ) async {
    final vm = CountVm();
    var watches = 0;
    var selects = 0;
    var customs = 0;
    final child = Column(
      children: [
        Builder(
          builder: (context) {
            context.watchVm<CountVm>();
            watches++;
            return const SizedBox();
          },
        ),
        Builder(
          builder: (context) {
            context.selectVm<CountVm, int>((vm) => vm.state.value.$1);
            selects++;
            return const SizedBox();
          },
        ),
        Builder(
          builder: (context) {
            context.selectVm<CountVm, int>(
              (vm) => vm.state.value.$1,
              equals: (a, b) => a ~/ 10 == b ~/ 10,
            );
            customs++;
            return const SizedBox();
          },
        ),
      ],
    );
    await tester.pumpWidget(
      ViewModelScope<CountVm>.value(viewModel: vm, child: child),
    );
    expect((watches, selects, customs), (1, 1, 1));
    expect(vm.countedState.listeners, 1);
    expect(vm.countedTransition.listeners, 1);
    vm.emitState((0, 'b'));
    await tester.pump();
    expect((watches, selects, customs), (2, 1, 1));
    vm.emitState((1, 'b'));
    await tester.pump();
    expect((watches, selects, customs), (3, 2, 1));
    vm.emitState((10, 'b'));
    await tester.pump();
    expect((watches, selects, customs), (4, 3, 2));
    vm.emitTransition(TransitionStatus.busy);
    await tester.pump();
    expect((watches, selects, customs), (5, 3, 2));
    await tester.pumpWidget(const SizedBox());
    expect(vm.countedState.listeners, 0);
    expect(vm.countedTransition.listeners, 0);
    vm.emitState((99, 'after'));
    expect(tester.takeException(), isNull);
    await vm.dispose();
  });

  testWidgets(
    'direct sources select, replace sources, and detach after unmount',
    (tester) async {
      final cell = StateCell<int>(initialState: 0);
      final source = CountingSource(cell);
      var watches = 0;
      var selects = 0;
      await tester.pumpWidget(
        Column(
          children: [
            Builder(
              builder: (context) {
                source.watchIn(context);
                watches++;
                return const SizedBox();
              },
            ),
            Builder(
              builder: (context) {
                source.selectIn(context, (v) => v ~/ 10);
                selects++;
                return const SizedBox();
              },
            ),
          ],
        ),
      );
      expect(source.listeners, 2);
      cell.emit(1);
      await tester.pump();
      expect((watches, selects), (2, 1));
      cell.emit(10);
      await tester.pump();
      expect((watches, selects), (3, 2));
      await tester.pumpWidget(const SizedBox());
      cell.emit(20);
      expect(source.listeners, 0);
      cell.close();
    },
  );

  testWidgets('omitted watches self-heal after one update', (tester) async {
    final cell = StateCell<int>(initialState: 0);
    final source = CountingSource(cell);
    var observing = true;
    var builds = 0;
    late StateSetter change;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          change = setState;
          builds++;
          if (observing) source.watchIn(context);
          return const SizedBox();
        },
      ),
    );
    change(() {
      observing = false;
    });
    await tester.pump();
    final before = builds;
    cell.emit(1);
    await tester.pump();
    expect(builds, before + 1);
    expect(source.listeners, 0);
    cell.emit(2);
    await tester.pump();
    expect(builds, before + 1);
    cell.close();
  });

  testWidgets(
    'source swaps detach old listeners and keep multiple selections',
    (tester) async {
      final a = StateCell<int>(initialState: 1);
      final b = StateCell<int>(initialState: 2);
      final first = CountingSource(a);
      final second = CountingSource(b);
      var source = first;
      var builds = 0;
      late StateSetter change;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            change = setState;
            source.watchIn(context);
            source.selectIn(context, (value) => value.isEven);
            builds++;
            return const SizedBox();
          },
        ),
      );
      expect(first.listeners, 2);
      change(() {
        source = second;
      });
      await tester.pump();
      expect(first.listeners, 0);
      expect(second.listeners, 2);
      final before = builds;
      a.emit(3);
      await tester.pump();
      expect(builds, before);
      b.emit(4);
      await tester.pump();
      expect(builds, before + 1);
      await tester.pumpWidget(const SizedBox());
      b.emit(5);
      expect(second.listeners, 0);
      a.close();
      b.close();
    },
  );

  testWidgets('scoped omitted watches stop scheduling updates after pruning', (
    tester,
  ) async {
    final vm = CountVm();
    var observing = true;
    var builds = 0;
    late StateSetter change;
    await tester.pumpWidget(
      ViewModelScope<CountVm>.value(
        viewModel: vm,
        child: StatefulBuilder(
          builder: (context, setState) {
            change = setState;
            builds++;
            if (observing) context.watchVm<CountVm>();
            return const SizedBox();
          },
        ),
      ),
    );
    change(() {
      observing = false;
    });
    await tester.pump();
    final before = builds;
    vm.emitTransition(TransitionStatus.busy);
    await tester.pump();
    expect(builds, before + 1);
    vm.emitTransition(TransitionStatus.idle);
    await tester.pump();
    expect(builds, before + 1);
    await tester.pumpWidget(const SizedBox());
    expect(vm.countedState.listeners, 0);
    expect(vm.countedTransition.listeners, 0);
    await vm.dispose();
  });

  testWidgets('re-read pruning removes individual omitted sources', (
    tester,
  ) async {
    final a = StateCell<int>(initialState: 0);
    final b = StateCell<int>(initialState: 0);
    final first = CountingSource(a);
    final second = CountingSource(b);
    var includeSecond = true;
    late StateSetter change;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          change = setState;
          first.watchIn(context);
          if (includeSecond) second.watchIn(context);
          return const SizedBox();
        },
      ),
    );
    change(() {
      includeSecond = false;
    });
    await tester.pump();
    expect(first.listeners, 1);
    expect(second.listeners, 0);
    await tester.pumpWidget(const SizedBox());
    a.emit(1);
    expect(first.listeners, 0);
    a.close();
    b.close();
  });

  testWidgets('source notifications during build defer marking safely', (
    tester,
  ) async {
    final vm = CountVm();
    var builds = 0;
    final watcher = Builder(
      builder: (context) {
        context.watchVm<CountVm>();
        builds++;
        return const SizedBox();
      },
    );
    var emit = false;
    late StateSetter change;
    await tester.pumpWidget(
      ViewModelScope<CountVm>.value(
        viewModel: vm,
        child: StatefulBuilder(
          builder: (context, setState) {
            change = setState;
            return Column(
              children: [
                watcher,
                Builder(
                  builder: (_) {
                    if (emit) {
                      emit = false;
                      vm.emitTransition(TransitionStatus.busy);
                    }
                    return const SizedBox();
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
    change(() {
      emit = true;
    });
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(builds, 2);
    await tester.pumpWidget(const SizedBox());
    await vm.dispose();
  });

  testWidgets(
    'removing one VM dependent preserves other VMs and direct sources',
    (tester) async {
      final firstVm = CountVm();
      final secondVm = FakeViewModel<int, String, String>(initialState: 0);
      final cell = StateCell<int>(initialState: 0);
      final directSource = CountingSource(cell);
      var builds = 0;
      late Element consumerElement;

      await tester.pumpWidget(
        ViewModelScope<CountVm>.value(
          viewModel: firstVm,
          child: ViewModelScope<FakeViewModel<int, String, String>>.value(
            viewModel: secondVm,
            child: Builder(
              builder: (context) {
                consumerElement = context as Element;
                context.selectVm<CountVm, int>((vm) => vm.state.value.$1);
                context.selectVm<FakeViewModel<int, String, String>, int>(
                  (vm) => vm.state.value,
                );
                directSource.selectIn(context, (value) => value);
                builds++;
                return const SizedBox();
              },
            ),
          ),
        ),
      );

      expect(builds, 1);
      expect(firstVm.countedState.listeners, 1);
      expect(directSource.listeners, 1);

      InheritedElement? firstInherited;
      tester.element(find.byType(ViewModelScope<CountVm>)).visitChildElements((
        child,
      ) {
        if (child is InheritedElement) firstInherited = child;
      });
      expect(firstInherited, isNotNull);

      // Exercise _VmElement.removeDependent directly for single-scope removal.
      // ignore: invalid_use_of_protected_member
      firstInherited!.removeDependent(consumerElement);

      expect(directSource.listeners, 1);
      secondVm.emitState(1);
      await tester.pump();
      expect(builds, 2);
      cell.emit(1);
      await tester.pump();
      expect(builds, 3);

      await tester.pumpWidget(const SizedBox());
      cell.emit(2);
      expect(directSource.listeners, 0);
      cell.close();
      await firstVm.dispose();
      await secondVm.dispose();
    },
  );

  testWidgets(
    'same-frame persistentCallbacks emission does not prune active watches',
    (tester) async {
      final vm = CountVm();
      final cell = StateCell<int>(initialState: 0);
      final directSource = CountingSource(cell);
      var builds = 0;
      var emitInBuild = false;
      late StateSetter trigger;

      final watcher = Builder(
        builder: (context) {
          context.watchVm<CountVm>();
          directSource.watchIn(context);
          builds++;
          return const SizedBox();
        },
      );

      await tester.pumpWidget(
        ViewModelScope<CountVm>.value(
          viewModel: vm,
          child: StatefulBuilder(
            builder: (context, setState) {
              trigger = setState;
              return Column(
                children: [
                  watcher,
                  Builder(
                    builder: (_) {
                      if (emitInBuild) {
                        emitInBuild = false;
                        cell.emit(1);
                        vm.emitState((1, 'b'));
                      }
                      return const SizedBox();
                    },
                  ),
                ],
              );
            },
          ),
        ),
      );

      expect(builds, 1);
      expect(directSource.listeners, 1);

      trigger(() {
        emitInBuild = true;
      });
      await tester.pump();
      await tester.pump();

      expect(directSource.listeners, 1);
      expect(vm.countedState.listeners, 1);
      expect(vm.countedTransition.listeners, 1);

      final before = builds;
      cell.emit(2);
      await tester.pump();
      expect(builds, before + 1);

      await tester.pumpWidget(const SizedBox());
      cell.emit(3);
      expect(directSource.listeners, 0);
      cell.close();
      await vm.dispose();
    },
  );

  testWidgets(
    'postFrameCallback emission before prune does not drop active watches',
    (tester) async {
      final cell = StateCell<int>(initialState: 0);
      final source = CountingSource(cell);
      var builds = 0;
      var schedulePostFrameEmit = false;
      late StateSetter trigger;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            trigger = setState;
            if (schedulePostFrameEmit) {
              schedulePostFrameEmit = false;
              SchedulerBinding.instance.addPostFrameCallback((_) {
                cell.emit(1);
              });
            }
            return Builder(
              builder: (context) {
                source.watchIn(context);
                builds++;
                return const SizedBox();
              },
            );
          },
        ),
      );

      expect(builds, 1);
      expect(source.listeners, 1);

      trigger(() {
        schedulePostFrameEmit = true;
      });
      await tester.pump();
      await tester.pump();

      expect(source.listeners, 1);
      final before = builds;
      cell.emit(2);
      await tester.pump();
      expect(builds, before + 1);

      await tester.pumpWidget(const SizedBox());
      cell.emit(3);
      expect(source.listeners, 0);
      cell.close();
    },
  );
}
