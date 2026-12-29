// Widget tests executing every example under `packages/dangular_view_model/example/`
// to guarantee the documented Flutter ViewModel flows work end-to-end.
import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
// Kept for Flutter >=3.38.1 compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart' as counter_example;
import '../example/media_coordination.dart' as media_example;
import '../example/search_transform.dart' as search_example;
import '../example/supervised_view_model.dart' as supervisor_example;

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

  testWidgets(
    'media_coordination.dart enforces lanes, policies, cancel groups, and '
    'parent cancellation',
    (WidgetTester tester) async {
      final sessionSource = CancelSource();
      final vm = media_example.MediaPlayerViewModel(
        stepDuration: const Duration(milliseconds: 40),
        parentCancelToken: sessionSource.token,
      );
      await vm.init();
      await tester.pumpWidget(
        media_example.MediaCoordinationApp(viewModel: vm),
      );

      expect(find.text('Bootstrapped: false'), findsOneWidget);
      expect(find.text('Track: None'), findsOneWidget);

      // 1. Tap Bootstrap, queued Load Track A (afterLanes), and Seek 120s
      //    (dropped while bootstrapLane is active).
      await tester.tap(find.text('Bootstrap'));
      await tester.tap(find.text('Load Track A'));
      await tester.tap(find.text('Seek 120s'));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Status: busy'), findsOneWidget);
      expect(find.text('Bootstrapped: false'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 25));
      expect(find.text('Bootstrapped: true'), findsOneWidget);
      expect(find.text('Track: None'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 45));
      expect(find.text('Track: Track A'), findsOneWidget);
      expect(find.text('Position: 0s'), findsOneWidget);
      expect(find.text('Status: idle'), findsOneWidget);

      // 2. Overlapping restartable seeks supersede 120s with 240s.
      await tester.tap(find.text('Seek 120s'));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(find.text('Seek 240s'));
      await tester.pump(const Duration(milliseconds: 25));
      expect(find.text('Position: 0s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Position: 240s'), findsOneWidget);

      // 3. Droppable Download Offline drops duplicate tap while active.
      await tester.tap(find.text('Download Offline'));
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tap(find.text('Download Offline'));
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('Downloads: 1'), findsOneWidget);

      // 4. Reboot cancels active Load Track B, runs after() cleanup, drops
      //    mid-reboot seek, and emits PlaybackCleanedNotice before
      //    RebootCompletedNotice.
      final rebootNotices = <media_example.MediaNotice>[];
      final noticeSub = vm.notification.listen(rebootNotices.add);
      await tester.tap(find.text('Load Track B'));
      await tester.pump(const Duration(milliseconds: 15));
      await tester.tap(find.text('Reboot'));
      await tester.pump();
      await tester.tap(find.text('Seek 120s'));
      await tester.pump(const Duration(milliseconds: 45));
      unawaited(noticeSub.cancel());

      expect(vm.cleanedCancelledLoads, 1);
      expect(
        rebootNotices.map((n) => n.message),
        containsAllInOrder(['Cleaned: Track B', 'Reboot #1 ready']),
      );
      expect(find.text('Track: None'), findsOneWidget);
      expect(find.text('Position: 0s'), findsOneWidget);
      expect(find.text('Reboots: 1'), findsOneWidget);
      expect(find.text('Notice: Reboot #1 ready'), findsOneWidget);

      // 5. External parentCancelToken aborts active work cooperatively.
      await tester.tap(find.text('Load Track A'));
      await tester.pump(const Duration(milliseconds: 10));
      sessionSource.cancel(const ExternalCancelReason('session-closed'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Track: None'), findsOneWidget);
      expect(vm.cancelToken.isCancelled, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await vm.dispose();
      sessionSource.dispose();
    },
  );

  testWidgets('supervised_view_model.dart rotates child ViewModels, rolls back '
      'failures, and reboots with stable UI listeners', (
    WidgetTester tester,
  ) async {
    final created = <supervisor_example.AccountChildViewModel>[];
    var failNext = false;
    final supervisor = supervisor_example.createAccountSupervisor(
      onChildCreated: created.add,
      shouldFailNextInit: () => failNext,
    );
    await supervisor.init();

    await tester.pumpWidget(
      supervisor_example.SupervisedSessionApp(supervisor: supervisor),
    );

    expect(find.text('Phase: guest'), findsOneWidget);
    expect(find.text('Label: guest#0'), findsOneWidget);
    expect(find.text('Generation: 1'), findsOneWidget);
    expect(find.text('Status: idle'), findsOneWidget);
    expect(find.text('Notice: None'), findsOneWidget);

    await tester.tap(find.text('Ping'));
    await tester.pump();
    expect(find.text('Pings: 1'), findsOneWidget);
    expect(find.text('Notice: guest#0:ping#1'), findsOneWidget);

    // Sign In rotates to member#1 and disposes guest#0.
    await tester.tap(find.text('Sign In'));
    await tester.pump();
    expect(find.text('Phase: member'), findsOneWidget);
    expect(find.text('Label: member#1'), findsOneWidget);
    expect(find.text('Generation: 2'), findsOneWidget);
    expect(created[0].isDisposed, isTrue);

    await tester.tap(find.text('Ping'));
    await tester.pump();
    expect(find.text('Pings: 1'), findsOneWidget);
    expect(find.text('Notice: member#1:ping#1'), findsOneWidget);

    // Failed Sign Out rolls back to member#1 and reflects failure status.
    failNext = true;
    await tester.tap(find.text('Sign Out'));
    await tester.pump();
    failNext = false;
    expect(find.text('Phase: member'), findsOneWidget);
    expect(find.text('Label: member#1'), findsOneWidget);
    expect(find.text('Status: failure'), findsOneWidget);
    expect(created[2].isDisposed, isTrue);

    // Reboot replaces member#1 with member#3 and restores idle status.
    await tester.tap(find.text('Reboot'));
    await tester.pump();
    expect(find.text('Label: member#3'), findsOneWidget);
    expect(find.text('Generation: 3'), findsOneWidget);
    expect(find.text('Status: idle'), findsOneWidget);
    expect(created[1].isDisposed, isTrue);

    // Sign Out rotates cleanly to guest#4.
    await tester.tap(find.text('Sign Out'));
    await tester.pump();
    expect(find.text('Phase: guest'), findsOneWidget);
    expect(find.text('Label: guest#4'), findsOneWidget);
    expect(find.text('Generation: 4'), findsOneWidget);
    expect(created[3].isDisposed, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await supervisor.dispose();
    expect(created[4].isDisposed, isTrue);
  });
}
