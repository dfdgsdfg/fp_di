import 'package:flutter/widgets.dart';

import '../route/router_modal_page.dart';

/// Navigator observer that flags [PopupRoute] pushes not backed by
/// [RouterModalPage].
final class StrayModalRouteDetector extends NavigatorObserver {
  /// Creates a [StrayModalRouteDetector].
  StrayModalRouteDetector({
    required this.onStrayModalDetected,
    this.assertInDebug = true,
  });

  /// Callback invoked with each detected stray [PopupRoute].
  final void Function(Route<dynamic> route) onStrayModalDetected;

  /// Whether to trigger an assertion failure in debug builds upon detection.
  final bool assertInDebug;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PopupRoute<dynamic> || route.settings is RouterModalPage) {
      return;
    }
    onStrayModalDetected(route);
    assert(
      !assertInDebug,
      'A stray PopupRoute bypassed the router modal contract.',
    );
  }
}
