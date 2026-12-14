---
type: gap
title: "Typed Path Algebra — Known Gaps"
description: "Verified open differences between the accepted fp_path prism round-trip law and the current URI parser."
tags: [path, fp_path, gap]
---

# Typed Path Algebra — Known Gaps

## <a id="g-fp-pth-001"></a>G-FP-PTH-001 — Trailing empty `ParamSegment` breaks `PathCodecs.string` round-trip

- Spec: [`spec.md#algebraic-laws`](spec.md#algebraic-laws) states the Pattern Prism Round-Trip law `p.parseUri(p.toCanonical(x).toUri()) == p.toCanonical(x)` for valid encoded values.
- Implementation: In [`routeable_path.dart`](../../../packages/fp_path/lib/src/routeable_path.dart#L979-L983) and [`path_parser.dart`](../../../packages/fp_path/lib/src/path_parser.dart#L73-L75), `parseUri` and `PatternPathParser.toCanonicalPath` unconditionally strip a trailing empty URI segment (`if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast()`). When a pattern ends with a `ParamSegment<String>` using `PathCodecs.string` and encodes `""`, `toUri()` emits a trailing `/` whose empty final segment is removed on parse, causing `parseUri` and `toCanonicalPath` to return `null`.
- Impact: `PathCodecs.string` accepts `""` as valid input, yet patterns whose final segment is a string parameter fail round-trip parsing on empty strings.
- Resolution condition: Either `PathCodecs.string` or trailing-segment matching documents and enforces non-empty final `ParamSegment` values (or distinguishes trailing-slash literal routes from empty trailing `ParamSegment`s), and round-trip tests verify the accepted rule.
- Evidence: Inspected `PatternPath.parseUri` (`packages/fp_path/lib/src/routeable_path.dart` lines 979–983) and `PatternPathParser.toCanonicalPath` (`packages/fp_path/lib/src/path_parser.dart` lines 73–75).
