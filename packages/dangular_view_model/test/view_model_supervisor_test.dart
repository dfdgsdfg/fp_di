import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

enum _ScreenKey { guest, session }

sealed class _VmEv {
  const _VmEv();
}

final class _EmitVmState extends _VmEv {
  const _EmitVmState(this.value, {this.notice});
  final String value;
  final String? notice;
}

final class _VmCmd extends ViewCommand<String, String, _EmitVmState> {
  @override
  void execute(ViewCommandContext<String, String, _EmitVmState> context) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(context.event.value);
    if (context.event.notice != null) {
      context.emitNotification(context.event.notice!);
    }
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _ChildVm extends CommandViewModel<String, String, _VmEv> {
  _ChildVm({
    required String label,
    this.failInit = false,
    this.initGate,
    super.parentCancelToken,
  }) : super(initialState: '$label:init') {
    on(_VmCmd());
  }

  final bool failInit;
  final Completer<void>? initGate;

  @override
  Future<void> onInit() async {
    if (initGate != null) {
      await initGate!.future;
    }
    if (failInit) {
      throw StateError('child init failed');
    }
  }
}

final class _RecordingVmObserver implements ViewModelObserver {
  final List<TransitionStatus> transitions = <TransitionStatus>[];
  final List<Object> notifications = <Object>[];
  final List<Object> errors = <Object>[];

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {}

  @override
  void onEvent(StateMachine<dynamic, dynamic> machine, Object event) {}

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {}

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {
    errors.add(error);
  }

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {}

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {
    transitions.add(status);
  }

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {
    notifications.add(notification);
  }
}

void main() {
  final plan = SupervisorPlan<_ScreenKey>(
    initial: _ScreenKey.guest,
    transitions: {
      _ScreenKey.guest: {_ScreenKey.session},
      _ScreenKey.session: {_ScreenKey.guest},
    },
  );

  group('V-T-SM-SUP-004 ViewModelSupervisor widget & channel integration', () {
    testWidgets(
      'ViewModelScope.value keeps stable listenables and notifications across '
      'child rotations and failed rollback',
      (WidgetTester tester) async {
        final observer = _RecordingVmObserver();
        var nextId = 0;
        var failNext = false;
        final created = <_ChildVm>[];

        final supervisor =
            ViewModelSupervisor<_ScreenKey, String, String, _VmEv>(
              plan: plan,
              observers: [observer],
              create: (key, token) {
                final vm = _ChildVm(
                  label: '${key.name}#${nextId++}',
                  failInit: failNext,
                  parentCancelToken: token,
                );
                created.add(vm);
                return vm;
              },
            );
        await supervisor.init();

        final noticed = <String>[];
        final sub = supervisor.notification.listen(noticed.add);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child:
                ViewModelScope<
                  ViewModelSupervisor<_ScreenKey, String, String, _VmEv>
                >.value(
                  viewModel: supervisor,
                  child: Builder(
                    builder: (context) {
                      final vm =
                          ViewModelScope.of<
                            ViewModelSupervisor<
                              _ScreenKey,
                              String,
                              String,
                              _VmEv
                            >
                          >(context);
                      return Column(
                        children: [
                          ValueListenableBuilder<String?>(
                            valueListenable: vm.state.listenable,
                            builder: (_, state, _) =>
                                Text(state ?? 'uninitialized'),
                          ),
                          ValueListenableBuilder<TransitionStatus>(
                            valueListenable: vm.transition.listenable,
                            builder: (_, status, _) =>
                                Text('status:${status.name}'),
                          ),
                        ],
                      );
                    },
                  ),
                ),
          ),
        );

        await tester.pump();
        expect(find.text('guest#0:init'), findsOneWidget);
        expect(find.text('status:idle'), findsOneWidget);

        // Active child command updates outer listenable & notification stream.
        supervisor.add(const _EmitVmState('guest#0:active', notice: 'welcome'));
        await tester.pump();
        expect(find.text('guest#0:active'), findsOneWidget);
        expect(noticed, ['welcome']);
        expect(observer.notifications, ['welcome']);

        // Rotate to session child.
        await supervisor.transitionTo(_ScreenKey.session);
        await tester.pump();
        expect(find.text('session#1:init'), findsOneWidget);
        expect(find.text('status:idle'), findsOneWidget);
        expect(created[0].isDisposed, isTrue);

        // Emit on new session child.
        supervisor.add(
          const _EmitVmState('session#1:active', notice: 'logged_in'),
        );
        await tester.pump();
        expect(find.text('session#1:active'), findsOneWidget);
        expect(noticed, ['welcome', 'logged_in']);

        // Failed transition rollback emits failure status while retaining
        // active child and open notification stream.
        failNext = true;
        Object? transitionError;
        try {
          await supervisor.transitionTo(_ScreenKey.guest);
        } catch (error) {
          transitionError = error;
        }
        expect(transitionError, isA<StateError>());
        failNext = false;
        await tester.pump();
        expect(find.text('session#1:active'), findsOneWidget);
        expect(find.text('status:failure'), findsOneWidget);
        expect(created[2].isDisposed, isTrue);

        // Reboot replaces session child cleanly.
        await supervisor.reboot();
        await tester.pump();
        expect(find.text('session#3:init'), findsOneWidget);
        expect(find.text('status:idle'), findsOneWidget);
        expect(created[1].isDisposed, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await supervisor.dispose();
        await tester.runAsync(sub.cancel);
        expect(supervisor.isDisposed, isTrue);
        expect(created[3].isDisposed, isTrue);
      },
    );

    test('fromSignal transitions ViewModelSupervisor cleanly', () async {
      final signal = MutableSignal<_ScreenKey>(_ScreenKey.guest);
      final supervisor =
          ViewModelSupervisor<_ScreenKey, String, String, _VmEv>.fromSignal(
            keySignal: signal.readOnly,
            plan: plan,
            create: (key, token) =>
                _ChildVm(label: key.name, parentCancelToken: token),
          );

      await supervisor.init();
      expect(supervisor.state.listenable.value, 'guest:init');

      signal.value = _ScreenKey.session;
      await supervisor.settled;
      expect(supervisor.state.listenable.value, 'session:init');
      expect(supervisor.generation, 2);

      await supervisor.dispose();
      signal.dispose();
    });

    test('parentCancelToken cancellation immediately suppresses child '
        'transition and notification forwarding', () async {
      final parent = CancelSource();
      final observer = _RecordingVmObserver();
      late _ChildVm childVm;
      final supervisor = ViewModelSupervisor<_ScreenKey, String, String, _VmEv>(
        plan: plan,
        parentCancelToken: parent.token,
        observers: [observer],
        create: (key, token) {
          childVm = _ChildVm(label: key.name, parentCancelToken: token);
          return childVm;
        },
      );

      await supervisor.init();
      final noticed = <String>[];
      final sub = supervisor.notification.listen(noticed.add);

      observer.transitions.clear();
      observer.notifications.clear();
      parent.cancel(const ExternalCancelReason('parent cancelled'));
      expect(supervisor.isCancelled, isTrue);

      childVm.emitTransition(TransitionStatus.busy);
      childVm.emitNotification('late_notice');
      await Future<void>.delayed(Duration.zero);

      expect(noticed, isEmpty);
      expect(observer.notifications, isEmpty);
      expect(observer.transitions, isEmpty);
      expect(supervisor.transition.value, TransitionStatus.idle);

      await sub.cancel();
      await supervisor.dispose();
      parent.dispose();
    });

    test('registerObserver receives onCreate and isDisposing suppresses '
        'transition forwarding (SM-L2, F-12)', () async {
      final sharedTransition = SeededStateEmitter<TransitionStatus>(
        initialState: TransitionStatus.init,
      );
      final supervisor = ViewModelSupervisor<_ScreenKey, String, String, _VmEv>(
        plan: plan,
        transitionEmitter: sharedTransition,
        create: (key, token) =>
            _ChildVm(label: key.name, parentCancelToken: token),
      );
      await supervisor.init();
      var createdCount = 0;
      final lateObserver = _CreateCountingVmObserver(() => createdCount++);
      supervisor.registerObserver(lateObserver);
      expect(createdCount, 1);
      final disposing = supervisor.dispose();
      expect(supervisor.isDisposing, isTrue);
      sharedTransition.emit(TransitionStatus.failure);
      await disposing;
      expect(lateObserver.transitions, isEmpty);
      sharedTransition.close();
    });

    test('ViewModelObserver unregistered inside onCreate is not resurrected '
        '(F-12)', () async {
      final obs = _SelfUnregisterSupObserver();
      final supervisor = ViewModelSupervisor<_ScreenKey, String, String, _VmEv>(
        plan: plan,
        observers: [obs],
        create: (key, token) =>
            _ChildVm(label: key.name, parentCancelToken: token),
      );
      await supervisor.init();
      expect(obs.transitions, 0);
      await supervisor.dispose();
    });

    test('parentCancelToken cancelling mid-transition exits busy to failure '
        '(L7)', () async {
      final parent = CancelSource();
      final initGate = Completer<void>();
      final supervisor = ViewModelSupervisor<_ScreenKey, String, String, _VmEv>(
        plan: plan,
        parentCancelToken: parent.token,
        create: (key, token) => _ChildVm(
          label: key.name,
          parentCancelToken: token,
          initGate: key == _ScreenKey.session ? initGate : null,
        ),
      );
      await supervisor.init();
      final swap = supervisor.transitionTo(_ScreenKey.session);
      await Future<void>.delayed(Duration.zero);
      expect(supervisor.isBusy, isTrue);
      parent.cancel(const ExternalCancelReason('stop-mid-swap'));
      initGate.complete();
      await expectLater(swap, throwsStateError);
      expect(supervisor.isBusy, isFalse);
      expect(supervisor.transition.value, TransitionStatus.failure);
      await supervisor.dispose();
      parent.dispose();
    });
  });
}

final class _SelfUnregisterSupObserver
    with StateMachineObserver, ViewModelObserver {
  int transitions = 0;
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) =>
      sm.unregisterObserver(this);
  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => transitions++;
}

final class _CreateCountingVmObserver implements ViewModelObserver {
  _CreateCountingVmObserver(this._onCreate);
  final VoidCallback _onCreate;
  final transitions = <TransitionStatus>[];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => _onCreate();
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => transitions.add(status);
  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {}
}
