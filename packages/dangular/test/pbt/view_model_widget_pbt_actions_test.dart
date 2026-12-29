import 'package:dangular/dangular.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

final class _WidgetVmEvent {
  const _WidgetVmEvent();
}

final class _WidgetVmInc extends ViewCommand<int, String, _WidgetVmEvent> {
  @override
  Type get eventType => _WidgetVmEvent;

  @override
  void execute(ViewCommandContext<int, String, _WidgetVmEvent> context) {
    context.emit(context.currentState + 1);
    context.emitNotification('n-${context.currentState}');
  }
}

final class _WidgetVm extends CommandViewModel<int, String, _WidgetVmEvent> {
  _WidgetVm() : super(initialState: 0) {
    on(_WidgetVmInc());
    counter = registerNotifier<int>(0);
  }

  late final BatchValueNotifier<int> counter;
}

TemporalSpec<int, String, _WidgetVmEvent, Never, Never> _widgetVmSpec() =>
    TemporalSpec.invariant(
      'non-negative',
      holds: (s) => !s.hasState || s.state! >= 0,
    );

enum _BindingMode { valueScope, createScope, diDefault, diChild }

final class _WidgetVmHarness {
  _WidgetVmHarness(this.tester) {
    vmKey = TypedIdentityKey<_WidgetVm>.named('widget_vm');
    externalVm = _WidgetVm()..init();
    scopeA = Scope(
      module: Module(
        components: [
          viewModelComponent<_WidgetVm>(
            key: vmKey,
            dependency: Dependency(create: _WidgetVm.new),
          ),
        ],
      ),
    );
    scopeB = Scope(
      module: Module(
        components: [
          viewModelComponent<_WidgetVm>(
            key: vmKey,
            dependency: Dependency(create: _WidgetVm.new),
          ),
        ],
      ),
    );
  }

  final WidgetTester tester;
  late final TypedIdentityKey<_WidgetVm> vmKey;
  late final _WidgetVm externalVm;
  late final Scope scopeA;
  late final Scope scopeB;
  final FocusNode focusNode = FocusNode();
  final TextEditingController textController = TextEditingController();
  Scope? activeScope;
  bool mounted = false;
  _BindingMode mode = _BindingMode.valueScope;
  void Function(int event)? emitTransform;
  final transformedEvents = <int>[];
  final seenNotifications = <String>[];
  final lifecycleStates = <AppLifecycleState>[];
  int tapCount = 0;

  Future<void> initScopes() async {
    await scopeA.initialize();
    await scopeB.initialize();
    activeScope = scopeA;
  }

  Widget _buildTree() {
    if (!mounted) return const SizedBox.shrink();
    final inner = ViewModelNotificationListener<String>(
      viewModel: externalVm,
      onNotification: (_, notice) => seenNotifications.add(notice),
      child: ViewEventTransformBuilder<int>.debounce(
        duration: const Duration(milliseconds: 20),
        onEvent: (event) {
          transformedEvents.add(event);
          externalVm.add(const _WidgetVmEvent());
        },
        builder: (_, emit) {
          emitTransform = emit;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                key: const Key('tap_target'),
                onTap: () {
                  tapCount++;
                  externalVm.add(const _WidgetVmEvent());
                },
                child: const SizedBox(width: 40, height: 40),
              ),
              SizedBox(
                width: 120,
                height: 30,
                child: EditableText(
                  key: const Key('text_input'),
                  controller: textController,
                  focusNode: focusNode,
                  style: const TextStyle(),
                  cursorColor: const Color(0xFF000000),
                  backgroundCursorColor: const Color(0xFF000000),
                ),
              ),
            ],
          );
        },
      ),
    );
    final Widget body = switch (mode) {
      _BindingMode.valueScope =>
        TemporalViewModelScope<
          _WidgetVm,
          int,
          String,
          _WidgetVmEvent,
          Never,
          Never
        >.value(viewModel: externalVm, spec: _widgetVmSpec, child: inner),
      _BindingMode.createScope =>
        TemporalViewModelScope<
          _WidgetVm,
          int,
          String,
          _WidgetVmEvent,
          Never,
          Never
        >(create: (_) => _WidgetVm(), spec: _widgetVmSpec, child: inner),
      _BindingMode.diDefault => ScopeProvider.fixed(
        scope: activeScope!,
        child: DiViewModelScope<_WidgetVm>(key: vmKey, child: inner),
      ),
      _BindingMode.diChild => ScopeProvider.fixed(
        scope: activeScope!,
        child: DiViewModelScope<_WidgetVm>.childScope(
          key: vmKey,
          moduleBuilder: (_) => Module(
            components: [
              viewModelComponent<_WidgetVm>(
                key: vmKey,
                dependency: Dependency(create: _WidgetVm.new),
              ),
            ],
          ),
          child: inner,
        ),
      ),
    };
    return Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(data: const MediaQueryData(), child: body),
    );
  }

  Future<void> render() => tester.pumpWidget(_buildTree());

  Future<void> unmount() async {
    mounted = false;
    emitTransform = null;
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Future<void> dispose() async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await unmount();
    focusNode.dispose();
    textController.dispose();
    await externalVm.dispose();
    await scopeA.dispose();
    await scopeB.dispose();
  }
}

void main() {
  testWidgets('ViewModelWidgetPbtActions exercise fromPbtAction, mountScope, '
      'unmountScope, swapScopeBinding, emitTransformEvent, updateAmbientScope, '
      'pump, and pumpWidget inside runWidgetPropertyTest', (tester) async {
    final actions = <WidgetPbtAction<_WidgetVmHarness>>[
      ViewModelWidgetPbtActions.mountScope<_WidgetVmHarness>(
        weight: 3,
        isMounted: (h) => h.mounted,
        mount: (h, _) async {
          h.mounted = true;
          await h.render();
        },
      ),
      ViewModelWidgetPbtActions.swapScopeBinding<
        _WidgetVmHarness,
        _BindingMode
      >(
        weight: 3,
        isMounted: (h) => h.mounted,
        modeOf: (_, ctx) =>
            _BindingMode.values[ctx.rng.nextInt(_BindingMode.values.length)],
        apply: (h, mode, _) async {
          h.mode = mode;
          await h.render();
        },
      ),
      ViewModelWidgetPbtActions.updateAmbientScope<_WidgetVmHarness, Scope>(
        weight: 2,
        isMounted: (h) => h.mounted,
        scopeOf: (h, _) =>
            identical(h.activeScope, h.scopeA) ? h.scopeB : h.scopeA,
        apply: (h, nextScope, _) async {
          h.activeScope = nextScope;
          await h.render();
        },
      ),
      ViewModelWidgetPbtActions.emitTransformEvent<_WidgetVmHarness, int>(
        weight: 3,
        emitOf: (h) => h.mounted ? h.emitTransform : null,
        buildEvent: (_, ctx) => ctx.rng.nextInt(100),
      ),
      ViewModelWidgetPbtActions.fromPbtAction<_WidgetVmHarness>(
        StateMachinePbtActions.dispatch<_WidgetVmHarness, int, _WidgetVmEvent>(
          name: 'lifted_dispatch',
          machineOf: (h) => h.externalVm,
          buildEvent: (_, _) => const _WidgetVmEvent(),
          yieldMicrotask: false,
        ),
        weight: 3,
      ),
      ViewModelWidgetPbtActions.fromPbtAction<_WidgetVmHarness>(
        ViewModelPbtActions.emitNotification<_WidgetVmHarness, String>(
          name: 'lifted_emit_notice',
          targetOf: (h) => h.externalVm,
          noticeOf: (_, ctx) => 'w-${ctx.rng.nextInt(10)}',
          emit: (h, notice) => h.externalVm.emitNotification(notice),
        ),
        weight: 2,
      ),
      ViewModelWidgetPbtActions.fromPbtAction<_WidgetVmHarness>(
        ViewModelPbtActions.mutateNotifier<_WidgetVmHarness, int>(
          name: 'lifted_mutate_notifier',
          notifierOf: (h) => h.externalVm.counter,
          nextValueOf: (h, _) => h.externalVm.counter.value + 1,
        ),
        weight: 2,
      ),
      ViewModelWidgetPbtActions.pump<_WidgetVmHarness>(
        weight: 2,
        durationOf: (_, _) => const Duration(milliseconds: 25),
        pump: (h, duration) => h.tester.pump(duration),
      ),
      ViewModelWidgetPbtActions.pumpAndSettle<_WidgetVmHarness>(
        weight: 2,
        pumpAndSettle: (h, _) => h.tester.pumpAndSettle(),
      ),
      ViewModelWidgetPbtActions.tapWidget<_WidgetVmHarness>(
        weight: 2,
        guard: (h) => h.mounted,
        tap: (h, _) => h.tester.tap(find.byKey(const Key('tap_target'))),
      ),
      ViewModelWidgetPbtActions.enterText<_WidgetVmHarness>(
        weight: 2,
        guard: (h) => h.mounted,
        textOf: (_, ctx) => 'txt-${ctx.rng.nextInt(100)}',
        enterText: (h, text, _) =>
            h.tester.enterText(find.byKey(const Key('text_input')), text),
      ),
      ViewModelWidgetPbtActions.setAppLifecycleState<_WidgetVmHarness>(
        weight: 2,
        apply: (h, state, _) {
          h.lifecycleStates.add(state);
          h.tester.binding.handleAppLifecycleStateChanged(state);
        },
      ),
      ViewModelWidgetPbtActions.pumpWidget<_WidgetVmHarness>(
        weight: 2,
        pumpWidget: (h, _) => h.render(),
      ),
      ViewModelWidgetPbtActions.unmountScope<_WidgetVmHarness>(
        weight: 2,
        isMounted: (h) => h.mounted,
        unmount: (h, _) => h.unmount(),
      ),
    ];

    List<String> prefix(List<String> names) => names;

    final result = await runWidgetPropertyTest<_WidgetVmHarness>(
      name: 'ViewModelWidgetPbtActionsTest',
      setup: (_, _) async {
        final harness = _WidgetVmHarness(tester);
        await harness.initScopes();
        return harness;
      },
      pump: ([duration]) => tester.pump(duration),
      teardown: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'mount_scope',
          'lifted_dispatch',
          'lifted_emit_notice',
          'lifted_mutate_notifier',
          'emit_transform_event',
          'tap_widget',
          'enter_text',
          'set_app_lifecycle_state',
          'pump_frame',
          'pump_and_settle',
          'swap_scope_binding',
          'update_ambient_scope',
          'pump_widget',
          'unmount_scope',
        ]),
      ],
      runs: 6,
      maxSteps: 16,
      seed: 77,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
  });
}
