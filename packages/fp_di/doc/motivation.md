# fp_di Motivation

**Automatic ordering. Safe release. Composed like functions and their
inverses.**

Each dependency is a pair: `create` makes a value from the keys that it reads,
and `dispose` releases that value. Pairs combine like functions with their
inverses. The `create` functions run forward, and the `dispose` functions run
backward:

```text
(c₂, d₂) · (c₁, d₁)  =  (c₂ ∘ c₁ ,  d₁ ∘ d₂)
```

```dart
final pool = Dependency1<Config, Pool>(
  create: (config) => Pool.open(config.url),
  dispose: (pool) => pool.close(),
);
// Creates: open, then lease. Disposes: release, then close.
final session = pool.map((pool) => pool.lease(), dispose: (s) => s.release());
```

A scope composes the pairs of its components along the keys that they read:
a component is created after the components whose keys it reads and disposed
before them. A failure disposes what was created, in reverse. Modules of
components are values that you combine, edit, and inspect before anything
runs. See the [`fp_di` README](../README.md) for the API guide.

## Motivation

A dependency container answers two questions: where a value comes from, and
when it exists. Most containers answer the first question. The application
then owns the second: the order of startup, the cleanup after a failed start,
and the order of release.
In get_it, for example, the release order is the reverse of the registration
order: a convention that the application keeps in step with the reads. In
`fp_di`, the order follows from the composition of the pairs, and the tests
check the laws of that composition.

Some libraries answer a part of the second question. In ZIO, a
[`ZLayer`](https://zio.dev/reference/contextual/zlayer) describes the
acquisition and the release of a service as one value. Layers compose, their
construction runs in parallel, a failure releases the acquired resources, and
`ZIO#provide` reports a missing dependency at compile time. A layer builds its
environment one time, for the program that it provides. A service that goes
away while the program runs, such as a user session at logout, is outside
that model.

`fp_di` keeps four guarantees together in one model:

- **Dependency order.** A component is created after the components whose
  keys it reads. Components that do not read each other start concurrently.
- **Transactional start.** A failed start releases what it created, in
  reverse, and publishes nothing.
- **Reverse release.** A component is released before the components that it
  reads. Components that do not read each other release concurrently.
- **Reactive rebinding.** When a publisher goes away, the components that read
  it are deactivated first, while the values that they read are still alive.
  When a publisher comes back, they activate again and read the new value.

The design adapts a subset of *A Programming Paradigm for Spatiotemporal
Composability* ([arXiv:2608.25512](https://arxiv.org/abs/2608.25512v1)). The
paper composes programs on two axes. On the spatial axis, components compose
through the keys that they require and provide: these are coeffects. On the
temporal axis, effects compose with their inverses: creation runs forward, and
release runs backward. In `fp_di`, a `Dependency` is both. Its pairs of
`create` and `dispose` are the effect algebra, and its shape of required and
optional keys is the coeffect algebra.

The lifecycle part of the paper (§4) keeps the two axes consistent while the
set of available keys changes over time. When a provider unloads, its key
stops being available first. The components that read the key deactivate
while their reads are still alive, and the provider releases after them.
Reactive rebinding comes from that part, and a layer that is built one time
does not need it.

Two parts of the paper are not adopted. A paper effect carries a witness that
its inverse restores the state; a `dispose` function does not. A paper key
carries operations with a commutativity contract, which make effects at
different keys provably independent; a `TypedIdentityKey` carries only a value. The
independence and confluence theorems rest on those parts, so `fp_di` does not
claim them. The
[paper adoption](../../../specs/di/architecture/spec.md#paper-adoption) table
states what is adopted and what is left out.

The combination is checked, not only stated:

- [Property tests](../test/pbt/laws_test.dart) check the laws of
  shapes, components, modules, and values with generated inputs.
- [Model-checking suites](../../../verification/test) check lazy resources,
  activation, rollback, reconciliation, cancellation, disposal, teardown,
  reentrancy, failure reporting, and their cross-model interaction, alongside
  the pinned TLC [differential oracle](../../../verification/tla/differential).

Both are evidence within finite bounds and stated assumptions, not a proof.
The [formal verification](../../../specs/verification/formal/spec.md) spec states
the bounds. The [specifications](../../../specs/spec.md) state the
requirements, the design, the known gaps, and the decisions.
[Agent setup](../../../agents/README.md) documents the shared guidance for
coding agents.
