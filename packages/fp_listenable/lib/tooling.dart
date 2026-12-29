/// Static dependency-graph inspection tools for composed [ValueListenable]
/// DAGs.
///
/// Importing this library lets tests and diagnostic tools inspect static DAG
/// structure without attaching listeners or evaluating transforms.
library;

export 'src/tooling/value_shape_graph.dart'
    show ValueShapeNode, ValueShapeGraph;
