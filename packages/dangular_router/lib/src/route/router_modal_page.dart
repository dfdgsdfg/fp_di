import 'package:flutter/widgets.dart';

import 'contract.dart';

/// Page for URL-addressable modal routes owned by the router.
///
/// Supply [builder] to show a dialog directly, or override [createRoute].
class RouterModalPage<T> extends Page<T> {
  /// Creates a [RouterModalPage].
  const RouterModalPage({
    this.builder,
    this.barrierDismissible = true,
    this.barrierColor,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    super.canPop,
    super.onPopInvoked,
  });

  /// Optional builder for the modal dialog content.
  final WidgetBuilder? builder;

  /// Whether tapping the barrier dismisses the modal route.
  final bool barrierDismissible;

  /// Optional barrier color; defaults to translucent black when [builder] runs.
  final Color? barrierColor;

  @override
  Route<T> createRoute(BuildContext context) {
    final pageBuilder = builder;
    if (pageBuilder != null) {
      return RawDialogRoute<T>(
        settings: this,
        barrierDismissible: barrierDismissible,
        barrierColor: barrierColor ?? const Color(0x8A000000),
        pageBuilder: (dialogContext, _, _) => pageBuilder(dialogContext),
      );
    }
    throw UnsupportedError(
      'Override RouterModalPage.createRoute or supply a builder.',
    );
  }
}

/// Declarative [NavigationRoute] that builds a [RouterModalPage].
abstract class ModalNavigationRoute<T> extends NavigationRoute {
  /// Creates a [ModalNavigationRoute].
  const ModalNavigationRoute();

  /// Builder for the modal dialog content.
  WidgetBuilder get builder;

  /// Whether tapping the modal barrier dismisses this route.
  bool get barrierDismissible => true;

  /// Optional barrier color applied behind the modal dialog.
  Color? get barrierColor => null;

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterModalPage<T>(
    key: pageKey,
    name: path.toString(),
    builder: builder,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
  );
}
