import 'dart:async';
import 'dart:collection';

import 'package:fp_cancel/contract.dart' as contracts;
import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _InterfaceController implements contracts.CancelController {
  final CancelSource _inner = CancelSource();
  final List<String> lifecycleLog = <String>[];

  @override
  contracts.CancelToken get token => _inner.token;

  @override
  bool get isCancelled => _inner.isCancelled;

  @override
  contracts.CancelReason? get reason => _inner.reason;

  @override
  Future<contracts.CancelReason> get whenCancelled => _inner.whenCancelled;

  @override
  contracts.CancelListener addListener(contracts.CancelListener onCancel) =>
      _inner.addListener(onCancel);

  @override
  void cancel([contracts.CancelReason? reason]) {
    lifecycleLog.add('cancel:${reason ?? 'default'}');
    _inner.cancel(reason);
  }

  @override
  void dispose() {
    lifecycleLog.add('dispose');
    _inner.dispose();
  }
}

final class _CustomController extends CancelControllerBase {
  _CustomController({
    super.parent,
    super.onListenerError,
    this.throwInOnCancel = false,
    this.throwInOnDispose = false,
  });

  final bool throwInOnCancel;
  final bool throwInOnDispose;
  int onCancelCalls = 0;
  bool wasCancelledInsideHook = false;
  CancelReason? hookReason;
  int onDisposeCalls = 0;

  @override
  void onCancel(CancelReason reason) {
    onCancelCalls++;
    wasCancelledInsideHook = isCancelled;
    hookReason = reason;
    if (throwInOnCancel) {
      throw StateError('onCancel-hook-error');
    }
  }

  @override
  void onDispose() {
    onDisposeCalls++;
    if (throwInOnDispose) {
      throw StateError('onDispose-hook-error');
    }
  }
}

final class _CustomLazyToken extends CancelTokenBase {
  _CustomLazyToken({super.onListenerError});

  int attachCalls = 0;
  int nonTerminalDetachCalls = 0;
  int terminalDetachCalls = 0;
  bool attached = false;
  bool throwOnAttach = false;
  CancelReason? completeDuringAttachWith;
  CancelReason? polledReason;

  @override
  CancelReason? pollReason() => polledReason;

  @override
  void onAttach() {
    attachCalls++;
    attached = true;
    if (throwOnAttach) {
      attached = false;
      throw StateError('attach-failed');
    }
    final immediate = completeDuringAttachWith;
    if (immediate != null) {
      completeCancel(immediate);
    }
  }

  @override
  void onDetach({required bool terminal}) {
    attached = false;
    if (terminal) {
      terminalDetachCalls++;
    } else {
      nonTerminalDetachCalls++;
    }
  }
}

enum _BaseOp {
  attachListener,
  detachListener,
  waitInZone,
  enableAttachThrow,
  disableAttachThrow,
  setPolledReason,
  poll,
  complete,
}

void main() {
  group('V-T-FP-CNL-006 Extensible contracts & custom controllers/tokens', () {
    test('contract.dart exports pure contracts and CancelScope.withController '
        'drives custom CancelController', () async {
      expect(identical(contracts.CancelToken.never, CancelToken.never), isTrue);
      expect(CancelSource(), isA<contracts.CancelController>());
      expect(CancelSource(), isA<CancelControllerBase>());

      // Sync fast path, dispose-before-cancel order, and custom exitReason.
      final syncCtrl = _InterfaceController();
      final out = CancelScope.withController<int>(syncCtrl, (scope) {
        expect(scope.isCancelled, isFalse);
        return scope.runTask(CancelTask.value(21).map((n) => n * 2)) as int;
      }, exitReason: const contracts.ExternalCancelReason('custom-exit'));
      expect(out, 42);
      expect(out, isNot(isA<Future<Object?>>()));
      expect(syncCtrl.isCancelled, isTrue);
      expect(syncCtrl.lifecycleLog, [
        'dispose',
        'cancel:ExternalCancelReason(cause: custom-exit, message: null)',
      ]);

      // Sync throw triggers dispose then cancel with DisposedCancelReason.
      final throwCtrl = _InterfaceController();
      expect(
        () => CancelScope.withController<void>(throwCtrl, (_) {
          throw StateError('scope-abort');
        }),
        throwsStateError,
      );
      expect(throwCtrl.lifecycleLog, [
        'dispose',
        'cancel:DisposedCancelReason()',
      ]);

      // Async scope + lattice composition with custom CancelController token.
      final asyncCtrl = _InterfaceController();
      final peer = CancelSource();
      final joined = asyncCtrl.token | peer.token;
      var joinedFired = false;
      joined.addListener(() => joinedFired = true);

      final asyncVal = await CancelScope.withController<String>(asyncCtrl, (
        scope,
      ) async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return scope.isCancelled ? 'cancelled' : 'completed';
      });
      expect(asyncVal, 'completed');
      expect(asyncCtrl.isCancelled, isTrue);
      expect(joined.isCancelled, isTrue);
      expect(joinedFired, isTrue);
      expect(asyncCtrl.lifecycleLog, [
        'dispose',
        'cancel:DisposedCancelReason()',
      ]);
    });

    test('CancelControllerBase isolates onCancel errors, enforces idempotent '
        'onDispose, and shields .token', () async {
      final parent = CancelSource();
      final errors = <Object>[];
      final ctrl = _CustomController(
        parent: parent.token,
        onListenerError: (err, _) => errors.add(err),
        throwInOnCancel: true,
      );

      expect(ctrl.token, isNot(isA<CancelController>()));
      expect(ctrl.token, isNot(isA<CancelControllerBase>()));

      var listenerFired = false;
      ctrl.token.addListener(() => listenerFired = true);
      final waitFuture = ctrl.whenCancelled;

      parent.cancel(const ExternalCancelReason('parent-fire'));
      parent.cancel(const ExternalCancelReason('second-ignored'));

      expect(ctrl.onCancelCalls, 1);
      expect(ctrl.wasCancelledInsideHook, isTrue);
      expect(ctrl.hookReason, const ExternalCancelReason('parent-fire'));
      expect(errors, [isA<StateError>()]);
      expect(listenerFired, isTrue);
      expect(await waitFuture, const ExternalCancelReason('parent-fire'));

      // onDispose runs at most once even after multiple dispose calls.
      ctrl.dispose();
      ctrl.dispose();
      expect(ctrl.onDisposeCalls, 1);

      // dispose() alone detaches parent without cancelling.
      final p2 = CancelSource();
      final c2 = _CustomController(parent: p2.token);
      c2.dispose();
      p2.cancel();
      expect(c2.isCancelled, isFalse);
      expect(c2.onCancelCalls, 0);
      expect(c2.onDisposeCalls, 1);

      // onDispose errors are isolated like onCancel and run at most once.
      final disposeErrors = <Object>[];
      final c3 = _CustomController(
        onListenerError: (err, _) => disposeErrors.add(err),
        throwInOnDispose: true,
      );
      c3.dispose();
      c3.dispose();
      expect(c3.onDisposeCalls, 1);
      expect(disposeErrors, [isA<StateError>()]);
    });

    test(
      'CancelTokenBase enforces 0->1 attach, 1->0 detach, terminal detach, '
      'atomic attach rollback, pollReason, and dead-zone isolation',
      () async {
        final errors = <Object>[];
        final custom = _CustomLazyToken(
          onListenerError: (err, _) => errors.add(err),
        );

        // Construction attaches nothing; view & factory tokens stay opaque.
        expect(custom.attachCalls, 0);
        expect(custom.hasObservers, isFalse);
        expect(custom.token, isNot(isA<CancelTokenBase>()));

        final a = CancelSource();
        final b = CancelSource();
        expect(a.token | b.token, isNot(isA<CancelTokenBase>()));
        expect(a.token & b.token, isNot(isA<CancelTokenBase>()));
        expect(
          CancelToken.timeout(const Duration(seconds: 5)),
          isNot(isA<CancelTokenBase>()),
        );
        expect(
          CancelToken.fromFuture(Completer<void>().future),
          isNot(isA<CancelTokenBase>()),
        );

        // Atomic rollback on 0 -> 1 attach throw for listeners and waiters.
        custom.throwOnAttach = true;
        expect(() => custom.addListener(() {}), throwsStateError);
        expect(custom.hasListeners, isFalse);
        expect(custom.hasObservers, isFalse);
        expect(custom.attached, isFalse);

        expect(() => custom.whenCancelled, throwsStateError);
        expect(custom.hasWaiters, isFalse);
        expect(custom.hasObservers, isFalse);
        expect(custom.attached, isFalse);

        // Recovery: 0 -> 1 attaches once; 1 -> 0 detaches reversibly.
        custom.throwOnAttach = false;
        var fires1 = 0;
        var fires2 = 0;
        final off1 = custom.token.addListener(() => fires1++);
        final off2 = custom.token.addListener(() => fires2++);
        expect(
          custom.attachCalls,
          3,
        ); // 2 failed attempts + 1 successful attach.
        expect(custom.attached, isTrue);
        expect(custom.hasListeners, isTrue);

        off1();
        expect(custom.nonTerminalDetachCalls, 0);
        expect(custom.attached, isTrue);

        off2();
        expect(custom.nonTerminalDetachCalls, 1);
        expect(custom.terminalDetachCalls, 0);
        expect(custom.attached, isFalse);
        expect(custom.hasObservers, isFalse);

        // Re-attach, dead-zone isolation, and error-isolated settlement.
        final fake = _ManualZone();
        var liveRuns = 0;
        custom.addListener(() => throw ArgumentError('custom-token-err'));
        custom.addListener(() => liveRuns++);
        expect(custom.attachCalls, 4);
        expect(custom.attached, isTrue);

        await fake.run(() async {
          unawaited(custom.whenCancelled);
        });
        final liveWait = custom.whenCancelled;

        custom.completeCancel(const ExternalCancelReason('done'));
        custom.completeCancel(const ExternalCancelReason('ignored'));

        expect(custom.terminalDetachCalls, 1);
        expect(custom.attached, isFalse);
        expect(custom.hasObservers, isFalse);
        expect(
          await liveWait.timeout(const Duration(seconds: 2)),
          const ExternalCancelReason('done'),
        );
        expect(liveRuns, 1);
        expect(fires1, 0);
        expect(fires2, 0);
        expect(errors, [isA<ArgumentError>()]);

        // Sync completion inside onAttach settles without double dispatch.
        final syncOnAttach = _CustomLazyToken()
          ..completeDuringAttachWith = const ExternalCancelReason(
            'sync-attach',
          );
        var syncAttachFires = 0;
        syncOnAttach.addListener(() => syncAttachFires++);
        expect(syncAttachFires, 1);
        expect(syncOnAttach.terminalDetachCalls, 1);
        expect(syncOnAttach.hasObservers, isFalse);

        // Zero-listener pollReason never triggers onAttach.
        final polledOnly = _CustomLazyToken()
          ..polledReason = const ExternalCancelReason('polled');
        expect(polledOnly.isCancelled, isTrue);
        expect(polledOnly.reason, const ExternalCancelReason('polled'));
        expect(polledOnly.attachCalls, 0);

        // Attached pollReason latches and calls terminal onDetach.
        final polledAttached = _CustomLazyToken();
        var attachedPollListener = 0;
        polledAttached.addListener(() => attachedPollListener++);
        expect(polledAttached.attachCalls, 1);
        polledAttached.polledReason = const ExternalCancelReason('polled-live');
        expect(polledAttached.isCancelled, isTrue);
        expect(polledAttached.terminalDetachCalls, 1);
        expect(attachedPollListener, 1);
      },
    );

    test(
      'PBT sequences preserve CancelTokenBase attach/detach/rollback invariants',
      () {
        final seqGen = Gen.list(
          Gen.enumValue(_BaseOp.values),
          minLength: 1,
          maxLength: 24,
        );

        forAll(
          seqGen,
          (List<_BaseOp> ops) {
            final token = _CustomLazyToken();
            final detaches = <CancelListener>[];
            var zonesHaveWaiter = false;

            for (final op in ops) {
              final hadObservers = detaches.isNotEmpty || zonesHaveWaiter;
              switch (op) {
                case _BaseOp.attachListener:
                  try {
                    final off = token.addListener(() {});
                    if (!token.isCancelled) {
                      detaches.add(off);
                    }
                  } on StateError {
                    // Only expected when unattached, uncancelled, and throwing.
                    expect(hadObservers, isFalse);
                    expect(token.hasObservers, isFalse);
                    expect(token.attached, isFalse);
                  }
                case _BaseOp.detachListener:
                  if (detaches.isNotEmpty) {
                    detaches.removeLast()();
                  }
                case _BaseOp.waitInZone:
                  try {
                    unawaited(token.whenCancelled);
                    if (!token.isCancelled) {
                      zonesHaveWaiter = true;
                    }
                  } on StateError {
                    expect(hadObservers, isFalse);
                    expect(token.hasObservers, isFalse);
                    expect(token.attached, isFalse);
                  }
                case _BaseOp.enableAttachThrow:
                  token.throwOnAttach = true;
                case _BaseOp.disableAttachThrow:
                  token.throwOnAttach = false;
                case _BaseOp.setPolledReason:
                  token.polledReason ??= const ExternalCancelReason('poll');
                case _BaseOp.poll:
                  token.isCancelled;
                  if (token.isCancelled) {
                    detaches.clear();
                    zonesHaveWaiter = false;
                  }
                case _BaseOp.complete:
                  token.completeCancel(const ExternalCancelReason('complete'));
                  detaches.clear();
                  zonesHaveWaiter = false;
              }

              if (token.isCancelled) {
                expect(token.attached, isFalse);
                expect(token.hasObservers, isFalse);
              } else {
                final expectedObserved = detaches.isNotEmpty || zonesHaveWaiter;
                expect(token.hasObservers, expectedObserved);
                expect(token.attached, expectedObserved);
              }
            }
          },
          runs: 150,
          seed: 0xCA4CE6,
        );
      },
    );
  });
}

final class _ManualZone {
  _ManualZone() {
    zone = Zone.current.fork(
      specification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, callback) {
          _queue.add(callback);
        },
      ),
    );
  }

  late final Zone zone;
  final Queue<void Function()> _queue = Queue<void Function()>();

  Future<T> run<T>(Future<T> Function() body) async {
    final future = zone.run(body);
    var done = false;
    late T value;
    Object? error;
    StackTrace? stackTrace;
    unawaited(
      future.then<void>(
        (v) {
          value = v;
          done = true;
        },
        onError: (Object e, StackTrace s) {
          error = e;
          stackTrace = s;
          done = true;
        },
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!done) {
      while (_queue.isNotEmpty && !done) {
        _queue.removeFirst()();
      }
      if (done) break;
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Zone body timed out.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    if (error != null) Error.throwWithStackTrace(error!, stackTrace!);
    return value;
  }
}
