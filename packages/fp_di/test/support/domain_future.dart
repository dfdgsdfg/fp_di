/// A class of an application that has the name of `Future` of `dart:async`.
/// A test imports it with a prefix, as `domain.Future`.
final class Future<T> {
  const Future(this.value);

  final T value;
}
