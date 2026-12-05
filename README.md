# deepfilternet

Real-time 48 kHz mono speech noise suppression for Flutter using
[DeepFilterNet](https://github.com/Rikorose/DeepFilterNet). It runs via native
FFI (`libdf`) on Android, iOS, macOS, Windows, and Linux, and via WebAssembly
on Web.

Full documentation is available at
[docs.page/DaPotatoMan/flutter_deepfilternet](https://docs.page/DaPotatoMan/flutter_deepfilternet).

## Platform support

| Platform | Runtime | Architectures and notes |
| --- | --- | --- |
| Android | Native FFI (`libdf.so`) | `arm64`, `arm`, `x64` |
| iOS | Native FFI (`libdf.dylib`) | `arm64` device and simulator (XCFramework) |
| macOS | Native FFI (`libdf.dylib`) | `arm64`, `x64` |
| Windows | Native FFI (`df.dll`) | `x64` (`arm64` is blocked on an upstream `tract` fix) |
| Linux | Native FFI (`libdf.so`) | `x64`, `arm64` |
| Web | WebAssembly (`df_bg.wasm`) | Main thread and module Web Worker |

On native platforms, Dart build hooks download, SHA-256 verify, and bundle the
prebuilt library on the first build. Consuming apps do not need Rust, Cargo,
`cbindgen`, or a C compiler.

## Requirements

- Flutter `3.38.0` or newer
- Dart `3.13.1` or newer
- Network access to GitHub Releases on the first native build for each target
  (cached locally afterward)

## Installation

```sh
flutter pub add deepfilternet
```

## Quick start

Use `DeepFilterNetWorker` to run noise suppression off the UI thread. It runs
in a dedicated Dart isolate on native platforms and a module Web Worker on Web.
Create one worker per audio stream, pass 48 kHz mono `Float32List` audio
through `DFHelpers.processBufferAsync()` (or call `worker.process()`
directly on exact `worker.frameLength` frames), and dispose of the worker when
finished:

```dart
import 'dart:typed_data';
import 'package:deepfilternet/deepfilternet.dart';

Future<Float32List> enhanceAudio(Float32List mono48kSamples) async {
  final worker = await DeepFilterNetWorker.spawn(attenLimitDb: 100);
  try {
    return await DFHelpers.processBufferAsync(worker, mono48kSamples);
  } finally {
    await worker.dispose();
  }
}
```

On Web, `DeepFilterNetWorker.spawn()` loads the Wasm runtime and bundled
DeepFilterNet3 model inside the worker automatically, so you do not need to
call `DeepFilterNet.initialize()` first.

## Documentation

- [Quick Start](https://docs.page/DaPotatoMan/flutter_deepfilternet/quick-start): choosing between `DeepFilterNetWorker` and `DeepFilterNet`
- [Audio Format & Framing](https://docs.page/DaPotatoMan/flutter_deepfilternet/audio-framing): PCM16 and Float32 conversion, padding partial frames, and live microphone streams
- [Background Worker](https://docs.page/DaPotatoMan/flutter_deepfilternet/worker): lifecycle, FIFO pipelining, and buffer transfer behavior
- [Tuning & Quality](https://docs.page/DaPotatoMan/flutter_deepfilternet/tuning): `attenLimitDb`, `postFilterBeta`, starting presets, and latency budget
- [Web & WebAssembly](https://docs.page/DaPotatoMan/flutter_deepfilternet/web): bundle size (~9 MB Wasm and ~8 MB model), hosting headers, and Web limitations
- [Synchronous API & Models](https://docs.page/DaPotatoMan/flutter_deepfilternet/usage): direct `DeepFilterNet.create()`, custom ONNX `modelPath`, and native `logs`
- [Troubleshooting](https://docs.page/DaPotatoMan/flutter_deepfilternet/troubleshooting): common errors, CI caching, and Web hosting issues
- [Native Binaries & Releases](https://docs.page/DaPotatoMan/flutter_deepfilternet/native-binaries): how `hook/build.dart` verifies binaries and how maintainers publish `libdf`
- [API Reference](https://pub.dev/documentation/deepfilternet/latest/): generated Dart API docs on pub.dev
