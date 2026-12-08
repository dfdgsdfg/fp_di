import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('V-T-VM-CORE-005: notifications do not replay and swap cleanly', (
    tester,
  ) async {
    final first = FakeViewModel<int, String, String>(initialState: 0);
    final second = FakeViewModel<int, String, String>(initialState: 0);
    final received = <String>[];
    Widget listener(FakeViewModel<int, String, String> vm) =>
        ViewModelNotificationListener<String>(
          viewModel: vm,
          onNotification: (_, value) => received.add(value),
          child: const SizedBox(),
        );
    await tester.pumpWidget(listener(first));
    expect(received, isEmpty);
    first.emitNotification('first');
    await tester.pump();
    expect(received, ['first']);
    await tester.pumpWidget(listener(second));
    first.emitNotification('old');
    second.emitNotification('second');
    await tester.pump();
    expect(received, ['first', 'second']);
    await tester.pumpWidget(const SizedBox());
    second.emitNotification('after');
    await tester.pump();
    expect(received, ['first', 'second']);
    await first.dispose();
    await second.dispose();
  });

  testWidgets('notification stream identity swaps and cancellation', (
    tester,
  ) async {
    final first = StreamController<int>.broadcast();
    final second = StreamController<int>.broadcast();
    final received = <int>[];
    Widget listener(Stream<int> stream) => ViewModelNotificationListener<int>(
      stream: stream,
      onNotification: (_, value) => received.add(value),
      child: const SizedBox(),
    );
    await tester.pumpWidget(listener(first.stream));
    expect(first.hasListener, isTrue);
    first.add(1);
    await tester.pump();
    await tester.pumpWidget(listener(second.stream));
    expect(first.hasListener, isFalse);
    expect(second.hasListener, isTrue);
    second.add(2);
    await tester.pump();
    expect(received, [1, 2]);
    await tester.pumpWidget(const SizedBox());
    expect(second.hasListener, isFalse);
    await first.close();
    await second.close();
  });

  testWidgets('debounce keeps last input and cancels on dispose', (
    tester,
  ) async {
    late void Function(int) input;
    final values = <int>[];
    await tester.pumpWidget(
      ViewEventTransformBuilder<int>.debounce(
        duration: const Duration(milliseconds: 100),
        onEvent: values.add,
        builder: (_, emit) {
          input = emit;
          return const SizedBox();
        },
      ),
    );
    input(1);
    await tester.pump(const Duration(milliseconds: 60));
    input(2);
    await tester.pump(const Duration(milliseconds: 60));
    expect(values, isEmpty);
    await tester.pump(const Duration(milliseconds: 40));
    expect(values, [2]);
    input(3);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [2]);
    input(4);
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [2]);
  });

  testWidgets('throttle emits leading input and opens after duration', (
    tester,
  ) async {
    late void Function(int) input;
    final values = <int>[];
    await tester.pumpWidget(
      ViewEventTransformBuilder<int>.throttle(
        duration: const Duration(milliseconds: 100),
        onEvent: values.add,
        builder: (_, emit) {
          input = emit;
          return const SizedBox();
        },
      ),
    );
    input(1);
    input(2);
    expect(values, [1]);
    await tester.pump(const Duration(milliseconds: 99));
    input(3);
    expect(values, [1]);
    await tester.pump(const Duration(milliseconds: 1));
    input(4);
    expect(values, [1, 4]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [1, 4]);
  });

  testWidgets('distinct supports null and custom equality', (tester) async {
    late void Function(String?) input;
    final values = <String?>[];
    await tester.pumpWidget(
      ViewEventTransformBuilder<String?>.distinct(
        equals: (a, b) => a?.toLowerCase() == b?.toLowerCase(),
        onEvent: values.add,
        builder: (_, emit) {
          input = emit;
          return const SizedBox();
        },
      ),
    );
    input(null);
    input(null);
    input('A');
    input('a');
    input('B');
    input('A');
    expect(values, [null, 'A', 'B', 'A']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('debounceDistinct compares delivered values', (tester) async {
    late void Function(int) input;
    final values = <int>[];
    await tester.pumpWidget(
      ViewEventTransformBuilder<int>.debounceDistinct(
        duration: const Duration(milliseconds: 100),
        onEvent: values.add,
        builder: (_, emit) {
          input = emit;
          return const SizedBox();
        },
      ),
    );
    input(1);
    input(2);
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [2]);
    input(2);
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [2]);
    input(3);
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [2, 3]);
    input(4);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, [2, 3]);
  });

  testWidgets('transform reconfiguration cancels pending old behavior', (
    tester,
  ) async {
    late void Function(int) input;
    final values = <int>[];
    Widget builder(BuildContext context, void Function(int) emit) {
      input = emit;
      return const SizedBox();
    }

    await tester.pumpWidget(
      ViewEventTransformBuilder<int>.debounce(
        duration: const Duration(milliseconds: 100),
        onEvent: values.add,
        builder: builder,
      ),
    );
    input(1);
    await tester.pumpWidget(
      ViewEventTransformBuilder<int>.distinct(
        onEvent: values.add,
        builder: builder,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(values, isEmpty);
    input(2);
    input(2);
    expect(values, [2]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'ViewModelNotificationListener keeps subscription across parent rebuilds',
    (tester) async {
      var listens = 0;
      var cancels = 0;
      final controller = StreamController<String>.broadcast(
        onListen: () => listens++,
        onCancel: () => cancels++,
      );
      final received = <String>[];
      final vm = FakeViewModel<int, String, String>(initialState: 0);
      late StateSetter rebuildParent;
      var tick = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            rebuildParent = setState;
            return Column(
              children: [
                Text('$tick', textDirection: TextDirection.ltr),
                ViewModelNotificationListener<String>(
                  viewModel: vm,
                  onNotification: (_, value) => received.add(value),
                  child: const SizedBox(),
                ),
                ViewModelNotificationListener<String>(
                  stream: controller.stream,
                  onNotification: (_, value) => received.add(value),
                  child: const SizedBox(),
                ),
              ],
            );
          },
        ),
      );

      expect(listens, 1);
      expect(cancels, 0);

      rebuildParent(() => tick++);
      await tester.pump();
      rebuildParent(() => tick++);
      await tester.pump();

      expect(listens, 1);
      expect(cancels, 0);

      vm.emitNotification('vm');
      controller.add('stream');
      await tester.pump();
      expect(received, ['vm', 'stream']);

      await tester.pumpWidget(const SizedBox());
      expect(cancels, 1);
      await controller.close();
      await vm.dispose();
    },
  );

  testWidgets(
    'ViewEventTransformBuilder keeps timer and distinct state across rebuilds',
    (tester) async {
      late void Function(String) emitDebounced;
      late void Function(String) emitDistinct;
      final debounced = <String>[];
      final distinct = <String>[];
      late StateSetter rebuildParent;
      var tick = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            rebuildParent = setState;
            return Column(
              children: [
                Text('$tick', textDirection: TextDirection.ltr),
                ViewEventTransformBuilder<String>.debounceDistinct(
                  duration: const Duration(milliseconds: 100),
                  equals: (a, b) => a.toLowerCase() == b.toLowerCase(),
                  onEvent: debounced.add,
                  builder: (_, emit) {
                    emitDebounced = emit;
                    return const SizedBox();
                  },
                ),
                ViewEventTransformBuilder<String>.distinct(
                  equals: (a, b) => a.toLowerCase() == b.toLowerCase(),
                  onEvent: distinct.add,
                  builder: (_, emit) {
                    emitDistinct = emit;
                    return const SizedBox();
                  },
                ),
              ],
            );
          },
        ),
      );

      emitDebounced('Hello');
      emitDistinct('Alpha');
      await tester.pump(const Duration(milliseconds: 50));

      rebuildParent(() => tick++);
      await tester.pump();

      await tester.pump(const Duration(milliseconds: 50));
      expect(debounced, ['Hello']);

      emitDistinct('alpha');
      expect(distinct, ['Alpha']);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ViewModelNotificationListener binds to standalone NotificationReadable',
    (tester) async {
      final source = _StandaloneNotificationSource<String>();
      final received = <String>[];
      await tester.pumpWidget(
        ViewModelNotificationListener<String>(
          viewModel: source,
          onNotification: (_, value) => received.add(value),
          child: const SizedBox(),
        ),
      );
      source.emit('notice');
      await tester.pump();
      expect(received, ['notice']);
      await tester.pumpWidget(const SizedBox());
      await source.close();
    },
  );
}

final class _StandaloneNotificationSource<N>
    implements NotificationReadable<N> {
  final _controller = StreamController<N>.broadcast();

  @override
  Stream<N> get notification => _controller.stream;

  void emit(N value) => _controller.add(value);

  Future<void> close() => _controller.close();
}
