import 'package:flutter/foundation.dart';
import 'package:fp_signal/fp_signal.dart';

import '../contract/contract.dart';

export '../contract/contract.dart';

part 'batch_value_notifier.dart';
part 'bridge.dart';
part 'combinators.dart';
part 'extensions.dart';

/// Returns whether [listenable] is backed by a `fp_signal` graph node
/// (directly as a [Signal] or via `asValueListenable()`). Not public API.
bool isSignalBackedValueListenable(ValueListenable<Object?> listenable) =>
    listenable is Signal<Object?> ||
    listenable is _SignalAsValueListenable<Object?>;
