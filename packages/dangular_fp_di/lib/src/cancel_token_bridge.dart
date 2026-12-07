import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';

/// Bridges activation cancellation to a read-only state machine token.
CancelToken cancelTokenFromFpDi(CancellationToken source) =>
    FpDiCancelTokenAdapter(source).token;

/// Adapts an `fp_di` [CancellationToken] to a read-only [CancelToken].
final class FpDiCancelTokenAdapter {
  /// Creates an adapter that forwards cancellation from [source].
  FpDiCancelTokenAdapter(CancellationToken source) {
    if (source.isCanceled) {
      _controller!.cancel();
    } else {
      unawaited(source.whenCanceled.then((_) => _controller?.cancel()));
    }
  }

  CancelTokenController? _controller = CancelTokenController();

  /// Read-only token cancelled when the source token is cancelled.
  late final CancelToken token = _controller!.token;

  /// Detaches future cancellation forwarding without canceling the token.
  void dispose() {
    // Materialize the read-only view before releasing the controller.
    token;
    _controller?.dispose();
    _controller = null;
  }
}

/// Provides the current activation [CancelToken] as a dependency.
Dependency<CancelToken> dangularCancelToken() =>
    Dependency.cancellation().map(cancelTokenFromFpDi);
