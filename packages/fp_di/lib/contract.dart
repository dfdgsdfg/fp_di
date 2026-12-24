/// Pure lifecycle and declaration contracts for `fp_di`.
///
/// Import this entrypoint in architectural contract boundaries, domain modules,
/// fake scopes, and decorators that depend on [Scope], [ComponentNode],
/// [DisposeHold], [Lazy], keys, modules, and state/error types.
library;

export 'package:fp_cancel/contract.dart';
export 'package:fp_key/contract.dart';

export 'src/model/change.dart';
export 'src/model/choice.dart';
export 'src/model/component.dart' hide dependencyOf, remapComponent;
export 'src/model/dependency.dart'
    hide
        dependencyStepOf,
        DependencyStep,
        CreateStep,
        CancellationStep,
        ReadStep,
        MaybeStep,
        ReadSetStep,
        ReadMapStep,
        ReadAllStep,
        ReadAllMapStep,
        MapStep,
        ZipStep,
        ZipMap2Step,
        ZipAllStep,
        SelectStep,
        BranchStep,
        LazyStep;
export 'src/model/error.dart';
export 'src/model/exception.dart';
export 'src/model/key.dart';
export 'src/model/lazy.dart';
export 'src/model/module.dart' hide publishedByOtherMember;
export 'src/model/state.dart' hide createNodeState, createScopeState;
export 'src/runtime/model/component_node.dart'
    hide ComponentNodeBase, createComponentNode;
export 'src/runtime/scope.dart'
    show CancelControllerFactory, DisposeHold, Scope;
