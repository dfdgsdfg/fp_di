---
type: log
title: "Typed Path Algebra — Decision Log"
description: "Accepted design decisions for fp_path."
tags: [path, log]
---

# Typed Path Algebra — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Model route paths as a sealed PatternPath and CanonicalPath ADT without codegen

- Context: Raw string paths blur route templates and concrete URLs and hide missing parameters until runtime, while code-generated routers add mandatory `build_runner` overhead.
- Decision: Implement `RouteablePath` as a sealed pure-Dart ADT splitting `PatternPath` (template) from `CanonicalPath` (bound URL), using `/` and `&` operators and `PathCodec<T>` codecs with zero runtime dependencies.
- Consequences: Eliminates pattern-versus-concrete equality bugs and catches missing required parameters eagerly at construction time without code generation.
