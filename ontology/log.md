# Ontology Decisions

Append accepted decisions only. Newest at the bottom.
Current definitions live in YAML. Authoring guidance lives in [AGENTS.md](AGENTS.md).

## [2026-11-03] decision | Adopt a documentation-only local ontology for workspace topology

- Context: Specs own behavior, and rules own agent practice. No artifact gives stable identifiers or typed
  relations for the workspace packages and the runtimes they need. The documentation rules come from a
  sibling repository that keeps its own ontology, so any ID reuse needs a policy.
- Decision: Maintain flat YAML topic files under `ontology/` as reviewed documentation. Ship no validator,
  script, schema file, or CI wiring. Describe the format in [the format spec](../specs/ontology/spec.md).
  Adopt only the node kinds, relation types, and bindings that this repository has evidence for. Reuse
  another repository's ID only when its meaning matches. Cite only existing files in this repository.
- Consequences: The ontology adds no build or test cost. Integrity of IDs, endpoints, and evidence paths
  rests on manual review and can drift. The CI-workflow and WebView vocabulary of the sibling ontology is
  not available until a later decision adds it. A validator also needs a new decision that supersedes this one.
- References: [project architecture](../specs/di/architecture/spec.md).

## [2026-11-03] decision | Move the lifecycle glossary into concept nodes

- Context: The lifecycle spec glossary owned the project vocabulary. The ontology rule assigns short definitions and stable identity to `ontology/`, and the format now has a `concept` kind.
- Decision: Add `lifecycle.yml` with the 16 glossary terms as concept nodes in a new `lifecycle` domain. Behavior clauses were removed from the definitions after confirming that the lifecycle spec body states each one. The IDs `component_description` and `component_node` avoid the `component` kind name. The lifecycle spec keeps its `Glossary` heading as a pointer.
- Consequences: Terms have code anchors where a public type exists (`Component`, `ComponentHandle`, `DiContext`, `EffectLease`, `Undo`). Binding record, provider, provision, episode, release, rollback, cleanup, deactivation, withdrawal, failure region, and signal have no public type. Concepts that are not in the old glossary, such as key, shape, handle, and override, are not added by this decision.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle spec](../specs/di/lifecycle/spec.md#glossary).

## [2026-11-06] decision | Rebind scope and episode symbols after the context rename

- Context: The runtime renamed the scope type `DiContext` to `DiScope` and the activation `Context` to `DiContext`. The 2026-11-03 entry names `DiContext` as the scope anchor, so the old symbol now names a different concept.
- Decision: The `scope` concept binds `DiScope`. The `activation_episode` concept binds `DiContext`. The `dependency_key` concept binds `DiKey`.
- Consequences: Readers of the 2026-11-03 entry must read its `DiContext` as the current `DiScope`. Episode now has a public type.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-06] decision | Rename the provider and provision concepts

- Context: The runtime renamed its producer verb from provide to publish, because functional effect libraries use provide for the consumer side.
- Decision: The `provider` concept is now `publisher` with the term Publisher. The `provision` concept is now `publication` with the term Publication. The definitions do not change.
- Consequences: The old IDs are retired and are not reused. Earlier entries use the old IDs and terms.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-06] decision | Rebind the lease concept to Lease

- Context: The runtime removed `Effect` and renamed `EffectLease` to `Lease`.
- Decision: The `lease` concept binds the symbol `Lease`. The term and definition do not change.
- Consequences: The concept term and its public symbol now share one word.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-06] decision | Define a component as a shape plus a resource

- Context: The runtime replaced `Component.acquire`, `Component(create)`, and `Component.pure` with the unnamed constructor `Component(resource)`, and the release of `Resource` became optional.
- Decision: The `component_description` definition names its two parts: a graph shape and a `Resource` that creates the value and optionally releases it. The term, ID, and symbol do not change, and no `resource` node is added.
- Consequences: The definition matches the lifecycle spec. The `component_node` definition stays: a node is an installed registration of one component description.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-06] decision | Define a component as a source plus its publications

- Context: The runtime split a component into a source, which is a `Resource` or a `Graph`, and the keys it publishes. The activation context `DiContext` left the public API.
- Decision: The `component_description` definition names a source and its published keys. The `activation_episode` concept keeps its term and file binding but no longer binds the symbol `DiContext`, because the episode context has no public type. No `graph` node is added.
- Consequences: The definitions match the lifecycle spec. A concept without a symbol has no public type, as the topic description states.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-08] decision | Name the read source Dependency

- Context: The runtime renamed the source type `Graph` to `Dependency`.
- Decision: The `component_description` definition names its source as a `Resource` or a `Dependency`. No node is added for the source type, and the `dependency_key` concept does not change.
- Consequences: The definition matches the lifecycle spec and the public API.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-08] decision | A publisher is always a node

- Context: The runtime removed `DiScope.override`, so no binding record is owned by a scope without a node.
- Decision: The `publisher` definition names only a node. The term and ID do not change.
- Consequences: The definition matches the lifecycle spec, where a value that exists before activation enters through `Component.value`.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-08] decision | A node is created by initialize

- Context: The runtime removed `DiScope.use` and `DiScope.useModule`. A scope now declares its components at creation and creates its nodes in `initialize`.
- Decision: The `component_node` definition names the registration that a scope creates from one declared component in `initialize`. The term, ID, and symbol do not change.
- Consequences: The definition matches the lifecycle spec, where the contents of a scope are fixed at creation.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-08] decision | Bind the node concept to ComponentNode

- Context: The runtime renamed `ComponentHandle` to `ComponentNode`.
- Decision: The `component_node` file binding names the symbol `ComponentNode`. The term, ID, and definition do not change.
- Consequences: The concept name and the public type now match.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-08] decision | Make leases and inverses internal

- Context: The runtime removed `Resource`, `Lease`, and `Undo` from the public API; a `dispose` argument of a `Dependency` defines a release.
- Decision: The `lease` and `inverse` concepts keep their terms and file bindings without a symbol, because they have no public type. The `component_description` definition names a `Dependency` source and its key.
- Consequences: The ontology matches the public API, as its description states for concepts without a symbol.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-09] decision | Add the fpdart package

- Context: The workspace adds `packages/fp_di_fpdart`, a package that puts the public runtime API into fpdart types.
- Decision: `fp_di_fpdart` is a workspace component node with a `depends_on` edge to `fp_di_core`. fpdart itself gets no node, because it is an external pub package, not a platform of the workspace.
- Consequences: The ontology lists every workspace member of the root `pubspec.yaml`.
- References: [workspace.yml](workspace.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-10] decision | List the words of the public API in the ontology

- Context: The first decision shipped no script, so symbol bindings drifted: the `scope` concept bound `DiScope` to a file that no longer declares it. The public API had no checked vocabulary.
- Decision: Concept nodes list their words in `identifiers`. `vocabulary.yml` holds the Dart, Flutter, fpdart, diagnostics, and prefix words. New concepts name `Dependency`, `Module`, and `Lazy`. The `publisher` concept avoids `provision`. The `scope` binding moves to `scope.dart`. A script reads the ontology; this supersedes the rule of the first decision that no script ships.
- Consequences: Every word of the 441 public names resolves to a node. Some words have two meanings, such as `map` and `child`, and some concepts have two words, such as `maybe` and `optional`; the ontology records them as they are, and a rename needs its own decision.
- Supersedes: [Adopt a documentation-only local ontology for workspace topology](#2026-11-03-decision--adopt-a-documentation-only-local-ontology-for-workspace-topology), only its rule of no script.
- References: [vocabulary.yml](vocabulary.yml), [lifecycle.yml](lifecycle.yml), [format spec](../specs/ontology/spec.md#vocabulary).

## [2026-11-10] decision | Rename the cancellation signal concept to the cancellation token

- Context: The `cancellation_signal` concept had the term Signal. Its definition said that the spec defines a `CancellationSignal` and that no public type exists. The public type is `CancellationToken`, with one token for each failure region.
- Decision: The ID `cancellation_signal` is now `cancellation_token`, with the term Cancellation token. The definition names the `CancellationToken` of one failure region, and a file binding names the symbol `CancellationToken`. The identifiers do not change. The `failure_region` definition and the relation descriptions say token instead of signal. The `collection_key`, `contribution`, and `membership` definitions say contribution for an element of a collection key. The term Membership stays, because its definition still names the contributions that a reader sees.
- Consequences: The old ID is retired and is not reused. Earlier entries use the old ID and the term Signal. The `component_node` concept keeps the identifiers `member` and `members` for the components of a module or scope.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-10] decision | Make the words of the public API the terms for dispose functions, disposal, and readers

- Context: The public API and the READMEs say `dispose`, dispose function, and reader. The ontology had the term Inverse, listed `dispose` only as a Dart word, and had no concept for a disposal, a declaration, a reader, a dependent, or a shape. A concept has one term, so the words of the API and the words of the spec could not both be terms.
- Decision: The word of the public API is the term. The ID `inverse` is now `dispose_function` with the term Dispose function, and it avoids `inverse`. The `lease`, `release`, and `activation_episode` definitions say dispose function. New concepts name Disposal, Declaration, Reader, Dependent, and Shape. The words `dispose`, `disposed`, `disposing`, and `shape` move from the vocabulary nodes to these concepts. The `component_description` definition says that a scope creates a node, not that a component is installed.
- Consequences: The old ID is retired and is not reused. Earlier entries use the term Inverse. Prose says dispose function, and the TLA+ models keep the word Inverse in their identifiers. The states of a node that is not active, the words install and register, and the layer names of the architecture spec have no concept yet. The word consumer is not avoided, because it also names a caller of a package.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [lifecycle log](../specs/di/lifecycle/log.md), [format spec](../specs/ontology/spec.md#vocabulary).

## [2026-11-10] decision | Accept the definitions of the public API terms and narrow the Disposal definition

- Context: The entry before this one added the concepts Dispose function, Disposal, Declaration, Reader, Dependent, and Shape with definitions that no reviewer had confirmed. The Disposal definition had a second sentence that compared a disposal with a deactivation. A failed `initialize` removes the nodes that it created, and no caller calls `dispose` for them.
- Decision: The reviewer accepts the six definitions. The Disposal definition is its first sentence only, because the comparison states behavior, and the word permanent already says it. Disposal covers every permanent removal of a node, so it includes the nodes that a failed `initialize` removes.
- Consequences: The definitions pass the concept definition review of the format spec. The lifecycle spec still says unregister for the removal of a node; that word has no concept yet.
- References: [lifecycle.yml](lifecycle.yml), [format spec](../specs/ontology/spec.md#verification).

## [2026-11-10] decision | Define Dormant and name the node without the word registration

- Context: The state diagram, the READMEs, and the dartdoc say dormant, and no concept defined the word. An earlier entry of this date left it without a concept, because prose used it with two extents; the lifecycle log now limits it to the state of the diagram. The `component_node` definition called a node a registration, a word that the spec no longer uses for a node.
- Decision: A new concept Dormant names a node that is not active, has no running activation, and that the runtime tries to activate when its required keys resolve. The `component_node` definition says the runtime form of one declared component description. The words install, register, and unregister get no concept: creation of a node and Disposal name those events.
- Consequences: Dormant excludes a node that waits for a withdrawal, a blocked node, and a disposed node. The other states of the diagram have their meanings in the lifecycle spec, not in the ontology.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle spec](../specs/di/lifecycle/spec.md#runtime-behavior), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-10] decision | Make Mutation a concept

- Context: The public API says mutation in `SlowMutation` and `onSlowMutation`, and the word was listed only as a diagnostics word. Prose said mutation for a queued lifecycle operation and transaction for the same operation while it runs.
- Decision: A new concept Mutation names one lifecycle operation that a caller requests and that the runtime runs from its queue. The word `mutation` moves from the diagnostics vocabulary to this concept. The concept does not avoid the word transaction, because prose keeps it for the all-or-nothing activation.
- Consequences: Prose says mutation for the queued operation, before and while it runs. The TLA+ models and the private names of the runtime keep the word transaction.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-10] decision | Make Setup a concept

- Context: The `activation_episode` definition, the lifecycle spec, and the formal invariants say setup, and no concept defined the word. Some prose also said setup for the initialization of a scope and for an activation as a whole.
- Decision: A new concept Setup names the part of an activation episode that runs the steps of the `Dependency`, before the commit. Prose that meant the initialization of a scope or a whole activation now says so. The word strict gets no concept: it has one meaning, a collection read that waits for every contribution, and the Collection keys section of the lifecycle spec states it.
- Consequences: Setup is a part of an activation episode. A `Left` of the fpdart package fails the setup, and the activation then rolls back.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle spec](../specs/di/lifecycle/spec.md), [architecture spec](../specs/di/architecture/spec.md).

## [2026-11-11] decision | Accept the Dormant, Mutation, Setup, and Node definitions and keep Shape

- Context: Three entries of 2026-11-10 added the concepts Dormant, Mutation, and Setup and changed the `component_node` definition. No reviewer had confirmed these definitions. A review also asked whether graph words could replace the term Shape, which is a word of this project and not of the paper.
- Decision: The reviewer accepts the four definitions without a change. The term Shape stays.
- Consequences: No node and no relation changes. The private names of the runtime now follow these terms; the lifecycle log records the rename.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-11] decision | Rename the diagnostics vocabulary to the observation vocabulary

- Context: The architecture spec now names the read-only API layer observation, as the lifecycle spec does. The vocabulary node for the words of that layer had the ID `diagnostics_words` and the term Diagnostics vocabulary.
- Decision: The node is `observation_words` with the term Observation vocabulary. Its definition and its identifiers do not change.
- Consequences: No other node and no relation referred to the old ID. Earlier entries say diagnostics vocabulary for this node.
- References: [vocabulary.yml](vocabulary.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Add the word labels to the observation vocabulary

- Context: `DuplicateKeyError.members` listed the labels of members and is now `labels`. The vocabulary had `label` and not its plural.
- Decision: The observation vocabulary lists `labels`. The field `undeclared` of `UndeclaredKeyError` uses a word that the vocabulary already has.
- Consequences: No concept changes.
- References: [vocabulary.yml](vocabulary.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-11] decision | Add the state words to the observation vocabulary

- Context: `ComponentNode.state` and the enum `ComponentNodeState` make the states of `describe` public identifiers. The vocabulary had no entry for `state`, `activating`, and `waiting`.
- Decision: The observation vocabulary lists `state`, `activating`, and `waiting`. The other values use words of existing concepts.
- Consequences: No concept changes. The lifecycle spec keeps the meaning of each state in its Observation section.
- References: [vocabulary.yml](vocabulary.yml), [lifecycle spec](../specs/di/lifecycle/spec.md#observation).

## [2026-11-11] decision | Remove the word instance from the key identifiers

- Context: The getter `DependencyKey.instanceName` is `name` again, so no public identifier has the word instance.
- Decision: The `dependency_key` concept no longer lists `instance`. It keeps `name`.
- Consequences: No definition changes.
- References: [lifecycle.yml](lifecycle.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Add the suffix base to the naming vocabulary

- Context: `DependencyKey` is `DiKeyBase`, and `AnyComponent` is `ComponentBase`. The vocabulary had no entry for the word base.
- Decision: The `naming_prefixes` node lists `base`. Its definition adds the suffix that marks a supertype without a type argument.
- Consequences: No concept changes. The `dependency_key` concept keeps its term and its `DiKey` symbol.
- References: [vocabulary.yml](vocabulary.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Add the word id to the collection key concept

- Context: The key of a map entry has its own type, `DiMapEntryKey`, with the public getter `id`. The vocabulary had no entry for the word id.
- Decision: The `collection_key` concept lists `id`. Its definition states that an entry key has the id of its entry in the map.
- Consequences: The concept keeps its term and its `DiCollectionKey` symbol. The `dependency_key` concept does not change: an entry key is a `DiKey`.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-11] decision | Follow the Flutter adapter that only publishes

- Context: `DiScopeProvider` has the constructors `fixed` and `listenable`, and `ComponentScope` is removed. The vocabulary had no entry for the words fixed and listenable, and the words builder and loading had no use left. The `fp_di_flutter` component still named widget scopes and guards of mount and unmount.
- Decision: The `flutter_words` node lists `fixed` and `listenable` and no longer lists `builder` and `loading`. The definition of the `fp_di_flutter` component states that the package publishes a caller-owned scope and owns no scope.
- Consequences: The ownership boundary of the component is smaller: the host owns every scope. No concept of the lifecycle changes.
- References: [vocabulary.yml](vocabulary.yml), [workspace.yml](workspace.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Follow the model and runtime folders of the core

- Context: The core sources moved from `packages/fp_di/lib/src/` into the folders `src/model/` and `src/runtime/`. Two files also changed names: `self_check.dart` to `runtime_faults.dart`, and `teardown.dart` to `runtime_teardown.dart`.
- Decision: Each source path of `lifecycle.yml` and `vocabulary.yml` names the new folder of its file.
- Consequences: No concept, term, or symbol changes.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Follow the new names of three errors

- Context: `InvalidLifecycleOperationError` is `OutsideActivationError`, and `ReentrantLifecycleError` is `ReentrantMutationError`. No identifier uses the words invalid and lifecycle now, and the vocabulary had no entry for the word outside.
- Decision: The `activation_episode` concept lists `outside`. The `dart_words` node no longer lists `invalid` and `lifecycle`.
- Consequences: No concept changes its term or its definition.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Follow the name DisposeFailure

- Context: `DisposeIssue` is `DisposeFailure`, and the fields `issues` and `rollbackIssues` are `failures` and `rollbackFailures`. No identifier uses the words issue and issues now.
- Decision: The `release` concept lists `failure` and `failures` and no longer lists `issue` and `issues`. Its definition states what a dispose failure is.
- Consequences: The word failure has two entries. In `fpdart_words` it names a failure value of the fpdart package, such as `DiFailure`. In the `release` concept it names one release that threw.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-11] decision | Follow the name Scope

- Context: `DiScope` is `Scope`, `DiScopeProvider` is `ScopeProvider`, and the file of the widget is `scope_provider.dart`.
- Decision: Each symbol and each source path of the ontology names the new type or file.
- Consequences: No concept changes its term or its definition.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-11] decision | Add the words mermaid and collapsed to the observation vocabulary

- Context: `ShapeGraph.toMermaid` returns the shape as the text of a Mermaid chart, and its argument `collapsed` selects a chart with one node for each origin. The vocabulary had no entry for the two words.
- Decision: The observation vocabulary lists `mermaid`, with the meaning of the Mermaid chart language, and `collapsed`, for a chart that draws a group of members as one node. The word mermaid names the form of a view of the shape graph, as `json` names the form of the export.
- Consequences: No concept changes. Each word has one use, in the method of the shape graph.
- References: [vocabulary.yml](vocabulary.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-11] decision | Add the word origins to the module concept

- Context: A `Module` has the public getter `origins`, the label of the module that listed each member. The vocabulary had no entry for the word.
- Decision: The `module` concept lists `origins`. The definition of the concept does not change: an origin is a label for the shape export, and no decision of the runtime reads it.
- Consequences: The word has one meaning, the origin of a member of a module.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-12] decision | Add the words of the state value, and remove the words of the change event

- Context: `Scope.state` returns the values `ScopeState` and `NodeState`, with the enums `ScopePhase` and `NodePhase`. `DiChange` and `DiChangeKind` left the public API, and their words `activated`, `deactivated`, `available`, and `change` name no identifier now.
- Decision: The concept `runtime_state` lists `phase`, `nodes`, `children`, `commits`, `changed`, `since`, `declared`, `initializing`, `requested`, and `deactivating`, and it binds `state.dart`. The words `activated`, `deactivated`, `available`, and `change` leave their concepts and the observation vocabulary.
- Consequences: A phase is the place of a scope or a node in its machine, and a state is the immutable value. The word `changed` has one use, in `ScopeState.changedSince`.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-12] decision | Move the words of the node reads to node, nodes, and find

- Context: `Scope.members` is `Scope.nodes`, `Scope.member` is `Scope.node`, and `Scope.maybeNode` is `Scope.findNode`. No public identifier uses the words `member` and `members` now.
- Decision: The `component_node` concept lists `node`, `nodes`, and `find`. The words `member` and `members` leave the concept.
- Consequences: The word `nodes` has two entries. In `component_node` it names the `ComponentNode` list of a scope. In `runtime_state` it names the `NodeState` list of a `ScopeState`. The word member stays in prose for a component of a module or scope.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-12] decision | Give the word nodes one concept, and add the word states

- Context: `ScopeState.nodes` is `ScopeState.nodeStates`. The word `nodes` now names only `Scope.nodes`, and the vocabulary had no entry for the word `states`.
- Decision: The concept `runtime_state` lists `states` and does not list `nodes`. The concept `component_node` keeps `nodes`.
- Consequences: The word `nodes` has one entry again, the `ComponentNode` list of a scope. The word `states` has one use, in `ScopeState.nodeStates`.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-12] decision | Remove the word children from the state of the runtime

- Context: `ScopeState.children` is `ScopeState.childStates`. No public identifier uses the word `children` now.
- Decision: The concept `runtime_state` does not list `children`. The member takes `child` from the Flutter vocabulary and `states` from `runtime_state`.
- Consequences: The word `states` has two uses, in `ScopeState.nodeStates` and in `ScopeState.childStates`.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-12] decision | Add the word keys, and remove the word collections

- Context: `collections` and `optionalCollections` of `Dependency` and `ComponentBase` are `collectionKeys` and `optionalCollectionKeys`. The vocabulary had `key` and not `keys`, and no public identifier uses the word `collections` now.
- Decision: The concept that lists `key` also lists `keys`. The concept `collection_key` does not list `collections`.
- Consequences: A public member that holds collection keys has the words `collection` and `keys`. The word collections stays in prose for the sets and the maps that readers read.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-12] decision | List the word ancestor in place of ancestors

- Context: `ShapeGraph.ancestors` and the `ancestors` argument of `ShapeGraph.of` are `ancestorModules`. No public identifier uses the word `ancestors` now, and the vocabulary did not list `ancestor`.
- Decision: The scope concept lists `ancestor` and does not list `ancestors`.
- Consequences: The word ancestors stays in prose for the scopes above a scope. In a public identifier, the word `ancestor` comes before the word for the thing that the member holds.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-13] decision | Add the word requiring to the module concept

- Context: The lifecycle spec defines `Module.requiring` and `Module.withoutRequiring`, the members of a module that require a set of keys and the module without them. The vocabulary had `require` and `requires` in the dependency concept and not `requiring`. The argument `ancestorKeys` takes the words `ancestor` and `keys`, which the vocabulary lists.
- Decision: The `module` concept lists `requiring`, beside `replacing`. The words `member`, `members`, `needing`, and `available` stay out of the public identifiers.
- Consequences: The word `requiring` names an edit of a module that follows required keys. No public identifier has the word until the runtime implements the design: the gap G-RT-LC-013 of the lifecycle topic is open.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-14] decision | Allow the word inverse in its mathematical sense

- Context: The dispose function concept listed `inverse` and `inverses` in `avoid`, so that prose names the function of a `dispose` argument a dispose function. The READMEs now present a dependency as a pair of `create` and `dispose` that composes like a function and its inverse, which is the mathematical sense of the word. The prose scan reported each of those uses. The ontology rule keeps `avoid` for a word with one sense, because an ordinary word in `avoid` reports its other senses.
- Decision: The dispose function concept no longer lists `inverse` and `inverses` in `avoid`. Prose still names the function of a `dispose` argument a dispose function.
- Consequences: The READMEs and the specs can state the algebra of pairs with the word inverse. The scan no longer reports a use of inverse as a synonym of dispose function, so a review catches that use.
- References: [lifecycle.yml](lifecycle.yml), [documentation_ontology.rules.md](../agents/rules/documentation_ontology.rules.md).

## [2026-11-14] decision | Add the word available to the key concept

- Context: `Scope.getWhenAvailable` completes with the value of a key once it has one. The key concept listed `unavailable` for `UnavailableKeyException`, and not `available`. An earlier entry of 2026-11-13 kept `available` out of the public identifiers, when it was the name of an argument of the module edits.
- Decision: The key concept lists `available`. A key is available when `get` returns a value for it, and `getWhenAvailable` waits for that.
- Consequences: `available` and `unavailable` name one condition and its negation. The edits of a module still take `ancestorKeys`, not `available`.
- References: [lifecycle.yml](lifecycle.yml), [lifecycle log](../specs/di/lifecycle/log.md).

## [2026-11-14] decision | Add the DevTools extension app as a workspace package

- Context: The DevTools topic requires an extension app, a Flutter web app that reads a running app through the inspector protocol. The core package must not depend on Flutter, and the app needs `devtools_extensions`.
- Decision: `workspace.yml` declares `fp_di_devtools` as a component of the architecture domain, with an edge to `flutter_sdk` and no edge to `fp_di_core`. The inspector stays inside `fp_di_core` and adds no node.
- Consequences: The workspace has a fourth package that is not published. The protocol, and not a Dart dependency, joins the app and the core, so the app cannot import a runtime type.
- References: [workspace.yml](workspace.yml), [DevTools extension](../specs/di/devtools/spec.md), [architecture spec](../specs/di/architecture/spec.md).

## [2026-11-15] decision | List the words of ScopeBuilder in the Flutter vocabulary

- Context: `fp_di_flutter` adds `ScopeBuilder`, `ScopeSnapshot`, and `ScopeWidgetBuilder`. The entry of 2026-11-11 removed `builder` from `flutter_words` when `ComponentScope` went. The definition of the `fp_di_flutter` component said that the package owns no scope.
- Decision: `flutter_words` lists `builder`, `snapshot`, and `widget`, with the meaning that `FutureBuilder`, `AsyncSnapshot`, and `AsyncWidgetBuilder` give them. The definition of `fp_di_flutter` states that the package owns no scope that a caller supplies, and that a `ScopeBuilder` owns the scope that it creates while it is mounted.
- Consequences: The vocabulary check accepts the three identifiers. `loading` stays out of the vocabulary: the builder of the caller decides what a pending scope shows.
- References: [vocabulary.yml](vocabulary.yml), [workspace.yml](workspace.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-15] decision | Add the hold of a disposal as a lifecycle concept

- Context: The lifecycle spec adds `Scope.disposeHold`, `DisposeHold`, `Scope.openHolds`, `HoldState`, `Scope.dispose(ignoreHolds:)`, `IgnoredHoldsException`, and `SlowMutation.holds`, and the architecture spec adds `ScopeBoundary`. The words `hold`, `holds`, `open`, `close`, `ignore`, `ignored`, and `boundary` were in no node, so the vocabulary check would reject the identifiers. A hold differs from a lease: it owns no value and no order.
- Decision: `lifecycle.yml` adds the concept `disposal_hold` (term Hold) with the identifiers `hold`, `holds`, `open`, `close`, `ignore`, and `ignored`, bound to the lifecycle and architecture specs, and a `belongs_to` edge to `scope`. It has no file binding until the runtime has the symbol. `flutter_words` lists `boundary` with the meaning that Flutter gives it in `RepaintBoundary`. The definition of `fp_di_flutter` states that a `ScopeBoundary` holds the disposal of a caller-owned scope.
- Consequences: The identifiers of the holds pass the vocabulary check when they land. `ignoring` stays in `observation_words` for `SlowMutation.ignoringCancellation`; `ignore` and `ignored` name the call that does not wait for the holds. A file binding with the symbol `DisposeHold` is added with the implementation.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [workspace.yml](workspace.yml), [lifecycle log](../specs/di/lifecycle/log.md), [architecture log](../specs/di/architecture/log.md).

## [2026-11-15] decision | Remove fp_di_fpdart from the ontology

- Context: `fp_di_fpdart` no longer depends on `fp_di`; it is a separate runtime on fpdart. The specs exclude it as a separate track that will own its spec when it needs one. The ontology defined it as a package over the core API, with a `depends_on` edge to the core, and the vocabulary check read its public library.
- Decision: `workspace.yml` drops the `fp_di_fpdart` node and its edge. `agents/scripts/check_vocabulary.dart` reads only the public libraries of `fp_di` and `fp_di_flutter`. `vocabulary.yml` drops the `fpdart_words` node and the prefix `fpdart`. `failed` moves to `observation_words`, because the node phases of the core use it.
- Consequences: No ontology node, edge, or vocabulary word describes `fp_di_fpdart`, and the vocabulary check does not read its identifiers. The track of the package adds them again if it needs them.
- References: [workspace.yml](workspace.yml), [vocabulary.yml](vocabulary.yml), [architecture log](../specs/di/architecture/log.md).

## [2026-11-16] decision | Add the word inspector to the observation vocabulary

- Context: `Scope.debugInspector` turns on the DevTools inspector in a debug build. The word `inspector` was in no node, so the vocabulary check would reject the identifier. The entry of 2026-11-14 kept the inspector inside `fp_di_core` with no node.
- Decision: `observation_words` lists `inspector`, with the meaning that the DevTools topic gives it: the service extensions and events that a debug build serves to DevTools.
- Consequences: The vocabulary check accepts `debugInspector`. The inspector still adds no node to `workspace.yml`.
- References: [vocabulary.yml](vocabulary.yml), [DevTools log](../specs/di/devtools/log.md).

## [2026-12-04] decision | Allow the words signal and signals for the synchronous time-axis Signal concept

- Context: The `cancellation_token` concept listed `signal` and `signals` in `avoid`, so that lifecycle prose names the `CancellationToken` of a failure region a cancellation token. The workspace now specifies the pure-Dart synchronous time-axis package (`fp_signal`, `Signal<T>`) in `specs/signal/core/`, and the prose scan reported each use of `signal` and `signals`. The ontology rule keeps `avoid` for a word with one sense, because a word with another domain sense in `avoid` makes the prose scan flag its other uses.
- Decision: The `cancellation_token` concept no longer lists `signal` and `signals` in `avoid`. Lifecycle prose still names the `CancellationToken` of a failure region a cancellation token.
- Consequences: The signal and listenable specs can name `Signal<T>` and signals directly. The prose scan no longer reports a use of `signal` as a synonym of cancellation token in lifecycle docs, so review catches that use.
- References: [lifecycle.yml](lifecycle.yml), [documentation_ontology.rules.md](../agents/rules/documentation_ontology.rules.md), [signal spec](../specs/signal/core/spec.md).

## [2026-12-04] decision | Add the signal domain and check the public API of fp_signal and fp_listenable

- Context: The workspace added `fp_signal` and `fp_listenable`, but the vocabulary check read only the public libraries of `fp_di` and `fp_di_flutter`. The words of the signal packages had no node, and `workspace.yml` had no node for either package. The `disposal_hold` concept had no binding to its public type `DisposeHold`. `ontology/AGENTS.md` and the format spec said that no CI reads the ontology, but CI runs `check_vocabulary.dart --prose`.
- Decision: `agents/scripts/check_vocabulary.dart` reads the public and tooling libraries of `fp_signal` and `fp_listenable` too. A new `signal` domain and `signal.yml` hold the concepts Signal, Constant signal, Batch participant, Mutable signal, Read-only view, Derived signal, Combining signal, Distinct signal, Batch, Signal graph shape, Bridge, Batch value notifier, and Selector. Symbol bindings name only top-level types, not members. The Batch participant lists `commit`, `discard`, `staged`, and `notify` for the batch methods that replace `flushBatch`, and keeps `flush` while `flushBatch` exists. `vocabulary.yml` adds `equals`, `listenables`, `count`, `depth`, `inputs`, `listeners`, and `root`. `workspace.yml` adds `fp_signal` and `fp_listenable`, with `runs_on` and `depends_on` edges. The `disposal_hold` concept binds `DisposeHold` in `scope.dart`. The format spec now defines a `concept` as a term of any runtime model of this workspace, not only of the DI model; the [format log](../specs/ontology/log.md) records that change.
- Consequences: The check reports `commit`, `discard`, and `staged` as unused until the batch methods change. The architecture spec does not yet name `fp_signal` or `fp_listenable`, so the package edges cite the pubspecs and the signal and listenable specs. The word `signal` keeps no `avoid` entry, as the decision before this one states.
- References: [signal.yml](signal.yml), [workspace.yml](workspace.yml), [vocabulary.yml](vocabulary.yml), [lifecycle.yml](lifecycle.yml), [signal spec](../specs/signal/core/spec.md), [listenable spec](../specs/signal/listenable/spec.md), [format spec](../specs/ontology/spec.md#vocabulary).

## [2026-12-04] decision | Bind SignalBridge to the Bridge concept

- Context: `fp_signal` adds the public interface `SignalBridge` with the members `sourceIdentity` and `debugLabel`. A bridge adapter of `fp_listenable` implements it, so the covariant adapters of one `ValueListenable` share one scheduler node. The word `identity` was in no node, so the vocabulary check rejected `sourceIdentity`. The Bridge concept bound only the `ValueListenable` bridge of `fp_listenable`.
- Decision: The `listenable_bridge` concept (term Bridge) binds the symbol `SignalBridge` in `signal.dart` and the signal spec. Its definition states that all covariant adapters of one source share one source identity. `dart_words` lists `identity`, with the meaning that `identical` and `LinkedHashMap.identity` give it.
- Consequences: The vocabulary check accepts `SignalBridge.sourceIdentity`. The concept ID stays `listenable_bridge`, because the `ValueListenable` bridge is still its main binding.
- References: [signal.yml](signal.yml), [vocabulary.yml](vocabulary.yml), [signal spec](../specs/signal/core/spec.md), [listenable spec](../specs/signal/listenable/spec.md).

## [2026-12-07] decision | Reorganize workspace specs by domain and add the temporal domain for fp_temporal and fp_temporal_flutter

- Context: Importing `dart_temporal` and `dart_temporal_flutter` into `fp_di_workspace` as `fp_temporal` and `fp_temporal_flutter` introduced a third package family alongside `fp_di` and `fp_signal`/`fp_listenable`, and unified TLA+/PBT/benchmark verification under workspace meta topics.
- Decision: Reorganize `specs/` under `specs/di/`, `specs/signal/` (adding `specs/signal/architecture/`), and `specs/temporal/`, with workspace meta specs under `specs/verification/` and `specs/ontology/`. Add the `temporal` domain (`ontology/domains.yml`), `fp_temporal` and `fp_temporal_flutter` nodes and edges (`ontology/workspace.yml`), `ontology/temporal.yml` concepts, and ordinary Dart/Flutter/observation vocabulary entries in `ontology/vocabulary.yml`, and include `fp_temporal` / `fp_temporal_flutter` public libraries in `agents/scripts/check_vocabulary.dart`.
- Consequences: All three package families share one symmetric spec topology and one checked vocabulary across public APIs and spec prose.
- References: [domains.yml](domains.yml), [workspace.yml](workspace.yml), [temporal.yml](temporal.yml), [vocabulary.yml](vocabulary.yml), [temporal architecture](../specs/temporal/architecture/spec.md).

## [2026-12-07] decision | Add path, state_machine, router, and dangular domains for the dangular package suite

- Context: Importing `fp_path` and the nine `dangular_*` packages added typed path algebra, contract-first state machines and view models, queued routing and overlay orchestration, and optional `fp_di` / `fp_temporal` stack bindings.
- Decision: Add domains `path`, `state_machine`, `router`, and `dangular` (`ontology/domains.yml`), register all ten packages and their dependency edges (`ontology/workspace.yml`), define their domain concepts in `ontology/dangular.yml`, add ordinary Dart/Flutter/observation vocabulary and package prefixes (`fp`, `dangular`) in `ontology/vocabulary.yml`, and include all ten public libraries in `agents/scripts/check_vocabulary.dart`.
- Consequences: All workspace packages share one checked ontology and vocabulary gate across public APIs and spec prose.
- References: [domains.yml](domains.yml), [workspace.yml](workspace.yml), [dangular.yml](dangular.yml), [vocabulary.yml](vocabulary.yml), [dangular architecture](../specs/dangular/architecture/spec.md).

## [2026-12-09] decision | Unify tooling graph symbol names on the *ShapeGraph family

- Context: `fp_di/tooling.dart` exported `ShapeGraph`, `ShapeEdge`, and `ShapeEdgeKind`, while `fp_signal/tooling.dart` and `fp_listenable/tooling.dart` exported `SignalGraphShape` / `SignalGraphNode` and `ValueGraphShape` / `ValueGraphNode`.
- Decision: Rename the public tooling types to `DiShapeGraph`, `DiShapeEdge`, `DiShapeEdgeKind`, `SignalShapeGraph`, `SignalShapeNode`, `ValueShapeGraph`, and `ValueShapeNode`, keeping node ID `signal_graph_shape` in `ontology/signal.yml` stable and updating its term to `Signal shape graph` and its file bindings to `signal_shape_graph.dart` and `value_shape_graph.dart`.
- Consequences: Tooling libraries share one naming convention (`*ShapeGraph`, `*ShapeNode`, `*ShapeEdge`) without name collisions when imported together.
- References: [lifecycle.yml](lifecycle.yml), [signal.yml](signal.yml), [vocabulary.yml](vocabulary.yml).

## [2026-12-09] decision | Split fp_path domain concepts into ontology/path.yml

- Context: `ontology/dangular.yml` bundled `fp_path` into a single `routeable_path` node without typed relations, and `fp_path` added `MappedPathCodec`, `PathCodecAlgebra.imap`, `PathParamValue`, and `QuerySlotValue`.
- Decision: Move `fp_path` concepts into [path.yml](path.yml) with dedicated nodes (`routeable_path`, `pattern_path`, `canonical_path`, `path_segment`, `path_codec`, `path_slot`, `path_parser`) and typed relations, keeping `routeable_path` stable and registering [path.yml](path.yml) in [AGENTS.md](AGENTS.md).
- Consequences: `fp_path` matches the ontology granularity of `fp_di` and `fp_signal`, while `dangular.yml` owns only `dangular_*` concepts.
- References: [path.yml](path.yml), [dangular.yml](dangular.yml), [AGENTS.md](AGENTS.md), [typed path spec](../specs/path/core/spec.md).

## [2026-12-09] decision | Rename ontology package nodes fp_temporal and fp_temporal_flutter to temporal_prop and temporal_prop_flutter

- Context: `fp_temporal` and `fp_temporal_flutter` do not depend on `fp_di` or `fp_signal`, and the `prop` suffix better reflects their property-based testing engine and temporal property verification scope.
- Decision: Rename component nodes `fp_temporal` to `temporal_prop` and `fp_temporal_flutter` to `temporal_prop_flutter` in [workspace.yml](workspace.yml), and update bound package paths, edges, and domain references across [temporal.yml](temporal.yml), [dangular.yml](dangular.yml), [domains.yml](domains.yml), and [AGENTS.md](AGENTS.md).
- Consequences: Package names and ontology bindings reflect property-based and temporal verification directly without implying coupling to the `fp_*` dependency injection or signal libraries.
- References: [workspace.yml](workspace.yml), [temporal.yml](temporal.yml), [temporal architecture](../specs/temporal/architecture/spec.md).

## [2026-12-09] decision | Add temporal_model_packs concept node and Tier 1/Tier 2 module vocabulary bindings

- Context: Adding `StreamResourceModel` (`temporal_prop/stdlib.dart`), pure-Dart protocol packs (`temporal_prop/packs.dart`), Flutter models (`temporal_prop_flutter/models.dart`), and `TemporalPackDescriptor` metadata introduced new public libraries and domain/SDK terms checked by `agents/scripts/check_vocabulary.dart`.
- Decision: Add the `temporal_model_packs` concept node (`ontology/temporal.yml`), extend `stdlib_lifecycle_models` with `StreamResourceModel`, register `packs.dart` and `models.dart` in `check_vocabulary.dart`, and record ordinary Dart/Flutter lifecycle words in `ontology/vocabulary.yml`.
- Consequences: Public API vocabulary checks cover all Tier 1 and Tier 2 pack exports with clear separation between temporal pack concepts and standard Dart/Flutter SDK terminology.
- References: [temporal.yml](temporal.yml), [vocabulary.yml](vocabulary.yml), [temporal modules spec](../specs/temporal/modules/spec.md).

## [2026-12-09] decision | Add value_generators concept node and generator vocabulary bindings

- Context: Added `ShrinkTree<T>`, `Gen<T>`, stateless property runners (`forAll`, `forAllAsync`, `forAllGuided`), and `PbtAction.withInput` joint payload shrinking in `packages/temporal_prop`.
- Decision: Bind generator, combinator, and Rose-tree shrinking domain terms under `value_generators` in `ontology/temporal.yml` and standard Dart types/identifiers (`bytes`, `children`, `infinity`, `min`, `nan`, `nullable`, `size`, `true`) in `ontology/vocabulary.yml`, renaming `allowNaN` to `allowNan` for deterministic identifier tokenization.
- Consequences: Vocabulary checks cover `packages/temporal_prop/lib/gen.dart` cleanly alongside existing `temporal_prop` public APIs.
- References: [temporal.yml](temporal.yml), [vocabulary.yml](vocabulary.yml), [value generators spec](../specs/temporal/generators/spec.md).

## [2026-12-09] decision | Add parallel_execution concept node and parallel vocabulary bindings

- Context: Added `packages/temporal_prop/lib/parallel.dart` (re-exported by `pbt.dart` and `temporal_prop.dart`) for pure-Dart multi-Isolate sharding across stateless `forAll`, stateful `TemporalGenerator` PBT, and portfolio `ModelChecker` runs.
- Decision: Add the `parallel_execution` concept node (`ontology/temporal.yml`) with sharding/policy identifiers (`parallel`, `isolate`, `shard`, `partition`, `worker`, `workers`, `fast`, `lowest`), register `packages/temporal_prop/lib/parallel.dart` in `agents/scripts/check_vocabulary.dart`, and add general Dart words (`extension`, `range`) to `ontology/vocabulary.yml`.
- Consequences: Public API vocabulary checks verify all exported `parallel.dart` declarations with clear boundaries between parallel execution domain concepts and standard Dart terminology.
- References: [temporal.yml](temporal.yml), [vocabulary.yml](vocabulary.yml), [parallel execution spec](../specs/temporal/parallel/spec.md).

## [2026-12-09] decision | Add model_scenarios concept node and TP-SCN vocabulary bindings

- Context: Added `checkDeadlock`, `isTerminalState`, `stateConstraint`, `actionConstraint`, `stateView`, `canonicalize`, `ModelWitness`, and Pass/Negative/Witness `ModelScenario` matrix types to `packages/temporal_prop/lib/model_checker.dart` and `parallel.dart`.
- Decision: Bind model verification control and scenario terms (`canonicalize`, `constrained`, `expect`, `expectation`, `negative`, `outcomes`, `reaches`, `safety`, `scenario`, `suite`, `terminal`, `violates`, `witness`, `witnesses`) under `model_scenarios` in `ontology/temporal.yml` and add `summaries` to `dart_words` in `ontology/vocabulary.yml`.
- Consequences: Public API vocabulary checks cover all `TP-SCN` exports cleanly.
- References: [temporal.yml](temporal.yml), [vocabulary.yml](vocabulary.yml), [model scenarios spec](../specs/temporal/scenarios/spec.md).

## [2026-12-09] decision | Add algebraic TemporalSpec combinator vocabulary bindings

- Context: Adding atomic `TemporalSpec` constructors and contravariant/scoping combinators (`contramap`, `contramapState`, `contramapEvent`, `contramapNotification`, `contramapSnapshot`, `prefixed`, `when`, `whenExpr`, `guardedBy`, `renamed`) introduced new public identifiers checked by `agents/scripts/check_vocabulary.dart`.
- Decision: Record `contramap` and `prefixed` under `temporal_spec` and `guarded` and `renamed` under `temporal_property` in [temporal.yml](temporal.yml).
- Consequences: Public API vocabulary checks cover all algebraic `TemporalSpec`, `TemporalProperty`, and `TemporalExpr` combinators with zero unknown temporal_prop words.
- References: [temporal.yml](temporal.yml), [temporal architecture](../specs/temporal/architecture/spec.md).

## [2026-12-10] decision | Bind generic fp_path symbols and typed metadata slots in ontology/path.yml

- Context: `fp_path` upgraded `RouteablePath<P>`, `PatternPath<P>`, and `CanonicalPath<P>` to strongly-typed generics with `Any*` existential aliases, `EmptyPatternPath`/`BoundPatternPath`/`EmptyCanonicalPath` extensions, and `TaggedPathParam`/`TaggedQueryParam`/`TaggedOptionalQueryParam` metadata subtypes, retiring `PathParamValue` and `QuerySlotValue`.
- Decision: Update `routeable_path`, `pattern_path`, `canonical_path`, and `path_slot` in [path.yml](path.yml) to bind the new generic and `Tagged*` symbols, add `tagged` to `path_slot.identifiers`, and remove `PathParamValue` and `QuerySlotValue`.
- Consequences: Public API identifiers for strongly-typed path schemas, metadata slots, and existential typedefs resolve cleanly in `check_vocabulary.dart`.
- References: [path.yml](path.yml), [typed path spec](../specs/path/core/spec.md), [typed path log](../specs/path/core/log.md).


## [2026-12-14] decision | Bind ExecutionLane and CommandCoordination vocabulary in ontology/dangular.yml

- Context: Unifying `dangular_state_machine` concurrency onto `_CoordinationScheduler` exposed public `ExecutionLane` and `CommandCoordination` contracts plus `coordination:` parameters on `CommandStateMachine.on` and `CommandStateMachine.onDelegated`.
- Decision: Add `coordination`, `drop`, `lane`, and `lanes` identifiers alongside `ExecutionLane`, `CommandCoordination`, and [coordination spec](../specs/state_machine/coordination/spec.md) bindings/evidence under `state_machine` in [dangular.yml](dangular.yml), and add `while` under `dart_words` in [vocabulary.yml](vocabulary.yml).
- Consequences: Public API vocabulary checks cover all horizontal coordination contracts while keeping domain terms under `state_machine` and standard keyword words under `dart_words`.
- References: [dangular.yml](dangular.yml), [vocabulary.yml](vocabulary.yml), [coordination spec](../specs/state_machine/coordination/spec.md).

## [2026-12-17] decision | Move guarded key source binding from queued_router to state_machine as StateMachinePlanKeySource

- Context: `RouteScopeController` in `dangular_router` had no router or Flutter dependency and operated solely on `SupervisorPlan` and `Signal`. Promoting it into `dangular_state_machine` as `StateMachinePlanKeySource` aligned its package ownership with `SupervisorPlan` and `StateMachineSupervisor`.
- Decision: Remove the `RouteScopeController` binding from `queued_router` and bind `StateMachinePlanKeySource` (`packages/dangular_state_machine/lib/src/supervisor/state_machine_plan_key_source.dart`) under `state_machine` in [dangular.yml](dangular.yml).
- Consequences: Concept bindings match the promoted pure-Dart ownership without introducing new vocabulary words.
- References: [dangular.yml](dangular.yml), [supervisor spec](../specs/state_machine/supervisor/spec.md), [supervisor log](../specs/state_machine/supervisor/log.md).

## [2026-12-17] decision | Bind RouterSupervisor and SupervisedRouteScope in ontology/dangular.yml

- Context: Adding `RouterSupervisor<K>`, `SupervisedRouteScope`, `SupervisedRouteScopeDisposer`, and `SupervisedRouterFactory<K>` in `dangular_router` plus `AppRouterDelegate` buffering/root-back hooks introduced phase-supervised router symbols under `queued_router`.
- Decision: Bind `RouterSupervisor` and `SupervisedRouteScope` (`packages/dangular_router/lib/src/router/router_supervisor.dart`) and add `supervisor`, `supervised`, `disposer`, `factory`, and `platform` identifiers under `queued_router` in [dangular.yml](dangular.yml).
- Consequences: Public API vocabulary and concept bindings reflect the complete `dangular_router` supervisor surface.
- References: [dangular.yml](dangular.yml), [router core spec](../specs/router/core/spec.md), [router core log](../specs/router/core/log.md).


## [2026-12-22] decision | Add pure-Dart fp_key kernel and fp_key_flutter LocalKey bridge to ontology

- Context: Added zero-dependency `packages/fp_key/` (`IdentityKey` ADT) and `packages/fp_key_flutter/` (`LocalKey` bridge) and integrated them across `dangular_*` packages (`CancelGroup`, `ExecutionLane`, `AppRoute`, `OverlayRoute`, `DiKeyIdentityBridge`, and umbrella exports).
- Decision: Add the `key` domain in [domains.yml](domains.yml), register `identity_key` concept and identifiers (`unique`, `strip`, etc.) in [key.yml](key.yml), register `fp_key` and `fp_key_flutter` component nodes in [workspace.yml](workspace.yml), and add the new public library barrels in `check_vocabulary.dart`.
- Consequences: Public boundary key identifiers and Flutter `LocalKey` adapters resolve cleanly across `check_vocabulary.dart` and `check_boundaries.dart`.
- References: [key.yml](key.yml), [workspace.yml](workspace.yml), [key spec](../specs/key/core/spec.md).

## [2026-12-22] decision | Register pathTemplate vocabulary under pattern_path in ontology/path.yml

- Context: Adding `PatternPath.pathTemplate` (and `IdentityKey.fromSegments` plus `PathCodecs.nonEmptyString`) introduced the public identifier word `template`.
- Decision: Add `template` to `pattern_path.identifiers` in [path.yml](path.yml) (`from` and `non`/`empty`/`string` already exist in vocabulary).
- Consequences: `check_vocabulary.dart --prose` passes with zero unknown API words across updated `fp_key` and `fp_path` surfaces.
- References: [path.yml](path.yml), [path spec](../specs/path/core/spec.md).

## [2026-12-24] decision | Rename AppRoute family and RouterModalRoute to NavigationRoute, ModalNavigationRoute, NavigationRouter, NavigationRouterDelegate, and NoTransitionRouterPage in ontology

- Context: `dangular_router` renamed `AppRoute`, `RouterModalRoute`, `AppRouter`, `AppRouterDelegate`, and `NoTransitionAppPage` to `NavigationRoute`, `ModalNavigationRoute`, `NavigationRouter`, `NavigationRouterDelegate`, and `NoTransitionRouterPage`.
- Decision: Add `navigation` to `queued_router.identifiers` and update `queued_router` definition and symbol bindings (`NavigationRoute`, `NavigationRouter`, `NavigationRouterDelegate`) in [dangular.yml](dangular.yml).
- Consequences: Ontology bindings and vocabulary checks match the renamed `dangular_router` public contract surface.
- References: [dangular.yml](dangular.yml), [router core spec](../specs/router/core/spec.md), [router core log](../specs/router/core/log.md).

## [2026-12-24] decision | Register production overlay contracts and bindings in ontology/dangular.yml

- Context: Adding `OverlayRoute.userDismissResult`, `SetStackOverlayEvent`, `OverlayNavigatorObserver`, `SwitchingOverlayNavigator`, `OverlayHostView` renderer/exiting hooks, `PageOverlayHost.owned` / `useOverlayPortal`, `PriorityOverlayScheduler` deduplication, and `OverlayMediatorSnapshot` introduced new public symbols and identifier words under `overlay_orchestration`.
- Decision: Bind `OverlayNavigatorObserver`, `SwitchingOverlayNavigator`, and `OverlayMediatorSnapshot` and add `user`, `preserve`, `retain`, `portal`, `owned`, `exiting`, `deduplicate`, and `snapshot` to `overlay_orchestration.identifiers` in [dangular.yml](dangular.yml).
- Consequences: Public API vocabulary checks and concept bindings accurately cover the complete `dangular_overlay` production surface.
- References: [dangular.yml](dangular.yml), [overlay spec](../specs/router/overlay/spec.md), [overlay log](../specs/router/overlay/log.md).

## [2026-12-28] decision | Rename SwitchingRouter to RouterProxy and SwitchingOverlayNavigator to OverlayNavigatorProxy in ontology

- Context: `dangular_router` renamed `SwitchingRouter` to `RouterProxy` (and composed it inside `RouterSupervisor`), and `dangular_overlay` renamed `SwitchingOverlayNavigator` to `OverlayNavigatorProxy`.
- Decision: Update `queued_router` and `overlay_orchestration` definitions and symbol bindings in [dangular.yml](dangular.yml) to bind `RouterProxy` and `OverlayNavigatorProxy`.
- Consequences: Ontology bindings and vocabulary checks stay aligned with the unified `RouterProxy` / `OverlayNavigatorProxy` public contracts.
- References: [dangular.yml](dangular.yml), [router core spec](../specs/router/core/spec.md), [overlay spec](../specs/router/overlay/spec.md).

## [2026-12-28] decision | Remove stray-modal/Material router couplings, relocate SessionRouterProxy to dangular, and register overlay alignment vocabulary

- Context: `dangular_router` removed `StrayModalRouteDetector`, `PopupRouteKind`, `RouterMaterialPage`, and `patternPathName`, relocated `SessionRouterProxy` to `dangular`, and `dangular_overlay` added `OverlayRoute.defaultAlignment` alongside `hasBarrier` and `isUserDismissible`.
- Decision: Remove `StrayModalRouteDetector` and `PopupRouteKind` bindings (and `stray`, `detector` identifiers) from `queued_router`, move `SessionRouterProxy` binding to `dangular_bindings`, and add `alignment` to `overlay_orchestration.identifiers` in [dangular.yml](dangular.yml).
- Consequences: Ontology bindings and vocabulary checks accurately reflect the Material-free `dangular_router`, `dangular`-owned `SessionRouterProxy`, and generalized `OverlayRoute` contracts.
- References: [dangular.yml](dangular.yml), [router core spec](../specs/router/core/spec.md), [overlay spec](../specs/router/overlay/spec.md).

## [2026-12-29] decision | Align SM/VM public barrels, atomic PBT vocabulary, symbol bindings, and workspace edges

- Context: `dangular_state_machine`, `dangular_view_model`, and `dangular` omitted public sub-barrels from `_publicLibraries` in `agents/scripts/check_vocabulary.dart`, lacked 22 public identifier words from `EpochViewChannels` and the atomic PBT / widget PBT builders, missed symbol bindings in `ontology/dangular.yml`, and lacked `fp_key`, `fp_key_flutter`, and `temporal_prop_core` dependency edges (plus `coordination`/`supervisor` spec bindings) in `ontology/workspace.yml`.
- Decision: Register `contract.dart`, `temporal.dart`, and `testing.dart` sub-barrels for `dangular_state_machine`, `dangular_view_model`, and `dangular` in `agents/scripts/check_vocabulary.dart`; add ordinary Dart/Flutter/observation words (`already`, `attached`, `elapse`, `mutate`, `newest`, `oldest`, `pick`, `resume`, `succeed`, `throwing`, `toggle`, `uninitialized`, `unregistered`, `ambient`, `swap`, `classification`) to [vocabulary.yml](vocabulary.yml) and domain words (`arm`, `coalesce`, `pulse`, `shot`, `epoch`, `notice`) plus bindings for `CommandPlan`, `PlanOutcome`, `CoordinationTemporalObserver`, `StateMachineVerifier`, `StateMachinePbtActions`, `SupervisorPbtActions`, `FuzzPbtActions`, `EpochViewChannels`, `ViewEventTransformBuilder`, `ViewModelTemporalObserver`, `DiViewModelScope`, `TemporalViewModelScope`, `ViewModelPbtActions`, and `ViewModelWidgetPbtActions` to [dangular.yml](dangular.yml); and update `dangular_state_machine` and `dangular_view_model` spec bindings and dependency edges in [workspace.yml](workspace.yml).
- Consequences: `check_vocabulary.dart --prose` covers all SM/VM/dangular public barrels directly and passes with zero unknown words or stale bindings, and the ontology graph reflects current SM/VM dependencies and symbols.
- References: [dangular.yml](dangular.yml), [vocabulary.yml](vocabulary.yml), [workspace.yml](workspace.yml), [check_vocabulary.dart](../agents/scripts/check_vocabulary.dart).

## [2026-12-29] decision | Add flutter vocabulary words for widget PBT actions

- Context: Adding `ViewModelWidgetPbtActions.enterText`, `ViewModelWidgetPbtActions.pumpAndSettle`, and `ViewModelPbtActions.disposeNotifier(notifiersOf)` introduced the identifier words `enter`, `settle`, and `notifiers`.
- Decision: Add `enter` and `settle` to `flutter_words.identifiers` in [vocabulary.yml](vocabulary.yml) and `notifiers` to `batch_value_notifier.identifiers` in [signal.yml](signal.yml).
- Consequences: `check_vocabulary.dart --prose` covers the expanded `StateMachinePbtActions`, `SupervisorPbtActions`, `FuzzPbtActions`, `ViewModelPbtActions`, and `ViewModelWidgetPbtActions` builders with zero unknown words in SM/VM/dangular.
- References: [vocabulary.yml](vocabulary.yml), [signal.yml](signal.yml), [check_vocabulary.dart](../agents/scripts/check_vocabulary.dart).


## [2026-12-29] decision | Align fp_di public barrels, temporal/PBT vocabulary, symbol bindings, and workspace edges

- Context: `fp_di` omitted its `contract.dart`, `temporal.dart`, `testing.dart`, and `verification.dart` public sub-barrels from `_publicLibraries` in `agents/scripts/check_vocabulary.dart`, lacked `lookup`, `completion`, and `repeat` public identifier words, missed symbol bindings for `ComponentNodeBase`, `ScopeBase`, `DiTemporalSpecifiable`, `DiTemporalSpecs`, `ScopeTemporalEvent`, `TemporalScope`, `ScopePbtActions`, and `DiFuzzPbtActions` in `ontology/lifecycle.yml`, and lacked `specs/di/temporal/spec.md` plus `fp_cancel`, `temporal_prop_core`, and `temporal_prop` dependency edges on `fp_di_core` in `ontology/workspace.yml`.
- Decision: Register `contract.dart`, `temporal.dart`, `testing.dart`, and `verification.dart` for `fp_di` in `agents/scripts/check_vocabulary.dart`; add `completion` and `repeat` under `dart_words` in [vocabulary.yml](vocabulary.yml); add `lookup` and bindings for `ComponentNodeBase`, `ScopeBase`, `DiTemporalSpecifiable`, `DiTemporalSpecs`, `ScopeTemporalEvent`, `TemporalScope`, `ScopePbtActions`, and `DiFuzzPbtActions` in [lifecycle.yml](lifecycle.yml); and add the `specs/di/temporal/spec.md` binding and `fp_cancel`, `temporal_prop_core`, and `temporal_prop` `depends_on` edges on `fp_di_core` in [workspace.yml](workspace.yml).
- Consequences: `check_vocabulary.dart --prose` covers all `fp_di` public barrels with zero unknown `fp_di` words or stale bindings, and the ontology graph reflects current `fp_di` dependencies and symbols.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [workspace.yml](workspace.yml), [check_vocabulary.dart](../agents/scripts/check_vocabulary.dart).

## [2026-12-29] decision | Align fp_di_flutter verification barrel, ScopeWidgetPbtActions binding, and watcher vocabulary

- Context: Adding `packages/fp_di_flutter/lib/verification.dart` (`ScopeWidgetPbtActions`) and promoting `temporal_prop_flutter` to runtime dependencies in `packages/fp_di_flutter/pubspec.yaml` introduced the public barrel and `watcher` identifier alongside `ScopePbtActions` and `DiFuzzPbtActions` expansions (`Atomic`/`TemporalViolation` hardening).
- Decision: Register `packages/fp_di_flutter/lib/verification.dart` in `agents/scripts/check_vocabulary.dart`; add `watcher` under `flutter_words` in [vocabulary.yml](vocabulary.yml); bind `ScopeWidgetPbtActions` under `scope` in [lifecycle.yml](lifecycle.yml); and add the `fp_di_flutter` `depends_on` `temporal_prop_flutter` edge in [workspace.yml](workspace.yml).
- Consequences: `check_vocabulary.dart --prose` covers `fp_di` and `fp_di_flutter` verification barrels with zero unknown `fp_di` / `fp_di_flutter` words, and `check_boundaries.dart` isolates `fp_di_flutter/lib/fp_di_flutter.dart` from `temporal_prop_flutter`.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [workspace.yml](workspace.yml), [check_vocabulary.dart](../agents/scripts/check_vocabulary.dart), [check_boundaries.dart](../agents/scripts/check_boundaries.dart).

## [2026-12-29] decision | Enforce unidirectional src layers, pure contract extraction, and barrel parity in fp_di and fp_di_flutter

- Context: `ComponentNode`/`ComponentNodeBase` and `DisposeHold`/`CancelControllerFactory` lived under `packages/fp_di/lib/src/runtime/`, coupling `fp_di/lib/contract.dart` and `ScopePbtActions` to runtime paths; `fp_di_flutter` lacked `temporal.dart`/`testing.dart` barrels and unidirectional `src/runtime/` vs `src/widget/` layers; `fp_di/lib/verification.dart` omitted `Gen`, `TemporalCounterexampleRecord`, `TemporalSpecRuntime`, and `replayCounterexample`; and `check_boundaries.dart` only checked temporal isolation without enforcing internal `fp_di`/`fp_di_flutter` DAG layers.
- Decision: Extract pure `ComponentNode`/`ComponentNodeBase` and `DisposeHold`/`CancelControllerFactory` contracts into `packages/fp_di/lib/src/model/component_node.dart` and `packages/fp_di/lib/src/model/dispose_hold.dart`; synchronize `fp_di/lib/verification.dart` exports and switch verification implementations to `contract.dart`; reorganize `fp_di_flutter/lib/src/` into `runtime/`, `widget/`, and `verification/` and add `packages/fp_di_flutter/lib/temporal.dart` and `testing.dart` (registered in `check_vocabulary.dart` and bound in [lifecycle.yml](lifecycle.yml)); and enforce strict unidirectional layer checks for both `fp_di` and `fp_di_flutter` in [check_boundaries.dart](../agents/scripts/check_boundaries.dart).
- Consequences: `fp_di` and `fp_di_flutter` enforce matching unidirectional layer DAGs across model/core/contract/runtime/widget/temporal/testing/verification boundaries, and `ontology/lifecycle.yml` and `specs/di/` links match the refactored paths.
- References: [lifecycle.yml](lifecycle.yml), [vocabulary.yml](vocabulary.yml), [check_boundaries.dart](../agents/scripts/check_boundaries.dart), [check_vocabulary.dart](../agents/scripts/check_vocabulary.dart).

## [2026-12-30] decision | Add UnstartedEventReason vocabulary and binding

- Context: Adding `UnstartedEventReason`, `onUnstartedEventSettled(E event, UnstartedEventReason reason)` on `CommandStateMachine` and `StateMachineSupervisor`, and the `event_conservation` coordination trace events (`CoordinationEventDispatched`, `CoordinationEventStarted`, `CoordinationEventUnstartedSettled`, `CoordinationMachineDisposed`) introduced the public identifier words `debounced`, `unhandled`, `unstarted`, `conservation`, and `dispatched`.
- Decision: Add `debounced`, `unhandled`, `unstarted`, `conservation`, and `dispatched` under `state_machine.identifiers` and bind `UnstartedEventReason`, `CoordinationEventDispatched`, `CoordinationEventStarted`, `CoordinationEventUnstartedSettled`, and `CoordinationMachineDisposed` under `state_machine.bindings` in [dangular.yml](dangular.yml).
- Consequences: `check_vocabulary.dart --prose` recognizes the new hook, reason enum, and event conservation trace types with zero unknown words.
- References: [dangular.yml](dangular.yml), [state machine core spec](../specs/state_machine/core/spec.md), [coordination spec](../specs/state_machine/coordination/spec.md), [supervisor spec](../specs/state_machine/supervisor/spec.md).

## [2026-12-30] decision | Rename SM/VM policy and lane types to Alternative A and fold cancel groups into DispatchPolicy

- Context: Users had to distinguish `EventPolicy`, `ExecutionLane`, `CommandCoordination`, and separate `cancelGroups:` / `cancelsGroups:` registration arguments across `CommandStateMachine`, `CommandViewModel`, router, and overlay machines.
- Decision: Rename `EventPolicy` to `CommandPolicy`, `EventPolicyKind` to `CommandPolicyKind`, `ExecutionLane` to `CommandLane`, and `CommandCoordination` to `DispatchPolicy` in `dangular_state_machine`, fold `cancelGroups` and `cancelsGroups` into `DispatchPolicy`, replace registration/plan arguments with `DispatchPolicy dispatch = const DispatchPolicy.none()`, and update [dangular.yml](dangular.yml) bindings.
- Consequences: Single-command concurrency (`CommandPolicy`), cross-command dispatch rules (`DispatchPolicy`), and vertical workflows (`CommandPlan`) separate cleanly with zero new vocabulary words.
- References: [dangular.yml](dangular.yml), [state machine core spec](../specs/state_machine/core/spec.md), [coordination spec](../specs/state_machine/coordination/spec.md).

## [2026-12-30] decision | Bind LaneQueueBehavior and CoordinationLaneQueueReplaced in ontology/dangular.yml

- Context: Adding fixed-lane queue admission (`LaneQueueBehavior`) plus per-event `eventCancelToken` / `laneQueueBehavior` hooks and the `lane_queue_non_preemption` temporal safety invariant introduced `LaneQueueBehavior` and `CoordinationLaneQueueReplaced`.
- Decision: Bind `LaneQueueBehavior` and `CoordinationLaneQueueReplaced` under `state_machine.bindings` in [dangular.yml](dangular.yml).
- Consequences: `check_vocabulary.dart --prose` recognizes both symbols with zero new vocabulary words.
- References: [dangular.yml](dangular.yml), [coordination spec](../specs/state_machine/coordination/spec.md), [router spec](../specs/router/core/spec.md).

## [2026-12-30] decision | Add PageRetention vocabulary and binding in ontology

- Context: Commit `d4a773a` added `PageRetention` (`acrossScope`, `acrossScopes`) to `packages/dangular_router/lib/src/route/contract.dart`, introducing the public identifier words `across` and `scopes`.
- Decision: Add `across` under `dart_words.identifiers` in [vocabulary.yml](vocabulary.yml). Add `scopes` under `queued_router.identifiers` and bind `PageRetention` under `queued_router.bindings` in [dangular.yml](dangular.yml).
- Consequences: `check_vocabulary.dart --prose` recognizes `PageRetention` and its members with zero unknown words or stale bindings.
- References: [vocabulary.yml](vocabulary.yml), [dangular.yml](dangular.yml), [router core spec](../specs/router/core/spec.md), [check_vocabulary.dart](../agents/scripts/check_vocabulary.dart).
