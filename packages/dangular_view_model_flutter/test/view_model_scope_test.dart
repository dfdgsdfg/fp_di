import 'package:dangular_view_model_flutter/dangular_view_model_flutter.dart';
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

  testWidgets('autoInit false and value ownership are explicit', (
    tester,
  ) async {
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
    late TrackingVm current;
    final child = Builder(
      builder: (context) {
        current = context.watchVm<TrackingVm>();
        return const SizedBox();
      },
    );
    await tester.pumpWidget(
      ViewModelScope<TrackingVm>.value(viewModel: first, child: child),
    );
    expect(current, same(first));
    await tester.pumpWidget(
      ViewModelScope<TrackingVm>.value(viewModel: second, child: child),
    );
    expect(current, same(second));
    await tester.pumpWidget(const SizedBox());
    expect(first.initCount, 0);
    expect(first.disposeCount, 0);
    expect(second.disposeCount, 0);
    await first.dispose();
    await second.dispose();
  });

  testWidgets('missing scope lookups and nested exact types', (tester) async {
    final first = TrackingVm();
    final second = TrackingVm();
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          expect(context.maybeReadVm<TrackingVm>(), isNull);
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
          return ViewModelScope<TrackingVm>.value(
            viewModel: first,
            child: ViewModelScope<TrackingVm>.value(
              viewModel: second,
              child: Builder(
                builder: (inner) {
                  expect(inner.readVm<TrackingVm>(), same(second));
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
}
