import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

import 'contract.dart';

/// Page for URL-addressable modal routes owned by the router.
///
/// Supply [builder] to show a dialog directly, or override [createRoute].
class RouterModalPage<T> extends Page<T> implements RouterPageable {
  /// Creates a [RouterModalPage].
  const RouterModalPage({
    this.builder,
    this.path,
    this.patternPath,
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

  @override
  final CanonicalPath<Object?>? path;

  @override
  final PatternPath<Object?>? patternPath;

  /// Whether tapping the barrier dismisses the modal route.
  final bool barrierDismissible;

  /// Optional barrier color; defaults to translucent black when [builder] runs.
  final Color? barrierColor;

  /// Returns a copy of this page replacing [builder] while preserving key and
  /// route metadata (useful inside `RoutePageDecorator` such as
  /// `ScopeBoundary`).
  RouterModalPage<T> withBuilder(WidgetBuilder builder) => RouterModalPage<T>(
    builder: builder,
    path: path,
    patternPath: patternPath,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    key: key,
    name: name,
    arguments: arguments,
    restorationId: restorationId,
    canPop: canPop,
    onPopInvoked: onPopInvoked,
  );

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
    path: path,
    patternPath: patternPath,
    builder: builder,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
  );
}
