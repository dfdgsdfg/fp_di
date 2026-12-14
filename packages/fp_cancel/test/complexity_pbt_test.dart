import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _CountingToken implements CancelToken {
  final CancelSource _source = CancelSource();
  int attachCalls = 0;
  int detachCalls = 0;
  int activeListeners = 0;

  @override
  bool get isCancelled => _source.isCancelled;

  @override
  CancelReason? get reason => _source.reason;

  @override
  Future<CancelReason> get whenCancelled => _source.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) {
    if (_source.isCancelled) {
      return _source.token.addListener(onCancel);
    }
    attachCalls++;
    activeListeners++;
    final remove = _source.token.addListener(onCancel);
    var detached = false;
    return () {
      if (detached) return;
      detached = true;
      detachCalls++;
      activeListeners--;
      remove();
    };
  }
}

sealed class _TreeExpr {
  const _TreeExpr();
  CancelToken build(List<_CountingToken> leaves);
}

final class _LeafExpr extends _TreeExpr {
  const _LeafExpr(this.index);
  final int index;

  @override
  CancelToken build(List<_CountingToken> leaves) => leaves[index];
}

final class _AnyNodeExpr extends _TreeExpr {
  const _AnyNodeExpr(this.children);
  final List<_TreeExpr> children;

  @override
  CancelToken build(List<_CountingToken> leaves) =>
      CancelToken.any([for (final c in children) c.build(leaves)]);
}

final class _AllNodeExpr extends _TreeExpr {
  const _AllNodeExpr(this.children);
  final List<_TreeExpr> children;

  @override
  CancelToken build(List<_CountingToken> leaves) =>
      CancelToken.all([for (final c in children) c.build(leaves)]);
}

Gen<_TreeExpr> _genSameOpTree({required bool isAny, int leafCount = 5}) {
  final leaf = Gen.integer(min: 0, max: leafCount - 1).map(_LeafExpr.new);
  return Gen.recursive<_TreeExpr>(
    base: leaf,
    maxDepth: 3,
    step: (self, _) => Gen.list(self, minLength: 2, maxLength: 4).map(
      (children) => isAny ? _AnyNodeExpr(children) : _AllNodeExpr(children),
    ),
  );
}

Gen<_TreeExpr> _genMixedTree({int leafCount = 5}) {
  final leaf = Gen.integer(min: 0, max: leafCount - 1).map(_LeafExpr.new);
  return Gen.recursive<_TreeExpr>(
    base: leaf,
    maxDepth: 3,
    step: (self, _) => Gen.oneOf([
      Gen.list(self, minLength: 1, maxLength: 3).map(_AnyNodeExpr.new),
      Gen.list(self, minLength: 1, maxLength: 3).map(_AllNodeExpr.new),
    ]),
  );
}

void main() {
  group('V-T-FP-CNL-004 deterministic complexity PBT', () {
    test('lattice construction is lazy and flattened trees attach each unique '
        'leaf at most once with zero-leak detach', () {
      forAll(
        Gen.combine4(
          Gen.boolean(),
          _genSameOpTree(isAny: true),
          _genSameOpTree(isAny: false),
          Gen.integer(min: 1, max: 3),
        ),
        (
          (bool useAny, _TreeExpr anyTree, _TreeExpr allTree, int observers)
          input,
        ) {
          final (useAny, anyTree, allTree, observers) = input;
          final leaves = List.generate(5, (_) => _CountingToken());
          final expr = useAny ? anyTree : allTree;
          final token = expr.build(leaves);

          // Construction must allocate zero upstream subscriptions.
          for (final leaf in leaves) {
            expect(leaf.attachCalls, 0);
            expect(leaf.activeListeners, 0);
          }

          final isCompound = token is! _CountingToken;
          final detaches = <CancelListener>[];
          for (var i = 0; i < observers; i++) {
            detaches.add(token.addListener(() {}));
          }

          if (isCompound) {
            // Compound flattened any/all subscribes each unique leaf at most once.
            for (final leaf in leaves) {
              expect(leaf.attachCalls, lessThanOrEqualTo(1));
            }
          }

          for (final detach in detaches) {
            detach();
          }

          // Zero observers leaves zero active upstream subscriptions.
          for (final leaf in leaves) {
            expect(leaf.activeListeners, 0);
          }
        },
        runs: 150,
        seed: 0xCA4CE3 + 1,
      );

      forAll(
        Gen.combine2(_genMixedTree(), Gen.integer(min: 1, max: 3)),
        ((_TreeExpr expr, int observers) input) {
          final (expr, observers) = input;
          final leaves = List.generate(5, (_) => _CountingToken());
          final token = expr.build(leaves);

          for (final leaf in leaves) {
            expect(leaf.attachCalls, 0);
            expect(leaf.activeListeners, 0);
          }

          final detaches = [
            for (var i = 0; i < observers; i++) token.addListener(() {}),
          ];
          for (final detach in detaches) {
            detach();
          }

          for (final leaf in leaves) {
            expect(leaf.activeListeners, 0);
          }
        },
        runs: 150,
        seed: 0xCA4CE3 + 2,
      );
    });

    test('CancelTask chain executes each stage strictly once and halts on '
        'cancellation without running trailing stages', () {
      final chainGen = Gen.combine2(
        Gen.integer(min: 2, max: 8),
        Gen.integer(min: 0, max: 8),
      );

      forAll(
        chainGen,
        ((int depth, int rawCancelHop) input) {
          final (depth, rawCancelHop) = input;
          // Cancel strictly before the final hop so at least one checkpoint
          // boundary follows to verify short-circuiting.
          final cancelAt = rawCancelHop > 0 && rawCancelHop < depth
              ? rawCancelHop
              : null;
          final source = CancelSource();
          var executed = 0;

          var task = CancelTask<int>((_) {
            executed++;
            if (cancelAt == 1) {
              source.cancel(const ExternalCancelReason('hop-1'));
            }
            return 1;
          });

          for (var hop = 2; hop <= depth; hop++) {
            final currentHop = hop;
            task = task.andThen((_, value) {
              executed++;
              if (cancelAt == currentHop) {
                source.cancel(ExternalCancelReason('hop-$currentHop'));
              }
              return value + 1;
            });
          }

          if (cancelAt == null) {
            final out = task.run(source.token);
            expect(out, isNot(isA<Future<Object?>>()));
            expect(out, depth);
            expect(executed, depth);
          } else {
            expect(
              () => task.run(source.token),
              throwsA(isA<CancelledException>()),
            );
            expect(executed, cancelAt);
          }
        },
        runs: 150,
        seed: 0xCA4CE3 + 3,
      );
    });
  });
}
