import 'dart:math';

import 'shrink_tree.dart';

/// Raised when [Gen.where] exceeds `maxFilterAttempts` without finding a
/// value satisfying the predicate.
final class GeneratorFilterExhaustedError extends StateError {
  /// Number of failed sampling attempts before giving up.
  final int attempts;

  /// Creates a [GeneratorFilterExhaustedError].
  GeneratorFilterExhaustedError(this.attempts)
    : super('Gen.where exhausted after $attempts attempts without a match');
}

/// Composable value generator paired with lazy Rose-tree shrinking.
final class Gen<T> {
  final ShrinkTree<T> Function(Random rng, int size) _build;

  /// Creates a [Gen] backed by a deterministic [ShrinkTree] factory.
  const Gen(this._build);

  /// Samples a lazy [ShrinkTree] from this generator using [rng] and [size].
  ShrinkTree<T> generate(Random rng, {int size = 30}) => _build(rng, size);

  /// Generator that always yields [value] with no shrinks.
  static Gen<T> constant<T>(T value) =>
      Gen<T>((_, _) => ShrinkTree<T>.singleton(value));

  /// Generates booleans, shrinking `true` toward `false`.
  static Gen<bool> boolean({double trueProbability = 0.5}) {
    if (trueProbability.isNaN ||
        trueProbability < 0.0 ||
        trueProbability > 1.0) {
      throw ArgumentError.value(
        trueProbability,
        'trueProbability',
        'Must be between 0.0 and 1.0',
      );
    }
    return Gen<bool>((rng, _) {
      final value = rng.nextDouble() < trueProbability;
      if (!value) return const ShrinkTree<bool>.singleton(false);
      return const ShrinkTree<bool>(true, [ShrinkTree<bool>.singleton(false)]);
    });
  }

  /// Generates integers in `[min, max]`, shrinking via binary search toward
  /// `0` (clamped into `[min, max]`).
  static Gen<int> integer({int min = -1000, int max = 1000}) {
    if (min > max) {
      throw ArgumentError('min ($min) must be <= max ($max)');
    }
    final target = 0 < min ? min : (0 > max ? max : 0);
    return Gen<int>((rng, size) {
      final value = _sampleBoundedInt(rng, min, max, size, target);
      return ShrinkTree.expand<int>(
        value,
        (current) => _shrinkIntToward(current, target),
      );
    });
  }

  /// Generates finite doubles in `[min, max]` (plus optional `NaN` / infinity),
  /// shrinking toward `0.0` (clamped into `[min, max]`).
  static Gen<double> doubleValue({
    double min = -1000.0,
    double max = 1000.0,
    bool allowNan = false,
    bool allowInfinity = false,
  }) {
    if (!min.isFinite || !max.isFinite || min > max) {
      throw ArgumentError('Invalid double bounds [$min, $max]');
    }
    final target = 0.0 < min ? min : (0.0 > max ? max : 0.0);
    return Gen<double>((rng, size) {
      double value;
      final roll = rng.nextDouble();
      if (allowNan && roll < 0.03) {
        value = double.nan;
      } else if (allowInfinity && roll < 0.06) {
        value = rng.nextBool() ? double.infinity : double.negativeInfinity;
      } else if (size <= 0) {
        value = target;
      } else {
        final span = max - min;
        final scaledSpan = span.isFinite
            ? span * (size / 64.0).clamp(0.05, 1.0)
            : 1e6;
        final low = (target - scaledSpan / 2).clamp(min, max);
        final high = (target + scaledSpan / 2).clamp(min, max);
        if (roll < 0.08) {
          value = switch (rng.nextInt(3)) {
            0 => target,
            1 => min,
            _ => max,
          };
        } else {
          value = low + rng.nextDouble() * (high - low);
        }
      }
      return ShrinkTree.expand<double>(
        value,
        (current) => _shrinkDoubleToward(current, target, min, max),
      );
    });
  }

  /// Generates strings of length `[minLength, maxLength]`.
  ///
  /// By default emits well-formed UTF-16 scalar sequences (ASCII, URI/JSON
  /// boundary characters, and valid multi-byte Unicode scalars without unpaired
  /// surrogates or leading BOM). Pass [asciiOnly] `true` for ASCII-only text or
  /// supply a custom [alphabet].
  static Gen<String> string({
    int minLength = 0,
    int maxLength = 32,
    bool asciiOnly = false,
    List<String>? alphabet,
  }) {
    if (minLength < 0 || minLength > maxLength) {
      throw ArgumentError(
        'Invalid string length bounds [$minLength, $maxLength]',
      );
    }
    final chars = alphabet ?? (asciiOnly ? _asciiAlphabet : _unicodeAlphabet);
    if (chars.isEmpty || chars.any((c) => c.isEmpty)) {
      throw ArgumentError.value(
        alphabet,
        'alphabet',
        'Must not be empty or contain empty strings',
      );
    }
    final fallbackChar = chars.contains('a') ? 'a' : chars.first;
    final singleUnitChars = [
      for (final c in chars)
        if (c.length == 1) c,
    ];
    final padChar = singleUnitChars.isNotEmpty ? singleUnitChars.first : null;

    return Gen<String>((rng, size) {
      final effMax = _effectiveMaxLen(minLength, maxLength, size);
      final targetUnits = minLength == effMax
          ? minLength
          : (size <= 0
                ? minLength
                : minLength + rng.nextInt(effMax - minLength + 1));
      final charTrees = <ShrinkTree<String>>[];
      var codeUnits = 0;
      while (codeUnits < targetUnits) {
        final remaining = targetUnits - codeUnits;
        final ch = chars[rng.nextInt(chars.length)];
        if (ch.length <= remaining) {
          charTrees.add(_charShrinkTree(ch, fallbackChar));
          codeUnits += ch.length;
        } else if (padChar != null) {
          charTrees.add(_charShrinkTree(padChar, fallbackChar));
          codeUnits += padChar.length;
        } else {
          break;
        }
      }
      if (codeUnits < minLength) {
        if (padChar == null) {
          throw StateError(
            'Cannot satisfy minLength=$minLength with multi-unit alphabet',
          );
        }
        while (codeUnits < minLength) {
          charTrees.add(_charShrinkTree(padChar, fallbackChar));
          codeUnits += padChar.length;
        }
      }
      return _stringShrinkTree(charTrees, minLength, maxLength);
    });
  }

  /// Generates byte lists (`0..255`) of length `[minLength, maxLength]`.
  static Gen<List<int>> bytes({int minLength = 0, int maxLength = 64}) =>
      Gen.list<int>(
        Gen.integer(min: 0, max: 255),
        minLength: minLength,
        maxLength: maxLength,
      );

  /// Generates an enum value from [values], shrinking toward `values.first`.
  static Gen<E> enumValue<E extends Enum>(List<E> values) =>
      constantFrom<E>(values);

  /// Chooses one constant from [values], shrinking toward `values.first`.
  static Gen<T> constantFrom<T>(List<T> values) {
    if (values.isEmpty) {
      throw ArgumentError.value(values, 'values', 'Must not be empty');
    }
    return Gen<T>((rng, size) {
      final index = size <= 0 ? 0 : rng.nextInt(values.length);
      return ShrinkTree.expand<int>(
        index,
        (current) => current == 0 ? const [] : [0, current ~/ 2],
      ).map<T>((idx) => values[idx]);
    });
  }

  /// Chooses uniformly among [generators].
  static Gen<T> oneOf<T>(List<Gen<T>> generators) {
    if (generators.isEmpty) {
      throw ArgumentError.value(generators, 'generators', 'Must not be empty');
    }
    return Gen<T>((rng, size) {
      final idx = size <= 0 ? 0 : rng.nextInt(generators.length);
      return generators[idx].generate(rng, size: size);
    });
  }

  /// Chooses among [weighted] `(weight, gen)` entries proportionally by weight.
  static Gen<T> frequency<T>(List<(int weight, Gen<T> gen)> weighted) {
    if (weighted.isEmpty) {
      throw ArgumentError.value(weighted, 'weighted', 'Must not be empty');
    }
    var total = 0;
    for (final (w, _) in weighted) {
      if (w <= 0) {
        throw ArgumentError.value(w, 'weight', 'Weights must be positive');
      }
      total += w;
    }
    return Gen<T>((rng, size) {
      if (size <= 0) return weighted.first.$2.generate(rng, size: size);
      var roll = rng.nextInt(total);
      for (final (w, g) in weighted) {
        roll -= w;
        if (roll < 0) return g.generate(rng, size: size);
      }
      return weighted.last.$2.generate(rng, size: size);
    });
  }

  /// Generates lists of elements from [element] with length in
  /// `[minLength, maxLength]`.
  static Gen<List<E>> list<E>(
    Gen<E> element, {
    int minLength = 0,
    int maxLength = 20,
  }) {
    if (minLength < 0 || minLength > maxLength) {
      throw ArgumentError(
        'Invalid list length bounds [$minLength, $maxLength]',
      );
    }
    return Gen<List<E>>((rng, size) {
      final effMax = _effectiveMaxLen(minLength, maxLength, size);
      final length = size <= 0 || effMax == minLength
          ? minLength
          : minLength + rng.nextInt(effMax - minLength + 1);
      final trees = [
        for (var i = 0; i < length; i++) element.generate(rng, size: size),
      ];
      return _listShrinkTree<E>(trees, minLength);
    });
  }

  /// Generates sets of unique elements from [element] with size in
  /// `[minLength, maxLength]`.
  static Gen<Set<E>> set<E>(
    Gen<E> element, {
    int minLength = 0,
    int maxLength = 20,
    int maxAttempts = 200,
  }) {
    if (minLength < 0 || minLength > maxLength) {
      throw ArgumentError('Invalid set size bounds [$minLength, $maxLength]');
    }
    return Gen<Set<E>>((rng, size) {
      final effMax = _effectiveMaxLen(minLength, maxLength, size);
      final target = size <= 0 || effMax == minLength
          ? minLength
          : minLength + rng.nextInt(effMax - minLength + 1);
      final trees = <ShrinkTree<E>>[];
      final seen = <E>{};
      var attempts = 0;
      while (trees.length < target && attempts < maxAttempts) {
        final sampleSize = _retrySampleSize(size, attempts);
        attempts++;
        final tree = element.generate(rng, size: sampleSize);
        if (seen.add(tree.value)) {
          trees.add(tree);
        }
      }
      if (trees.length < minLength) {
        throw GeneratorFilterExhaustedError(attempts);
      }
      return _listShrinkTree<E>(trees, minLength)
          .map<Set<E>>((items) => Set<E>.unmodifiable(items))
          .where((s) => s.length >= minLength)!;
    });
  }

  /// Generates maps with unique keys from [keys] and values from [values] with
  /// entry count in `[minLength, maxLength]`.
  static Gen<Map<K, V>> mapOf<K, V>(
    Gen<K> keys,
    Gen<V> values, {
    int minLength = 0,
    int maxLength = 20,
    int maxAttempts = 200,
  }) {
    if (minLength < 0 || minLength > maxLength) {
      throw ArgumentError('Invalid map size bounds [$minLength, $maxLength]');
    }
    return Gen<Map<K, V>>((rng, size) {
      final effMax = _effectiveMaxLen(minLength, maxLength, size);
      final target = size <= 0 || effMax == minLength
          ? minLength
          : minLength + rng.nextInt(effMax - minLength + 1);
      final entries = <ShrinkTree<MapEntry<K, V>>>[];
      final seenKeys = <K>{};
      var attempts = 0;
      while (entries.length < target && attempts < maxAttempts) {
        final sampleSize = _retrySampleSize(size, attempts);
        attempts++;
        final kTree = keys.generate(rng, size: sampleSize);
        if (!seenKeys.add(kTree.value)) continue;
        final vTree = values.generate(rng, size: size);
        entries.add(_combineEntry(kTree, vTree));
      }
      if (entries.length < minLength) {
        throw GeneratorFilterExhaustedError(attempts);
      }
      return _listShrinkTree<MapEntry<K, V>>(entries, minLength)
          .map<Map<K, V>>(
            (pairs) =>
                Map<K, V>.unmodifiable({for (final p in pairs) p.key: p.value}),
          )
          .where((m) => m.length >= minLength)!;
    });
  }

  /// Builds a generator parameterized by the current size budget.
  static Gen<T> sized<T>(Gen<T> Function(int size) build) =>
      Gen<T>((rng, size) => build(size).generate(rng, size: size));

  /// Builds a bounded recursive generator starting from [base] at `size <= 0`
  /// or `depth >= maxDepth`.
  static Gen<T> recursive<T>({
    required Gen<T> base,
    required Gen<T> Function(Gen<T> self, int depth) step,
    int maxDepth = 4,
  }) {
    Gen<T> atDepth(int depth) => Gen<T>((rng, size) {
      if (size <= 0 || depth >= maxDepth) {
        return base.generate(rng, size: size);
      }
      final nextSize = max(0, size ~/ 2);
      return step(atDepth(depth + 1), depth).generate(rng, size: nextSize);
    });
    return atDepth(0);
  }

  /// Combines two generators into a 2-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B)> combine2<A, B>(Gen<A> a, Gen<B> b) => Gen<(A, B)>(
    (rng, size) =>
        _combinePair(a.generate(rng, size: size), b.generate(rng, size: size)),
  );

  /// Combines three generators into a 3-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B, C)> combine3<A, B, C>(Gen<A> a, Gen<B> b, Gen<C> c) =>
      combine2(combine2(a, b), c).map((t) => (t.$1.$1, t.$1.$2, t.$2));

  /// Combines four generators into a 4-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B, C, D)> combine4<A, B, C, D>(
    Gen<A> a,
    Gen<B> b,
    Gen<C> c,
    Gen<D> d,
  ) => combine2(
    combine2(a, b),
    combine2(c, d),
  ).map((t) => (t.$1.$1, t.$1.$2, t.$2.$1, t.$2.$2));

  /// Combines five generators into a 5-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B, C, D, E)> combine5<A, B, C, D, E>(
    Gen<A> a,
    Gen<B> b,
    Gen<C> c,
    Gen<D> d,
    Gen<E> e,
  ) => combine2(
    combine4(a, b, c, d),
    e,
  ).map((t) => (t.$1.$1, t.$1.$2, t.$1.$3, t.$1.$4, t.$2));

  /// Combines six generators into a 6-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B, C, D, E, F)> combine6<A, B, C, D, E, F>(
    Gen<A> a,
    Gen<B> b,
    Gen<C> c,
    Gen<D> d,
    Gen<E> e,
    Gen<F> f,
  ) => combine2(
    combine3(a, b, c),
    combine3(d, e, f),
  ).map((t) => (t.$1.$1, t.$1.$2, t.$1.$3, t.$2.$1, t.$2.$2, t.$2.$3));

  /// Combines seven generators into a 7-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B, C, D, E, F, G)> combine7<A, B, C, D, E, F, G>(
    Gen<A> a,
    Gen<B> b,
    Gen<C> c,
    Gen<D> d,
    Gen<E> e,
    Gen<F> f,
    Gen<G> g,
  ) => combine2(
    combine4(a, b, c, d),
    combine3(e, f, g),
  ).map((t) => (t.$1.$1, t.$1.$2, t.$1.$3, t.$1.$4, t.$2.$1, t.$2.$2, t.$2.$3));

  /// Combines eight generators into an 8-tuple record with component-wise
  /// shrinking.
  static Gen<(A, B, C, D, E, F, G, H)> combine8<A, B, C, D, E, F, G, H>(
    Gen<A> a,
    Gen<B> b,
    Gen<C> c,
    Gen<D> d,
    Gen<E> e,
    Gen<F> f,
    Gen<G> g,
    Gen<H> h,
  ) => combine2(combine4(a, b, c, d), combine4(e, f, g, h)).map(
    (t) => (
      t.$1.$1,
      t.$1.$2,
      t.$1.$3,
      t.$1.$4,
      t.$2.$1,
      t.$2.$2,
      t.$2.$3,
      t.$2.$4,
    ),
  );

  /// Maps generated values lazily while preserving shrinking.
  Gen<R> map<R>(R Function(T value) transform) =>
      Gen<R>((rng, size) => generate(rng, size: size).map<R>(transform));

  /// Monadic bind deriving a dependent generator from the sampled [T],
  /// shrinking both outer and inner trees while keeping invariants intact.
  Gen<R> flatMap<R>(Gen<R> Function(T value) next) => Gen<R>((rng, size) {
    final outerSeed = rng.nextInt(0x7fffffff);
    final innerSeed = rng.nextInt(0x7fffffff);
    final outerTree = generate(Random(outerSeed), size: size);
    return outerTree.flatMap<R>(
      (val) => next(val).generate(Random(innerSeed), size: size),
    );
  });

  /// Filters generated and shrunk values by [predicate], throwing
  /// [GeneratorFilterExhaustedError] if [maxFilterAttempts] fail to match.
  Gen<T> where(
    bool Function(T value) predicate, {
    int maxFilterAttempts = 200,
  }) => Gen<T>((rng, size) {
    for (var attempt = 0; attempt < maxFilterAttempts; attempt++) {
      final tree = generate(
        rng,
        size: _retrySampleSize(size, attempt),
      ).where(predicate);
      if (tree != null) return tree;
    }
    throw GeneratorFilterExhaustedError(maxFilterAttempts);
  });

  /// Wraps this generator to emit `null` with [nullProbability], shrinking
  /// non-null values to `null` first.
  Gen<T?> nullable({double nullProbability = 0.2}) {
    if (nullProbability.isNaN ||
        nullProbability < 0.0 ||
        nullProbability > 1.0) {
      throw ArgumentError.value(
        nullProbability,
        'nullProbability',
        'Must be between 0.0 and 1.0',
      );
    }
    return Gen<T?>((rng, size) {
      if (size <= 0 || rng.nextDouble() < nullProbability) {
        return ShrinkTree<T?>.singleton(null);
      }
      final inner = generate(rng, size: size).map<T?>((v) => v);
      return ShrinkTree<T?>(
        inner.value,
        _LazyListWrapper<ShrinkTree<T?>>(
          ShrinkTree<T?>.singleton(null),
          inner.children,
        ),
      );
    });
  }
}

final class _LazyListWrapper<T> extends Iterable<T> {
  final T _first;
  final Iterable<T> _rest;

  const _LazyListWrapper(this._first, this._rest);

  @override
  Iterator<T> get iterator => (() sync* {
    yield _first;
    yield* _rest;
  })().iterator;
}

const List<String> _asciiAlphabet = <String>[
  'a',
  'b',
  'c',
  'x',
  'y',
  'z',
  '0',
  '1',
  '9',
  ' ',
  '/',
  '?',
  '#',
  '%',
  '+',
  '-',
  '_',
  '.',
  ':',
  '=',
  '&',
  '"',
  '\\',
];

const List<String> _unicodeAlphabet = <String>[
  ..._asciiAlphabet,
  '한',
  '글',
  'é',
  '中',
  '😀',
];

int _effectiveMaxLen(int minLen, int maxLen, int size) {
  if (minLen >= maxLen || size <= 0) return minLen;
  final scaled = minLen + ((maxLen - minLen) * (size / 64.0)).ceil();
  return scaled.clamp(minLen, maxLen);
}

int _sampleBoundedInt(Random rng, int min, int max, int size, int target) {
  if (min == max) return min;
  if (size <= 0) return target;
  final roll = rng.nextDouble();
  if (roll < 0.08) {
    return switch (rng.nextInt(3)) {
      0 => target,
      1 => min,
      _ => max,
    };
  }
  final fullSpan = BigInt.from(max) - BigInt.from(min);
  final scale = (size / 64.0).clamp(0.05, 1.0);
  final maxWindow = (fullSpan.toDouble() * scale).round().clamp(1, 0x3fffffff);
  final halfWindow = maxWindow ~/ 2;
  final low = (BigInt.from(target) - BigInt.from(halfWindow)) < BigInt.from(min)
      ? min
      : target - halfWindow;
  final high =
      (BigInt.from(target) + BigInt.from(halfWindow)) > BigInt.from(max)
      ? max
      : target + halfWindow;
  final windowSpan = high - low;
  if (windowSpan <= 0) return low;
  if (windowSpan < 0x7fffffff) {
    return low + rng.nextInt(windowSpan + 1);
  }
  final offset = (rng.nextDouble() * windowSpan).round();
  return (low + offset).clamp(min, max);
}

Iterable<int> _shrinkIntToward(int current, int target) sync* {
  if (current == target) return;
  yield target;
  final cur = BigInt.from(current);
  final tgt = BigInt.from(target);
  var diff = cur - tgt;
  final sign = diff.isNegative ? -BigInt.one : BigInt.one;
  final seen = <int>{target};
  while (diff != BigInt.zero) {
    final step = diff ~/ BigInt.two;
    if (step == BigInt.zero) break;
    final candidate = (cur - step).toInt();
    if (candidate != current && seen.add(candidate)) {
      yield candidate;
    }
    diff = step;
  }
  final twoBack = (cur - sign * BigInt.two).toInt();
  if ((cur - tgt).abs() > BigInt.two &&
      twoBack != current &&
      seen.add(twoBack)) {
    yield twoBack;
  }
  final oneBack = (cur - sign).toInt();
  if ((cur - tgt).abs() > BigInt.one &&
      oneBack != current &&
      seen.add(oneBack)) {
    yield oneBack;
  }
}

int _retrySampleSize(int size, int attempt) =>
    attempt == 0 ? size : max(size, attempt);

Iterable<double> _shrinkDoubleToward(
  double current,
  double target,
  double min,
  double max,
) sync* {
  if ((current.isNaN && target.isNaN) || current == target) return;
  if (current.isNaN || current.isInfinite) {
    if (!target.isNaN) yield target;
    return;
  }
  if ((current - target).abs() < 1e-12) return;
  yield target;
  final seen = <double>{target};
  final truncated = current.truncateToDouble();
  if (truncated >= min &&
      truncated <= max &&
      truncated != current &&
      (truncated - target).abs() < (current - target).abs() &&
      seen.add(truncated)) {
    yield truncated;
  }
  var diff = current - target;
  for (var i = 0; i < 24; i++) {
    diff /= 2.0;
    if (diff.abs() < 1e-9) break;
    final candidate = current - diff;
    if (candidate >= min &&
        candidate <= max &&
        candidate != current &&
        (candidate - target).abs() < (current - target).abs() &&
        seen.add(candidate)) {
      yield candidate;
    }
  }
}

ShrinkTree<String> _charShrinkTree(String ch, String fallback) {
  if (ch == fallback) return ShrinkTree<String>.singleton(ch);
  return ShrinkTree<String>(ch, [ShrinkTree<String>.singleton(fallback)]);
}

ShrinkTree<String> _stringShrinkTree(
  List<ShrinkTree<String>> chars,
  int minLength,
  int maxLength,
) {
  final joined = [for (final c in chars) c.value].join();
  final baseTree = _listShrinkTree<String>(chars, 0);
  return baseTree
          .map<String>((list) => list.join())
          .where((s) => s.length >= minLength && s.length <= maxLength) ??
      ShrinkTree<String>.singleton(joined);
}

ShrinkTree<List<E>> _listShrinkTree<E>(
  List<ShrinkTree<E>> elements,
  int minLength,
) {
  final root = List<E>.unmodifiable([for (final e in elements) e.value]);
  return ShrinkTree<List<E>>(
    root,
    _SyncChildIterable<ShrinkTree<List<E>>>(() sync* {
      final len = elements.length;
      if (len > minLength) {
        if (len > minLength + 1) {
          yield _listShrinkTree<E>(elements.sublist(0, minLength), minLength);
        }
        var chunk = max(1, (len - minLength) ~/ 2);
        while (chunk >= 1) {
          for (var start = 0; start < len; start += chunk) {
            final end = min(start + chunk, len);
            final nextLen = len - (end - start);
            if (nextLen >= minLength && nextLen < len) {
              if (nextLen == minLength && len > minLength + 1 && start == 0) {
                continue;
              }
              yield _listShrinkTree<E>([
                ...elements.sublist(0, start),
                ...elements.sublist(end),
              ], minLength);
            }
          }
          if (chunk == 1) break;
          chunk ~/= 2;
        }
      }
      for (var i = 0; i < len; i++) {
        for (final shrunkElem in elements[i].children) {
          final updated = List<ShrinkTree<E>>.of(elements);
          updated[i] = shrunkElem;
          yield _listShrinkTree<E>(updated, minLength);
        }
      }
    }),
  );
}

ShrinkTree<(A, B)> _combinePair<A, B>(ShrinkTree<A> a, ShrinkTree<B> b) {
  return ShrinkTree<(A, B)>(
    (a.value, b.value),
    _SyncChildIterable<ShrinkTree<(A, B)>>(() sync* {
      for (final ac in a.children) {
        yield _combinePair(ac, b);
      }
      for (final bc in b.children) {
        yield _combinePair(a, bc);
      }
    }),
  );
}

ShrinkTree<MapEntry<K, V>> _combineEntry<K, V>(
  ShrinkTree<K> k,
  ShrinkTree<V> v,
) => _combinePair(k, v).map((pair) => MapEntry<K, V>(pair.$1, pair.$2));

final class _SyncChildIterable<T> extends Iterable<T> {
  final Iterable<T> Function() _factory;

  const _SyncChildIterable(this._factory);

  @override
  Iterator<T> get iterator => _factory().iterator;
}
