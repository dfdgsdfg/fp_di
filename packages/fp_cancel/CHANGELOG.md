# Changelog

All notable changes to this package will be documented in this file.

## 0.2.1

- Isolated exceptions thrown from `CancelControllerBase.onDispose()` during `dispose()` through `onListenerError` or `Zone.current` instead of leaking synchronously.
- Added 1:1 atomic `CancelPbtActions` and `TemporalGenerator` property-based test suite covering `CancelSource`, `CancelToken`, `CancelTokenBase`, `CancelScope`, and `CancelTask`.
- Expanded `doc/fpdart_interop.md` with `contract.dart`, `CancelTokenBase`, and `CancelScope.withController` examples.

## 0.2.0

- Added pure contract entrypoint `package:fp_cancel/contract.dart`, write-side `CancelController` interface, reusable `CancelControllerBase` (`CancelSource extends CancelControllerBase`) and lazy ref-counted `CancelTokenBase`, and `CancelScope.withController`.

## 0.1.0

- Initial release with bounded distributive lattice `CancelToken` (`never`, `cancelled`, `any`/`|`, `all`/`&`, `timeout`, `fromFuture`) with lazy upstream attachment and terminal auto-detach.
- Added extensible `CancelReason`, `CancelledException`, `CancelTokenAlgebra`, `CancelSource` with non-cancelling `dispose()`, structured `CancelScope` (`run`, `withTimeout`, `child`, `runTask`), and 1-generic `CancelTask<T>` (`zip2`, `all`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`).
- Isolated `whenCancelled` futures per `Zone.current` and made synchronous listener dispatch non-throwing with optional `onListenerError` routing across fast paths, sources, and scopes.
- Added [`doc/fpdart_interop.md`](doc/fpdart_interop.md), `example/cancel_lattice.dart`, bundled `fp-cancel-concurrency` Agent Skill, algebraic PBT (`fp_cancel_pbt_test.dart`), and temporal monitor / `ModelChecker` suite (`fp_cancel_temporal_test.dart`).
