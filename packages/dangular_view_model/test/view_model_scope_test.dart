import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class TrackingVm extends FakeViewModel<int, String, String> {
  TrackingVm() : super(initialState: 0);
  int initCount = 0;
  int disposeCount = 0;
  @override
  void init() {
    initCount++;
    super.init();
  }

  @override
  Future<void> dispose() {
    disposeCount++;
    return super.dispose();
  }
}

class _VmSwapReader extends StatelessWidget {
  const _VmSwapReader({required this.onBuild});

  final void Function(TrackingVm vm) onBuild;

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<TrackingVm>();
    onBuild(vm);
    return ValueListenableBuilder<int?>(
      valueListenable: vm.state.listenable,
      builder: (_, value, _) =>
          Text('$value', textDirection: TextDirection.ltr),
    );
  }
}

void main() {
  testWidgets('V-T-VM-CORE-003: owned scopes create and initialize once', (
    tester,
  ) async {
    final vm = TrackingVm();
    var creates = 0;
    late TrackingVm read;
    Widget tree() => ViewModelScope<TrackingVm>(
      create: (_) {
        creates++;
        return vm;
      },
      child: Builder(
        builder: (context) {
          read = context.readVm<TrackingVm>();
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(tree());
    expect(read, same(vm));
    expect(creates, 1);
    expect(vm.initCount, 1);
    await tester.pumpWidget(tree());
    expect(creates, 1);
    await tester.pumpWidget(const SizedBox());
    expect(vm.disposeCount, 1);
  });

  testWidgets(
    'autoInit false, value ownership, and vmOf rebuilds only on VM swap',
    (tester) async {
      final owned = TrackingVm();
      await tester.pumpWidget(
        ViewModelScope<TrackingVm>(
          create: (_) => owned,
          autoInit: false,
          child: const SizedBox(),
        ),
      );
      expect(owned.initCount, 0);
      await tester.pumpWidget(const SizedBox());
      expect(owned.disposeCount, 1);

      final first = TrackingVm();
      final second = TrackingVm();
      TrackingVm? current;
      var outerBuilds = 0;
      final child = _VmSwapReader(
        onBuild: (vm) {
          outerBuilds++;
          current = vm;
        },
      );
      await tester.pumpWidget(
        ViewModelScope<TrackingVm>.value(viewModel: first, child: child),
      );
      expect(current, same(first));
      expect(outerBuilds, 1);

      // Emitting state/transition rebuilds only the ValueListenableBuilder,
      // not the outer widget subscribing via vmOf.
      first.emitState(42);
      first.emitTransition(TransitionStatus.busy);
      await tester.pump();
      expect(outerBuilds, 1);
      expect(find.text('42'), findsOneWidget);

      // Swapping VM instance rebuilds vmOf descendants and rebinds listeners.
      second.emitState(99);
      await tester.pumpWidget(
        ViewModelScope<TrackingVm>.value(viewModel: second, child: child),
      );
      expect(current, same(second));
      expect(outerBuilds, 2);
      expect(find.text('99'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      expect(first.initCount, 0);
      expect(first.disposeCount, 0);
      expect(second.disposeCount, 0);
      await first.dispose();
      await second.dispose();
    },
  );

  testWidgets('missing scope lookups and nested exact types', (tester) async {
    final first = TrackingVm();
    final second = TrackingVm();
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          expect(context.maybeReadVm<TrackingVm>(), isNull);
          expect(context.maybeVmOf<TrackingVm>(), isNull);
          expect(
            () => context.readVm<TrackingVm>(),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('TrackingVm'),
              ),
            ),
          );
          expect(
            () => context.vmOf<TrackingVm>(),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('TrackingVm'),
              ),
            ),
          );
          return ViewModelScope<TrackingVm>.value(
            viewModel: first,
            child: ViewModelScope<TrackingVm>.value(
              viewModel: second,
              child: Builder(
                builder: (inner) {
                  expect(inner.readVm<TrackingVm>(), same(second));
                  expect(ViewModelScope.of<TrackingVm>(inner), same(second));
                  return const SizedBox();
                },
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await first.dispose();
    await second.dispose();
  });

  testWidgets('sync init failure inside ViewModelScope disposes owned VM '
      '(F-15)', (tester) async {
    final vm = _ThrowingInitVm();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ViewModelScope<_ThrowingInitVm>(
          create: (_) => vm,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    expect(tester.takeException(), isA<StateError>());
    expect(vm.isDisposed, isTrue);
  });

  testWidgets('throwing create on mount and .value->create never disposes '
      'caller-owned VM or throws LateInitializationError (M10/F-08)', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ViewModelScope<TrackingVm>(
          create: (_) => throw StateError('create-boom'),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    expect(tester.takeException(), isA<StateError>());
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);

    final external = TrackingVm();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ViewModelScope<TrackingVm>.value(
          viewModel: external,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ViewModelScope<TrackingVm>(
          create: (_) => throw StateError('swap-create-boom'),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    expect(tester.takeException(), isA<StateError>());
    await tester.pumpWidget(const SizedBox.shrink());
    expect(external.isDisposed, isFalse);
    await external.dispose();
  });
}

final class _ThrowingInitVm extends CommandViewModel<int, String, int> {
  _ThrowingInitVm() : super(initialState: 0);
  @override
  void onInit() => throw StateError('vm-init-boom');
}
