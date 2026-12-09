import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';

/// Bridges activation cancellation to a read-only state machine token.
CancelToken cancelTokenFromFpDi(CancellationToken source) =>
    FpDiCancelTokenAdapter(source).token;

/// Adapts an `fp_di` [CancellationToken] to a read-only [CancelToken].
final class FpDiCancelTokenAdapter {
  /// Creates an adapter that forwards cancellation from [source].
  FpDiCancelTokenAdapter(CancellationToken source)
    : this._(source, CancelTokenController());

  FpDiCancelTokenAdapter._(
    CancellationToken source,
    CancelTokenController controller,
  ) : _controller = controller,
      token = controller.token {
    if (source.isCanceled) {
      _controller!.cancel();
    } else {
      unawaited(source.whenCanceled.then((_) => _controller?.cancel()));
    }
  }

  CancelTokenController? _controller;

  /// Read-only token cancelled when the source token is cancelled.
  final CancelToken token;

  /// Detaches future cancellation forwarding without canceling the token.
  void dispose() {
    _controller?.dispose();
    _controller = null;
  }
}

/// Provides the current activation [CancelToken] as a dependency.
Dependency<CancelToken> dangularCancelToken() =>
    Dependency.cancellation().map(cancelTokenFromFpDi);
