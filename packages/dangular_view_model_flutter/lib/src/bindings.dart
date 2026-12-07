import 'dart:async';

import 'package:dangular_view_model/contract.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' hide VoidCallback;

/// Provides a [ViewModel] of type [VM] to descendant widgets and manages its
/// lifecycle when owned.
class ViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>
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
  late VM _vm;
  late bool _owned;
  @override
  void initState() {
    super.initState();
    _create();
  }

  void _create() {
    _owned = widget._create != null;
    _vm = widget._value ?? widget._create!(context);
    if (_owned && widget.autoInit) _ignore(_vm.init());
  }

  @override
  void didUpdateWidget(ViewModelScope<VM> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget._create == null) != (widget._create == null)) {
      if (_owned) _ignore(_vm.dispose());
      _create();
    } else if (!_owned) {
      _vm = widget._value!;
    }
  }

  @override
  void dispose() {
    if (_owned) _ignore(_vm.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _VmInherited<VM>(vm: _vm, child: widget.child);
}

void _ignore(FutureOr<void> result) {
  if (result is Future<void>) unawaited(result);
}

class _VmInherited<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends InheritedWidget {
  const _VmInherited({required this.vm, required super.child});
  final VM vm;
  @override
  InheritedElement createElement() => _VmElement<VM>(this);
  @override
  bool updateShouldNotify(_VmInherited<VM> oldWidget) =>
      !identical(vm, oldWidget.vm);
}

class _VmElement<VM extends ViewModel<dynamic, dynamic, dynamic>>
    extends InheritedElement {
  _VmElement(_VmInherited<VM> super.widget);
  final _dependents = <Element>{};
  final _detach = <void Function()>[];
  VM get vm => (widget as _VmInherited<VM>).vm;
  void _subscribe() {
    _detach.add(vm.state.listen((_) => _changed(vm.state)));
    _detach.add(vm.transition.listen((_) => _changed(vm.transition)));
  }

  void _changed(Object source) {
    for (final element in List<Element>.of(_dependents)) {
      _bags[element]?.changed(source);
    }
  }

  void _unsubscribe() {
    for (final detach in _detach) {
      detach();
    }
    _detach.clear();
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    _subscribe();
  }

  @override
  void update(covariant _VmInherited<VM> newWidget) {
    final changed = !identical(vm, newWidget.vm);
    if (changed) _unsubscribe();
    super.update(newWidget);
    if (changed) _subscribe();
  }

  @override
  void updateDependencies(Element dependent, Object? aspect) {
    super.updateDependencies(dependent, aspect);
    _dependents.add(dependent);
  }

  @override
  void removeDependent(Element dependent) {
    _dependents.remove(dependent);
    _bags[dependent]?.removeOwned(this);
    super.removeDependent(dependent);
  }

  @override
  void unmount() {
    _unsubscribe();
    super.unmount();
  }
}

/// Lookup, watch, and selector extensions on [BuildContext] for [ViewModel]s.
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

  /// Subscribes this element to state and transition updates of the nearest
  /// [VM].
  VM watchVm<VM extends ViewModel<dynamic, dynamic, dynamic>>() {
    final scope = _scope<VM>(this);
    final vm = scope.vm;
    _bag(this).read<Object?>(
      [vm.state, vm.transition],
      () => (vm.state.valueOrNull, vm.transition.value),
      null,
      owner: scope,
    );
    return vm;
  }

  /// Selects a value synchronously and rebuilds only when its comparison
  /// changes. A watch omitted on an unrelated rebuild may receive one final
  /// update before pruning. Scoped subscriptions detach synchronously on
  /// unmount.
  R selectVm<VM extends ViewModel<dynamic, dynamic, dynamic>, R>(
    R Function(VM vm) selector, {
    bool Function(R previous, R next)? equals,
  }) {
    final scope = _scope<VM>(this);
    final vm = scope.vm;
    return _bag(this).read<R>(
      [vm.state, vm.transition],
      () => selector(vm),
      equals,
      owner: scope,
    );
  }
}

_VmElement<VM> _scope<VM extends ViewModel<dynamic, dynamic, dynamic>>(
  BuildContext context,
) {
  final scope = context
      .getElementForInheritedWidgetOfExactType<_VmInherited<VM>>();
  if (scope == null) {
    throw StateError('No ViewModelScope<$VM> exists above this context.');
  }
  context.dependOnInheritedElement(scope);
  return scope as _VmElement<VM>;
}

/// Watch and selector extensions on standalone [StateSource] instances.
extension StateSourceContext<T> on StateSource<T> {
  /// Subscribes [context] to this source and returns its current value.
  T watchIn(BuildContext context) => selectIn<T>(context, (value) => value);

  /// Standalone sources use weak element references. After unmount, the next
  /// emission detaches listeners; omitted watches prune after their next
  /// update.
  R selectIn<R>(
    BuildContext context,
    R Function(T value) selector, {
    bool Function(R previous, R next)? equals,
  }) => _bag(context).read<R>([this], () => selector(value), equals);
}

final _bags = Expando<_ElementSubscriptionBag>('view model subscriptions');
_ElementSubscriptionBag _bag(BuildContext context) {
  final element = context as Element;
  return _bags[element] ??= _ElementSubscriptionBag(element);
}

class _Selection {
  _Selection(this.sources, this.select, this.equals, this.value, {this.owner});
  final List<StateSource<dynamic>> sources;
  final Object? owner;
  Object? Function() select;
  bool Function(Object?, Object?) equals;
  Object? value;
  bool touched = true;
  final detach = <void Function()>[];
  void dispose() {
    for (final cancel in detach) {
      cancel();
    }
    detach.clear();
  }
}

class _ElementSubscriptionBag {
  _ElementSubscriptionBag(Element element) : element = WeakReference(element);
  final WeakReference<Element> element;
  final _entries = <_Selection>[];
  bool _reading = false;
  bool _scheduled = false;
  int _slot = 0;
  int _pruneEpoch = 0;

  R read<R>(
    List<StateSource<dynamic>> sources,
    R Function() selector,
    bool Function(R, R)? equals, {
    Object? owner,
  }) {
    if (!_reading) {
      _reading = true;
      _slot = 0;
      for (final entry in _entries) {
        entry.touched = false;
      }
      _pruneAfterFrame();
    }
    final index = _slot++;
    final value = selector();
    bool compare(Object? a, Object? b) =>
        equals == null ? a == b : equals(a as R, b as R);
    if (index < _entries.length &&
        (!identical(_entries[index].owner, owner) ||
            !_sameSources(_entries[index].sources, sources))) {
      for (final entry in _entries.skip(index)) {
        entry.dispose();
      }
      _entries.removeRange(index, _entries.length);
    }
    if (index == _entries.length) {
      final entry = _Selection(sources, selector, compare, value, owner: owner);
      _entries.add(entry);
      if (owner == null) {
        for (final source in sources) {
          // A selector can itself capture a context. Keep the entire bag weak
          // from the source, so that capture cannot retain an unmounted tree.
          final reference = WeakReference(this);
          void Function()? cancel;
          cancel = source.listen((_) {
            final bag = reference.target;
            if (bag == null) {
              cancel?.call();
            } else {
              bag.changed(source);
            }
          });
          entry.detach.add(cancel);
        }
      }
    } else {
      final entry = _entries[index];
      entry.select = selector;
      entry.equals = compare;
      entry.value = value;
      entry.touched = true;
    }
    return value;
  }

  bool _sameSources(
    List<StateSource<dynamic>> a,
    List<StateSource<dynamic>> b,
  ) =>
      a.length == b.length &&
      List.generate(a.length, (i) => identical(a[i], b[i])).every((v) => v);

  void changed(Object source) {
    final target = element.target;
    if (target == null || !target.mounted) {
      dispose();
      return;
    }
    var changed = false;
    for (final entry in List<_Selection>.of(_entries)) {
      if (!entry.sources.any((s) => identical(s, source))) continue;
      final next = entry.select();
      if (!entry.equals(entry.value, next)) {
        entry.value = next;
        changed = true;
      }
    }
    if (!changed || _scheduled) return;
    _scheduled = true;
    void rebuild() {
      _scheduled = false;
      _reading = false;
      final target = element.target;
      if (target == null || !target.mounted) {
        dispose();
        return;
      }
      for (final entry in _entries) {
        entry.touched = false;
      }
      target.markNeedsBuild();
      _pruneAfterFrame();
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => rebuild());
    } else {
      rebuild();
    }
  }

  void _pruneAfterFrame() {
    final epoch = ++_pruneEpoch;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (epoch != _pruneEpoch) return;
      final target = element.target;
      if (target == null || !target.mounted) {
        dispose();
        return;
      }
      if (target.dirty) return;
      _entries.removeWhere((entry) {
        if (entry.touched) return false;
        entry.dispose();
        return true;
      });
      _reading = false;
    });
  }

  void removeOwned(Object owner) {
    _entries.removeWhere((entry) {
      if (!identical(entry.owner, owner)) return false;
      entry.dispose();
      return true;
    });
  }

  void dispose() {
    ++_pruneEpoch;
    _scheduled = false;
    for (final entry in _entries) {
      entry.dispose();
    }
    _entries.clear();
    _reading = false;
  }
}
