import 'package:flutter/widgets.dart';

import 'popup_route_classifier.dart';

/// Navigator observer that flags stray [PopupRoute] pushes not backed by
/// [RouterModalPage] or known Material internal popups.
final class StrayModalRouteDetector extends NavigatorObserver {
  /// Creates a [StrayModalRouteDetector].
  StrayModalRouteDetector({
    required this.onStrayModalDetected,
    this.assertInDebug = true,
    this.materialInternalPrefixes = defaultMaterialInternalPopupPrefixes,
  });

  /// Callback invoked with each detected stray [PopupRoute].
  final void Function(Route<dynamic> route) onStrayModalDetected;

  /// Whether to trigger an assertion failure in debug builds upon detection.
  final bool assertInDebug;

  /// Runtime-type prefixes exempt as Flutter Material internal popups.
  final Set<String> materialInternalPrefixes;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PopupRoute<dynamic>) return;
    if (classifyPopupRoute(
          route,
          materialInternalPrefixes: materialInternalPrefixes,
        ) !=
        PopupRouteKind.stray) {
      return;
    }
    onStrayModalDetected(route);
    assert(
      !assertInDebug,
      'A stray PopupRoute bypassed the router modal contract.',
    );
  }
}
