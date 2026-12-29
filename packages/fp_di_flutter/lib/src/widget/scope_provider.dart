import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_di/contract.dart';

import '../runtime/watched_keys.dart';

/// Makes one [Scope] available to descendants through the widget tree.
///
/// The caller owns every scope that it supplies. This widget only subscribes
/// to notifications while mounted; it never disposes a scope.
///
/// This widget only publishes. It does not create, initialize, or dispose a
/// scope, so the code that calls `initialize` also gets its failure.
///
/// [ScopeProvider.listenable] takes a [ValueListenable] that holds the
/// current scope, for example a `ValueNotifier<Scope>`. A lookup reads the
/// value of the listenable at the moment of the call. A change of the value
/// therefore reaches every lookup at once, before the next frame rebuilds a
/// widget.
///
/// To replace a scope and dispose it, change the value first. Call `dispose`
/// on the old scope after that:
///
/// ```dart
/// current.value = app;
/// await session.dispose();
/// ```
///
/// A scope answers no read from the moment its disposal starts, not even for
/// a key of its parent. With the other order, a widget that reads before the
/// change gets a `DisposedScopeError`.
///
/// {@category Riverpod}
class ScopeProvider extends StatefulWidget {
  /// Publishes the scope that [scope] holds at the moment of each lookup.
  const ScopeProvider.listenable({
    required ValueListenable<Scope> scope,
    required this.child,
    super.key,
  }) : _listenable = scope,
       _fixed = null;

  /// Publishes one [scope] that lives longer than this widget.
  ///
  /// Use this constructor only for a scope that is not disposed while this
  /// widget is mounted, such as the one scope of an application or of a
  /// test. A parent that rebuilds this widget with another scope replaces
  /// the scope only at the next frame. A lookup before that frame still
  /// reads the old scope. For a scope that changes, use
  /// [ScopeProvider.listenable].
  const ScopeProvider.fixed({
    required Scope scope,
    required this.child,
    super.key,
  }) : _listenable = null,
       _fixed = scope;

  final ValueListenable<Scope>? _listenable;
  final Scope? _fixed;

  /// The widget below this provider, which reads the published scope.
  final Widget child;

  @override
  State<ScopeProvider> createState() => _ScopeProviderState();

  /// The current [Scope] of the closest [ScopeProvider].
  ///
  /// Pass [key] to rebuild when the value of that key changes. Pass [nodeKey]
  /// to rebuild when the node that publishes that key changes its state, as
  /// `Scope.findNode` reads it. Pass `listenToScope: true` to rebuild only
  /// when the [Scope] object itself is replaced. With none of them, the
  /// lookup registers no rebuild dependency at all.
  ///
  /// A watched key is a [TypedIdentityKey]. A scope has no lookup for a
  /// collection key,
  /// so a collection key has no watcher.
  /// Throws a [FlutterError] when no [ScopeProvider] is above [buildContext].
  /// Use [maybeOf] when a provider is optional.
  static Scope of(
    BuildContext buildContext, {
    TypedIdentityKey<Object?>? key,
    TypedIdentityKey<Object?>? nodeKey,
    bool listenToScope = false,
  }) {
    final state = _stateOf(
      buildContext,
      key: key,
      nodeKey: nodeKey,
      listenToScope: listenToScope,
    );
    if (state == null) _missing();
    return state.current;
  }

  /// The current [Scope] of the closest [ScopeProvider], or null when no
  /// [ScopeProvider] is above [buildContext].
  ///
  /// The arguments are those of [of]. A call with [key], [nodeKey], or
  /// `listenToScope: true` that finds no provider rebuilds the widget when
  /// the widget moves below a provider.
  ///
  /// Use it for a widget that also works without a provider, for example
  /// with a scope that the host holds outside the widget tree:
  ///
  /// ```dart
  /// final scope = ScopeProvider.maybeOf(context) ?? fallback;
  /// ```
  static Scope? maybeOf(
    BuildContext buildContext, {
    TypedIdentityKey<Object?>? key,
    TypedIdentityKey<Object?>? nodeKey,
    bool listenToScope = false,
  }) => _stateOf(
    buildContext,
    key: key,
    nodeKey: nodeKey,
    listenToScope: listenToScope,
  )?.current;

  /// The state of the closest provider, with the rebuild dependencies that
  /// the arguments ask for, or null when no provider is above.
  static _ScopeProviderState? _stateOf(
    BuildContext buildContext, {
    required TypedIdentityKey<Object?>? key,
    required TypedIdentityKey<Object?>? nodeKey,
    required bool listenToScope,
  }) {
    if (key is DiCollectionKey<Object?>) {
      throw ArgumentError.value(
        key,
        'key',
        'cannot watch a collection key. Collection keys have no single '
            'Scope lookup.',
      );
    }
    if (nodeKey is DiCollectionKey<Object?>) {
      throw ArgumentError.value(
        nodeKey,
        'nodeKey',
        'cannot watch a collection key node. Collection keys have no single '
            'publisher node.',
      );
    }
    if (key != null || nodeKey != null) {
      _ScopeProviderState? state;
      for (final (watched, aspect) in <(TypedIdentityKey<Object?>, Object)>[
        if (nodeKey != null) (nodeKey, _NodeAspect(nodeKey)),
        if (key != null) (key, key),
      ]) {
        final model = InheritedModel.inheritFrom<_InheritedDiModel>(
          buildContext,
          aspect: aspect,
        );
        if (model == null) {
          // `inheritFrom` records nothing when it finds no model. This call
          // also finds none, and it makes the framework rebuild the widget
          // when the widget moves below a provider.
          buildContext.dependOnInheritedWidgetOfExactType<_InheritedDiModel>();
          return null;
        }
        model.state.watch(watched);
        state = model.state;
      }
      return state;
    }
    if (listenToScope) {
      return buildContext
          .dependOnInheritedWidgetOfExactType<_InheritedScope>()
          ?.state;
    }
    final identity =
        buildContext
                .getElementForInheritedWidgetOfExactType<_InheritedScope>()
                ?.widget
            as _InheritedScope?;
    return identity?.state;
  }
}

class _ScopeProviderState extends State<ScopeProvider> implements WatchedKeys {
  int _version = 0;

  /// The aspects that changed since the last build: a key for a watcher of
  /// its value, and a [_NodeAspect] for a watcher of its node.
  final Set<Object> _changed = <Object>{};
  bool _notifyAll = false;

  /// The state of the node of each watched key at the last comparison, or
  /// null when no node publishes the key.
  final Map<TypedIdentityKey<Object?>, NodeState?> _watched =
      <TypedIdentityKey<Object?>, NodeState?>{};

  /// The frame callback of the scheduled comparison, or null.
  int? _comparison;

  /// Whether a callback after the frame moves this state to the new scope.
  bool _retargetScheduled = false;

  /// Whether the listenable changed while `setState` was disallowed, so even
  /// a reverted A-B-A value notifies dependents that observed the intermediate
  /// scope.
  bool _deferredSwap = false;

  /// The scope whose transitions this state listens to. It is the scope that
  /// the inherited widgets compare, so a replacement notifies the dependents.
  late Scope _subscribed;

  /// The scope that a lookup reads. After a change of the listenable, the
  /// inherited widgets carry the old scope until the next build; this getter
  /// does not.
  Scope get current => widget._listenable?.value ?? widget._fixed!;

  @override
  void initState() {
    super.initState();
    widget._listenable?.addListener(_onSourceChanged);
    _subscribed = current;
    _listen();
  }

  @override
  void didUpdateWidget(covariant ScopeProvider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget._listenable, widget._listenable)) {
      oldWidget._listenable?.removeListener(_onSourceChanged);
      widget._listenable?.addListener(_onSourceChanged);
    }
    _retarget();
  }

  void _onSourceChanged() {
    if (!mounted) return;
    if (!_acceptsSetState) {
      _retargetAfterFrame();
      return;
    }
    setState(_retarget);
  }

  /// Whether the framework accepts `setState` now.
  ///
  /// The framework builds, lays out, paints, and unmounts in the persistent
  /// callbacks of a frame. A `State.dispose` runs there while the tree is
  /// locked. A build can also run outside a frame, when a host calls
  /// `BuildOwner.buildScope`, and only the debug flag of the build owner
  /// shows it. The check of `setState` is an assertion of the framework, so
  /// an assertion reads the flag.
  bool get _acceptsSetState {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return false;
    }
    var building = false;
    assert(() {
      building = context.owner?.debugBuilding ?? false;
      return true;
    }());
    return !building;
  }

  /// Moves to the new scope after the frame that runs or that comes next.
  ///
  /// A lookup already reads the new scope. The widgets that listen rebuild in
  /// the frame after the callback.
  void _retargetAfterFrame() {
    _deferredSwap = true;
    if (_retargetScheduled) return;
    _retargetScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _retargetScheduled = false;
      if (!mounted) return;
      if (!_deferredSwap && identical(current, _subscribed)) return;
      setState(_retarget);
    });
    // A build outside a frame has no frame that runs the callback.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// Listens to [_subscribed]. A scope whose disposal mutation started takes
  /// no listener, and it has no transition that a watcher reads.
  void _listen() {
    if (_answers(_subscribed)) _subscribed.addListener(_onTransition);
  }

  /// Moves the subscription to [current] when the scope was replaced.
  void _retarget() {
    final deferred = _deferredSwap;
    _deferredSwap = false;
    final next = current;
    final same = identical(next, _subscribed);
    if (same && !deferred) return;
    if (!same) {
      _subscribed.removeListener(_onTransition);
      _subscribed = next;
    }
    _version++;
    _notifyAll = true;
    if (!same) _listen();
    for (final key in _watched.keys.toList()) {
      _watched[key] = _read(key);
    }
  }

  /// Starts to compare the node of [key] at each comparison.
  void watch(TypedIdentityKey<Object?> key) {
    if (!_watched.containsKey(key)) _watched[key] = _read(key);
  }

  /// Stops to compare the node of [key]. The element of the model calls it
  /// when no dependent watches [key].
  void unwatch(TypedIdentityKey<Object?> key) {
    _watched.remove(key);
  }

  @override
  Set<TypedIdentityKey<Object?>> get debugWatchedKeys =>
      Set<TypedIdentityKey<Object?>>.unmodifiable(_watched.keys);

  NodeState? _read(TypedIdentityKey<Object?> key) {
    if (!_answers(_subscribed)) return null;
    return _subscribed.findNode<Object?>(key: key)?.state;
  }

  /// Whether the lookups of [scope] answer: until its disposal mutation
  /// starts. A hold can keep a requested disposal waiting, and a withdrawal
  /// in that time still changes a watched key.
  static bool _answers(Scope scope) {
    final phase = scope.state.phase;
    return phase != ScopePhase.disposing && phase != ScopePhase.disposed;
  }

  /// A transition of the runtime. The runtime calls a listener many times in
  /// one mutation, so the call only schedules one comparison before the next
  /// frame. A transition schedules no frame while no key was watched, because
  /// the comparison would read nothing.
  void _onTransition() {
    if (!mounted || _comparison != null || _watched.isEmpty) return;
    _comparison = SchedulerBinding.instance.scheduleFrameCallback(
      (_) => _compare(),
    );
  }

  /// Compares the node of each watched key with the state that was kept.
  void _compare() {
    _comparison = null;
    if (!mounted) return;
    // A scope whose disposal mutation started answers no read, so a rebuild
    // could only throw. The owner replaces the scope, and the replacement
    // notifies each dependent.
    if (!_answers(_subscribed)) return;
    final changed = <Object>{};
    for (final key in _watched.keys.toList()) {
      final before = _watched[key];
      final next = _read(key);
      if (next == before) continue;
      _watched[key] = next;
      changed.add(_NodeAspect(key));
      // A watcher of the value reads another value only when another node
      // answers, when the node committed again, or when the value appears
      // or leaves.
      if (before?.id != next?.id ||
          before?.commits != next?.commits ||
          (before?.phase == NodePhase.active) !=
              (next?.phase == NodePhase.active)) {
        changed.add(key);
      }
    }
    if (changed.isEmpty) return;
    setState(() {
      _version++;
      _changed.addAll(changed);
    });
  }

  @override
  void dispose() {
    widget._listenable?.removeListener(_onSourceChanged);
    _subscribed.removeListener(_onTransition);
    if (_comparison case final id?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final changedKeys = Set<Object>.of(_changed);
    final notifyAll = _notifyAll;
    _changed.clear();
    _notifyAll = false;
    // The identity publisher sits inside, so a descendant that only needs the
    // scope object rebuilds on a scope swap and on nothing else.
    return _InheritedDiModel(
      state: this,
      scope: _subscribed,
      version: _version,
      changedKeys: changedKeys,
      notifyAll: notifyAll,
      child: _InheritedScope(
        state: this,
        scope: _subscribed,
        child: widget.child,
      ),
    );
  }
}

/// Carries the scope object only. Notifies solely on identity change.
class _InheritedScope extends InheritedWidget {
  const _InheritedScope({
    required this.state,
    required this.scope,
    required super.child,
  });

  final _ScopeProviderState state;
  final Scope scope;

  @override
  bool updateShouldNotify(_InheritedScope oldWidget) =>
      scope != oldWidget.scope;
}

/// Carries per-key change notifications for `watchDi` and per-node change
/// notifications for `watchMaybeDiNode`.
class _InheritedDiModel extends InheritedModel<Object> {
  const _InheritedDiModel({
    required this.state,
    required this.scope,
    required this.version,
    required this.changedKeys,
    required this.notifyAll,
    required super.child,
  });

  final _ScopeProviderState state;
  final Scope scope;
  final int version;
  final Set<Object> changedKeys;
  final bool notifyAll;

  @override
  InheritedModelElement<Object> createElement() =>
      _InheritedDiModelElement(this);

  @override
  bool updateShouldNotify(_InheritedDiModel oldWidget) {
    return scope != oldWidget.scope || version != oldWidget.version;
  }

  @override
  bool updateShouldNotifyDependent(
    _InheritedDiModel oldWidget,
    Set<Object> dependencies,
  ) {
    if (scope != oldWidget.scope) return true;
    if (notifyAll) return true;
    return dependencies.any(changedKeys.contains);
  }
}

/// The element of [_InheritedDiModel]. It keeps the aspects of the last
/// build of each dependent, and it stops the watch of a key that no
/// dependent watches.
///
/// The framework keeps each aspect of a dependent until the dependent leaves
/// the tree, also when a later build does not register the aspect again.
/// This element starts a new set of aspects at the first lookup in a new
/// build of the dependent, after a frame. A dependent that rebuilds with
/// other keys therefore stops to watch the old keys.
///
/// A lookup is in a new build when the dependent is dirty, after its own
/// `setState` or a notification, or when it has another widget, after its
/// parent rebuilt it. Any other lookup only adds an aspect. Such a lookup
/// comes from a descendant builder that reads the context of the dependent,
/// or from a `LayoutBuilder`. A dependent that rebuilds with no lookup of
/// this provider keeps its aspects until it leaves the tree.
final class _InheritedDiModelElement extends InheritedModelElement<Object> {
  _InheritedDiModelElement(_InheritedDiModel super.widget);

  /// The aspects of each dependent, with the frame and the widget of the
  /// build that registered the first of them.
  ///
  /// The framework reads the same set through [getDependencies].
  final Map<Element, _Lookups> _lookups = HashMap<Element, _Lookups>();

  /// The number of aspects of all dependents that watch each key: one for
  /// the value and one for the node of the key.
  final Map<TypedIdentityKey<Object?>, int> _counts =
      HashMap<TypedIdentityKey<Object?>, int>();

  /// The keys whose count fell to zero since the last sweep.
  final Set<TypedIdentityKey<Object?>> _released =
      HashSet<TypedIdentityKey<Object?>>();

  /// The number of sweeps. A sweep runs after each frame that has a lookup,
  /// so a lookup of a later build reads another number.
  int _frame = 0;

  bool _sweepScheduled = false;

  _ScopeProviderState get _state => (widget as _InheritedDiModel).state;

  @override
  void updateDependencies(Element dependent, Object? aspect) {
    if (aspect == null) {
      // This library always passes an aspect. A dependency without an aspect
      // rebuilds the dependent at each notification and watches no key.
      _remove(dependent);
      super.updateDependencies(dependent, aspect);
      return;
    }
    final lookups = _lookups[dependent];
    if (lookups != null && !_isNewBuild(dependent, lookups)) {
      if (lookups.aspects.add(aspect)) _retain(aspect);
    } else {
      // The first lookup of a new build replaces the aspects of the last one.
      if (lookups != null) _release(lookups.aspects);
      final aspects = HashSet<Object>()..add(aspect);
      _lookups[dependent] = (
        frame: _frame,
        widget: dependent.widget,
        aspects: aspects,
      );
      setDependencies(dependent, aspects);
      _retain(aspect);
    }
    _scheduleSweep();
  }

  /// Whether a lookup of [dependent] starts a new build after [lookups].
  ///
  /// A build in the frame of [lookups] only adds aspects. The framework
  /// clears the dirty flag after `build` and before the build of the
  /// children. A rebuild from the parent always brings another widget,
  /// because the framework does not rebuild a child for the same widget.
  bool _isNewBuild(Element dependent, _Lookups lookups) =>
      lookups.frame != _frame &&
      (dependent.dirty || !identical(dependent.widget, lookups.widget));

  @override
  void removeDependent(Element dependent) {
    _remove(dependent);
    super.removeDependent(dependent);
  }

  void _remove(Element dependent) {
    final lookups = _lookups.remove(dependent);
    if (lookups == null) return;
    _release(lookups.aspects);
    _scheduleSweep();
  }

  void _retain(Object aspect) {
    final key = _keyOf(aspect);
    _counts[key] = (_counts[key] ?? 0) + 1;
  }

  void _release(Set<Object> aspects) {
    for (final aspect in aspects) {
      final key = _keyOf(aspect);
      final count = _counts[key]! - 1;
      if (count > 0) {
        _counts[key] = count;
      } else {
        _counts.remove(key);
        _released.add(key);
      }
    }
  }

  /// Sweeps after the frame. A key that a dependent releases and registers
  /// again in the same frame stays watched, with the state it had.
  void _scheduleSweep() {
    if (_sweepScheduled) return;
    _sweepScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _sweep());
    // A build outside a frame has no frame that runs the callback.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _sweep() {
    _sweepScheduled = false;
    _frame++;
    if (_released.isEmpty) return;
    final released = _released.toList();
    _released.clear();
    if (!mounted) return;
    for (final key in released) {
      if (!_counts.containsKey(key)) _state.unwatch(key);
    }
  }

  static TypedIdentityKey<Object?> _keyOf(Object aspect) => switch (aspect) {
    _NodeAspect(:final key) => key,
    _ => aspect as TypedIdentityKey<Object?>,
  };
}

/// The aspects of one dependent, with the frame and the widget of the build
/// that registered the first of them.
typedef _Lookups = ({int frame, Widget widget, Set<Object> aspects});

/// The aspect of a widget that watches the node of [key].
@immutable
class _NodeAspect {
  const _NodeAspect(this.key);

  final TypedIdentityKey<Object?> key;

  @override
  bool operator ==(Object other) => other is _NodeAspect && other.key == key;

  @override
  int get hashCode => Object.hash(_NodeAspect, key);
}

Never _missing() {
  throw FlutterError(
    'No ScopeProvider found above this BuildContext. '
    'Wrap the subtree in ScopeProvider before using di/watchDi.',
  );
}
