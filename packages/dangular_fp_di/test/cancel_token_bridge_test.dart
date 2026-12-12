import 'dart:async';

import 'package:dangular_fp_di/dangular_fp_di.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

final class _Wait extends Command<int, bool> {
  final started = Completer<void>();
  final canceled = Completer<void>();
  @override
  Type get eventType => bool;
  @override
  Future<void> execute(CommandContext<int, bool> context) async {
    final detach = context.cancelToken.addListener(canceled.complete);
    started.complete();
    await canceled.future;
    expect(context.cancelToken.isCancelled, isTrue);
    context.emit(99);
    detach();
  }
}

final class _Machine extends CommandStateMachine<int, bool> {
  _Machine(CancelToken token, this.command)
    : super(initialState: 0, parentCancelToken: token) {
    on(command);
  }
  final _Wait command;
}

void main() {
  group('V-T-BD-FPDI-001', () {
    test(
      'already canceled source yields an immediately canceled read-only token',
      () {
        final source = CancellationController()..cancel();
        final token = cancelTokenFromFpDi(source.token);
        expect(token.isCancelled, isTrue);
        expect(
          token.reason,
          const ExternalCancelReason(null, 'fp_di activation canceled'),
        );
        expect(token, isNot(isA<CancelTokenController>()));
        var calls = 0;
        token.addListener(() => calls++);
        expect(calls, 1);
      },
    );

    test(
      'live cancellation forwards once and listener removal works',
      () async {
        final source = CancellationController();
        final token = cancelTokenFromFpDi(source.token);
        var calls = 0;
        var removed = 0;
        token.addListener(() => calls++);
        final detach = token.addListener(() => removed++);
        detach();
        expect(token.isCancelled, isFalse);
        source.cancel();
        source.cancel();
        await source.token.whenCanceled;
        expect(token.isCancelled, isTrue);
        expect(
          token.reason,
          const ExternalCancelReason(null, 'fp_di activation canceled'),
        );
        expect(calls, 1);
        expect(removed, 0);
        token.addListener(() => calls++);
        expect(calls, 2);
      },
    );

    test(
      'bridged token composes algebraically with other CancelTokens',
      () async {
        final source = CancellationController();
        final manual = CancelTokenController();
        final combined = cancelTokenFromFpDi(source.token) | manual.token;
        var cancelled = false;
        combined.addListener(() => cancelled = true);
        expect(cancelled, isFalse);

        source.cancel();
        await combined.whenCancelled;
        expect(cancelled, isTrue);
        expect(
          combined.reason,
          const ExternalCancelReason(null, 'fp_di activation canceled'),
        );
      },
    );

    test('adapter cleanup is idempotent and stops forwarding', () async {
      final source = CancellationController();
      final adapter = FpDiCancelTokenAdapter(source.token);
      adapter.dispose();
      adapter.dispose();
      source.cancel();
      await source.token.whenCanceled;
      expect(adapter.token.isCancelled, isFalse);
    });

    test(
      'scope cancellation cancels a running command cooperatively',
      () async {
        final command = _Wait();
        final scope = Scope(
          module: Module(
            components: [
              stateMachineComponent<_Machine>(
                dependency: dangularCancelToken().map(
                  (token) => _Machine(token, command),
                ),
              ),
            ],
          ),
        );
        await scope.initialize();
        final machine = scope.get<_Machine>();
        final done = machine.addCompletable(true);
        await command.started.future;
        await scope.dispose();
        await command.canceled.future;
        await done;
        expect(machine.state.value, 0);
        expect(machine.isDisposed, isTrue);
      },
    );
  });
}
