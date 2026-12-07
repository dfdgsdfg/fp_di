import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

/// Paint and priority lane for app-level overlays.
enum OverlayLayer {
  /// Background persistent overlay layer.
  persistent,

  /// Bottom sheet overlay layer.
  bottomSheet,

  /// Modal dialog overlay layer.
  dialog,

  /// Debug-only overlay layer.
  debug,
}

/// Base contract for declarative overlay routes producing a result of type [T].
abstract class OverlayRoute<T> {
  /// Unique identifier used for replacement and dismissal.
  String get id;

  /// Paint lane in which this overlay is rendered.
  OverlayLayer get layer;

  /// Relative priority within [layer]; lower values paint on top.
  int get priority => 0;

  /// Optional set of router pattern paths where this overlay is visible.
  Set<PatternPath>? get allowedRoutes => null;

  /// Whether this overlay is preserved during default `popAll` calls.
  bool get isPinned => false;

  /// Widget builder for the overlay content.
  WidgetBuilder get builder;

  Completer<T?>? _completer;
  Completer<T?> get _result => _completer ??= Completer<T?>();

  /// Future completed when this overlay route is dismissed.
  Future<T?> get future => _result.future;

  /// Completes [future] with [result] if it has not already completed.
  void onDismiss(T? result) {
    if (!_result.isCompleted) _result.complete(result);
  }

  /// Checks the result against this route's reified type parameter.
  void dismissDynamic(Object? result) => onDismiss(result as T?);
}

/// Centered modal dialog overlay route.
class DialogOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [DialogOverlayRoute].
  DialogOverlayRoute({
    required this.id,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
    this.isPinned = false,
    this.barrierDismissible = true,
    this.barrierColor,
  });
  @override
  final String id;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath>? allowedRoutes;
  @override
  final bool isPinned;

  /// Whether tapping the modal barrier dismisses this dialog.
  final bool barrierDismissible;

  /// Custom color for the modal barrier behind this dialog.
  final Color? barrierColor;
  @override
  OverlayLayer get layer => OverlayLayer.dialog;
}

/// Bottom-aligned modal sheet overlay route.
class BottomSheetOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [BottomSheetOverlayRoute].
  BottomSheetOverlayRoute({
    required this.id,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
    this.isPinned = false,
    this.isDismissible = true,
    this.barrierColor,
  });
  @override
  final String id;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath>? allowedRoutes;
  @override
  final bool isPinned;

  /// Whether tapping the modal barrier dismisses this bottom sheet.
  final bool isDismissible;

  /// Custom color for the modal barrier behind this bottom sheet.
  final Color? barrierColor;
  @override
  OverlayLayer get layer => OverlayLayer.bottomSheet;
}

/// Pinned overlay route rendered in the persistent layer.
class PersistentOverlayRoute extends OverlayRoute<void> {
  /// Creates a [PersistentOverlayRoute].
  PersistentOverlayRoute({
    required this.id,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
  });
  @override
  final String id;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath>? allowedRoutes;
  @override
  bool get isPinned => true;
  @override
  OverlayLayer get layer => OverlayLayer.persistent;
}

/// Pinned overlay route accepted only when debug mode is enabled.
class DebugOverlayRoute extends OverlayRoute<void> {
  /// Creates a [DebugOverlayRoute].
  DebugOverlayRoute({
    required this.id,
    required this.builder,
    this.priority = 0,
    this.allowedRoutes,
  });
  @override
  final String id;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  final Set<PatternPath>? allowedRoutes;
  @override
  bool get isPinned => true;
  @override
  OverlayLayer get layer => OverlayLayer.debug;
}
