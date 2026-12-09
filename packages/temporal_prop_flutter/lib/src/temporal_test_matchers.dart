import 'package:matcher/matcher.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Matches a [TemporalViolation] instance, optionally filtering by
/// [propertyName] and/or [propertyKind].
///
/// Use with `throwsA(isTemporalViolation(propertyName: '...'))` or
/// `containsTemporalViolation(propertyName: '...')`.
Matcher isTemporalViolation({String? propertyName, String? propertyKind}) =>
    _TemporalViolationMatcher(
      propertyName: propertyName,
      propertyKind: propertyKind,
    );

/// Matches a `List<TemporalViolation>` returned by [TemporalTestZone.capture]
/// containing at least one matching violation.
Matcher containsTemporalViolation({
  String? propertyName,
  String? propertyKind,
}) => contains(
  isTemporalViolation(propertyName: propertyName, propertyKind: propertyKind),
);

final class _TemporalViolationMatcher extends Matcher {
  final String? propertyName;
  final String? propertyKind;

  const _TemporalViolationMatcher({this.propertyName, this.propertyKind});

  @override
  bool matches(Object? item, Map<dynamic, dynamic> matchState) {
    if (item is! TemporalViolation) return false;
    if (propertyName != null && item.propertyName != propertyName) return false;
    if (propertyKind != null && item.propertyKind != propertyKind) return false;
    return true;
  }

  @override
  Description describe(Description description) {
    final parts = <String>[
      if (propertyName != null) 'propertyName="$propertyName"',
      if (propertyKind != null) 'propertyKind="$propertyKind"',
    ];
    final detail = parts.isEmpty ? '' : ' (${parts.join(', ')})';
    return description.add('a TemporalViolation$detail');
  }
}
