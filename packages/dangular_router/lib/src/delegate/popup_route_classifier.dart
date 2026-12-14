import 'package:flutter/widgets.dart';

import '../route/router_modal_page.dart';

/// Origin classification for a pushed [PopupRoute] on the page [Navigator].
enum PopupRouteKind {
  /// Router-managed modal backed by [RouterModalPage].
  routerModalPage,

  /// Internal Material popup such as a dropdown, popup menu, or search view.
  materialInternal,

  /// Direct raw popup push bypassing both the router modal contract and
  /// external overlay management.
  stray,
}

/// Default runtime-type prefixes for Flutter Material internal [PopupRoute]s.
const Set<String> defaultMaterialInternalPopupPrefixes = <String>{
  '_DropdownRoute',
  '_PopupMenuRoute',
  '_SearchPageRoute',
};

/// Classifies a [PopupRoute] as [PopupRouteKind].
PopupRouteKind classifyPopupRoute(
  Route<dynamic> route, {
  Set<String> materialInternalPrefixes = defaultMaterialInternalPopupPrefixes,
}) {
  if (route.settings is RouterModalPage) {
    return PopupRouteKind.routerModalPage;
  }
  final typeName = route.runtimeType.toString();
  if (materialInternalPrefixes.any(typeName.startsWith)) {
    return PopupRouteKind.materialInternal;
  }
  return PopupRouteKind.stray;
}
