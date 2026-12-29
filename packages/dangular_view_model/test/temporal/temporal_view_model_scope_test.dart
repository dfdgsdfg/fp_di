import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

import '../support/temporal_view_model_scope.dart';

final class Vm extends CommandViewModel<int, String, String> {
  Vm() : super(initialState: 0) {
    on(Increment());
  }
  bool monitoredAtInit = false;
  int disposals = 0;

  @override
  void onInit() {
    monitoredAtInit =
        TemporalRegistry.monitorOf<int, String, String, int, bool>(this) !=
        null;
    emitNotification('initialized');
  }

  @override
  void onDispose() {
    disposals++;
  }
}

final class SpecBoundVm extends CommandViewModel<int, String, String>
    implements ViewModelTemporalSpecifiable<int, String, String, int, bool> {
  SpecBoundVm({this.specOverride}) : super(initialState: 0) {
    on(Increment());
  }

  final TemporalSpec<int, String, String, int, bool> Function()? specOverride;
  int specBuilds = 0;
  bool monitoredAtInit = false;
  int disposals = 0;

  @override
  TemporalSpec<int, String, String, int, bool>? get temporalSpec {
    specBuilds++;
    return specOverride?.call() ??
        const TemporalSpec<int, String, String, int, bool>.empty(
          maxTraceHistory: 256,
        );
  }

  @override
  void onInit() {
    monitoredAtInit =
        TemporalRegistry.monitorOf<int, String, String, int, bool>(this) !=
        null;
    emitNotification('spec-bound-init');
  }

  @override
  void onDispose() {
    disposals++;
  }
}

final class Increment extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

typedef Scope = TemporalViewModelScope<Vm, int, String, String, int, bool>;
typedef SpecScope =
    TemporalViewModelScope<SpecBoundVm, int, String, String, int, bool>;
typedef Monitor = TemporalMonitor<int, String, String, int, bool>;

TemporalSpec<int, String, String, int, bool> emptySpec() =>
    const TemporalSpec.empty(maxTraceHistory: 256);

Monitor monitorOf(Object vm) =>
    TemporalRegistry.monitorOf<int, String, String, int, bool>(vm)!;

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  testWidgets(
    'owned scope attaches before init and unifies widget and VM lifecycle',
    (tester) async {
      late Vm vm;
      var creates = 0;
      var specs = 0;
      Widget tree(Object? param) => Scope(
        create: (_) {
          creates++;
          return vm = Vm();
        },
        spec: () {
          specs++;
          return emptySpec();
        },
        paramKey: param,
        child: Builder(
          builder: (context) {
            expect(context.readVm<Vm>(), same(vm));
            return const SizedBox();
          },
        ),
      );
      await tester.pumpWidget(tree('first'));
      final monitor = monitorOf(vm);
      expect(vm.monitoredAtInit, isTrue);
      expect(monitor.trace.any((s) => s.notification == 'initialized'), isTrue);
      expect(
        monitor.trace
            .where((s) => s.kind == TemporalStepKind.widgetLifecycle)
            .map((s) => s.widget!.renderPhase),
        containsAllInOrder([
          WidgetRenderPhase.initState,
          WidgetRenderPhase.building,
          WidgetRenderPhase.postFrame,
          WidgetRenderPhase.idle,
        ]),
      );
      await vm.addCompletable('increment');
      vm.emitNotification('done');
      await tester.pumpWidget(tree('second'));
      expect(creates, 1);
      expect(specs, 1);
      expect(monitor.trace.any((s) => s.widget?.paramKey == 'second'), isTrue);
      expect(monitor.trace.any((s) => s.state == 1), isTrue);
      expect(monitor.trace.any((s) => s.notification == 'done'), isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(monitor.trace.last.widget!.appLifecycle, AppLifecyclePhase.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(vm.disposals, 1);
      expect(
        monitor.trace.any(
          (s) => s.widget?.renderPhase == WidgetRenderPhase.disposed,
        ),
        isTrue,
      );
      expect(monitor.trace.last.kind, TemporalStepKind.dispose);
      expect(
        TemporalRegistry.monitorOf<int, String, String, int, bool>(vm),
        isNull,
      );
    },
  );

  testWidgets('value scope swaps observers and never disposes caller VMs', (
    tester,
  ) async {
    final first = Vm();
    final second = Vm();
    Widget tree(Vm vm, Object? param) => Scope.value(
      viewModel: vm,
      spec: emptySpec,
      paramKey: param,
      child: const SizedBox(),
    );
    await tester.pumpWidget(tree(first, 'first'));
    expect(first.isInitialized, isFalse);
    final old = monitorOf(first);
    await tester.pumpWidget(tree(first, null));
    expect(old.trace.last.widget!.paramKey, isNull);
    await tester.pumpWidget(tree(second, 'second'));
    final next = monitorOf(second);
    expect(
      TemporalRegistry.monitorOf<int, String, String, int, bool>(first),
      isNull,
    );
    final length = old.trace.length;
    first.emitNotification('ignored');
    expect(old.trace.length, length);
    second.emitNotification('active');
    expect(next.trace.last.notification, 'active');
    await tester.pumpWidget(const SizedBox());
    expect(first.disposals, 0);
    expect(second.disposals, 0);
    expect(
      TemporalRegistry.monitorOf<int, String, String, int, bool>(second),
      isNull,
    );
    await first.dispose();
    await second.dispose();
  });

  testWidgets(
    'autoInit false preserves ownership and owned to value switch releases VM',
    (tester) async {
      final owned = Vm();
      final value = Vm();
      await tester.pumpWidget(
        Scope(
          create: (_) => owned,
          autoInit: false,
          spec: emptySpec,
          child: const SizedBox(),
        ),
      );
      expect(owned.isInitialized, isFalse);
      await tester.pumpWidget(
        Scope.value(viewModel: value, spec: emptySpec, child: const SizedBox()),
      );
      await tester.pump();
      expect(owned.disposals, 1);
      await tester.pumpWidget(
        Scope(create: (_) => Vm(), spec: emptySpec, child: const SizedBox()),
      );
      expect(value.disposals, 0);
      expect(
        TemporalRegistry.monitorOf<int, String, String, int, bool>(value),
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      await value.dispose();
    },
  );

  testWidgets(
    'widget and VM safety and liveness properties report through matchers',
    (tester) async {
      final violations = await TemporalTestZone.capture(() async {
        final vm = Vm();
        await tester.pumpWidget(
          Scope(
            create: (_) => vm,
            spec: () => TemporalSpec.all([
              TemporalSpec.invariant(
                'widget-state',
                holds: (s) => !(s.widget?.isMounted == true && s.state == 1),
              ),
              TemporalSpec.leadsTo(
                'notification-response',
                trigger: (s) => s.notification == 'pending',
                target: (s) => s.notification == 'finished',
              ),
            ]),
            child: const SizedBox(),
          ),
        );
        await vm.addCompletable('increment');
        vm.emitNotification('pending');
        await tester.pumpWidget(const SizedBox());
      });
      expect(
        violations,
        containsTemporalViolation(propertyName: 'widget-state'),
      );
      expect(
        violations,
        containsTemporalViolation(propertyName: 'notification-response'),
      );
      expect(violations.first, isTemporalViolation());
    },
  );

  testWidgets(
    'V-T-SM-TMP-006: spec-bound VM omits spec: and unifies widget/VM on one '
    'monitor',
    (tester) async {
      late SpecBoundVm vm;
      await tester.pumpWidget(
        SpecScope(
          create: (_) => vm = SpecBoundVm(),
          paramKey: 'p1',
          child: const SizedBox(),
        ),
      );
      final monitor = monitorOf(vm);
      expect(vm.specBuilds, 1);
      expect(vm.monitoredAtInit, isTrue);
      expect(
        monitor.trace.any((s) => s.notification == 'spec-bound-init'),
        isTrue,
      );
      expect(
        monitor.trace.any(
          (s) => s.widget?.renderPhase == WidgetRenderPhase.idle,
        ),
        isTrue,
      );
      await vm.addCompletable('increment');
      expect(monitor.trace.any((s) => s.state == 1), isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(vm.disposals, 1);
      expect(monitor.trace.last.kind, TemporalStepKind.dispose);
      expect(
        TemporalRegistry.monitorOf<int, String, String, int, bool>(vm),
        isNull,
      );
    },
  );

  testWidgets(
    'V-T-SM-TMP-006: .value scope with omitted spec: preserves caller-attached '
    'monitor on unmount and swap',
    (tester) async {
      final first = SpecBoundVm();
      await first.init();
      final second = SpecBoundVm();
      await second.init();
      final firstObs =
          ViewModelTemporalObserver.attachHost<int, String, String, int, bool>(
            first,
            registerInRegistry: true,
          )!;
      final secondObs =
          ViewModelTemporalObserver.attachHost<int, String, String, int, bool>(
            second,
            registerInRegistry: true,
          )!;
      final firstMonitor = monitorOf(first);

      await tester.pumpWidget(
        SpecScope.value(viewModel: first, child: const SizedBox()),
      );
      await tester.pumpWidget(
        SpecScope.value(viewModel: second, child: const SizedBox()),
      );
      expect(first.disposals, 0);
      expect(monitorOf(first), same(firstMonitor));

      await tester.pumpWidget(const SizedBox());
      expect(second.disposals, 0);
      expect(monitorOf(second), same(secondObs.monitor));

      await second.addCompletable('increment');
      expect(monitorOf(second).trace.any((s) => s.state == 1), isTrue);

      firstObs.dispose();
      secondObs.dispose();
      await first.dispose();
      await second.dispose();
    },
  );

  testWidgets(
    'omitting spec: on non-spec-bound VM throws StateError in debug mode',
    (tester) async {
      await tester.pumpWidget(
        Scope(create: (_) => Vm(), child: const SizedBox()),
      );
      expect(tester.takeException(), isA<StateError>());
    },
  );

  testWidgets(
    'throwing create, .value->create failure, and sync init failure clean up '
    'safely without LateInitializationError (M10/F-08)',
    (tester) async {
      await tester.pumpWidget(
        SpecScope(
          create: (_) => throw StateError('temporal-create-boom'),
          child: const SizedBox(),
        ),
      );
      expect(tester.takeException(), isA<StateError>());
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);

      final external = SpecBoundVm();
      await external.init();
      await tester.pumpWidget(
        SpecScope.value(viewModel: external, child: const SizedBox()),
      );
      await tester.pumpWidget(
        SpecScope(
          create: (_) => throw StateError('temporal-swap-create-boom'),
          child: const SizedBox(),
        ),
      );
      expect(tester.takeException(), isA<StateError>());
      await tester.pumpWidget(const SizedBox());
      expect(external.disposals, 0);
      await external.dispose();

      final throwingInit = _ThrowingInitSpecVm();
      await tester.pumpWidget(
        TemporalViewModelScope<
          _ThrowingInitSpecVm,
          int,
          String,
          String,
          int,
          bool
        >(create: (_) => throwingInit, child: const SizedBox()),
      );
      expect(tester.takeException(), isA<StateError>());
      expect(throwingInit.isDisposed, isTrue);
      expect(
        TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
          throwingInit,
        ),
        isNull,
      );
    },
  );

  test('TemporalViewModelObserver.onCreate routes initial-state '
      'TemporalViolation via onViolation (F-16)', () {
    final seen = <TemporalViolation>[];
    final vm = SpecBoundVm();
    final observer = TemporalViewModelObserver<int, String, String, int, bool>(
      spec: () => TemporalSpec.invariant('always-false', holds: (_) => false),
      onViolation: seen.add,
    );
    observer.attachTo(vm);
    expect(seen.map((v) => v.propertyName), ['always-false']);
    observer.detachFrom(vm);
  });
}

final class _ThrowingInitSpecVm extends SpecBoundVm {
  @override
  void onInit() => throw StateError('temporal-sync-init-boom');
}
