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
final class DiViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>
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
  Scope? _ambientScope;
  Scope? _childScope;
  Object? _error;
  Object? _reportedNodeFailure;
  bool _started = false;
  bool _ready = false;

  void _disposeChildScope() {
    final scope = _childScope;
    _childScope = null;
    _started = false;
    _ready = false;
    _error = null;
    if (scope != null) unawaited(scope.dispose());
  }

  void _ensureChildScope(BuildContext context) {
    final builder = widget.moduleBuilder;
    if (builder == null) return;
    final ambient = ScopeProvider.of(context);
    if (_started && identical(_ambientScope, ambient)) return;
    _disposeChildScope();
    _ambientScope = ambient;
    _started = true;
    try {
      final scope = ambient.child(module: builder(context));
      _childScope = scope;
      unawaited(_initialize(scope));
    } catch (error, stackTrace) {
      _error = error;
      if (widget.errorBuilder == null) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'dangular',
            context: ErrorDescription(
              'while activating DiViewModelScope<$VM> child scope',
            ),
          ),
        );
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureChildScope(context);
  }

  @override
  void didUpdateWidget(DiViewModelScope<VM> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.moduleBuilder == null) {
      if (_childScope != null || _started) {
        _disposeChildScope();
        _ambientScope = null;
      }
    } else if (oldWidget.moduleBuilder == null) {
      _disposeChildScope();
      _ambientScope = null;
    }
  }

  Future<void> _initialize(Scope scope) async {
    try {
      await scope.initialize();
      if (mounted && identical(_childScope, scope)) {
        setState(() => _ready = true);
      }
    } catch (error, stackTrace) {
      if (mounted && identical(_childScope, scope)) {
        setState(() => _error = error);
        if (widget.errorBuilder == null) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stackTrace,
              library: 'dangular',
              context: ErrorDescription(
                'while initializing DiViewModelScope<$VM> child scope',
              ),
            ),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _disposeChildScope();
    super.dispose();
  }

  Widget _placeholder(BuildContext context) =>
      widget.placeholderBuilder?.call(context) ?? const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    if (widget.moduleBuilder != null) {
      _ensureChildScope(context);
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
    if (node?.state.phase == NodePhase.activationFailed) {
      final failure = node!.activationException!;
      if (widget.errorBuilder != null) {
        return widget.errorBuilder!(context, failure.cause);
      }
      if (!identical(_reportedNodeFailure, failure)) {
        _reportedNodeFailure = failure;
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: failure.cause,
            stack: failure.stackTrace,
            library: 'dangular',
            context: ErrorDescription(
              'while activating DiViewModelScope<$VM> node',
            ),
          ),
        );
      }
    }
    return _placeholder(context);
  }
}
