import 'dart:async';
import 'dart:collection';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:test/test.dart';

void main() {
  group('V-T-FP-CNL-001 Bounded distributive CancelToken lattice', () {
    test('identities, absorption, flattening, and diamond deduplication', () {
      final a = CancelSource();
      final b = CancelSource();
      final c = CancelSource();
      final cancelledA = CancelToken.cancelled(
        const ExternalCancelReason('top', 'already cancelled'),
      );

      // Join bottom identity & top absorption (preserve compound identity).
      expect(identical(a.token | CancelToken.never, a.token), isTrue);
      expect(identical(CancelToken.never | a.token, a.token), isTrue);
      expect(identical(a.token | a.token, a.token), isTrue);
      final compound = a.token | b.token;
      expect(identical(compound | CancelToken.never, compound), isTrue);
      expect(CancelToken.any([]), same(CancelToken.never));
      expect((a.token | cancelledA).isCancelled, isTrue);
      expect((a.token | cancelledA).reason, cancelledA.reason);

      // Meet top identity & bottom absorption.
      expect(identical(a.token & CancelToken.never, CancelToken.never), isTrue);
      expect(identical(CancelToken.never & a.token, CancelToken.never), isTrue);
      expect(identical(a.token & CancelToken.cancelled(), a.token), isTrue);
      expect(identical(CancelToken.cancelled() & a.token, a.token), isTrue);
      expect(identical(a.token & a.token, a.token), isTrue);
      final meetCompound = a.token & b.token;
      expect(
        identical(meetCompound & CancelToken.cancelled(), meetCompound),
        isTrue,
      );
      expect(CancelToken.all([]).isCancelled, isTrue);

      // Nested flattening & first-wins reason preservation.
      final flatAny = CancelToken.any([
        CancelToken.any([a.token, CancelToken.never]),
        b.token,
        a.token,
      ]);
      var flatCalls = 0;
      flatAny.addListener(() => flatCalls++);
      a.cancel(const ExternalCancelReason('first'));
      expect(flatAny.isCancelled, isTrue);
      expect(flatAny.reason, const ExternalCancelReason('first'));
      expect(flatCalls, 1);

      // Diamond deduplication: (c | b) & (c | d) fires once when c cancels.
      final d = CancelSource();
      final diamond = (c.token | b.token) & (c.token | d.token);
      var diamondCalls = 0;
      diamond.addListener(() => diamondCalls++);
      c.cancel(const ExternalCancelReason('shared'));
      expect(diamond.isCancelled, isTrue);
      expect(diamondCalls, 1);
      expect(
        diamond.reason,
        const CombinedCancelReason([
          ExternalCancelReason('shared'),
          ExternalCancelReason('shared'),
        ]),
      );
    });

    test('meet (& / all) combines reasons and detaches lazily', () {
      final a = CancelSource();
      final b = CancelSource();
      final both = a.token & b.token;
      var fired = 0;
      final detach = both.addListener(() => fired++);
      detach();
      a.cancel(const ExternalCancelReason('a'));
      expect(both.isCancelled, isFalse);
      b.cancel(const ExternalCancelReason('b'));
      expect(both.isCancelled, isTrue);
      expect(
        both.reason,
        const CombinedCancelReason([
          ExternalCancelReason('a'),
          ExternalCancelReason('b'),
        ]),
      );
      expect(fired, 0);
    });

    test('timeout and fromFuture leaves enforce lazy timer cleanup', () async {
      final zero = CancelToken.timeout(Duration.zero);
      expect(zero.isCancelled, isTrue);
      expect(zero.reason, const TimedOutCancelReason(Duration.zero));

      // Long timeout joined with manual parent cancels timer when parent fires.
      final parent = CancelSource();
      final guarded =
          parent.token | CancelToken.timeout(const Duration(minutes: 5));
      var triggered = false;
      guarded.addListener(() => triggered = true);
      parent.cancel(const ExternalCancelReason('early'));
      expect(triggered, isTrue);
      expect(guarded.reason, const ExternalCancelReason('early'));

      // Short timeout expires with TimedOutCancelReason.
      final short = CancelToken.timeout(const Duration(milliseconds: 15));
      expect(
        await short.whenCancelled,
        const TimedOutCancelReason(Duration(milliseconds: 15)),
      );

      // Detaching before expiry cancels internal timer cleanly.
      final detached = CancelToken.timeout(const Duration(minutes: 5));
      final off = detached.addListener(() {});
      off();
      expect(detached.isCancelled, isFalse);

      // fromFuture normal & error settlements.
      final c1 = Completer<void>();
      final f1 = CancelToken.fromFuture(
        c1.future,
        reason: const ExternalCancelReason('done'),
      );
      c1.complete();
      expect(await f1.whenCancelled, const ExternalCancelReason('done'));

      final c2 = Completer<void>();
      final f2 = CancelToken.fromFuture(c2.future);
      c2.completeError(StateError('boom'));
      final err = await f2.whenCancelled;
      expect((err as ExternalCancelReason).cause, isA<StateError>());
    });
  });

  group('V-T-FP-CNL-002 CancelSource & CancelScope lifecycle', () {
    test('propagation is immediate, mutation-safe, and error-isolated', () {
      final parent = CancelSource();
      final child = CancelSource(parent: parent.token);
      final calls = <String>[];
      late CancelListener remove;
      child.addListener(() {
        expect(child.isCancelled, isTrue);
        calls.add('first');
        remove();
        child.cancel();
        child.addListener(() => calls.add('immediate'));
      });
      remove = child.addListener(() => calls.add('second'));
      parent.cancel(const DisposedCancelReason());
      parent.cancel();
      expect(calls, ['first', 'immediate', 'second']);
      expect(child.reason, const DisposedCancelReason());
      expect(child.token, isNot(isA<CancelSource>()));
      child.dispose();

      // Detach keeps child independent; listener error preserves other callers.
      final p2 = CancelSource();
      final c2 = CancelSource(parent: p2.token);
      c2.dispose();
      p2.cancel();
      expect(c2.isCancelled, isFalse);

      // Listener isolation never rethrows from cancel() or late addListener(),
      // forwarding every error to onListenerError or Zone.current.
      final captured = <Object>[];
      final isolated = CancelSource(
        onListenerError: (error, _) => captured.add(error),
      );
      var reachedSecond = false;
      isolated.addListener(() => throw StateError('listener-err-1'));
      isolated.addListener(() => reachedSecond = true);
      isolated.addListener(() => throw ArgumentError('listener-err-2'));
      isolated.cancel();
      expect(reachedSecond, isTrue);
      expect(captured, [isA<StateError>(), isA<ArgumentError>()]);

      isolated.addListener(() => throw RangeError('late-listener-err'));
      expect(captured.length, 3);
      expect(captured.last, isA<RangeError>());

      final zoneErrors = <Object>[];
      runZonedGuarded(() {
        final unguarded = CancelSource();
        var secondRan = false;
        unguarded.addListener(() => throw StateError('zone-err'));
        unguarded.addListener(() => secondRan = true);
        unguarded.cancel();
        expect(secondRan, isTrue);

        final out = CancelScope.run<int>((scope) {
          scope.token.addListener(() => throw StateError('scope-exit-err'));
          return 99;
        });
        expect(out, 99);
      }, (error, _) => zoneErrors.add(error));
      expect(zoneErrors, [isA<StateError>(), isA<StateError>()]);

      expect(
        () => isolated.token.throwIfCancelled(),
        throwsA(isA<CancelledException>()),
      );
    });

    test(
      'fast-paths, 1-element combinators, CancelScope.withTimeout, and '
      'parent-child sources route listener errors strictly to own handler',
      () async {
        final zoneErrors = <Object>[];
        await runZonedGuarded(() async {
          // 1. cancelled() & non-positive timeout() route to onListenerError.
          final cancelledErrors = <Object>[];
          CancelToken.cancelled(
            const ExternalCancelReason('done'),
            (err, _) => cancelledErrors.add(err),
          ).addListener(() => throw StateError('cancelled-fastpath'));
          expect(cancelledErrors, [isA<StateError>()]);

          final timeoutErrors = <Object>[];
          CancelToken.timeout(
            Duration.zero,
            onListenerError: (err, _) => timeoutErrors.add(err),
          ).addListener(() => throw ArgumentError('zero-timeout'));
          CancelToken.timeout(
            const Duration(milliseconds: -5),
            onListenerError: (err, _) => timeoutErrors.add(err),
          ).addListener(() => throw RangeError('negative-timeout'));
          expect(timeoutErrors, [isA<ArgumentError>(), isA<RangeError>()]);

          // 2. any/all already-cancelled & 1-element shortcuts isolate errors
          //    without triggering the inner source's error handler.
          final innerErrors = <Object>[];
          final inner = CancelSource(
            onListenerError: (err, _) => innerErrors.add(err),
          );
          final already = CancelToken.cancelled(
            const ExternalCancelReason('already'),
          );

          final anyCancelledErrors = <Object>[];
          CancelToken.any(
            [already, inner.token],
            onListenerError: (err, _) => anyCancelledErrors.add(err),
          ).addListener(() => throw StateError('any-already'));
          CancelToken.any(
            [inner.token, inner.token],
            onListenerError: (err, _) => anyCancelledErrors.add(err),
          ).addListener(() => throw ArgumentError('any-flat-1'));

          final anySingleErrors = <Object>[];
          final anySingle = CancelToken.any([
            inner.token,
            CancelToken.never,
          ], onListenerError: (err, _) => anySingleErrors.add(err));
          expect(identical(anySingle, inner.token), isFalse);
          expect(
            identical(inner.token | CancelToken.never, inner.token),
            isTrue,
          );
          anySingle.addListener(() => throw RangeError('any-single'));

          final allErrors = <Object>[];
          CancelToken.all(
            const [],
            onListenerError: (err, _) => allErrors.add(err),
          ).addListener(() => throw StateError('all-empty'));
          CancelToken.all([
            already,
            CancelToken.cancelled(const ExternalCancelReason('already-2')),
          ], onListenerError: (err, _) => allErrors.add(err)).addListener(
            () => throw ArgumentError('all-all-cancelled'),
          );
          final allSingle = CancelToken.all([
            inner.token,
            already,
          ], onListenerError: (err, _) => allErrors.add(err));
          var allSiblingRan = false;
          allSingle.addListener(() => throw RangeError('all-single'));
          allSingle.addListener(() => allSiblingRan = true);

          // Child source isolates errors from parent's onListenerError.
          final childErrors = <Object>[];
          final child = CancelSource(
            parent: inner.token,
            onListenerError: (err, _) => childErrors.add(err),
          );
          child.token.addListener(() => throw FormatException('child-only'));

          inner.cancel(const ExternalCancelReason('trigger-all'));

          expect(allSiblingRan, isTrue);
          expect(anyCancelledErrors, [isA<StateError>(), isA<ArgumentError>()]);
          expect(anySingleErrors, [isA<RangeError>()]);
          expect(allErrors, [
            isA<StateError>(),
            isA<ArgumentError>(),
            isA<RangeError>(),
          ]);
          expect(childErrors, [isA<FormatException>()]);
          expect(innerErrors, isEmpty);

          // Pre-cancelled already-cancelled any/all branches after inner.cancel().
          final postAnyErrors = <Object>[];
          CancelToken.any(
            [inner.token],
            onListenerError: (err, _) => postAnyErrors.add(err),
          ).addListener(() => throw StateError('post-any'));
          CancelToken.all(
            [inner.token, inner.token],
            onListenerError: (err, _) => postAnyErrors.add(err),
          ).addListener(() => throw ArgumentError('post-all'));
          expect(postAnyErrors, [isA<StateError>(), isA<ArgumentError>()]);

          // 3. CancelScope.withTimeout routes errors to onListenerError.
          final scopeTimeoutErrors = <Object>[];
          final syncVal = CancelScope.withTimeout<int>(
            const Duration(minutes: 5),
            (token) {
              token.addListener(() => throw StateError('scope-sync-err'));
              return 12;
            },
            onListenerError: (err, _) => scopeTimeoutErrors.add(err),
          );
          expect(syncVal, 12);

          await expectLater(
            CancelScope.withTimeout<int>(const Duration(milliseconds: 10), (
                  token,
                ) {
                  token.addListener(
                    () => throw ArgumentError('scope-async-err'),
                  );
                  return Completer<int>().future;
                }, onListenerError: (err, _) => scopeTimeoutErrors.add(err))
                as Future<int>,
            throwsA(isA<CancelledException>()),
          );
          expect(scopeTimeoutErrors, [isA<StateError>(), isA<ArgumentError>()]);
        }, (error, _) => zoneErrors.add(error));
        expect(zoneErrors, isEmpty);
      },
    );

    test('CancelScope cleans up on exit, child links, and timeouts', () async {
      // Sync fast path does not allocate a Future and cancels token on exit.
      late CancelToken capturedSync;
      final syncResult = CancelScope.run<int>((scope) {
        capturedSync = scope.token;
        expect(scope.isCancelled, isFalse);
        expect(scope.reason, isNull);
        return scope.runTask(CancelTask.value(42)) as int;
      });
      expect(syncResult, 42);
      expect(capturedSync.isCancelled, isTrue);
      expect(capturedSync.reason, const DisposedCancelReason());

      // Async scope cancels with custom exitReason on exit and on thrown error.
      late CancelToken capturedAsync;
      late CancelToken capturedChild;
      final asyncResult = await CancelScope.run<String>(
        (scope) async {
          capturedAsync = scope.token;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return scope.child<String>((child) {
            capturedChild = child.token;
            return 'ok';
          });
        },
        timeout: const Duration(minutes: 5),
        exitReason: const ExternalCancelReason('done'),
      );
      expect(asyncResult, 'ok');
      expect(capturedAsync.reason, const ExternalCancelReason('done'));
      expect(capturedChild.reason, const DisposedCancelReason());

      // Active child scope receives parent scope cancellation synchronously.
      late CancelToken activeChildToken;
      await CancelScope.run<void>((scope) async {
        final scopeDone = scope.whenCancelled;
        await scope.child<void>((child) {
          activeChildToken = child.token;
          scope.cancel(const ExternalCancelReason('parent-cancelled'));
          expect(child.isCancelled, isTrue);
          expect(child.reason, const ExternalCancelReason('parent-cancelled'));
        });
        expect(await scopeDone, const ExternalCancelReason('parent-cancelled'));
      });
      expect(
        activeChildToken.reason,
        const ExternalCancelReason('parent-cancelled'),
      );

      late CancelToken errorScopeToken;
      expect(
        () => CancelScope.run<void>((scope) {
          errorScopeToken = scope.token;
          throw StateError('scope-fail');
        }),
        throwsStateError,
      );
      expect(errorScopeToken.isCancelled, isTrue);
      expect(errorScopeToken.reason, const DisposedCancelReason());

      // Parent cancel propagates into CancelScope and withTimeout rejects fast.
      final parent = CancelSource();
      await CancelScope.run<void>(
        (scope) async {
          parent.cancel(const ExternalCancelReason('outer-abort'));
          expect(scope.isCancelled, isTrue);
          expect(scope.reason, const ExternalCancelReason('outer-abort'));
        },
        parent: parent.token,
        timeout: const Duration(minutes: 5),
      );

      final fastTimeout = CancelScope.withTimeout<int>(
        const Duration(minutes: 5),
        (token) => 7,
      );
      expect(fastTimeout, 7);

      await expectLater(
        CancelScope.withTimeout<int>(
              const Duration(milliseconds: 15),
              (_) => Completer<int>().future,
            )
            as Future<int>,
        throwsA(
          isA<CancelledException>().having(
            (e) => e.reason,
            'reason',
            isA<TimedOutCancelReason>(),
          ),
        ),
      );
    });

    test(
      'dead zone waiter never stalls live zone whenCancelled on source',
      () async {
        final fake = _ManualZone();
        final source = CancelSource();
        late Future<CancelReason> deadWait;
        await fake.run(() async {
          deadWait = source.token.whenCancelled;
        });
        unawaited(deadWait);

        final liveWait = source.token.whenCancelled;
        source.cancel(const ExternalCancelReason('live-zone'));
        expect(
          await liveWait.timeout(const Duration(seconds: 2)),
          const ExternalCancelReason('live-zone'),
        );

        // Polling strictly within an isolated manual zone settles without
        // external help.
        final zonedSource = CancelSource();
        await fake.runStrict(() async {
          final waiting = zonedSource.token.whenCancelled;
          zonedSource.cancel(const DisposedCancelReason());
          expect(await waiting, const DisposedCancelReason());
        });
      },
    );

    test(
      'dead zone waiter never stalls composite lattice whenCancelled',
      () async {
        final fake = _ManualZone();
        final a = CancelSource();
        final b = CancelSource();
        final anyToken = a.token | b.token;
        final allToken = a.token & b.token;
        final timeoutToken = CancelToken.timeout(
          const Duration(milliseconds: 15),
        );

        await fake.run(() async {
          unawaited(anyToken.whenCancelled);
          unawaited(allToken.whenCancelled);
          unawaited(timeoutToken.whenCancelled);
        });

        final liveAny = anyToken.whenCancelled;
        final liveAll = allToken.whenCancelled;
        final liveTimeout = timeoutToken.whenCancelled;

        a.cancel(const ExternalCancelReason('a'));
        expect(
          await liveAny.timeout(const Duration(seconds: 2)),
          const ExternalCancelReason('a'),
        );

        b.cancel(const ExternalCancelReason('b'));
        expect(
          await liveAll.timeout(const Duration(seconds: 2)),
          const CombinedCancelReason([
            ExternalCancelReason('a'),
            ExternalCancelReason('b'),
          ]),
        );

        expect(
          await liveTimeout.timeout(const Duration(seconds: 2)),
          const TimedOutCancelReason(Duration(milliseconds: 15)),
        );
      },
    );
  });

  group('V-T-FP-CNL-003 CancelTask<T> composition & concurrency', () {
    test('sync fast path, zip2/all, and short-circuiting work cleanly', () {
      final syncTask = CancelTask.zip2(
        CancelTask.value('v42').map((s) => s.length),
        CancelTask.of(() => 'v42'.codeUnits.first),
      ).map((p) => p.$1 + p.$2);

      final out = syncTask.run();
      expect(out, 3 + 'v'.codeUnitAt(0));

      final batchSync = CancelTask.all([
        CancelTask.value(1),
        CancelTask.of(() => 2),
        CancelTask.value(3),
      ]).map((list) => list.reduce((a, b) => a + b));
      expect(batchSync.run(CancelToken.never), 6);

      var ranSecond = false;
      final source = CancelSource();
      final gated =
          CancelTask<int>((token) {
            source.cancel(const ExternalCancelReason('mid-step'));
            return 1;
          }).map((n) {
            ranSecond = true;
            return n + 1;
          });
      expect(
        () => gated.run(source.token),
        throwsA(
          isA<CancelledException>().having(
            (e) => e.reason,
            'reason',
            const ExternalCancelReason('mid-step'),
          ),
        ),
      );
      expect(ranSecond, isFalse);
    });

    test(
      'withTimeout/onCancel recover locally while zip2/all cancel siblings',
      () async {
        final recovered =
            CancelTask<int>((token) async {
                  await Completer<void>().future;
                  return 100;
                })
                .withTimeout(const Duration(milliseconds: 15))
                .onCancel(
                  (_, reason) => reason is TimedOutCancelReason ? -7 : 0,
                );

        expect(await recovered.run(), -7);

        // Outer cancel bypasses local onCancel recovery.
        final outer = CancelSource();
        final pending = recovered.run(outer.token) as Future<int>;
        outer.cancel(const ExternalCancelReason('outer'));
        await expectLater(pending, throwsA(isA<CancelledException>()));

        // zip2 cancels sibling on error without leaking unhandled errors.
        final siblingCancelled = Completer<CancelReason?>();
        final failing = CancelTask<int>((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          throw StateError('branch-fail');
        });
        final slow = CancelTask<int>((token) async {
          final completer = Completer<int>();
          token.addListener(() {
            if (!siblingCancelled.isCompleted) {
              siblingCancelled.complete(token.reason);
            }
            if (!completer.isCompleted) {
              completer.completeError(CancelledException(token.reason!));
            }
          });
          return completer.future;
        });

        await expectLater(
          CancelTask.zip2(failing, slow).run() as Future<(int, int)>,
          throwsStateError,
        );
        expect(await siblingCancelled.future, isA<ExternalCancelReason>());

        // all cancels sibling branches on error and preserves order on success.
        final listSiblingCancelled = Completer<CancelReason?>();
        final slow2 = CancelTask<int>((token) async {
          final completer = Completer<int>();
          token.addListener(() {
            if (!listSiblingCancelled.isCompleted) {
              listSiblingCancelled.complete(token.reason);
            }
            if (!completer.isCompleted) {
              completer.completeError(CancelledException(token.reason!));
            }
          });
          return completer.future;
        });
        await expectLater(
          CancelTask.all([failing, slow2]).run() as Future<List<int>>,
          throwsStateError,
        );
        expect(await listSiblingCancelled.future, isA<ExternalCancelReason>());

        final ordered = await CancelTask.all([
          CancelTask((_) async {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            return 10;
          }),
          CancelTask.value(20),
        ]).run();
        expect(ordered, [10, 20]);
      },
    );

    test('CancelReason equality, tap, withCancel(never), empty all, and '
        'cancelSiblingOnError: false', () async {
      // CancelReason value equality, hashCode, and toString coverage.
      const disposed = CancelReason.disposed();
      const timedOut = CancelReason.timedOut(Duration(seconds: 2));
      const ext = CancelReason.external('cause', 'msg');
      const combined = CancelReason.combined([disposed, timedOut]);
      const customA = _CustomReason('tag');
      const customB = _CustomReason('tag');
      const ex = CancelledException(customA);

      expect(disposed, const DisposedCancelReason());
      expect(disposed.hashCode, const DisposedCancelReason().hashCode);
      expect(disposed.toString(), contains('DisposedCancelReason'));

      expect(timedOut, const TimedOutCancelReason(Duration(seconds: 2)));
      expect(
        timedOut.hashCode,
        const TimedOutCancelReason(Duration(seconds: 2)).hashCode,
      );
      expect(timedOut.toString(), contains('TimedOutCancelReason'));

      expect(ext, const ExternalCancelReason('cause', 'msg'));
      expect(ext.hashCode, const ExternalCancelReason('cause', 'msg').hashCode);
      expect(ext.toString(), contains('ExternalCancelReason'));

      expect(combined, const CombinedCancelReason([disposed, timedOut]));
      expect(
        combined.hashCode,
        const CombinedCancelReason([disposed, timedOut]).hashCode,
      );
      expect(combined.toString(), contains('CombinedCancelReason'));
      expect(combined == const CombinedCancelReason([disposed]), isFalse);

      expect(customA, customB);
      expect(customA.hashCode, customB.hashCode);
      expect(ex.reason, customA);
      expect(ex.toString(), contains('CancelledException'));

      // tap preserves sync fast-path and async value pass-through.
      var tapped = 0;
      final syncTap = CancelTask.value(5).tap((_, v) => tapped = v);
      final syncTapResult = syncTap.run();
      expect(syncTapResult, 5);
      expect(syncTapResult, isNot(isA<Future<Object?>>()));
      expect(tapped, 5);

      final asyncTapResult = await CancelTask.value(
        9,
      ).tap((_, v) async => tapped = v * 2).run();
      expect(asyncTapResult, 9);
      expect(tapped, 18);

      // withCancel(never) preserves identity; CancelTask.all([]) is sync.
      expect(identical(syncTap.withCancel(CancelToken.never), syncTap), isTrue);
      final emptyAll = CancelTask.all<int>(const []).run();
      expect(emptyAll, isEmpty);
      expect(emptyAll, isNot(isA<Future<Object?>>()));

      // cancelSiblingOnError: false keeps sibling branch uncancelled.
      final zipSibling = Completer<bool>();
      final failing = CancelTask<int>((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        throw StateError('no-sibling-cancel');
      });
      CancelTask<int> observer(Completer<bool> done) =>
          CancelTask<int>((token) async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            done.complete(token.isCancelled);
            return 1;
          });

      await expectLater(
        CancelTask.zip2(
              failing,
              observer(zipSibling),
              cancelSiblingOnError: false,
            ).run()
            as Future<(int, int)>,
        throwsStateError,
      );
      expect(await zipSibling.future, isFalse);

      final allSibling = Completer<bool>();
      await expectLater(
        CancelTask.all([
              failing,
              observer(allSibling),
            ], cancelSiblingOnError: false).run()
            as Future<List<int>>,
        throwsStateError,
      );
      expect(await allSibling.future, isFalse);
    });
  });
}

final class _CustomReason extends CancelReason {
  const _CustomReason(this.tag);

  final String tag;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _CustomReason && other.tag == tag;

  @override
  int get hashCode => Object.hash(_CustomReason, tag);

  @override
  String toString() => '_CustomReason($tag)';
}

/// Forks a zone whose microtasks enqueue locally and stop draining once [run]
/// completes, modeling a dead flutter/test zone.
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

  Future<T> run<T>(Future<T> Function() body) =>
      _run(body, realEventLoop: true);

  Future<T> runStrict<T>(Future<T> Function() body) =>
      _run(body, realEventLoop: false);

  Future<T> _run<T>(
    Future<T> Function() body, {
    required bool realEventLoop,
  }) async {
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
      if (!realEventLoop) {
        throw StateError('Zone body stalled without real event loop help.');
      }
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Zone body timed out.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    if (error != null) Error.throwWithStackTrace(error!, stackTrace!);
    return value;
  }
}
