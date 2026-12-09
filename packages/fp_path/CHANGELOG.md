## 0.1.0

- Initial release with sealed `RouteablePath` ADT (`PatternPath` and
  `CanonicalPath`).
- `const` slot declarations (`PathParam`, `QueryParam`, `OptionalQueryParam`)
  with type-safe bindings (`PathParamValue`, `QuerySlotValue`, `.withValue`).
- `sealed class PathCodec<T>`, built-in `const` `PathCodecs` (`string`,
  `integer`, `doubleValue`, `boolean`, `enumByName`), `const MappedPathCodec`,
  and `.imap` invariant codec derivation.
- Route composition with `/` and `&`, `PatternPath.toString()` template
  formatting, `toCanonical` validation, and `PatternPathParser` with
  static-before-parameter precedence and alias normalization.
