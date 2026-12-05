import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:deepfilternet/src/shared/common.dart';
import 'package:deepfilternet/src/shared/web_utils.dart';
import 'package:deepfilternet/src/worker/worker.dart' as stub;
import 'package:web/web.dart' as web;

enum _WorkerResponseType {
  ready,
  result,
  error;

  static _WorkerResponseType? parse(String name) {
    for (final type in values) {
      if (type.name == name) return type;
    }

    return null;
  }
}

class const _WorkerRequest({
  required final WorkerMethod method,
  final JSUint8Array? modelBytes,
  final double? attenLimitDb,
  final JSFloat32Array? frame,
  final double? limitDb,
  final double? beta,
  final JSArray<JSAny?>? transfer,
}) {
  new dispose() : this(method: .dispose);
}

/// Low-level messaging for a browser worker.
final class _WorkerMessageChannel(final web.Worker _worker) {
  this {
    _worker.onmessage = _onMessage.toJS;
    _worker.onerror = _onError.toJS;
  }

  final Map<int, Completer<_WorkerResponse>> _replies = {};
  int _nextId = 0;
  Object? _failure;

  bool get isFailed => _failure != null;

  Future<_WorkerResponse> send(_WorkerRequest request, {int? state}) {
    if (_failure case final failure?) return Future.error(failure);

    final id = _nextId++;
    final reply = Completer<_WorkerResponse>();
    _replies[id] = reply;

    final message = _WorkerRequestMessage.fromRequest(id: id, request: request, state: state);
    final transfer = request.transfer;

    if (transfer == null) {
      _worker.postMessage(message);
    } else {
      _worker.postMessage(message, transfer);
    }

    return reply.future;
  }

  void terminate(Object error) {
    _worker.terminate();
    _fail(error);
  }

  void _onMessage(web.Event event) {
    final response = _WorkerResponse.fromMessage(event);
    final reply = _replies.remove(response.id);
    if (reply == null) return;

    switch (response.type) {
      case .error:
        reply.completeError(StateError('${response.message}\n${response.stack ?? ''}'));

      case .ready || .result:
        reply.complete(response);

      case null:
        reply.completeError(StateError('Invalid DeepFilterNet worker response type: ${response.rawType}.'));
    }
  }

  void _onError(web.Event event) {
    _fail(StateError('DeepFilterNet worker failed: $event'));
  }

  void _fail(Object error) {
    _failure ??= error;
    for (final reply in _replies.values) {
      if (!reply.isCompleted) reply.completeError(error);
    }
    _replies.clear();
  }
}

/// A request/response channel for the DeepFilterNet web worker.
final class _WorkerRpcChannel(final _WorkerMessageChannel _messages) {
  final _state = Required<int>(
    onThrow: () => throw StateError('The DeepFilterNet web worker has not been initialized.'),
  );

  late final dispose = Once<void>(() async {
    try {
      if (!_messages.isFailed) await _send(.dispose());
    } finally {
      _messages.terminate(StateError('This DeepFilterNet worker has been disposed.'));
    }
  });

  void initializeState(int state) => _state.setOnce(state);

  Future<_WorkerResponse> invoke(_WorkerRequest request) {
    if (dispose.isInvoked) return Future.error(StateError('This DeepFilterNet worker has been disposed.'));

    return _send(request);
  }

  void terminate() => _messages.terminate(StateError('The DeepFilterNet web worker was terminated.'));

  Future<_WorkerResponse> _send(_WorkerRequest request) =>
      _messages.send(request, state: request.method == .initialize ? null : _state.value);
}

/// A DeepFilterNet processor that runs in a dedicated module Web Worker.
///
/// Create one instance per audio stream. Calls to [process] are handled in
/// order, preserving the state required by DeepFilterNet between frames.
final class DeepFilterNetWorker extends stub.DeepFilterNetWorker {
  new _(this._channel, super.frameLength);

  final _WorkerRpcChannel _channel;

  /// Starts a module Web Worker and creates its DeepFilterNet state using the
  /// bundled model.
  ///
  /// [modelPath] is not supported on Web. [logLevel] is accepted for API
  /// compatibility, but [logs] is always empty on Web.
  static Future<DeepFilterNetWorker> spawn({
    String? modelPath,
    double attenLimitDb = 100,
    DeepFilterNetLogLevel? logLevel,
  }) async {
    if (modelPath != null) {
      throw UnsupportedError('Web does not support modelPath.');
    }

    final worker = web.Worker(
      WebAsset.resolvePath('df_worker.js').toJS,
      web.WorkerOptions(type: 'module', name: 'deepfilternet'),
    );

    final channel = _WorkerRpcChannel(_WorkerMessageChannel(worker));

    try {
      final asset = await WebAsset.load('DeepFilterNet3_onnx.tar.gz');
      final model = Uint8List.fromList(asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes));
      final buffer = model.buffer.toJS;
      final response = await channel.invoke(
        .new(
          method: .initialize,
          modelBytes: JSUint8Array(buffer, 0, model.length),
          attenLimitDb: attenLimitDb,
          transfer: buffer.createTransfer(),
        ),
      );
      channel.initializeState(response.state!);
      return ._(channel, response.frameLength!);
    } catch (_) {
      channel.terminate();
      rethrow;
    }
  }

  @override
  Stream<String> get logs => const Stream<String>.empty();

  @override
  Future<Float32List> process(Float32List frame) async {
    if (frame.length != frameLength) {
      throw ArgumentError.value(frame.length, 'frame.length', 'Expected exactly $frameLength samples.');
    }

    final isFullBuffer = frame.offsetInBytes == 0 && frame.lengthInBytes == frame.buffer.lengthInBytes;
    final transferable = isFullBuffer ? frame : Float32List.fromList(frame);
    final buffer = transferable.buffer.toJS;

    final response = await _channel.invoke(
      .new(
        method: .process,
        frame: JSFloat32Array(buffer, transferable.offsetInBytes, transferable.length),
        transfer: buffer.createTransfer(),
      ),
    );

    return Float32List.fromList(response.frame!.toDart);
  }

  @override
  Future<void> setAttenuationLimit(double limitDb) =>
      _channel.invoke(.new(method: .setAttenuationLimit, limitDb: limitDb));

  @override
  Future<void> setPostFilterBeta(double beta) => _channel.invoke(.new(method: .setPostFilterBeta, beta: beta));

  @override
  Future<void> dispose() => _channel.dispose();
}

@JS()
@anonymous
extension type _WorkerRequestMessage._(JSObject _) implements JSObject {
  external factory({
    required int id,
    required String type,
    int? state,
    JSUint8Array? modelBytes,
    double? attenLimitDb,
    JSFloat32Array? frame,
    double? limitDb,
    double? beta,
  });

  factory fromRequest({
    required int id,
    required _WorkerRequest request,
    required int? state,
  }) => .new(
    id: id,
    type: request.method.name,
    state: state,
    modelBytes: request.modelBytes,
    attenLimitDb: request.attenLimitDb,
    frame: request.frame,
    limitDb: request.limitDb,
    beta: request.beta,
  );
}

extension type _WorkerResponse(JSObject _) implements JSObject {
  factory fromMessage(web.Event event) {
    if (!event.isA<web.MessageEvent>()) throw StateError('Invalid type provided to create _WorkerResponse');

    event as web.MessageEvent;
    return .new(event.data! as JSObject);
  }

  _WorkerResponseType? get type => .parse(rawType);

  @JS('type')
  external String get rawType;
  external int get id;
  external int? get state;
  external int? get frameLength;
  external JSFloat32Array? get frame;
  external String? get message;
  external String? get stack;
}
