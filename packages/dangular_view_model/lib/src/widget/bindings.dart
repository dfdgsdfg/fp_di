import 'dart:async';

import 'package:dangular_state_machine/contract.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_listenable/fp_listenable.dart';

import '../view_model/contract.dart';

/// Provides a [ViewModel] of type [VM] to descendant widgets and manages its
/// lifecycle when owned.
final class ViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends StatefulWidget {
  /// Creates a [ViewModelScope] that creates, initializes, and disposes [VM].
  const ViewModelScope({
    super.key,
    required VM Function(BuildContext) create,
    this.autoInit = true,
    required this.child,
  }) : _create = create,
       _value = null;

  /// Creates a [ViewModelScope] exposing an externally managed [viewModel].
  const ViewModelScope.value({
    super.key,
    required VM viewModel,
    required this.child,
  }) : _create = null,
       _value = viewModel,
       autoInit = false;

  /// Returns the nearest ancestor [VM], subscribing to VM instance swaps only,
  /// or `null` if no scope exists above [context].
  static VM? maybeOf<VM extends ViewModel<dynamic, dynamic, dynamic>>(
    BuildContext context,
  ) => context.dependOnInheritedWidgetOfExactType<_VmInherited<VM>>()?.vm;

  /// Returns the nearest ancestor [VM], subscribing to VM instance swaps only,
  /// or throws a [StateError] if no scope exists above [context].
  static VM of<VM extends ViewModel<dynamic, dynamic, dynamic>>(
    BuildContext context,
  ) =>
      maybeOf<VM>(context) ??
      (throw StateError('No ViewModelScope<$VM> exists above this context.'));

  final VM Function(BuildContext)? _create;
  final VM? _value;

  /// Whether an owned view model has `init()` called on mount.
  final bool autoInit;

  /// Descendant subtree that can look up [VM] from [BuildContext].
  final Widget child;

  @override
  State<ViewModelScope<VM>> createState() => _ViewModelScopeState<VM>();
}

class _ViewModelScopeState<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends State<ViewModelScope<VM>> {
  VM? _vm;
  bool _owned = false;

  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    final isOwned = widget._create != null;
    final vm = widget._value ?? widget._create!(context);
    if (isOwned && widget.autoInit) {
      try {
        _ignore(vm.init());
      } catch (_) {
        _ignore(vm.dispose());
        rethrow;
      }
    }
    _vm = vm;
    _owned = isOwned;
  }

  void _release() {
    final vm = _vm;
    final owned = _owned;
    _vm = null;
    _owned = false;
    if (owned && vm != null) _ignore(vm.dispose());
  }

  @override
  void didUpdateWidget(ViewModelScope<VM> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget._create == null) != (widget._create == null)) {
      _release();
      _create();
    } else if (!_owned) {
      _vm = widget._value;
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _VmInherited<VM>(vm: _vm!, child: widget.child);
}

void _ignore(FutureOr<void> result) {
  if (result is Future<void>) unawaited(result);
}

class _VmInherited<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends InheritedWidget {
  const _VmInherited({required this.vm, required super.child});
  final VM vm;

  @override
  bool updateShouldNotify(_VmInherited<VM> oldWidget) =>
      !identical(vm, oldWidget.vm);
}

/// Lookup extensions on [BuildContext] for [ViewModel]s.
extension ViewModelContext on BuildContext {
  /// Returns the nearest ancestor [VM] without subscribing, or `null` if none.
  VM? maybeReadVm<VM extends ViewModel<dynamic, dynamic, dynamic>>() {
    final inherited =
        getElementForInheritedWidgetOfExactType<_VmInherited<VM>>();
    return inherited == null ? null : (inherited.widget as _VmInherited<VM>).vm;
  }

  /// Returns the nearest ancestor [VM] without subscribing, or throws.
  VM readVm<VM extends ViewModel<dynamic, dynamic, dynamic>>() =>
      maybeReadVm<VM>() ??
      (throw StateError('No ViewModelScope<$VM> exists above this context.'));

  /// Returns the nearest ancestor [VM], subscribing to VM instance swaps only,
  /// or `null` if none.
  VM? maybeVmOf<VM extends ViewModel<dynamic, dynamic, dynamic>>() =>
      ViewModelScope.maybeOf<VM>(this);

  /// Returns the nearest ancestor [VM], subscribing to VM instance swaps only,
  /// or throws.
  VM vmOf<VM extends ViewModel<dynamic, dynamic, dynamic>>() =>
      ViewModelScope.of<VM>(this);
}

/// Flutter [ValueListenable] adapters for [StateSource].
extension StateSourceListenable<S> on StateSource<S> {
  /// Non-throwing [ValueListenable] view of this source's [signal].
  ValueListenable<S?> get listenable => signal.asValueListenable();

  /// Returns a cached [ValueListenable] selected via [selector].
  ValueListenable<R> selectListenable<R>(StateSelector<S?, R> selector) =>
      selectBy(selector).asValueListenable();
}

/// Flutter [ValueListenable] adapters for [SeededStateSource].
extension SeededStateSourceListenable<S> on SeededStateSource<S> {
  /// Non-null [ValueListenable] view of this seeded source's [signal].
  ValueListenable<S> get listenable => signal.asValueListenable();

  /// Returns a cached [ValueListenable] selected via seeded [selector].
  ValueListenable<R> selectSeededListenable<R>(StateSelector<S, R> selector) =>
      selectSeeded(selector).asValueListenable();
}

/// Flutter [ValueListenable] override adapter for [StateSelector].
extension StateSelectorListenableOverride<S, R> on StateSelector<S, R> {
  /// Creates a [StateSelectorOverride] backed by a Flutter [replacement].
  StateSelectorOverride<S, R> overrideWithListenable(
    ValueListenable<R> replacement,
  ) => overrideWith(replacement.asSignal());
}
