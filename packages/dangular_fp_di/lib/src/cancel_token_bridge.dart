import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';

const _fpDiCancelledReason = ExternalCancelReason(
  null,
  'fp_di activation canceled',
);

/// Bridges activation cancellation to a read-only algebraic [CancelToken].
CancelToken cancelTokenFromFpDi(CancellationToken source) => source.isCanceled
    ? CancelToken.cancelled(_fpDiCancelledReason)
    : CancelToken.fromFuture(source.whenCanceled, reason: _fpDiCancelledReason);

/// Adapts an `fp_di` [CancellationToken] into a detachable [CancelToken].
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
      _controller!.cancel(_fpDiCancelledReason);
    } else {
      unawaited(
        source.whenCanceled.then(
          (_) => _controller?.cancel(_fpDiCancelledReason),
        ),
      );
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
