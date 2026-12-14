import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'adapter.dart';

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
  late R _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.selector(widget.valueListenable.value);
    widget.valueListenable.addListener(_onValueChanged);
  }

  @override
  void didUpdateWidget(covariant ValueListenableSelector<T, R> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.valueListenable, widget.valueListenable)) {
      oldWidget.valueListenable.removeListener(_onValueChanged);
      widget.valueListenable.addListener(_onValueChanged);
    }
    _selected = widget.selector(widget.valueListenable.value);
  }

  @override
  void dispose() {
    widget.valueListenable.removeListener(_onValueChanged);
    super.dispose();
  }

  @pragma('vm:prefer-inline')
  bool _same(R previous, R next) {
    if (identical(previous, next)) return true;
    final equals = widget.equals;
    return equals != null ? equals(previous, next) : previous == next;
  }

  void _onValueChanged() {
    final next = widget.selector(widget.valueListenable.value);
    if (_same(_selected, next)) return;
    setState(() {
      _selected = next;
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _selected, widget.child);
}
