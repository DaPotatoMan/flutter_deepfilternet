import 'dart:math' as math;
import 'dart:typed_data';

import 'package:deepfilternet/deepfilternet.dart';
import 'package:test/test.dart';

Float32List _sineFrame(int length, {double frequencyHz = 440, int sampleRate = 48000}) {
  final frame = Float32List(length);
  for (var i = 0; i < length; i++) {
    frame[i] = 0.25 * math.sin(2 * math.pi * frequencyHz * i / sampleRate);
  }
  return frame;
}

void main() {
  test('exposes the processor factory without loading native code', () {
    expect(DeepFilterNet.create, isA<Function>());
  });

  group('DeepFilterNet', () {
    test('initialize completes cleanly', () async {
      await expectLater(DeepFilterNet.initialize(), completes);
    });

    test('creates a processor and enhances frames', () {
      final filter = DeepFilterNet.create();
      addTearDown(filter.dispose);

      expect(filter.frameLength, greaterThan(0));

      final input = _sineFrame(filter.frameLength);
      final output = filter.process(input);

      expect(output.length, filter.frameLength);
      expect(output.every((sample) => sample.isFinite), isTrue);
    });

    test('validates frame length', () {
      final filter = DeepFilterNet.create();
      addTearDown(filter.dispose);

      expect(
        () => filter.process(.new(filter.frameLength - 1)),
        throwsArgumentError,
      );
      expect(
        () => filter.process(.new(filter.frameLength + 1)),
        throwsArgumentError,
      );
    });

    test('accepts attenuation limit and post-filter beta updates', () {
      final filter = DeepFilterNet.create();
      addTearDown(filter.dispose);

      expect(() => filter.setAttenuationLimit(60), returnsNormally);
      expect(() => filter.setPostFilterBeta(0.02), returnsNormally);
      expect(() => filter.setPostFilterBeta(0), returnsNormally);

      final output = filter.process(Float32List(filter.frameLength));
      expect(output.length, filter.frameLength);
    });

    test('dispose is idempotent and rejects subsequent calls', () {
      final filter = DeepFilterNet.create();
      final frame = Float32List(filter.frameLength);

      filter
        ..dispose()
        ..dispose();

      expect(() => filter.process(frame), throwsStateError);
      expect(() => filter.setAttenuationLimit(50), throwsStateError);
      expect(() => filter.setPostFilterBeta(0.01), throwsStateError);
    });

    test('closes log stream on dispose', () async {
      final filter = DeepFilterNet.create(logLevel: .info);
      final done = filter.logs.drain<void>();

      filter
        ..process(.new(filter.frameLength))
        ..dispose();

      await expectLater(done, completes);
    });
  });

  group('DeepFilterNetWorker', () {
    test('spawns, processes full frames and buffer slices, and updates settings', () async {
      final worker = await DeepFilterNetWorker.spawn();
      addTearDown(worker.dispose);

      expect(worker.frameLength, greaterThan(0));

      final output = await worker.process(_sineFrame(worker.frameLength));
      expect(output.length, worker.frameLength);
      expect(output.every((sample) => sample.isFinite), isTrue);

      // Verify sublistView into a larger buffer works without corrupting sibling slices.
      final bigBuffer = _sineFrame(worker.frameLength * 2);
      final firstSlice = Float32List.sublistView(bigBuffer, 0, worker.frameLength);
      final secondSlice = Float32List.sublistView(bigBuffer, worker.frameLength, worker.frameLength * 2);

      final out1 = await worker.process(firstSlice);
      final out2 = await worker.process(secondSlice);

      expect(out1.length, worker.frameLength);
      expect(out2.length, worker.frameLength);
      expect(out1.every((sample) => sample.isFinite), isTrue);
      expect(out2.every((sample) => sample.isFinite), isTrue);

      await expectLater(worker.setAttenuationLimit(80), completes);
      await expectLater(worker.setPostFilterBeta(0.02), completes);
    });

    test('validates frame length', () async {
      final worker = await DeepFilterNetWorker.spawn();
      addTearDown(worker.dispose);

      await expectLater(
        worker.process(Float32List(worker.frameLength - 1)),
        throwsArgumentError,
      );
    });

    test('dispose is idempotent and rejects subsequent calls', () async {
      final worker = await DeepFilterNetWorker.spawn();
      final frame = Float32List(worker.frameLength);

      await worker.dispose();
      await worker.dispose();

      await expectLater(worker.process(frame), throwsStateError);
      await expectLater(worker.setAttenuationLimit(50), throwsStateError);
      await expectLater(worker.setPostFilterBeta(0.01), throwsStateError);
    });
  });
}
