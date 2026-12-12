# fp_cancel

Zero-dependency pure-Dart algebraic cooperative cancellation primitives:

- **Bounded distributive lattice `CancelToken`**: `CancelToken.never`, `CancelToken.cancelled`, `|` / `CancelToken.any` (first-wins join), `&` / `CancelToken.all` (meet), `CancelToken.timeout` (lazy timer cleanup), and `CancelToken.fromFuture`.
- **Causal diagnostics (`CancelReason`)**: extensible `abstract base class CancelReason` with `DisposedCancelReason`, `TimedOutCancelReason`, `ExternalCancelReason`, and `CombinedCancelReason`.
- **Mutable trigger (`CancelSource`) & lifecycle boundary (`CancelScope`)**: read-only `.token`, synchronous idempotent cancellation, mutation-safe listener dispatch, and `CancelScope.run` / `CancelScope.withTimeout` structured cleanup.
- **Cancel-aware computations (`CancelTask<T>`)**: 1-generic `value`, `of`, `map`, `flatMap`, `andThen`, `tap`, `zip2`, `all` (sibling cancellation on failure), `withCancel`, `withScopedCancel`, `withTimeout`, and `onCancel`.

## Quick start

```dart
import 'package:fp_cancel/fp_cancel.dart';

final result = await CancelScope.run((scope) async {
  final loadA = CancelTask((token) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    token.throwIfCancelled();
    return 21;
  }).withTimeout(const Duration(milliseconds: 50)).onCancel((_, _) => -1);

  final combined = loadA.map((n) => n * 2);
  return scope.runTask(combined); // 42
});
```

Run the standalone example:

```sh
dart run packages/fp_cancel/example/cancel_basic.dart
```
