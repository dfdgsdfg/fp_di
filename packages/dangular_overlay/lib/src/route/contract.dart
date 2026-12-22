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

  /// Generalized boundary [IdentityKey] derived from [id].
  IdentityKey get identityKey => ValueIdentityKey<String>(id);

  /// Paint lane in which this overlay is rendered.
  OverlayLayer get layer;

  /// Relative priority within [layer]; lower values paint on top.
  int get priority => 0;

  /// Optional set of router pattern paths where this overlay is visible.
  Set<PatternPath<Object?>>? get allowedRoutes => null;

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
