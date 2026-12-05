import 'package:meta/meta.dart';

/// Log levels accepted by the platform implementations.
enum DeepFilterNetLogLevel {
  /// Only fatal or unrecoverable errors.
  error,

  /// Warnings and errors.
  warn,

  /// Informational lifecycle messages, warnings, and errors.
  info,

  /// Detailed diagnostic messages for debugging.
  debug,

  /// Most verbose trace-level diagnostic output.
  trace,
}

/// Operations supported by the DeepFilterNet worker transports.
@internal
enum WorkerMethod {
  initialize,
  process,
  setAttenuationLimit,
  setPostFilterBeta,
  dispose;

  /// Parses the method name used by the worker message protocol.
  static WorkerMethod? parse(String name) {
    for (final method in values) {
      if (method.name == name) return method;
    }

    return null;
  }
}

/// Runs an asynchronous action once and returns the same future on later calls.
@internal
final class Once<T>(final Future<T> Function() _action) {
  Future<T>? _result;

  /// Whether this action has been invoked.
  bool get isInvoked => _result != null;

  Future<T> call() => _result ??= _action();
}

/// A value that must be set before it can be read.
@internal
final class Required<T>({required final Never Function() onThrow}) {
  late T _value;
  bool _isSet = false;

  bool get isSet => _isSet;
  T get value => _isSet ? _value : onThrow();

  void set(T value) {
    _value = value;
    _isSet = true;
  }

  void setOnce(T value) {
    if (!isSet) set(value);
  }
}
