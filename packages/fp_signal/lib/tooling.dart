/// Static dependency-graph inspection tools for composed [Signal] DAGs.
///
/// Importing this library lets tests and diagnostic tools inspect static DAG
/// structure without attaching listeners or evaluating transforms.
library;

export 'src/model/signal_shape_graph.dart'
    show SignalShapeNode, SignalShapeGraph;
