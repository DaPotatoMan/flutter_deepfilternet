import 'dart:async';
import 'dart:typed_data';

import 'package:deepfilternet/src/bindings.dart';
import 'package:deepfilternet/src/worker/worker.dart';

/// Audio format conversion and framing utilities for DeepFilterNet.
abstract final class DFHelpers {
  /// Converts signed 16-bit PCM bytes into normalized `[-1.0, 1.0]` float32 samples.
  ///
  /// Throws [ArgumentError] if [bytes] does not have an even byte length.
  static Float32List pcm16BytesToFloat32(Uint8List bytes, {Endian endian = .little}) {
    if (!bytes.lengthInBytes.isEven) {
      throw ArgumentError.value(
        bytes.lengthInBytes,
        'bytes.lengthInBytes',
        'PCM16 byte length must be even.',
      );
    }

    final data = ByteData.sublistView(bytes);
    final sampleCount = bytes.lengthInBytes ~/ 2;
    final out = Float32List(sampleCount);
    for (var i = 0; i < sampleCount; i++) {
      out[i] = data.getInt16(i * 2, endian) / 32768;
    }
    return out;
  }

  /// Converts normalized `[-1.0, 1.0]` float32 samples into signed 16-bit PCM bytes.
  ///
  /// Values outside `[-1.0, 1.0]` are clamped; `NaN` values become `0`.
  static Uint8List float32ToPcm16Bytes(Float32List samples, {Endian endian = .little}) {
    final out = Uint8List(samples.length * 2);
    final data = ByteData.sublistView(out);
    for (var i = 0; i < samples.length; i++) {
      data.setInt16(i * 2, _float32SampleToPcm16(samples[i]), endian);
    }
    return out;
  }

  /// Converts signed 16-bit PCM samples into normalized `[-1.0, 1.0]` float32 samples.
  static Float32List pcm16ToFloat32(Int16List samples) {
    final out = Float32List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      out[i] = samples[i] / 32768;
    }
    return out;
  }

  /// Converts normalized `[-1.0, 1.0]` float32 samples into signed 16-bit PCM samples.
  ///
  /// Values outside `[-1.0, 1.0]` are clamped; `NaN` values become `0`.
  static Int16List float32ToPcm16(Float32List samples) {
    final out = Int16List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      out[i] = _float32SampleToPcm16(samples[i]);
    }
    return out;
  }

  /// Downmixes interleaved multi-channel float32 audio to mono by averaging channels.
  ///
  /// Throws [ArgumentError] if [channels] is less than `1` or if
  /// `samples.length` is not divisible by [channels].
  static Float32List interleavedToMono(Float32List samples, {required int channels}) {
    if (channels < 1) {
      throw ArgumentError.value(channels, 'channels', 'Channel count must be at least 1.');
    }
    if (samples.length % channels != 0) {
      throw ArgumentError.value(
        samples.length,
        'samples.length',
        'Sample count must be divisible by $channels.',
      );
    }
    if (channels == 1) {
      return .fromList(samples);
    }

    final frameCount = samples.length ~/ channels;
    final out = Float32List(frameCount);
    for (var frame = 0; frame < frameCount; frame++) {
      var sum = 0.0;
      final base = frame * channels;
      for (var channel = 0; channel < channels; channel++) {
        sum += samples[base + channel];
      }
      out[frame] = sum / channels;
    }
    return out;
  }

  /// Processes a full 48 kHz mono buffer synchronously through [filter].
  ///
  /// Slices [samples] into `filter.frameLength` frames, zero-pads the final
  /// partial frame if needed, and trims the returned buffer to `samples.length`.
  static Float32List processBuffer(DeepFilterNet filter, Float32List samples) {
    if (samples.isEmpty) return .new(0);

    final frameLength = filter.frameLength;
    final output = Float32List(samples.length);
    final frame = Float32List(frameLength);

    for (var offset = 0; offset < samples.length; offset += frameLength) {
      final validLength = (samples.length - offset).clamp(0, frameLength);
      frame.setRange(0, validLength, samples, offset);
      if (validLength < frameLength) {
        frame.fillRange(validLength, frameLength, 0);
      }

      final enhanced = filter.process(frame);
      output.setRange(offset, offset + validLength, enhanced);
    }

    return output;
  }

  /// Processes a full 48 kHz mono buffer asynchronously through [worker].
  ///
  /// Slices [samples] into `worker.frameLength` frames, zero-pads the final
  /// partial frame if needed, and trims the returned buffer to `samples.length`.
  static Future<Float32List> processBufferAsync(
    DeepFilterNetWorker worker,
    Float32List samples,
  ) async {
    if (samples.isEmpty) return .new(0);

    final frameLength = worker.frameLength;
    final output = Float32List(samples.length);

    for (var offset = 0; offset < samples.length; offset += frameLength) {
      final validLength = (samples.length - offset).clamp(0, frameLength);
      final enhanced = await worker.process(
        .new(frameLength)..setRange(0, validLength, samples, offset),
      );
      output.setRange(offset, offset + validLength, enhanced);
    }

    return output;
  }

  /// Buffers arbitrary-length 48 kHz mono [chunks] into exact
  /// `worker.frameLength` frames and yields enhanced frames from [worker].
  ///
  /// When [chunks] closes, any remaining partial frame is zero-padded,
  /// processed, and trimmed to the remaining sample count before being yielded.
  static Stream<Float32List> processStream(
    DeepFilterNetWorker worker,
    Stream<Float32List> chunks,
  ) async* {
    final frameLength = worker.frameLength;
    var pending = Float32List(frameLength);
    var pendingLength = 0;

    await for (final chunk in chunks) {
      var chunkOffset = 0;
      while (chunkOffset < chunk.length) {
        final toCopy = (frameLength - pendingLength).clamp(0, chunk.length - chunkOffset);
        pending.setRange(pendingLength, pendingLength + toCopy, chunk, chunkOffset);
        pendingLength += toCopy;
        chunkOffset += toCopy;

        if (pendingLength == frameLength) {
          final frame = pending;
          pending = .new(frameLength);
          pendingLength = 0;
          yield await worker.process(frame);
        }
      }
    }

    if (pendingLength > 0) {
      final enhanced = await worker.process(pending);
      yield .sublistView(enhanced, 0, pendingLength);
    }
  }

  static int _float32SampleToPcm16(double sample) {
    if (sample.isNaN) return 0;
    final clamped = sample.clamp(-1, 1);
    return clamped == 1 ? 32767 : (clamped * 32768).round().clamp(-32768, 32767);
  }
}
