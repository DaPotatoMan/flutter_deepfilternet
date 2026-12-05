import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';

const releaseTag = 'libdf-v0.5.6-capi';
const releaseBase = 'https://github.com/dapotatoman/flutter_deepfilternet/releases/download/$releaseTag';
const _assetId = 'src/df_bindings_generated.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final localFile = await _NativeLibraryTarget(input).loadLibrary();

    output.assets.code.add(
      .new(
        package: input.packageName,
        name: _assetId,
        linkMode: DynamicLoadingBundled(),
        file: localFile.uri,
      ),
    );
  });
}

class _NativeLibraryTarget(final BuildInput input) {
  final CodeConfig config = input.config.code;

  final releaseCacheDir = Directory.fromUri(
    input.outputDirectory.resolve('native_cache/$releaseTag/'),
  );

  late final targetCacheDir = Directory.fromUri(
    releaseCacheDir.uri.resolve('$rustTargetTriple/'),
  );

  OS get os => config.targetOS;
  Architecture get arch => config.targetArchitecture;
  String get fileName => os.dylibFileName('df');

  /// The Rust target triple for the selected platform.
  String get rustTargetTriple {
    return switch (arch) {
      // Android
      .arm64 when os == .android => 'aarch64-linux-android',
      .arm when os == .android => 'armv7-linux-androideabi',
      .x64 when os == .android => 'x86_64-linux-android',

      // iOS
      .arm64 when os == .iOS =>
        config.iOS.targetSdk == .iPhoneSimulator ? 'aarch64-apple-ios-sim' : 'aarch64-apple-ios',
      _ when os == .iOS => throw UnsupportedError('No iOS binary is published for $arch.'),

      // macOS
      .arm64 when os == .macOS => 'aarch64-apple-darwin',
      .x64 when os == .macOS => 'x86_64-apple-darwin',

      // Linux
      .x64 when os == .linux => 'x86_64-unknown-linux-gnu',
      .arm64 when os == .linux => 'aarch64-unknown-linux-gnu',

      // Windows
      .x64 when os == .windows => 'x86_64-pc-windows-msvc',

      // TODO(DaPotatoMan): Add support for Windows arm64 (aarch64-pc-windows-msvc)
      // Currently blocked due to older tract version (https://github.com/Rikorose/DeepFilterNet/issues/707)
      // Can be fixed by this PR: https://github.com/Rikorose/DeepFilterNet/pull/695
      .arm64 when os == .windows => throw UnsupportedError('Windows arm64 is not supported yet.'),

      _ => throw UnsupportedError('No libdf binary is published for $os/$arch.'),
    };
  }

  /// Loads the native library for this build target into the local cache.
  Future<File> loadLibrary() async {
    await targetCacheDir.create(recursive: true);

    final targetFile = _AtomicFile.fromDir(targetCacheDir, fileName);
    if (targetFile.existsSync()) return targetFile;

    final isIos = os == .iOS;
    final assetName = isIos ? 'DeepFilter.xcframework.zip' : 'libdf-$rustTargetTriple-$fileName';
    final downloaded = await _ReleaseDownloader.load(releaseCacheDir, assetName);
    final bytes = isIos ? _extractIosLibrary(downloaded) : downloaded;

    return targetFile.write(bytes);
  }

  /// Extracts the matching dylib slice from the iOS XCFramework archive.
  List<int> _extractIosLibrary(Uint8List zipBytes) {
    final slice = config.iOS.targetSdk == .iPhoneSimulator ? 'ios-arm64-simulator' : 'ios-arm64';
    final archive = ZipDecoder().decodeBytes(zipBytes, verify: true);
    final matches = archive.files.where(
      (file) => file.isFile && file.name.endsWith('/libdf.dylib') && file.name.contains('/$slice/'),
    );

    if (matches.length != 1) {
      throw StateError('Expected one $slice libdf.dylib in DeepFilter.xcframework.zip, found ${matches.length}.');
    }

    return matches.single.content;
  }
}

class _ReleaseDownloader {
  static final _hexSha256 = RegExp(r'^[0-9a-fA-F]{64}$');

  /// Loads and verifies a release asset using the cached checksum manifest.
  static Future<Uint8List> load(Directory cacheDir, String assetName) async {
    final checksums = await _loadChecksums(cacheDir);
    final expectedHash = checksums[assetName];

    if (expectedHash == null) throw StateError('No checksum published for $assetName.');

    final bytes = await _download('$releaseBase/$assetName');
    final actualHash = sha256.convert(bytes).toString();

    if (actualHash != expectedHash) {
      throw StateError('Checksum mismatch for $assetName: expected $expectedHash, got $actualHash.');
    }

    return bytes;
  }

  static Future<Map<String, String>> _loadChecksums(Directory cacheDir) async {
    final file = _AtomicFile.fromDir(cacheDir, 'SHA256SUMS.txt');
    final bytes = file.existsSync()
        ? await file.readAsBytes()
        : await _download('$releaseBase/SHA256SUMS.txt').then((data) async {
            await file.write(data);
            return data;
          });

    final checksums = <String, String>{};
    for (final line in const LineSplitter().convert(utf8.decode(bytes))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length < 2 || !_hexSha256.hasMatch(parts.first)) {
        throw FormatException('Invalid SHA256SUMS.txt line: $line');
      }
      checksums[parts.last.replaceFirst(RegExp(r'^\*'), '')] = parts.first.toLowerCase();
    }
    return checksums;
  }

  static Future<Uint8List> _download(String url) async {
    final client = RetryClient(
      http.Client(),
      retries: 2,
      when: (response) => response.statusCode == HttpStatus.tooManyRequests || response.statusCode >= 500,
    );

    try {
      final uri = Uri.parse(url);
      final response = await client
          .get(uri, headers: {HttpHeaders.userAgentHeader: 'deepfilternet-build-hook'})
          .timeout(const .new(minutes: 2));

      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Download failed with HTTP ${response.statusCode}', uri: uri);
      }
      return response.bodyBytes;
    } finally {
      client.close();
    }
  }
}

extension type _AtomicFile(File file) implements File {
  factory fromDir(Directory dir, String name) => .new(
    File.fromUri(dir.uri.resolve(name)),
  );

  static final _random = Random();

  /// Atomically writes [bytes] to this file, tolerating concurrent writers.
  Future<_AtomicFile> write(List<int> bytes) async {
    final tmp = File('$path.$pid.${_random.nextInt(1 << 32)}.tmp');

    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(path);
    } on FileSystemException {
      if (tmp.existsSync()) {
        try {
          await tmp.delete();
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }

      if (!existsSync()) rethrow;
    }

    return this;
  }
}
