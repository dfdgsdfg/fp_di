/// Static dependency-graph inspection tools for composed [ValueListenable]
/// DAGs.
///
/// Importing this library lets tests and diagnostic tools inspect static DAG
/// structure without attaching listeners or evaluating transforms.
library;

export 'src/adapter.dart' show ValueShapeNode, ValueShapeGraph;
