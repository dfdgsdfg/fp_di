import 'dart:async';

import 'package:flutter/foundation.dart' show nonVirtual;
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
}

/// Base contract for declarative overlay routes producing a result of type [T].
abstract class OverlayRoute<T> {
  /// Unique [IdentityKey] used for replacement and dismissal.
  IdentityKey get key;

  /// Paint lane in which this overlay is rendered.
  OverlayLayer get layer;

  /// Relative priority within [layer]; lower values paint on top.
  int get priority => 0;

  /// Optional set of router pattern paths where this overlay is visible.
  Set<PatternPath<Object?>>? get allowedRoutes => null;

  /// Whether this overlay is preserved during default `popAll` calls.
  bool get isPinned => false;

  /// Whether this overlay paints a modal barrier and intercepts system back.
  bool get hasBarrier => false;

  /// Whether user interaction (barrier tap or system back) dismisses this
  /// overlay with [userDismissResult].
  bool get isUserDismissible => false;

  /// Optional barrier color used by the default host renderer when [hasBarrier]
  /// is `true`.
  Color? get barrierColor => null;

  /// Default content alignment used by the default host renderer when
  /// [hasBarrier] is `true`.
  AlignmentGeometry get defaultAlignment => Alignment.center;

  /// Result delivered to [future] when dismissed by a user interaction
  /// (barrier tap, system back, or sheet drag).
  ///
  /// Programmatic dismissals (`popAll`, `setStack`, duplicate replacement,
  /// disposal) settle with `null`.
  T? get userDismissResult => null;

  /// Widget builder for the overlay content.
  WidgetBuilder get builder;

  Completer<T?>? _completer;
  Completer<T?> get _result => _completer ??= Completer<T?>();

  /// Whether this overlay route's [future] has already completed.
  @nonVirtual
  bool get isDismissed => _completer?.isCompleted ?? false;

  /// Future completed when this overlay route is dismissed.
  @nonVirtual
  Future<T?> get future => _result.future;

  /// Completes [future] with [result] if it has not already completed.
  @nonVirtual
  void onDismiss(T? result) {
    if (!_result.isCompleted) _result.complete(result);
  }

  /// Checks the result against this route's reified type parameter.
  @nonVirtual
  void dismissDynamic(Object? result) => onDismiss(result as T?);
}
