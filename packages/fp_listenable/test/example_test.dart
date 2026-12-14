// Widget tests executing every example under `packages/fp_listenable/example/`
// to guarantee the documented Flutter flows work end-to-end.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/tooling.dart';

import '../example/main.dart' as cart_example;
import '../example/selective_branch.dart' as selective_example;
import '../example/selector_list.dart' as selector_example;
import '../example/signal_bridge.dart' as bridge_example;

void main() {
  testWidgets('main.dart evaluates diamond batch once per tap and detaches', (
    WidgetTester tester,
  ) async {
    final controller = cart_example.CartController();
    final shape = ValueShapeGraph.of(controller.totalSummary);
    expect(shape.hasDiamond, isTrue);
    expect(shape.sources.length, 2);

    await tester.pumpWidget(cart_example.CartApp(controller: controller));
    expect(find.text('Cart Summary'), findsOneWidget);
    expect(find.text('qty=2 total=200'), findsOneWidget);
    expect(controller.evalCount, 1);
    expect(controller.hasListeners, isTrue);

    await tester.tap(find.text('Upgrade Cart'));
    await tester.pump();
    expect(find.text('qty=3 total=450'), findsOneWidget);
    expect(controller.evalCount, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(controller.hasListeners, isFalse);
    controller.dispose();
  });

  testWidgets('selector_list.dart rebuilds only matching row and detaches', (
    WidgetTester tester,
  ) async {
    final store = selector_example.CatalogStore();
    final app = selector_example.SelectorListApp(store: store);

    await tester.pumpWidget(app);
    expect(find.text('Apples:1'), findsOneWidget);
    expect(find.text('Oranges:2'), findsOneWidget);
    expect(app.rowBuilds, <int, int>{0: 1, 1: 1});
    expect(store.hasListeners, isTrue);

    await tester.tap(find.text('Inc 0'));
    await tester.pump();
    expect(find.text('Apples:2'), findsOneWidget);
    expect(find.text('Oranges:2'), findsOneWidget);
    expect(app.rowBuilds, <int, int>{0: 2, 1: 1});

    await tester.pumpWidget(const SizedBox.shrink());
    expect(store.hasListeners, isFalse);
    store.dispose();
  });

  testWidgets(
    'signal_bridge.dart bridges pure Signal and controller in batch',
    (WidgetTester tester) async {
      final store = bridge_example.DomainCounterStore();
      final labelController = TextEditingController(text: 'Score');

      await tester.pumpWidget(
        bridge_example.SignalBridgeApp(
          store: store,
          labelController: labelController,
        ),
      );
      expect(find.text('Score:1->2'), findsOneWidget);
      expect(store.hasListeners, isTrue);

      await tester.tap(find.text('Update Both'));
      await tester.pump();
      expect(find.text('Updated:2->4'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(store.hasListeners, isFalse);
      store.dispose();
      labelController.dispose();
    },
  );

  testWidgets(
    'selective_branch.dart attaches only active branch and detaches cleanly',
    (WidgetTester tester) async {
      final controller = selective_example.SelectiveBranchController();
      final shape = ValueShapeGraph.of(controller.activeSummary);
      expect(shape.toMermaid(), contains('-.->'));

      await tester.pumpWidget(
        selective_example.SelectiveBranchApp(controller: controller),
      );
      expect(find.text('Preset: Standard'), findsOneWidget);
      expect(controller.hasConditionListeners, isTrue);

      await tester.tap(find.text('Use Custom'));
      await tester.pump();
      expect(find.text('Custom: Express'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(controller.hasConditionListeners, isFalse);
      controller.dispose();
    },
  );
}
