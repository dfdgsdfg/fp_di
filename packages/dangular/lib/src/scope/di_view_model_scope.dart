import 'dart:async';

import 'package:dangular_fp_di/dangular_fp_di.dart';
import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';

/// Wraps a [ViewModel] dependency in a lifecycle-managed [Component].
Component<VM>
viewModelComponent<VM extends ViewModel<dynamic, dynamic, dynamic>>({
  required Dependency<VM> dependency,
  TypedIdentityKey<VM>? key,
  bool autoInit = true,
  String? debugLabel,
}) => stateMachineComponent<VM>(
  dependency: dependency,
  key: key,
  autoInit: autoInit,
  debugLabel: debugLabel,
);

/// Provides a DI-resolved [ViewModel] to its subtree via [ViewModelScope].
class DiViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends StatefulWidget {
  /// Resolves [VM] from the ambient `Scope` and binds it to [child].
  const DiViewModelScope({
    TypedIdentityKey<VM>? key,
    this.placeholderBuilder,
    this.errorBuilder,
    required this.child,
  }) : diKey = key,
       moduleBuilder = null;

  /// Creates a child `Scope` from [moduleBuilder] and binds [VM] to [child].
  const DiViewModelScope.childScope({
    required Module Function(BuildContext context) this.moduleBuilder,
    TypedIdentityKey<VM>? key,
    this.placeholderBuilder,
    this.errorBuilder,
    required this.child,
  }) : diKey = key;

  /// Optional DI key used to look up [VM].
  final TypedIdentityKey<VM>? diKey;

  /// Optional builder for a child [Module] scoped to this widget.
  final Module Function(BuildContext)? moduleBuilder;

  /// Builder displayed while [VM] or the child scope is initializing.
  final WidgetBuilder? placeholderBuilder;

  /// Builder displayed if scope or [VM] activation fails.
  final Widget Function(BuildContext, Object)? errorBuilder;

  /// Subtree that receives the resolved [VM].
  final Widget child;

  @override
  State<DiViewModelScope<VM>> createState() => _DiViewModelScopeState<VM>();
}

class _DiViewModelScopeState<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends State<DiViewModelScope<VM>> {
  Scope? _childScope;
  Object? _error;
  bool _started = false;
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || widget.moduleBuilder == null) return;
    _started = true;
    try {
      _childScope = ScopeProvider.of(
        context,
      ).child(module: widget.moduleBuilder!(context));
      unawaited(_initialize(_childScope!));
    } catch (error) {
      _error = error;
    }
  }

  Future<void> _initialize(Scope scope) async {
    try {
      await scope.initialize();
      if (mounted) setState(() => _ready = true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    final scope = _childScope;
    if (scope != null) unawaited(scope.dispose());
    super.dispose();
  }

  Widget _placeholder(BuildContext context) =>
      widget.placeholderBuilder?.call(context) ?? const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    if (widget.moduleBuilder != null) {
      if (_error != null) {
        return widget.errorBuilder?.call(context, _error!) ??
            _placeholder(context);
      }
      if (!_ready) return _placeholder(context);
      return ScopeProvider.fixed(
        scope: _childScope!,
        child: DiViewModelScope<VM>(
          key: widget.diKey,
          placeholderBuilder: widget.placeholderBuilder,
          errorBuilder: widget.errorBuilder,
          child: widget.child,
        ),
      );
    }
    final node = context.watchMaybeDiNode<VM>(key: widget.diKey);
    if (node?.state.phase == NodePhase.active) {
      return ViewModelScope<VM>.value(
        viewModel: node!.value,
        child: widget.child,
      );
    }
    if (node?.state.phase == NodePhase.activationFailed &&
        widget.errorBuilder != null) {
      return widget.errorBuilder!(context, node!.activationException!.cause);
    }
    return _placeholder(context);
  }
}
