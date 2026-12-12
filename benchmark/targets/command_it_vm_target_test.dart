import 'dart:async';

import 'package:command_it/command_it.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../view_model_harness.dart';

final class _ValueListenableListenerWidget<T> extends StatefulWidget {
  const _ValueListenableListenerWidget({
    required this.listenable,
    required this.onChanged,
    required this.child,
  });

  final ValueListenable<T> listenable;
  final void Function(T value) onChanged;
  final Widget child;

  @override
  State<_ValueListenableListenerWidget<T>> createState() =>
      _ValueListenableListenerWidgetState<T>();
}

class _ValueListenableListenerWidgetState<T>
    extends State<_ValueListenableListenerWidget<T>> {
  void _handle() => widget.onChanged(widget.listenable.value);

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_handle);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_handle);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final class _ScopeHolder extends StatefulWidget {
  const _ScopeHolder({
    super.key,
    required this.onDisposed,
    required this.onReady,
    required this.builder,
  });

  final void Function() onDisposed;
  final void Function(Command<int, int> cmd) onReady;
  final Widget Function(BuildContext context, Command<int, int> cmd) builder;

  @override
  State<_ScopeHolder> createState() => _ScopeHolderState();
}

class _ScopeHolderState extends State<_ScopeHolder> {
  late final Command<int, int> _cmd;

  @override
  void initState() {
    super.initState();
    _cmd = Command.createSync<int, int>((v) => v, initialValue: 0);
    widget.onReady(_cmd);
  }

  @override
  void dispose() {
    _cmd.dispose();
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _cmd);
}

final class _QuadValues {
  const _QuadValues(this.a, this.b, this.c, this.d);
  final int a;
  final int b;
  final int c;
  final int d;
}

/// [ViewModelBenchmarkAdapter] backed by `command_it`.
final class CommandItVmBenchmarkAdapter implements ViewModelBenchmarkAdapter {
  /// Creates a [CommandItVmBenchmarkAdapter] bound to [tester].
  CommandItVmBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readVmLockfileVersion(
            '${findVmWorkspaceRoot().path}/benchmark/.vm_runner/pubspec.lock',
            'command_it',
          );

  /// Active Flutter widget tester.
  final WidgetTester tester;

  @override
  String get targetId => 'command_it';

  @override
  String get displayName => 'command_it';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(ViewModelWorkloadConfig config) =>
      <BenchmarkCase>[
        _buildSliceRebuild50(config.opsFor('widgetSliceRebuild50')),
        _buildCommandStatusCycle(config.opsFor('commandStatusCycle')),
        _buildNotificationDelivery(config.opsFor('notificationDelivery')),
        _buildMultiSliceBatchFrame(config.opsFor('multiSliceBatchFrame')),
        _buildScopeMountChurn(config.opsFor('scopeMountChurn')),
      ];

  BenchmarkCase _buildSliceRebuild50(int ops) => BenchmarkCase.withSetup(
    name: 'widgetSliceRebuild50',
    operations: ops,
    setup: () async {
      final commands = List<Command<int, int>>.generate(
        50,
        (i) => Command.createSync<int, int>((v) => v, initialValue: 0),
      );
      var rebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: List<Widget>.generate(50, (i) {
              return ValueListenableBuilder<int>(
                valueListenable: commands[i],
                builder: (_, value, _) {
                  rebuilds++;
                  return const SizedBox.shrink();
                },
              );
            }),
          ),
        ),
      );
      return (
        commands: commands,
        getRebuilds: () => rebuilds,
        reset: () => rebuilds = 0,
      );
    },
    warmup: (state) async {
      state.commands[0].run(state.commands[0].value + 1);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final baseSum = state.commands.fold<int>(0, (acc, c) => acc + c.value);
      for (var i = 0; i < ops; i++) {
        final cmd = state.commands[i % 50];
        cmd.run(cmd.value + 1);
        await tester.pump();
      }
      final endSum = state.commands.fold<int>(0, (acc, c) => acc + c.value);
      if (endSum - baseSum != ops) {
        throw StateError('Unexpected slice sum delta');
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getRebuilds(),
      'finalValue': ops,
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      for (final c in state.commands) {
        c.dispose();
      }
      await tester.pump(const Duration(milliseconds: 60));
    },
  );

  BenchmarkCase _buildCommandStatusCycle(int ops) => BenchmarkCase.withSetup(
    name: 'commandStatusCycle',
    operations: ops,
    setup: () async {
      var count = 0;
      late final Command<Completer<void>, int> cmd;
      cmd = Command.createAsync<Completer<void>, int>((gate) async {
        await gate.future;
        return ++count;
      }, initialValue: 0);
      var busySeen = 0;
      var lastCount = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: <Widget>[
              ValueListenableBuilder<bool>(
                valueListenable: cmd.isRunning,
                builder: (_, busy, _) {
                  if (busy) busySeen++;
                  return const SizedBox.shrink();
                },
              ),
              ValueListenableBuilder<int>(
                valueListenable: cmd,
                builder: (_, val, _) {
                  lastCount = val;
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      return (
        cmd: cmd,
        getBusy: () => busySeen,
        getFinal: () => lastCount,
        reset: () => busySeen = 0,
      );
    },
    warmup: (state) async {
      final gate = Completer<void>();
      final f = state.cmd.runAsync(gate);
      await tester.pump(Duration.zero);
      gate.complete();
      await f;
      await tester.pump(Duration.zero);
      state.reset();
    },
    body: (state) async {
      state.reset();
      final startCount = state.getFinal();
      for (var i = 0; i < ops; i++) {
        final gate = Completer<void>();
        final f = state.cmd.runAsync(gate);
        await tester.pump(Duration.zero);
        gate.complete();
        await f;
        await tester.pump(Duration.zero);
      }
      if (state.getFinal() - startCount != ops) {
        throw StateError('Command count delta mismatch');
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getBusy(),
      'finalValue': ops,
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.cmd.dispose();
      await tester.pump(const Duration(milliseconds: 60));
    },
  );

  BenchmarkCase _buildNotificationDelivery(int ops) => BenchmarkCase.withSetup(
    name: 'notificationDelivery',
    operations: ops,
    setup: () async {
      final cmd = Command.createSync<int, int>((v) => v, initialValue: 0);
      var count = 0;
      var checksum = 0;
      var last = 0;
      var childRebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: _ValueListenableListenerWidget<int>(
            listenable: cmd,
            onChanged: (n) {
              count++;
              checksum = (checksum + n) & 0x3fffffff;
              last = n;
            },
            child: Builder(
              builder: (_) {
                childRebuilds++;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      return (
        cmd: cmd,
        getCount: () => count,
        getChecksum: () => checksum,
        getLast: () => last,
        getRebuilds: () => childRebuilds,
        reset: () {
          count = 0;
          checksum = 0;
          last = 0;
          childRebuilds = 0;
        },
      );
    },
    warmup: (state) async {
      state.cmd.run(1);
      await tester.pump(Duration.zero);
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        state.cmd.run(i);
        await tester.pump(Duration.zero);
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getCount(),
      'checksum': state.getChecksum(),
      'finalValue': state.getLast(),
      'widgetRebuilds': state.getRebuilds(),
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.cmd.dispose();
      await tester.pump(const Duration(milliseconds: 60));
    },
  );

  BenchmarkCase _buildMultiSliceBatchFrame(int ops) => BenchmarkCase.withSetup(
    name: 'multiSliceBatchFrame',
    operations: ops,
    setup: () async {
      final cmd = Command.createSync<int, _QuadValues>(
        (v) => _QuadValues(v, v + 1, v + 2, v + 3),
        initialValue: const _QuadValues(0, 0, 0, 0),
      );
      var rebuilds = 0;
      var checksum = 0;
      var lastTotal = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: <Widget>[
              ValueListenableBuilder<_QuadValues>(
                valueListenable: cmd,
                builder: (_, s, _) {
                  rebuilds++;
                  checksum = (checksum + s.a + s.b) & 0x3fffffff;
                  return const SizedBox.shrink();
                },
              ),
              ValueListenableBuilder<_QuadValues>(
                valueListenable: cmd,
                builder: (_, s, _) {
                  rebuilds++;
                  checksum = (checksum + s.c + s.d) & 0x3fffffff;
                  return const SizedBox.shrink();
                },
              ),
              ValueListenableBuilder<_QuadValues>(
                valueListenable: cmd,
                builder: (_, s, _) {
                  rebuilds++;
                  checksum = (checksum + s.a + s.c) & 0x3fffffff;
                  return const SizedBox.shrink();
                },
              ),
              ValueListenableBuilder<_QuadValues>(
                valueListenable: cmd,
                builder: (_, s, _) {
                  rebuilds++;
                  lastTotal = s.a + s.b + s.c + s.d;
                  checksum = (checksum + lastTotal) & 0x3fffffff;
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      return (
        cmd: cmd,
        getMetrics: () => <String, Object?>{
          'count': rebuilds,
          'checksum': checksum,
          'finalValue': lastTotal,
        },
        reset: () {
          rebuilds = 0;
          checksum = 0;
          lastTotal = 0;
        },
      );
    },
    warmup: (state) async {
      state.cmd.run(1);
      await tester.pump();
      state.cmd.run(0);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var v = 1; v <= ops; v++) {
        state.cmd.run(v);
        await tester.pump();
      }
    },
    metrics: (state) => state.getMetrics(),
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.cmd.dispose();
      await tester.pump(const Duration(milliseconds: 60));
    },
  );

  BenchmarkCase _buildScopeMountChurn(int ops) => BenchmarkCase.withSetup(
    name: 'scopeMountChurn',
    operations: ops,
    setup: () => _ScopeState(),
    warmup: (_) async {
      var disposes = 0;
      await tester.pumpWidget(
        _ScopeHolder(
          key: const ValueKey<int>(-1),
          onDisposed: () => disposes++,
          onReady: (_) {},
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 60));
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        late Command<int, int> current;
        var builtVal = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: _ScopeHolder(
              key: ValueKey<int>(i),
              onDisposed: () => state.disposes++,
              onReady: (c) => current = c,
              builder: (_, cmd) => ValueListenableBuilder<int>(
                valueListenable: cmd,
                builder: (_, val, _) {
                  builtVal = val;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        current.run(1);
        await tester.pump();
        state.finalSum += builtVal;
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 60));
    },
    metrics: (state) => <String, Object?>{
      'count': state.disposes,
      'finalValue': state.finalSum,
    },
  );
}

final class _ScopeState {
  int disposes = 0;
  int finalSum = 0;
  void reset() {
    disposes = 0;
    finalSum = 0;
  }
}

void main() {
  testWidgets('command_it ViewModel benchmark suite', (tester) async {
    final env = ViewModelBenchEnv.fromPlatform();
    await const ViewModelBenchmarkHarness().runAdapter(
      CommandItVmBenchmarkAdapter(tester),
      env: env,
    );
  });
}
