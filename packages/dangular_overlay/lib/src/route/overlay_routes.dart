import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:fp_path/fp_path.dart';

import 'contract.dart';

/// Centered modal dialog overlay route.
class DialogOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [DialogOverlayRoute].
  DialogOverlayRoute({
    required this.key,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
    this.isPinned = false,
    this.barrierDismissible = true,
    this.barrierColor,
    this.userDismissResult,
  });
  @override
  final IdentityKey key;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath<Object?>>? allowedRoutes;
  @override
  final bool isPinned;

  /// Whether tapping the modal barrier dismisses this dialog.
  final bool barrierDismissible;

  @override
  bool get hasBarrier => true;

  @override
  bool get isUserDismissible => barrierDismissible;

  /// Custom color for the modal barrier behind this dialog.
  @override
  final Color? barrierColor;
  @override
  final T? userDismissResult;
  @override
  OverlayLayer get layer => OverlayLayer.dialog;
}

/// Bottom-aligned modal sheet overlay route.
class BottomSheetOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [BottomSheetOverlayRoute].
  BottomSheetOverlayRoute({
    required this.key,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
    this.isPinned = false,
    this.isDismissible = true,
    this.barrierColor,
    this.userDismissResult,
  });
  @override
  final IdentityKey key;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath<Object?>>? allowedRoutes;
  @override
  final bool isPinned;

  /// Whether tapping the modal barrier dismisses this bottom sheet.
  final bool isDismissible;

  @override
  bool get hasBarrier => true;

  @override
  bool get isUserDismissible => isDismissible;

  @override
  AlignmentGeometry get defaultAlignment => Alignment.bottomCenter;

  /// Custom color for the modal barrier behind this bottom sheet.
  @override
  final Color? barrierColor;
  @override
  final T? userDismissResult;
  @override
  OverlayLayer get layer => OverlayLayer.bottomSheet;
}

/// Pinned overlay route rendered in the persistent layer.
class PersistentOverlayRoute extends OverlayRoute<void> {
  /// Creates a [PersistentOverlayRoute].
  PersistentOverlayRoute({
    required this.key,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
  });
  @override
  final IdentityKey key;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath<Object?>>? allowedRoutes;
  @override
  bool get isPinned => true;
  @override
  OverlayLayer get layer => OverlayLayer.persistent;
}
