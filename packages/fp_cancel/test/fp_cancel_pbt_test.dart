import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

sealed class _LatticeExpr {
  const _LatticeExpr();

  bool eval(int cancelledMask);

  CancelToken build(List<CancelToken> vars);
}

final class _NeverExpr extends _LatticeExpr {
  const _NeverExpr();

  @override
  bool eval(int cancelledMask) => false;

  @override
  CancelToken build(List<CancelToken> vars) => CancelToken.never;
}

final class _CancelledExpr extends _LatticeExpr {
  const _CancelledExpr(this.id);

  final int id;

  @override
  bool eval(int cancelledMask) => true;

  @override
  CancelToken build(List<CancelToken> vars) =>
      CancelToken.cancelled(ExternalCancelReason('top-$id'));
}

final class _VarExpr extends _LatticeExpr {
  const _VarExpr(this.index);

  final int index;

  @override
  bool eval(int cancelledMask) => (cancelledMask & (1 << index)) != 0;

  @override
  CancelToken build(List<CancelToken> vars) => vars[index];
}

final class _JoinExpr extends _LatticeExpr {
  const _JoinExpr(this.children);

  final List<_LatticeExpr> children;

  @override
  bool eval(int cancelledMask) =>
      children.any((child) => child.eval(cancelledMask));

  @override
  CancelToken build(List<CancelToken> vars) => children.length == 2
      ? (children[0].build(vars) | children[1].build(vars))
      : CancelToken.any([for (final child in children) child.build(vars)]);
}

final class _MeetExpr extends _LatticeExpr {
  const _MeetExpr(this.children);

  final List<_LatticeExpr> children;

  @override
  bool eval(int cancelledMask) =>
      children.every((child) => child.eval(cancelledMask));

  @override
  CancelToken build(List<CancelToken> vars) => children.length == 2
      ? (children[0].build(vars) & children[1].build(vars))
      : CancelToken.all([for (final child in children) child.build(vars)]);
}

Gen<_LatticeExpr> _genLatticeExpr({int varCount = 4, int maxDepth = 4}) {
  final base = Gen.frequency<_LatticeExpr>([
    (1, Gen.constant(const _NeverExpr())),
    (1, Gen.integer(min: 0, max: 3).map(_CancelledExpr.new)),
    (6, Gen.integer(min: 0, max: varCount - 1).map(_VarExpr.new)),
  ]);
  return Gen.recursive<_LatticeExpr>(
    base: base,
    maxDepth: maxDepth,
    step: (self, _) => Gen.frequency<_LatticeExpr>([
      (2, base),
      (4, Gen.list(self, minLength: 0, maxLength: 4).map(_JoinExpr.new)),
      (4, Gen.list(self, minLength: 0, maxLength: 4).map(_MeetExpr.new)),
    ]),
  );
}

Gen<List<int>> _genPermutation(int count) => Gen<List<int>>((rng, _) {
  final order = List<int>.generate(count, (i) => i);
  for (var i = count - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final tmp = order[i];
    order[i] = order[j];
    order[j] = tmp;
  }
  return ShrinkTree<List<int>>.singleton(order);
});

enum _ErrorShape {
  cancelled,
  nonPositiveTimeout,
  anySingle,
  anyDuplicate,
  anyPreCancelled,
  allEmpty,
  allSingle,
  allAllCancelled,
  allCompound,
  scopeRunSync,
  scopeWithTimeoutSync,
}

void main() {
  group('V-T-FP-CNL-004 Algebraic & combinator PBT', () {
    test('lattice AST matches Boolean semantics with exactly-once delivery '
        'and zero-listener polling', () {
      final inputGen = Gen.combine3(
        _genLatticeExpr(varCount: 4, maxDepth: 4),
        _genPermutation(4),
        Gen.integer(min: 0, max: 4),
      );

      forAll(
        inputGen,
        ((_LatticeExpr expr, List<int> order, int detachAfter) input) {
          final (expr, order, detachAfter) = input;
          final obsSources = List.generate(4, (_) => CancelSource());
          final pollSources = List.generate(4, (_) => CancelSource());

          final obsToken = expr.build([for (final s in obsSources) s.token]);
          final pollToken = expr.build([for (final s in pollSources) s.token]);

          var fires = 0;
          var extraDetachedFires = 0;
          CancelReason? latchedReason;

          final initiallyCancelled = obsToken.isCancelled;
          final offDetached = obsToken.addListener(() => extraDetachedFires++);
          offDetached();

          obsToken.addListener(() {
            fires++;
          });

          // Detach and reattach a probe to verify lazy upstream re-attachment.
          if (detachAfter == 0) {
            var tempFires = 0;
            final offTemp = obsToken.addListener(() => tempFires++);
            offTemp();
            if (!initiallyCancelled) {
              expect(tempFires, 0);
            }
          }

          var mask = 0;
          void checkSnapshot() {
            final expected = expr.eval(mask);
            expect(obsToken.isCancelled, expected);
            expect(pollToken.isCancelled, expected);
            expect(obsToken.reason != null, expected);
            expect(pollToken.reason != null, expected);
            expect(fires, expected ? 1 : 0);
            expect(extraDetachedFires, initiallyCancelled ? 1 : 0);
            if (expected) {
              latchedReason ??= obsToken.reason;
              expect(obsToken.reason, latchedReason);
            }
          }

          checkSnapshot();
          for (final leaf in order) {
            mask |= 1 << leaf;
            final r = ExternalCancelReason('leaf-$leaf');
            obsSources[leaf].cancel(r);
            pollSources[leaf].cancel(r);
            checkSnapshot();
          }
        },
        runs: 200,
        seed: 0xCA4CE1 + 1,
      );
    });

    test('bounded distributive lattice laws hold across arbitrary graphs', () {
      final tripleGen = Gen.combine4(
        _genLatticeExpr(varCount: 3, maxDepth: 3),
        _genLatticeExpr(varCount: 3, maxDepth: 3),
        _genLatticeExpr(varCount: 3, maxDepth: 3),
        _genPermutation(3),
      );

      forAll(
        tripleGen,
        (
          (_LatticeExpr ea, _LatticeExpr eb, _LatticeExpr ec, List<int> order)
          input,
        ) {
          final (ea, eb, ec, order) = input;
          final sources = List.generate(3, (_) => CancelSource());
          final vars = [for (final s in sources) s.token];

          final a = ea.build(vars);
          final b = eb.build(vars);
          final c = ec.build(vars);

          if (!a.isCancelled) {
            expect(identical(a | CancelToken.never, a), isTrue);
            expect(identical(CancelToken.never | a, a), isTrue);
            expect(identical(a | a, a), isTrue);
            expect(identical(a & CancelToken.cancelled(), a), isTrue);
            expect(identical(CancelToken.cancelled() & a, a), isTrue);
            expect(identical(a & a, a), isTrue);
          }
          expect(identical(a & CancelToken.never, CancelToken.never), isTrue);
          expect(identical(CancelToken.never & a, CancelToken.never), isTrue);

          final lhsPairs = <(CancelToken, CancelToken)>[
            (a | b, b | a), // join commutativity
            (a & b, b & a), // meet commutativity
            ((a | b) | c, a | (b | c)), // join associativity
            ((a & b) & c, a & (b & c)), // meet associativity
            (a | (a & b), a), // join absorption
            (a & (a | b), a), // meet absorption
            (a & (b | c), (a & b) | (a & c)), // meet distributes over join
            (a | (b & c), (a | b) & (a | c)), // join distributes over meet
          ];

          for (final leaf in order) {
            for (final (lhs, rhs) in lhsPairs) {
              expect(lhs.isCancelled, rhs.isCancelled);
              expect(lhs.reason != null, rhs.reason != null);
            }
            sources[leaf].cancel(ExternalCancelReason('law-$leaf'));
          }
          for (final (lhs, rhs) in lhsPairs) {
            expect(lhs.isCancelled, rhs.isCancelled);
            expect(lhs.reason != null, rhs.reason != null);
          }
        },
        runs: 150,
        seed: 0xCA4CE1 + 2,
      );
    });

    test('onListenerError fast-paths, combinators, and scopes isolate all '
        'listener exceptions with zero zone leaks', () {
      final gen = Gen.combine5(
        Gen.enumValue(_ErrorShape.values),
        Gen.boolean(),
        Gen.list(Gen.boolean(), minLength: 0, maxLength: 5),
        Gen.list(Gen.boolean(), minLength: 0, maxLength: 4),
        Gen.integer(min: -10, max: 0),
      );

      forAll(
        gen,
        (
          (
            _ErrorShape shape,
            bool preCancel,
            List<bool> preListeners,
            List<bool> postListeners,
            int nonPositiveMs,
          )
          input,
        ) {
          final (shape, preCancel, preListeners, postListeners, nonPositiveMs) =
              input;
          final zoneErrors = <Object>[];
          final reportedErrors = <Object>[];
          final sourceErrors = <Object>[];

          runZonedGuarded(() {
            void handler(Object error, StackTrace _) =>
                reportedErrors.add(error);

            var expectedErrors = 0;
            var expectedSiblings = 0;
            var actualSiblings = 0;

            void attachAll(CancelToken token, List<bool> specs) {
              for (var i = 0; i < specs.length; i++) {
                final shouldThrow = specs[i];
                if (shouldThrow) {
                  expectedErrors++;
                  token.addListener(() => throw StateError('err-$i'));
                } else {
                  expectedSiblings++;
                  token.addListener(() => actualSiblings++);
                }
              }
            }

            if (shape == _ErrorShape.scopeRunSync ||
                shape == _ErrorShape.scopeWithTimeoutSync) {
              late CancelToken scopedToken;
              if (shape == _ErrorShape.scopeRunSync) {
                CancelScope.run<void>((scope) {
                  scopedToken = scope.token;
                  attachAll(scopedToken, preListeners);
                  if (preCancel) {
                    scope.cancel(const ExternalCancelReason('pre'));
                  }
                }, onListenerError: handler);
              } else {
                CancelScope.withTimeout<void>(const Duration(minutes: 5), (
                  token,
                ) {
                  scopedToken = token;
                  attachAll(scopedToken, preListeners);
                }, onListenerError: handler);
              }
              expect(scopedToken.isCancelled, isTrue);
              attachAll(scopedToken, postListeners);
              expect(actualSiblings, expectedSiblings);
              expect(reportedErrors, hasLength(expectedErrors));
              return;
            }

            final s1 = CancelSource(
              onListenerError: (err, _) => sourceErrors.add(err),
            );
            final s2 = CancelSource(
              onListenerError: (err, _) => sourceErrors.add(err),
            );
            if (preCancel) {
              s1.cancel(const ExternalCancelReason('pre-s1'));
              s2.cancel(const ExternalCancelReason('pre-s2'));
            }

            final token = switch (shape) {
              _ErrorShape.cancelled => CancelToken.cancelled(
                const ExternalCancelReason('const'),
                handler,
              ),
              _ErrorShape.nonPositiveTimeout => CancelToken.timeout(
                Duration(milliseconds: nonPositiveMs),
                onListenerError: handler,
              ),
              _ErrorShape.anySingle => CancelToken.any([
                s1.token,
                CancelToken.never,
              ], onListenerError: handler),
              _ErrorShape.anyDuplicate => CancelToken.any([
                s1.token,
                s1.token,
              ], onListenerError: handler),
              _ErrorShape.anyPreCancelled => CancelToken.any([
                CancelToken.cancelled(const ExternalCancelReason('pre')),
                s1.token,
              ], onListenerError: handler),
              _ErrorShape.allEmpty => CancelToken.all(
                const [],
                onListenerError: handler,
              ),
              _ErrorShape.allSingle => CancelToken.all([
                s1.token,
                CancelToken.cancelled(),
              ], onListenerError: handler),
              _ErrorShape.allAllCancelled => CancelToken.all([
                CancelToken.cancelled(const ExternalCancelReason('c1')),
                CancelToken.cancelled(const ExternalCancelReason('c2')),
              ], onListenerError: handler),
              _ErrorShape.allCompound => CancelToken.all([
                s1.token,
                s2.token,
              ], onListenerError: handler),
              _ErrorShape.scopeRunSync || _ErrorShape.scopeWithTimeoutSync =>
                throw StateError('unreachable'),
            };

            attachAll(token, preListeners);
            if (!preCancel) {
              s1.cancel(const ExternalCancelReason('cancel-s1'));
              s2.cancel(const ExternalCancelReason('cancel-s2'));
            }
            attachAll(token, postListeners);

            expect(actualSiblings, expectedSiblings);
            expect(reportedErrors, hasLength(expectedErrors));
            expect(sourceErrors, isEmpty);
          }, (error, _) => zoneErrors.add(error));

          expect(zoneErrors, isEmpty);
        },
        runs: 220,
        seed: 0xCA4CE1 + 3,
      );
    });

    test('CancelTask<T> preserves functor/monad laws, sync fast paths, and '
        'short-circuiting', () async {
      forAll(
        Gen.combine3(
          Gen.integer(min: -500, max: 500),
          Gen.integer(min: -50, max: 50),
          Gen.boolean(),
        ),
        ((int x, int k, bool cancelMidFlight) input) {
          final (x, k, cancelMidFlight) = input;
          int f(int v) => v * 3 + 1;
          int g(int v) => v - k;

          final base = CancelTask.value(x);
          expect(base.map((v) => v).run(), x);
          expect(base.map(f).map(g).run(), base.map((v) => g(f(v))).run());

          CancelTask<int> m1(int v) => CancelTask.of(() => v + k);
          CancelTask<int> m2(int v) => CancelTask.of(() => v * 2);

          // Monad laws on sync path (no Future allocated).
          final leftId = CancelTask.value(x).flatMap(m1).run();
          expect(leftId, isNot(isA<Future<Object?>>()));
          expect(leftId, m1(x).run());
          expect(m1(x).flatMap(CancelTask.value).run(), m1(x).run());
          expect(
            m1(x).flatMap(m2).flatMap((v) => CancelTask.value(g(v))).run(),
            m1(x)
                .flatMap((v) => m2(v).flatMap((w) => CancelTask.value(g(w))))
                .run(),
          );

          final src = CancelSource();
          var reachedSecondStage = false;
          final pipeline =
              CancelTask<int>((_) {
                if (cancelMidFlight) {
                  src.cancel(const ExternalCancelReason('mid'));
                }
                return x;
              }).andThen((token, value) {
                reachedSecondStage = true;
                token.throwIfCancelled();
                return f(value);
              });

          if (cancelMidFlight) {
            expect(
              () => pipeline.run(src.token),
              throwsA(
                isA<CancelledException>().having(
                  (e) => e.reason,
                  'reason',
                  const ExternalCancelReason('mid'),
                ),
              ),
            );
            expect(reachedSecondStage, isFalse);
          } else {
            expect(pipeline.run(src.token), f(x));
            expect(reachedSecondStage, isTrue);
          }
        },
        runs: 150,
        seed: 0xCA4CE1 + 4,
      );

      await forAllAsync(
        Gen.combine3(
          Gen.list(Gen.integer(min: 0, max: 8), minLength: 1, maxLength: 5),
          Gen.boolean(),
          Gen.boolean(),
        ),
        ((List<int> values, bool outerCancel, bool localCancel) input) async {
          final (values, outerCancel, localCancel) = input;
          final outer = CancelSource();
          final local = CancelSource();

          final ordered = await CancelTask.all([
            for (final v in values)
              v.isEven
                  ? CancelTask.value(v)
                  : CancelTask((_) async {
                      await Future<void>.delayed(Duration.zero);
                      return v;
                    }),
          ]).run(outer.token);
          expect(ordered, values);

          final task =
              CancelTask<int>((token) async {
                    if (outerCancel) {
                      outer.cancel(const ExternalCancelReason('outer'));
                    } else if (localCancel) {
                      local.cancel(const ExternalCancelReason('local'));
                    }
                    token.throwIfCancelled();
                    await Future<void>.delayed(Duration.zero);
                    token.throwIfCancelled();
                    return 42;
                  })
                  .withCancel(local.token)
                  .onCancel(
                    (_, reason) =>
                        reason == const ExternalCancelReason('local') ? -1 : -2,
                  );

          if (outerCancel) {
            await expectLater(
              Future<int>.sync(() => task.run(outer.token)),
              throwsA(
                isA<CancelledException>().having(
                  (e) => e.reason,
                  'reason',
                  const ExternalCancelReason('outer'),
                ),
              ),
            );
          } else if (localCancel) {
            expect(await task.run(outer.token), -1);
          } else {
            expect(await task.run(outer.token), 42);
          }
        },
        runs: 80,
        seed: 0xCA4CE1 + 5,
      );
    });

    test('CancelTask.zip2 associativity, withCancel monoid action, and async '
        'functor/monad laws hold', () async {
      forAll(
        Gen.combine5(
          Gen.integer(min: -100, max: 100),
          Gen.integer(min: -100, max: 100),
          Gen.integer(min: -100, max: 100),
          Gen.boolean(),
          Gen.boolean(),
        ),
        ((int aVal, int bVal, int cVal, bool cancel1, bool cancel2) input) {
          final (aVal, bVal, cVal, cancel1, cancel2) = input;
          final a = CancelTask.value(aVal);
          final b = CancelTask.of(() => bVal + 1);
          final c = CancelTask.value(cVal * 2);

          // Product associativity modulo tuple nesting (unboxed sync path).
          final leftAssoc = CancelTask.zip2(
            CancelTask.zip2(a, b),
            c,
          ).map((p) => (p.$1.$1, p.$1.$2, p.$2)).run();
          final rightAssoc = CancelTask.zip2(
            a,
            CancelTask.zip2(b, c),
          ).map((p) => (p.$1, p.$2.$1, p.$2.$2)).run();
          expect(leftAssoc, isNot(isA<Future<Object?>>()));
          expect(rightAssoc, isNot(isA<Future<Object?>>()));
          expect(leftAssoc, rightAssoc);

          // withCancel monoid identity & composition action.
          expect(identical(a.withCancel(CancelToken.never), a), isTrue);

          final s1 = CancelSource();
          final s2 = CancelSource();
          if (cancel1) s1.cancel(const ExternalCancelReason('t1'));
          if (cancel2) s2.cancel(const ExternalCancelReason('t2'));

          final base = CancelTask.of(() => aVal + bVal + cVal);
          final nested = base.withCancel(s1.token).withCancel(s2.token);
          final joined = base.withCancel(s1.token | s2.token);

          if (cancel1 || cancel2) {
            expect(() => nested.run(), throwsA(isA<CancelledException>()));
            expect(() => joined.run(), throwsA(isA<CancelledException>()));
          } else {
            expect(nested.run(), joined.run());
          }
        },
        runs: 150,
        seed: 0xCA4CE1 + 6,
      );

      await forAllAsync(
        Gen.combine5(
          Gen.integer(min: -50, max: 50),
          Gen.integer(min: -50, max: 50),
          Gen.integer(min: -50, max: 50),
          Gen.boolean(),
          Gen.boolean(),
        ),
        ((int x, int y, int z, bool cancel1, bool cancel2) input) async {
          final (x, y, z, cancel1, cancel2) = input;

          CancelTask<int> delayed(int v) => CancelTask<int>((token) async {
            await Future<void>.delayed(Duration.zero);
            token.throwIfCancelled();
            return v;
          });

          // Async product associativity.
          final leftZip = await CancelTask.zip2(
            CancelTask.zip2(delayed(x), delayed(y)),
            delayed(z),
          ).map((p) => (p.$1.$1, p.$1.$2, p.$2)).run();
          final rightZip = await CancelTask.zip2(
            delayed(x),
            CancelTask.zip2(delayed(y), delayed(z)),
          ).map((p) => (p.$1, p.$2.$1, p.$2.$2)).run();
          expect(leftZip, rightZip);

          // Async functor & monad laws.
          int f(int v) => v * 3 - 2;
          int g(int v) => v + 7;
          CancelTask<int> m1(int v) => delayed(v + y);
          CancelTask<int> m2(int v) => delayed(v * 2);

          final base = delayed(x);
          expect(await base.map((v) => v).run(), await base.run());
          expect(
            await base.map(f).map(g).run(),
            await base.map((v) => g(f(v))).run(),
          );
          expect(
            await CancelTask.value(x).flatMap(m1).run(),
            await m1(x).run(),
          );
          expect(await base.flatMap(CancelTask.value).run(), await base.run());
          expect(
            await base.flatMap(m1).flatMap(m2).run(),
            await base.flatMap((v) => m1(v).flatMap(m2)).run(),
          );

          // Async withCancel monoid action checks against joined token.
          final s1 = CancelSource();
          final s2 = CancelSource();
          Future<int> runWith(CancelTask<int> task) =>
              Future<int>.sync(() => task.run());

          final nested = delayed(z).withCancel(s1.token).withCancel(s2.token);
          final joined = delayed(z).withCancel(s1.token | s2.token);

          if (!cancel1 && !cancel2) {
            expect(await runWith(nested), await runWith(joined));
          } else {
            final nestedFut = runWith(nested);
            final joinedFut = runWith(joined);
            final expectNested = expectLater(
              nestedFut,
              throwsA(isA<CancelledException>()),
            );
            final expectJoined = expectLater(
              joinedFut,
              throwsA(isA<CancelledException>()),
            );
            if (cancel1) s1.cancel(const ExternalCancelReason('a1'));
            if (cancel2) s2.cancel(const ExternalCancelReason('a2'));
            await expectNested;
            await expectJoined;
          }
        },
        runs: 80,
        seed: 0xCA4CE1 + 7,
      );
    });
  });
}
