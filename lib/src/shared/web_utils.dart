import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

class WebAsset {
  static const base = 'packages/deepfilternet/assets/web';

  /// Loads a js module using [importModule] from assets under [path]
  static Future<JSObject> import(String path) {
    return importModule(resolvePath(path).toJS).toDart;
  }

  static String resolvePath(String filename) {
    final path = ui_web.assetManager.getAssetUrl('$base/$filename');
    return Uri.parse(web.document.baseURI).resolve(path).toString();
  }

  static Future<ByteData> load(String filename) {
    return rootBundle.load('$base/$filename');
  }
}

extension JSObjectUtils on JSObject {
  /// A single-element JS array of this object, for `postMessage`'s transfer list.
  ///
  /// Moves ownership to the receiver; this object is detached afterwards.
  JSArray<JSAny?> createTransfer() => .new()..add(this);
}
