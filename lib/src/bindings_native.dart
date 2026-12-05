import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:deepfilternet/src/bindings.dart' as stub;
import 'package:deepfilternet/src/bindings_native_generated.dart';
import 'package:deepfilternet/src/shared/common.dart';
import 'package:ffi/ffi.dart';

/// A stateful DeepFilterNet processor for 48 kHz mono float32 audio.
final class DeepFilterNet implements stub.DeepFilterNet, Finalizable {
  new _(this._state, this._buffer, this.frameLength) {
    _finalizer.attach(this, _state.cast(), detach: this);
  }

  /// Creates a processor using the model embedded in the published binary.
  ///
  /// Call and await [initialize] first to keep code compatible with Web.
  ///
  /// Set [modelPath] to load a compatible ONNX model tarball instead.
  ///
  /// Set [attenLimitDb] to cap noise attenuation in decibels.
  ///
  /// Set [logLevel] to collect native diagnostic messages through [logs].
  factory create({String? modelPath, double attenLimitDb = 100, DeepFilterNetLogLevel? logLevel}) {
    final path = (modelPath ?? '').toNativeUtf8();
    final nativeLogLevel = logLevel?.name.toNativeUtf8();

    try {
      final state = df_create(
        path.cast<Char>(),
        attenLimitDb,
        nativeLogLevel?.cast<Char>() ?? nullptr.cast<Char>(),
      );

      if (state == nullptr) {
        throw StateError('libdf failed to create a DeepFilterNet state.');
      }

      final frameLength = df_get_frame_length(state);
      try {
        return ._(state, .allocate(frameLength), frameLength);
      } catch (_) {
        df_free(state);
        rethrow;
      }
    } finally {
      malloc.free(path);
      if (nativeLogLevel != null) malloc.free(nativeLogLevel);
    }
  }

  static final _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<DFState>)>>(df_free).cast(),
  );

  final Pointer<DFState> _state;
  final _NativeFrameBuffer _buffer;
  final _logs = StreamController<String>.broadcast(sync: true);

  bool _disposed = false;

  /// Prepares the package for processing.
  ///
  /// Native platforms are ready immediately. Calling this before
  /// [DeepFilterNet.create] keeps application code compatible with Web, where
  /// the WebAssembly runtime and model must be loaded asynchronously.
  static Future<void> initialize() async {}

  @override
  final int frameLength;

  @override
  Stream<String> get logs => _logs.stream;

  @override
  Float32List process(Float32List frame) {
    _ensureUsable();

    if (frame.length != frameLength) {
      throw ArgumentError.value(frame.length, 'frame.length', 'Expected exactly $frameLength samples.');
    }

    try {
      _buffer.writeInput(frame);
      df_process_frame(_state, _buffer.input, _buffer.output);
      return _buffer.readOutput();
    } finally {
      _drainLogs();
    }
  }

  @override
  void setAttenuationLimit(double limitDb) {
    _ensureUsable();
    df_set_atten_lim(_state, limitDb);
    _drainLogs();
  }

  @override
  void setPostFilterBeta(double beta) {
    _ensureUsable();
    df_set_post_filter_beta(_state, beta);
    _drainLogs();
  }

  @override
  void dispose() {
    if (_disposed) return;

    _finalizer.detach(this);
    _drainLogs();
    df_free(_state);
    _buffer.dispose();
    _disposed = true;
    unawaited(_logs.close());
  }

  void _drainLogs() {
    while (true) {
      final message = df_next_log_msg(_state);
      if (message == nullptr) return;
      try {
        _logs.add(message.cast<Utf8>().toDartString());
      } finally {
        df_free_log_msg(message);
      }
    }
  }

  void _ensureUsable() {
    if (_disposed) throw StateError('This DeepFilterNet instance has been disposed.');
  }
}

/// Reusable contiguous native input/output float buffer for `df_process_frame`.
final class _NativeFrameBuffer._(final Pointer<Float> input, int frameLength) implements Finalizable {
  this {
    _finalizer.attach(this, input.cast(), detach: this);
  }

  factory allocate(int frameLength) => ._(calloc<Float>(frameLength * 2), frameLength);
  static final _finalizer = NativeFinalizer(calloc.nativeFree);

  final Pointer<Float> output = input + frameLength;
  final Float32List _inputView = input.asTypedList(frameLength);
  final Float32List _outputView = (input + frameLength).asTypedList(frameLength);

  bool _disposed = false;

  Float32List readOutput() => .fromList(_outputView);

  void writeInput(Float32List frame) => _inputView.setAll(0, frame);

  void dispose() {
    if (_disposed) return;

    _disposed = true;
    _finalizer.detach(this);
    calloc.free(input);
  }
}
