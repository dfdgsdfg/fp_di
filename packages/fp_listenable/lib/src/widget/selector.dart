import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../runtime/adapter.dart';

/// Builder signature for [ValueListenableSelector].
typedef ValueSelectorWidgetBuilder<R> =
    Widget Function(BuildContext context, R selected, Widget? child);

/// Widget-injected inline selector for dynamic per-slice projections.
///
/// Rebuilds only when [selector] produces a distinct value according to
/// [equals] (default `==`). Preserves static [child] across rebuilds and
/// detaches synchronously in [State.dispose].
class ValueListenableSelector<T, R> extends StatefulWidget {
  /// Creates a widget subscribing to [valueListenable] and projecting via
  /// [selector].
  const ValueListenableSelector({
    super.key,
    required this.valueListenable,
    required this.selector,
    this.equals,
    required this.builder,
    this.child,
  });

  /// Observable source listened to by this widget.
  final ValueListenable<T> valueListenable;

  /// Pure projection selecting a slice from [valueListenable].
  final R Function(T value) selector;

  /// Optional equality predicate used to suppress redundant rebuilds.
  final ValueEquals<R>? equals;

  /// Builder invoked with the latest selected slice and static [child].
  final ValueSelectorWidgetBuilder<R> builder;

  /// Optional static child widget passed through to [builder].
  final Widget? child;

  @override
  State<ValueListenableSelector<T, R>> createState() =>
      _ValueListenableSelectorState<T, R>();
}

class _ValueListenableSelectorState<T, R>
    extends State<ValueListenableSelector<T, R>> {
  ValueListenable<T>? _subscribedListenable;
  R? _selected;

  @override
  void initState() {
    super.initState();
    final listenable = widget.valueListenable;
    listenable.addListener(_onValueChanged);
    _subscribedListenable = listenable;
    try {
      _selected = widget.selector(listenable.value);
    } catch (_) {
      _subscribedListenable = null;
      try {
        listenable.removeListener(_onValueChanged);
      } catch (_) {}
      rethrow;
    }
  }

  @override
  void didUpdateWidget(covariant ValueListenableSelector<T, R> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = _subscribedListenable;
    final next = widget.valueListenable;
    final swapped = !identical(previous, next);
    var addedNext = false;
    try {
      if (swapped) {
        next.addListener(_onValueChanged);
        addedNext = true;
      }
      _selected = widget.selector(next.value);
    } catch (_) {
      _subscribedListenable = null;
      _selected = null;
      if (addedNext) {
        try {
          next.removeListener(_onValueChanged);
        } catch (_) {}
      }
      if (previous != null) {
        try {
          previous.removeListener(_onValueChanged);
        } catch (_) {}
      }
      rethrow;
    }
    if (swapped) {
      _subscribedListenable = next;
      previous?.removeListener(_onValueChanged);
    }
  }

  @override
  void dispose() {
    final subscribed = _subscribedListenable;
    _subscribedListenable = null;
    _selected = null;
    try {
      subscribed?.removeListener(_onValueChanged);
    } finally {
      super.dispose();
    }
  }

  @pragma('vm:prefer-inline')
  bool _same(R previous, R next) {
    if (identical(previous, next)) return true;
    final equals = widget.equals;
    return equals != null ? equals(previous, next) : previous == next;
  }

  void _onValueChanged() {
    if (!mounted) return;
    final listenable = _subscribedListenable;
    if (listenable == null) return;
    final next = widget.selector(listenable.value);
    if (!mounted || _same(_selected as R, next)) return;
    setState(() {
      _selected = next;
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _selected as R, widget.child);
}
