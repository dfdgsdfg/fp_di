# Changelog

All notable changes to this package will be documented in this file.

## 0.1.0

- Initial release with bounded distributive lattice `CancelToken` (`never`, `cancelled`, `any`/`|`, `all`/`&`, `timeout`, `fromFuture`) with lazy upstream attachment and terminal auto-detach.
- Added extensible `CancelReason`, `CancelledException`, `CancelTokenAlgebra`, `CancelSource`, structured `CancelScope`, and 1-generic `CancelTask<T>` (`zip2`, `all`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`).
