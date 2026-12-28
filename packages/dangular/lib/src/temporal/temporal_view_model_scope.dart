import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/temporal.dart';
import 'package:flutter/widgets.dart';
import 'package:temporal_prop_core/runtime.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

import 'temporal_view_model_observer.dart';

/// Binds a [ViewModel] and attaches temporal widget/VM monitoring in debug.
final class TemporalViewModelScope<
  VM extends ViewModel<S, N, E>,
  S,
  N,
  E,
  ExtE,
  ExtN
>
    extends StatefulWidget {
  /// Creates and owns a [VM] via [create], reading its [temporalSpec] or
  /// monitoring it against [spec].
  const TemporalViewModelScope({
    super.key,
    required VM Function(BuildContext) create,
    this.spec,
    this.autoInit = true,
    this.paramKey,
    this.monitorName,
    this.onViolation,
    required this.child,
  }) : _create = create,
       _value = null;

  /// Provides a caller-owned [viewModel], preserving any pre-attached monitor
  /// or attaching via [spec] or [StateMachineTemporalSpecifiable.temporalSpec].
  const TemporalViewModelScope.value({
    super.key,
    required VM viewModel,
    this.spec,
    this.paramKey,
    this.monitorName,
    this.onViolation,
    required this.child,
  }) : _create = null,
       _value = viewModel,
       autoInit = false;

  final VM Function(BuildContext)? _create;
  final VM? _value;

  /// Optional factory returning the [TemporalSpec] when [VM] does not provide
  /// its own via [StateMachineTemporalSpecifiable].
  final TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec;

  /// Whether an owned [VM] is initialized automatically on mount.
  final bool autoInit;

  /// Optional route or parameter identifier recorded on widget steps.
  final Object? paramKey;

  /// Optional monitor name used in violation diagnostics.
  final String? monitorName;

  /// Optional callback invoked when a [TemporalViolation] occurs.
  final void Function(TemporalViolation)? onViolation;

  /// Subtree receiving the [ViewModel] and widget lifecycle monitoring.
  final Widget child;

  @override
  State<TemporalViewModelScope<VM, S, N, E, ExtE, ExtN>> createState() =>
      _TemporalViewModelScopeState<VM, S, N, E, ExtE, ExtN>();
}

class _TemporalViewModelScopeState<
  VM extends ViewModel<S, N, E>,
  S,
  N,
  E,
  ExtE,
  ExtN
>
    extends State<TemporalViewModelScope<VM, S, N, E, ExtE, ExtN>> {
  late VM _vm;
  late bool _owned;
  TemporalViewModelObserver<S, N, E, ExtE, ExtN>? _observer;

  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    _owned = widget._create != null;
    _vm = widget._value ?? widget._create!(context);
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      final Object host = _vm;
      if (TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(host) !=
          null) {
        _observer = null;
        return true;
      }
      final fallbackSpec = widget.spec ?? _resolveHostSpec(_vm);
      if (fallbackSpec == null) {
        throw StateError(
          'TemporalViewModelScope requires spec: when ${_vm.runtimeType} does '
          'not expose a non-null StateMachineTemporalSpecifiable.temporalSpec.',
        );
      }
      _observer = TemporalViewModelObserver<S, N, E, ExtE, ExtN>(
        spec: fallbackSpec,
        name: widget.monitorName,
        onViolation: widget.onViolation,
      )..attachTo(_vm);
      return true;
    }());
    if (_owned && widget.autoInit) _ignore(_vm.init());
  }

  TemporalSpec<S, N, E, ExtE, ExtN> Function()? _resolveHostSpec(VM vm) {
    final Object host = vm;
    if (host
        is! StateMachineTemporalSpecifiable<
          dynamic,
          dynamic,
          dynamic,
          dynamic,
          dynamic
        >) {
      return null;
    }
    final resolved = host.temporalSpec;
    if (resolved is! TemporalSpec<S, N, E, ExtE, ExtN>) return null;
    return () => resolved;
  }

  void _release() {
    if (_owned) {
      _ignore(_vm.dispose());
    } else {
      assert(() {
        _observer?.detachFrom(_vm);
        return true;
      }());
    }
    assert(() {
      _observer = null;
      return true;
    }());
  }

  @override
  void didUpdateWidget(
    covariant TemporalViewModelScope<VM, S, N, E, ExtE, ExtN> oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget._create == null) != (widget._create == null) ||
        (!_owned && !identical(_vm, widget._value))) {
      _release();
      _create();
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget child = widget.child;
    assert(() {
      child = TemporalWidgetScope<dynamic, dynamic, dynamic, dynamic, dynamic>(
        host: _vm,
        paramKey: widget.paramKey,
        builder: (_) => widget.child,
      );
      return true;
    }());
    return ViewModelScope<VM>.value(viewModel: _vm, child: child);
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }
}

void _ignore(FutureOr<void> result) {
  if (result is Future<void>) unawaited(result);
}
