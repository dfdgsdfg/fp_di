// Widget tests executing every example under `packages/dangular_view_model/example/`
// to guarantee the documented Flutter ViewModel flows work end-to-end.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart' as counter_example;
import '../example/search_transform.dart' as search_example;

void main() {
  testWidgets(
    'main.dart updates selectors, notifications, and respects ownership',
    (WidgetTester tester) async {
      await tester.pumpWidget(const counter_example.CounterApp());
      expect(find.text('Count: 0'), findsOneWidget);
      expect(find.text('Parity: even'), findsOneWidget);
      expect(find.text('Status: init'), findsOneWidget);
      expect(find.text('Notification: No notifications'), findsOneWidget);

      await tester.tap(find.text('Increment'));
      await tester.pump();
      expect(find.text('Count: 1'), findsOneWidget);
      expect(find.text('Parity: odd'), findsOneWidget);
      expect(find.text('Status: idle'), findsOneWidget);

      await tester.tap(find.text('Decrement'));
      await tester.pump();
      expect(find.text('Count: 0'), findsOneWidget);
      expect(find.text('Parity: even'), findsOneWidget);

      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(find.text('Notification: Counter reset'), findsOneWidget);

      final ownedVm = counter_example.CounterViewModel(initialCount: 2);
      await ownedVm.init();
      await tester.pumpWidget(counter_example.CounterApp(viewModel: ownedVm));
      expect(find.text('Count: 2'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(ownedVm.didRunOnDispose, isFalse);
      await ownedVm.dispose();
      expect(ownedVm.didRunOnDispose, isTrue);
    },
  );

  testWidgets(
    'search_transform.dart debounces rapid typing and deduplicates queries',
    (WidgetTester tester) async {
      final vm = search_example.FilterViewModel();
      await vm.init();
      await tester.pumpWidget(search_example.SearchFilterApp(viewModel: vm));

      expect(find.text('Apple'), findsOneWidget);
      expect(find.text('Banana'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('filter-input')), 'a');
      await tester.pump(const Duration(milliseconds: 50));
      expect(vm.handledQueries, 0);

      await tester.enterText(find.byKey(const Key('filter-input')), 'ap');
      await tester.pump(const Duration(milliseconds: 50));
      expect(vm.handledQueries, 0);

      await tester.pump(const Duration(milliseconds: 150));
      expect(vm.handledQueries, 1);
      expect(find.text('Apple'), findsOneWidget);
      expect(find.text('Apricot'), findsOneWidget);
      expect(find.text('Banana'), findsNothing);

      // Emitting the identical value again is suppressed by debounceDistinct.
      await tester.enterText(find.byKey(const Key('filter-input')), 'ap');
      await tester.pump(const Duration(milliseconds: 200));
      expect(vm.handledQueries, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await vm.dispose();
    },
  );
}
