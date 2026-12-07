import 'package:flutter/widgets.dart';

/// Base page for URL-addressable modal routes owned by the router.
///
/// Override [createRoute] to supply a dialog or another modal implementation.
class RouterModalPage<T> extends Page<T> {
  /// Creates a [RouterModalPage].
  const RouterModalPage({
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    super.canPop,
    super.onPopInvoked,
  });

  @override
  Route<T> createRoute(BuildContext context) =>
      throw UnsupportedError('Override RouterModalPage.createRoute.');
}
