## 0.0.1

* Initial release of `deepfilternet` for real-time 48 kHz mono float32 speech noise suppression.
* Added `DeepFilterNet` synchronous FFI bindings for Android, iOS, macOS, Windows, and Linux via Dart build hooks (`hook/build.dart`) with SHA-256 verified prebuilt `libdf` binaries.
* Added `DeepFilterNetWorker` for off-main-thread processing using a dedicated Dart isolate on native platforms and a module Web Worker on Web.
* Added Web support powered by WebAssembly (`df_bg.wasm`) and the bundled DeepFilterNet3 ONNX model.
* Added configurable attenuation limit, post-filter beta, custom native `modelPath`, and opt-in native diagnostic log streaming.
