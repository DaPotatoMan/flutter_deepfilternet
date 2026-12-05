import 'dart:typed_data';

import 'package:deepfilternet/deepfilternet.dart';
import 'package:test/test.dart';

void main() {
  group('DFHelpers PCM16 conversions', () {
    test('round-trips PCM16 bytes in little and big endian', () {
      final original = Int16List.fromList([-32768, -16384, 0, 16384, 32767]);
      final floats = DFHelpers.pcm16ToFloat32(original);

      expect(floats[0], closeTo(-1.0, 1e-6));
      expect(floats[1], closeTo(-0.5, 1e-6));
      expect(floats[2], 0.0);
      expect(floats[3], closeTo(0.5, 1e-6));
      expect(floats[4], closeTo(32767 / 32768, 1e-6));

      expect(DFHelpers.float32ToPcm16(floats), orderedEquals(original));

      for (final endian in [Endian.little, Endian.big]) {
        final bytes = DFHelpers.float32ToPcm16Bytes(floats, endian: endian);
        expect(bytes.length, original.length * 2);

        final decoded = DFHelpers.pcm16BytesToFloat32(bytes, endian: endian);
        expect(DFHelpers.float32ToPcm16(decoded), orderedEquals(original));
      }
    });

    test('clamps out-of-range floats and converts NaN to 0', () {
      final input = Float32List.fromList([-2.5, -1.0, 0.0, 1.0, 2.5, double.nan]);
      final pcm = DFHelpers.float32ToPcm16(input);

      expect(pcm, orderedEquals([-32768, -32768, 0, 32767, 32767, 0]));
    });

    test('rejects odd byte length for PCM16 bytes', () {
      expect(
        () => DFHelpers.pcm16BytesToFloat32(Uint8List(3)),
        throwsArgumentError,
      );
    });

    test('handles empty inputs', () {
      expect(DFHelpers.pcm16BytesToFloat32(Uint8List(0)), isEmpty);
      expect(DFHelpers.float32ToPcm16Bytes(Float32List(0)), isEmpty);
      expect(DFHelpers.pcm16ToFloat32(Int16List(0)), isEmpty);
      expect(DFHelpers.float32ToPcm16(Float32List(0)), isEmpty);
    });
  });

  group('DFHelpers.interleavedToMono', () {
    test('averages interleaved stereo samples', () {
      final stereo = Float32List.fromList([0.5, -0.5, 1.0, 0.0, -0.25, -0.75]);
      final mono = DFHelpers.interleavedToMono(stereo, channels: 2);

      expect(mono.length, 3);
      expect(mono[0], closeTo(0.0, 1e-6));
      expect(mono[1], closeTo(0.5, 1e-6));
      expect(mono[2], closeTo(-0.5, 1e-6));
    });

    test('returns an independent copy when channels is 1', () {
      final input = Float32List.fromList([0.25, -0.25]);
      final mono = DFHelpers.interleavedToMono(input, channels: 1);

      expect(mono, orderedEquals(input));
      input[0] = 0.9;
      expect(mono[0], closeTo(0.25, 1e-6));
    });

    test('validates channel count and sample divisibility', () {
      expect(
        () => DFHelpers.interleavedToMono(Float32List(4), channels: 0),
        throwsArgumentError,
      );
      expect(
        () => DFHelpers.interleavedToMono(Float32List(5), channels: 2),
        throwsArgumentError,
      );
    });
  });

  group('DFHelpers buffer and stream processing', () {
    test('processBuffer handles empty, exact, and partial-tail buffers', () {
      final filter = DeepFilterNet.create();
      addTearDown(filter.dispose);

      expect(DFHelpers.processBuffer(filter, Float32List(0)), isEmpty);

      final exact = Float32List(filter.frameLength * 2);
      final exactOut = DFHelpers.processBuffer(filter, exact);
      expect(exactOut.length, exact.length);
      expect(exactOut.every((s) => s.isFinite), isTrue);

      final partial = Float32List(filter.frameLength + 123);
      final partialOut = DFHelpers.processBuffer(filter, partial);
      expect(partialOut.length, partial.length);
      expect(partialOut.every((s) => s.isFinite), isTrue);
    });

    test('processBufferAsync handles empty and partial-tail buffers', () async {
      final worker = await DeepFilterNetWorker.spawn();
      addTearDown(worker.dispose);

      expect(await DFHelpers.processBufferAsync(worker, Float32List(0)), isEmpty);

      final input = Float32List(worker.frameLength * 2 + 77);
      final output = await DFHelpers.processBufferAsync(worker, input);
      expect(output.length, input.length);
      expect(output.every((s) => s.isFinite), isTrue);
    });

    test('processStream re-frames arbitrary chunks and flushes the tail', () async {
      final worker = await DeepFilterNetWorker.spawn();
      addTearDown(worker.dispose);

      final chunks = <Float32List>[
        Float32List(0),
        Float32List(100),
        Float32List(worker.frameLength + 200),
        Float32List(50),
      ];
      final totalSamples = chunks.fold<int>(0, (sum, c) => sum + c.length);

      final frames = await DFHelpers.processStream(
        worker,
        Stream<Float32List>.fromIterable(chunks),
      ).toList();

      expect(frames.length, (totalSamples / worker.frameLength).ceil());
      expect(frames.first.length, worker.frameLength);
      expect(frames.last.length, totalSamples % worker.frameLength);

      final emittedSamples = frames.fold<int>(0, (sum, f) => sum + f.length);
      expect(emittedSamples, totalSamples);
      expect(frames.expand((f) => f).every((s) => s.isFinite), isTrue);
    });
  });
}
