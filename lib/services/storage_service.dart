import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import '../models/settings_model.dart';
import 'location_service.dart';
import 'watermark_service.dart';

/// Cryptographic integrity verification status for local media files.
enum IntegrityState {
  verified,
  tampered,
  unverified,
}

/// Result of re-hashing a local media file against its stored SHA-256 digest.
@immutable
class MediaIntegrityResult {
  final IntegrityState state;
  final String? storedHash;
  final String? computedHash;

  const MediaIntegrityResult({
    required this.state,
    this.storedHash,
    this.computedHash,
  });
}

/// Summary of local offline Fulook disk usage.
@immutable
class StorageStats {
  final int totalBytes;
  final int photoCount;
  final int videoCount;

  const StorageStats({
    required this.totalBytes,
    required this.photoCount,
    required this.videoCount,
  });

  double get totalMegabytes => totalBytes / (1024.0 * 1024.0);
}

/// Unified recorded GPS, compass, timestamp, project, SHA-256, and watermark
/// metadata persisted alongside captured photos and videos as `<path>.meta.json`.
@immutable
class MediaMetadata {
  final DateTime timestamp;
  final double? latitude;
  final double? longitude;
  final double? altitude;
  final double? accuracy;
  final double? heading;
  final String? address;
  final String appName;
  final bool showAppName;
  final String customNote;
  final bool showCustomNote;
  final WatermarkPosition watermarkPosition;
  final bool burnedIn;

  // FULOOK Offline Pro tamper-proof & fieldwork fields
  final String? sha256Hash;
  final String projectName;
  final String inspectorName;
  final double zoomLevel;
  final String aspectRatio;
  final int watermarkStyle;
  final String coordinateFormat;
  final String? satelliteSummary;
  final String? originalPath;

  const MediaMetadata({
    required this.timestamp,
    this.latitude,
    this.longitude,
    this.altitude,
    this.accuracy,
    this.heading,
    this.address,
    this.appName = 'FULOOK',
    this.showAppName = true,
    this.customNote = '',
    this.showCustomNote = false,
    this.watermarkPosition = WatermarkPosition.bottomLeft,
    this.burnedIn = false,
    this.sha256Hash,
    this.projectName = '',
    this.inspectorName = '',
    this.zoomLevel = 1.0,
    this.aspectRatio = '4:3',
    this.watermarkStyle = 0,
    this.coordinateFormat = 'dec',
    this.satelliteSummary,
    this.originalPath,
  });

  MediaMetadata copyWith({
    DateTime? timestamp,
    double? latitude,
    double? longitude,
    double? altitude,
    double? accuracy,
    double? heading,
    String? address,
    String? appName,
    bool? showAppName,
    String? customNote,
    bool? showCustomNote,
    WatermarkPosition? watermarkPosition,
    bool? burnedIn,
    String? sha256Hash,
    String? projectName,
    String? inspectorName,
    double? zoomLevel,
    String? aspectRatio,
    int? watermarkStyle,
    String? coordinateFormat,
    String? satelliteSummary,
    String? originalPath,
  }) {
    return MediaMetadata(
      timestamp: timestamp ?? this.timestamp,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      altitude: altitude ?? this.altitude,
      accuracy: accuracy ?? this.accuracy,
      heading: heading ?? this.heading,
      address: address ?? this.address,
      appName: appName ?? this.appName,
      showAppName: showAppName ?? this.showAppName,
      customNote: customNote ?? this.customNote,
      showCustomNote: showCustomNote ?? this.showCustomNote,
      watermarkPosition: watermarkPosition ?? this.watermarkPosition,
      burnedIn: burnedIn ?? this.burnedIn,
      sha256Hash: sha256Hash ?? this.sha256Hash,
      projectName: projectName ?? this.projectName,
      inspectorName: inspectorName ?? this.inspectorName,
      zoomLevel: zoomLevel ?? this.zoomLevel,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      watermarkStyle: (watermarkStyle ?? this.watermarkStyle).clamp(0, 4),
      coordinateFormat: coordinateFormat ?? this.coordinateFormat,
      satelliteSummary: satelliteSummary ?? this.satelliteSummary,
      originalPath: originalPath ?? this.originalPath,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'timestamp': timestamp.toIso8601String(),
      'latitude': latitude,
      'longitude': longitude,
      'altitude': altitude,
      'accuracy': accuracy,
      'heading': heading,
      'address': address,
      'appName': appName,
      'showAppName': showAppName,
      'customNote': customNote,
      'showCustomNote': showCustomNote,
      'watermarkPosition': watermarkPosition.name,
      'burnedIn': burnedIn,
      'sha256Hash': sha256Hash,
      'projectName': projectName,
      'inspectorName': inspectorName,
      'zoomLevel': zoomLevel,
      'aspectRatio': aspectRatio,
      'watermarkStyle': watermarkStyle,
      'coordinateFormat': coordinateFormat,
      'satelliteSummary': satelliteSummary,
      'originalPath': originalPath,
    };
  }

  factory MediaMetadata.fromMap(Map<String, dynamic> map) {
    DateTime parsedTimestamp;
    final rawTs = map['timestamp'];
    if (rawTs is String) {
      parsedTimestamp = DateTime.tryParse(rawTs) ?? DateTime.now();
    } else if (rawTs is num) {
      parsedTimestamp = DateTime.fromMillisecondsSinceEpoch(rawTs.toInt());
    } else {
      parsedTimestamp = DateTime.now();
    }

    double? readDouble(String key) {
      final v = map[key];
      if (v is num) {
        final d = v.toDouble();
        return d.isFinite ? d : null;
      }
      return null;
    }

    final rawZoom = readDouble('zoomLevel');
    final rawStyle = map['watermarkStyle'];

    return MediaMetadata(
      timestamp: parsedTimestamp,
      latitude: readDouble('latitude'),
      longitude: readDouble('longitude'),
      altitude: readDouble('altitude'),
      accuracy: readDouble('accuracy'),
      heading: readDouble('heading'),
      address: map['address'] is String ? map['address'] as String : null,
      appName: map['appName'] is String ? map['appName'] as String : 'FULOOK',
      showAppName:
          map['showAppName'] is bool ? map['showAppName'] as bool : true,
      customNote:
          map['customNote'] is String ? map['customNote'] as String : '',
      showCustomNote:
          map['showCustomNote'] is bool ? map['showCustomNote'] as bool : false,
      watermarkPosition: WatermarkPosition.values.firstWhere(
        (e) => e.name == map['watermarkPosition'],
        orElse: () => WatermarkPosition.bottomLeft,
      ),
      burnedIn: map['burnedIn'] is bool ? map['burnedIn'] as bool : false,
      sha256Hash:
          map['sha256Hash'] is String ? map['sha256Hash'] as String : null,
      projectName:
          map['projectName'] is String ? map['projectName'] as String : '',
      inspectorName:
          map['inspectorName'] is String ? map['inspectorName'] as String : '',
      zoomLevel: (rawZoom != null && rawZoom > 0) ? rawZoom : 1.0,
      aspectRatio:
          map['aspectRatio'] is String ? map['aspectRatio'] as String : '4:3',
      watermarkStyle:
          rawStyle is num ? rawStyle.toInt().clamp(0, 4) : 0,
      coordinateFormat: map['coordinateFormat'] is String
          ? map['coordinateFormat'] as String
          : 'dec',
      satelliteSummary: map['satelliteSummary'] is String
          ? map['satelliteSummary'] as String
          : null,
      originalPath:
          map['originalPath'] is String ? map['originalPath'] as String : null,
    );
  }

  String toJson() => jsonEncode(toMap());

  factory MediaMetadata.fromJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is Map<String, dynamic>) {
      return MediaMetadata.fromMap(decoded);
    }
    throw const FormatException('Invalid MediaMetadata JSON');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaMetadata &&
          runtimeType == other.runtimeType &&
          timestamp == other.timestamp &&
          latitude == other.latitude &&
          longitude == other.longitude &&
          altitude == other.altitude &&
          accuracy == other.accuracy &&
          heading == other.heading &&
          address == other.address &&
          appName == other.appName &&
          showAppName == other.showAppName &&
          customNote == other.customNote &&
          showCustomNote == other.showCustomNote &&
          watermarkPosition == other.watermarkPosition &&
          burnedIn == other.burnedIn &&
          sha256Hash == other.sha256Hash &&
          projectName == other.projectName &&
          inspectorName == other.inspectorName &&
          zoomLevel == other.zoomLevel &&
          aspectRatio == other.aspectRatio &&
          watermarkStyle == other.watermarkStyle &&
          coordinateFormat == other.coordinateFormat &&
          satelliteSummary == other.satelliteSummary &&
          originalPath == other.originalPath;

  @override
  int get hashCode => Object.hashAll([
        timestamp,
        latitude,
        longitude,
        altitude,
        accuracy,
        heading,
        address,
        appName,
        showAppName,
        customNote,
        showCustomNote,
        watermarkPosition,
        burnedIn,
        sha256Hash,
        projectName,
        inspectorName,
        zoomLevel,
        aspectRatio,
        watermarkStyle,
        coordinateFormat,
        satelliteSummary,
        originalPath,
      ]);
}

/// Backward-compatible alias for legacy video metadata references.
typedef VideoMetadata = MediaMetadata;

/// Pure-Dart FIPS 180-4 SHA-256 engine (zero external packages).
class _Sha256Engine {
  static final Uint32List _initHash = _buildInitHash();
  static final Uint32List _roundK = _buildRoundConstants();

  static List<int> _firstPrimes(int count) {
    final primes = <int>[];
    int candidate = 2;
    while (primes.length < count) {
      bool isPrime = true;
      for (int p = 2; p * p <= candidate; p++) {
        if (candidate % p == 0) {
          isPrime = false;
          break;
        }
      }
      if (isPrime) primes.add(candidate);
      candidate++;
    }
    return primes;
  }

  static Uint32List _buildInitHash() {
    final primes = _firstPrimes(8);
    final out = Uint32List(8);
    for (int i = 0; i < 8; i++) {
      final root = math.sqrt(primes[i]);
      final frac = root - root.floorToDouble();
      out[i] = (frac * 4294967296.0).floor() & 0xFFFFFFFF;
    }
    return out;
  }

  static Uint32List _buildRoundConstants() {
    final primes = _firstPrimes(64);
    final out = Uint32List(64);
    for (int i = 0; i < 64; i++) {
      final cbrt = math.pow(primes[i], 1.0 / 3.0).toDouble();
      final frac = cbrt - cbrt.floorToDouble();
      out[i] = (frac * 4294967296.0).floor() & 0xFFFFFFFF;
    }
    return out;
  }

  static int _rotr32(int value, int shift) {
    return ((value >>> shift) | ((value << (32 - shift)) & 0xFFFFFFFF)) &
        0xFFFFFFFF;
  }

  static String digestHex(Uint8List input) {
    final len = input.length;
    final totalBlocks = ((len + 9 + 63) ~/ 64);
    final padded = Uint8List(totalBlocks * 64);
    padded.setRange(0, len, input);
    padded[len] = 0x80;

    // 64-bit big-endian bit length (safe on both 64-bit Dart VM and JS/Web)
    final high32 = (len ~/ 0x20000000) & 0xFFFFFFFF;
    final low32 = ((len & 0x1FFFFFFF) << 3) & 0xFFFFFFFF;
    final tail = padded.length - 8;
    padded[tail] = (high32 >>> 24) & 0xFF;
    padded[tail + 1] = (high32 >>> 16) & 0xFF;
    padded[tail + 2] = (high32 >>> 8) & 0xFF;
    padded[tail + 3] = high32 & 0xFF;
    padded[tail + 4] = (low32 >>> 24) & 0xFF;
    padded[tail + 5] = (low32 >>> 16) & 0xFF;
    padded[tail + 6] = (low32 >>> 8) & 0xFF;
    padded[tail + 7] = low32 & 0xFF;

    int h0 = _initHash[0];
    int h1 = _initHash[1];
    int h2 = _initHash[2];
    int h3 = _initHash[3];
    int h4 = _initHash[4];
    int h5 = _initHash[5];
    int h6 = _initHash[6];
    int h7 = _initHash[7];

    final w = Uint32List(64);
    final k = _roundK;

    for (int offset = 0; offset < padded.length; offset += 64) {
      for (int i = 0; i < 16; i++) {
        final j = offset + i * 4;
        w[i] = ((padded[j] << 24) |
                (padded[j + 1] << 16) |
                (padded[j + 2] << 8) |
                padded[j + 3]) &
            0xFFFFFFFF;
      }
      for (int i = 16; i < 64; i++) {
        final v15 = w[i - 15];
        final v2 = w[i - 2];
        final s0 = _rotr32(v15, 7) ^ _rotr32(v15, 18) ^ (v15 >>> 3);
        final s1 = _rotr32(v2, 17) ^ _rotr32(v2, 19) ^ (v2 >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
      }

      int a = h0;
      int b = h1;
      int c = h2;
      int d = h3;
      int e = h4;
      int f = h5;
      int g = h6;
      int h = h7;

      for (int i = 0; i < 64; i++) {
        final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
        final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
        final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xFFFFFFFF;
        final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xFFFFFFFF;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xFFFFFFFF;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xFFFFFFFF;
      }

      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
      h5 = (h5 + f) & 0xFFFFFFFF;
      h6 = (h6 + g) & 0xFFFFFFFF;
      h7 = (h7 + h) & 0xFFFFFFFF;
    }

    final words = [h0, h1, h2, h3, h4, h5, h6, h7];
    final buf = StringBuffer();
    for (final word in words) {
      buf.write(word.toRadixString(16).padLeft(8, '0').toUpperCase());
    }
    return buf.toString();
  }
}

String _computeSha256Isolate(Uint8List bytes) => _Sha256Engine.digestHex(bytes);

enum _PhotoTransformOp { rotate90, flipHorizontal }

class _PhotoTransformRequest {
  final Uint8List bytes;
  final bool isPng;
  final _PhotoTransformOp op;
  const _PhotoTransformRequest(
    this.bytes, {
    required this.isPng,
    required this.op,
  });
}

Uint8List? _transformPhotoIsolate(_PhotoTransformRequest req) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) return null;
  final baked = img.bakeOrientation(decoded);
  final transformed = switch (req.op) {
    _PhotoTransformOp.rotate90 => img.copyRotate(baked, angle: 90),
    _PhotoTransformOp.flipHorizontal => img.flipHorizontal(baked),
  };
  if (req.isPng) {
    return Uint8List.fromList(img.encodePng(transformed));
  }
  return Uint8List.fromList(img.encodeJpg(transformed, quality: 92));
}

/// Service responsible for local device storage, cryptographic SHA-256 seals,
/// sidecar metadata, and photo gallery synchronization. 100% offline.
class StorageService {
  static final StorageService instance = StorageService._();
  StorageService._();

  factory StorageService() => instance;

  static const String albumName = 'Fulook';
  static const int _fullHashMaxBytes = 30 * 1024 * 1024;
  static const int _chunkHashBytes = 2 * 1024 * 1024;
  static const int _maxMetaMemoryCacheEntries = 300;

  // 0ms in-memory index & metadata cache
  List<File>? _cachedPhotos;
  StorageStats? _cachedStats;
  final Map<String, MediaMetadata> _metaMemoryCache = <String, MediaMetadata>{};

  static String _cacheKey(String path) => path.replaceAll('\\', '/');

  /// Synchronous 0ms access to warm gallery photo/video list (`null` if cold).
  List<File>? get peekCachedPhotos =>
      _cachedPhotos == null ? null : List<File>.of(_cachedPhotos!);

  /// Synchronous 0ms access to warm local storage stats (`null` if cold).
  StorageStats? get peekCachedStats => _cachedStats;

  /// Synchronous 0ms access to cached [MediaMetadata] for [path] (`null` if absent).
  MediaMetadata? peekCachedMetadata(String path) =>
      _metaMemoryCache[_cacheKey(path)];

  void _putMetaCache(String path, MediaMetadata metadata) {
    final key = _cacheKey(path);
    _metaMemoryCache.remove(key);
    _metaMemoryCache[key] = metadata;
    while (_metaMemoryCache.length > _maxMetaMemoryCacheEntries) {
      _metaMemoryCache.remove(_metaMemoryCache.keys.first);
    }
  }

  void _removeMetaCache(String path) {
    _metaMemoryCache.remove(_cacheKey(path));
  }

  void _prependCachedPhoto(File file) {
    final cached = _cachedPhotos;
    if (cached == null) return;
    final key = _cacheKey(file.path);
    cached.removeWhere((f) => _cacheKey(f.path) == key);
    cached.insert(0, file);
  }

  void _removeCachedPhoto(String path) {
    final cached = _cachedPhotos;
    if (cached == null) return;
    final key = _cacheKey(path);
    cached.removeWhere((f) => _cacheKey(f.path) == key);
  }

  void _adjustCachedStats({
    int deltaBytes = 0,
    int deltaPhotos = 0,
    int deltaVideos = 0,
  }) {
    final current = _cachedStats;
    if (current == null) return;
    _cachedStats = StorageStats(
      totalBytes: math.max(0, current.totalBytes + deltaBytes),
      photoCount: math.max(0, current.photoCount + deltaPhotos),
      videoCount: math.max(0, current.videoCount + deltaVideos),
    );
  }

  /// Clear in-memory photo, stats, and metadata caches for isolated unit tests.
  @visibleForTesting
  void clearMemoryCacheForTest() {
    _cachedPhotos = null;
    _cachedStats = null;
    _metaMemoryCache.clear();
  }

  /// Sidecar metadata path for a given media file path.
  static String metadataPathFor(String mediaPath) => '$mediaPath.meta.json';

  /// Compute real FIPS 180-4 64-character uppercase hex SHA-256 digest.
  static String computeSha256Hex(Uint8List bytes) =>
      _Sha256Engine.digestHex(bytes);

  /// Compact watermark display form: `SHA256:XXXXXXXX...YYYY`.
  static String shortSha256(String fullHex) {
    final clean = fullHex.trim().toUpperCase();
    if (clean.length >= 12) {
      return 'SHA256:${clean.substring(0, 8)}...${clean.substring(clean.length - 4)}';
    }
    return 'SHA256:$clean';
  }

  /// Deterministically hash a local media file. Files <= 30 MB are hashed in
  /// full (offloaded to a background isolate via `compute` above 256 KB to keep
  /// the UI isolate jank-free); larger videos hash first 2 MB + last 2 MB +
  /// exact byte length consistently between capture and [verifyMediaIntegrity].
  static Future<String> computeFileSha256Hex(File file) async {
    if (kIsWeb) {
      throw UnsupportedError('computeFileSha256Hex requires a local File.');
    }
    final fileLength = await file.length();
    if (fileLength <= _fullHashMaxBytes) {
      final bytes = await file.readAsBytes();
      if (bytes.length > 256 * 1024 && !kIsWeb) {
        return compute(_computeSha256Isolate, bytes);
      }
      return computeSha256Hex(bytes);
    }

    final raf = await file.open(mode: FileMode.read);
    try {
      final head = await raf.read(_chunkHashBytes);
      await raf.setPosition(fileLength - _chunkHashBytes);
      final tail = await raf.read(_chunkHashBytes);
      final combined = BytesBuilder(copy: false)
        ..add(head)
        ..add(tail)
        ..add(utf8.encode(':$fileLength'));
      final payload = combined.takeBytes();
      if (!kIsWeb) {
        return await compute(_computeSha256Isolate, payload);
      }
      return computeSha256Hex(payload);
    } finally {
      await raf.close();
    }
  }

  /// Get the dedicated local directory where Fulook photos and videos are stored.
  Future<Directory> get _photosDirectory async {
    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory('${appDir.path}/Fulook');
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }
    return photosDir;
  }

  /// Subdirectory for unwatermarked original backups (`Fulook/Originals`).
  Future<Directory> get _originalsDirectory async {
    final base = await _photosDirectory;
    final dir = Directory('${base.path}/Originals');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Subdirectory for exported offline PDF field reports (`Fulook/Reports`).
  Future<Directory> getReportsDirectory() async {
    if (kIsWeb) {
      throw UnsupportedError('Local reports directory is unavailable on Web.');
    }
    final base = await _photosDirectory;
    final dir = Directory('${base.path}/Reports');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Atomically persist [metadata] to `<metaFile.path>` via a temporary sibling
  /// file + rename so an interrupted write never corrupts an existing seal.
  Future<void> _writeMetadataAtomically(
    File metaFile,
    MediaMetadata metadata,
  ) async {
    final tmpFile = File('${metaFile.path}.tmp');
    try {
      await tmpFile.writeAsString(metadata.toJson(), flush: true);
      await tmpFile.rename(metaFile.path);
    } catch (e) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  /// Build a unique file path inside [dir] without colliding if two captures
  /// finish within the same millisecond.
  Future<String> _uniquePath(Directory dir, String prefix, String ext) async {
    final now = DateTime.now();
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(now);
    final millis = now.millisecond.toString().padLeft(3, '0');
    var candidate = '${dir.path}/${prefix}_${timestamp}_$millis.$ext';
    var counter = 1;
    while (await File(candidate).exists()) {
      candidate = '${dir.path}/${prefix}_${timestamp}_${millis}_$counter.$ext';
      counter++;
    }
    return candidate;
  }

  /// Inspect the first 4 bytes to verify actual image encoding (PNG vs JPEG),
  /// falling back to the file extension.
  Future<String> _detectImageExtension(File imageFile) async {
    try {
      final raf = await imageFile.open(mode: FileMode.read);
      try {
        final header = await raf.read(4);
        if (header.length >= 4 &&
            header[0] == 0x89 &&
            header[1] == 0x50 &&
            header[2] == 0x4E &&
            header[3] == 0x47) {
          return 'png';
        }
        if (header.length >= 2 && header[0] == 0xFF && header[1] == 0xD8) {
          return 'jpg';
        }
      } finally {
        await raf.close();
      }
    } catch (_) {}
    return imageFile.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
  }

  /// Save stamped photo file to local app storage with minimal I/O, compute
  /// SHA-256 off-thread, optionally archive [originalRawFile], write sidecar
  /// `.meta.json`, and sync to device album non-blocking.
  Future<File> savePhoto(
    File imageFile, {
    MediaMetadata? metadata,
    File? originalRawFile,
  }) async {
    if (kIsWeb) return imageFile;
    final dir = await _photosDirectory;
    final fileLen = await imageFile.length();

    Future<String?> archiveOriginal() async {
      String? savedOriginalPath = metadata?.originalPath;
      if (originalRawFile == null) return savedOriginalPath;
      try {
        if (await originalRawFile.exists()) {
          final origDir = await _originalsDirectory;
          final origExt = await _detectImageExtension(originalRawFile);
          final origDest = await _uniquePath(origDir, 'ORIG', origExt);
          final copiedOrig = await originalRawFile.copy(origDest);
          return copiedOrig.path;
        }
      } catch (e) {
        debugPrint('StorageService: original raw archive warning: $e');
      }
      return savedOriginalPath;
    }

    final File savedFile;
    final String sha256;
    final String? savedOriginalPath;

    if (fileLen <= _fullHashMaxBytes) {
      // Single read in memory -> detect header + write + isolate hash + archive concurrently
      final bytes = await imageFile.readAsBytes();
      final ext = (bytes.length >= 4 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4E &&
              bytes[3] == 0x47)
          ? 'png'
          : (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8)
              ? 'jpg'
              : (imageFile.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg');
      final destinationPath = await _uniquePath(dir, 'FUL', ext);
      savedFile = File(destinationPath);

      final writeFuture = savedFile.writeAsBytes(bytes, flush: false);
      final hashFuture = bytes.length > 256 * 1024
          ? compute(_computeSha256Isolate, bytes)
          : Future.value(computeSha256Hex(bytes));
      final origFuture = archiveOriginal();

      final results = await Future.wait([writeFuture, hashFuture, origFuture]);
      sha256 = results[1] as String;
      savedOriginalPath = results[2] as String?;
    } else {
      final ext = await _detectImageExtension(imageFile);
      final destinationPath = await _uniquePath(dir, 'FUL', ext);
      savedFile = await imageFile.copy(destinationPath);
      final results = await Future.wait([
        computeFileSha256Hex(savedFile),
        archiveOriginal(),
      ]);
      sha256 = results[0] as String;
      savedOriginalPath = results[1];
    }

    try {
      final baseMeta = metadata ?? MediaMetadata(timestamp: DateTime.now());
      final finalMeta = baseMeta.copyWith(
        sha256Hash: sha256,
        originalPath: savedOriginalPath,
      );
      await _writeMetadataAtomically(
        File(metadataPathFor(savedFile.path)),
        finalMeta,
      );
      _putMetaCache(savedFile.path, finalMeta);
    } catch (e) {
      debugPrint('StorageService: Failed to write photo metadata sidecar: $e');
    }

    _prependCachedPhoto(savedFile);
    if (_cachedStats != null) {
      int addedBytes = fileLen;
      try {
        addedBytes = await savedFile.length();
      } catch (_) {}
      if (savedOriginalPath != null) {
        try {
          addedBytes += await File(savedOriginalPath).length();
        } catch (_) {}
      }
      _adjustCachedStats(deltaBytes: addedBytes, deltaPhotos: 1);
    }

    // Non-blocking native device album sync
    try {
      unawaited(
        Gal.putImage(savedFile.path, album: albumName).catchError((Object e) {
          debugPrint(
            'StorageService: Gal.putImage warning (offline save persisted): $e',
          );
        }),
      );
    } catch (e) {
      debugPrint('StorageService: Gal.putImage sync warning: $e');
    }

    return savedFile;
  }

  /// Save recorded video file to app directory, compute SHA-256 digest,
  /// persist sidecar `<savedPath>.meta.json`, and sync to device album non-blocking.
  Future<File> saveVideo(File videoFile, {MediaMetadata? metadata}) async {
    if (kIsWeb) return videoFile;
    final dir = await _photosDirectory;
    final destinationPath = await _uniquePath(dir, 'VID', 'mp4');
    final savedFile = await videoFile.copy(destinationPath);

    try {
      final sha256 = await computeFileSha256Hex(savedFile);
      final baseMeta = metadata ?? MediaMetadata(timestamp: DateTime.now());
      final finalMeta = baseMeta.copyWith(sha256Hash: sha256);
      await _writeMetadataAtomically(
        File(metadataPathFor(savedFile.path)),
        finalMeta,
      );
      _putMetaCache(savedFile.path, finalMeta);
    } catch (e) {
      debugPrint('StorageService: Failed to write video metadata sidecar: $e');
    }

    _prependCachedPhoto(savedFile);
    if (_cachedStats != null) {
      int addedBytes = 0;
      try {
        addedBytes = await savedFile.length();
      } catch (_) {}
      _adjustCachedStats(deltaBytes: addedBytes, deltaVideos: 1);
    }

    // Non-blocking native device album sync
    try {
      unawaited(
        Gal.putVideo(savedFile.path, album: albumName).catchError((Object e) {
          debugPrint(
            'StorageService: Gal.putVideo warning (offline save persisted): $e',
          );
        }),
      );
    } catch (e) {
      debugPrint('StorageService: Gal.putVideo sync warning: $e');
    }

    return savedFile;
  }

  /// Load sidecar [MediaMetadata] from `<file.path>.meta.json` if present.
  Future<MediaMetadata?> loadMediaMetadata(File file) async {
    if (kIsWeb) return null;
    try {
      final metaFile = File(metadataPathFor(file.path));
      if (!await metaFile.exists()) {
        _removeMetaCache(file.path);
        return null;
      }
      final raw = await metaFile.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final parsed = MediaMetadata.fromMap(decoded);
        _putMetaCache(file.path, parsed);
        return parsed;
      }
      return null;
    } catch (e) {
      debugPrint('StorageService loadMediaMetadata error: $e');
      return null;
    }
  }

  /// Backward-compatible alias for [loadMediaMetadata].
  Future<MediaMetadata?> loadVideoMetadata(File videoFile) =>
      loadMediaMetadata(videoFile);

  /// Re-read [file] bytes, compute real SHA-256, and compare against the stored
  /// digest in `<file.path>.meta.json`.
  Future<MediaIntegrityResult> verifyMediaIntegrity(File file) async {
    if (kIsWeb) {
      return const MediaIntegrityResult(state: IntegrityState.unverified);
    }
    try {
      if (!await file.exists()) {
        return const MediaIntegrityResult(state: IntegrityState.unverified);
      }
      final meta = await loadMediaMetadata(file);
      final stored = meta?.sha256Hash?.trim().toUpperCase();
      final computed = await computeFileSha256Hex(file);
      if (stored == null || stored.isEmpty) {
        return MediaIntegrityResult(
          state: IntegrityState.unverified,
          storedHash: null,
          computedHash: computed,
        );
      }
      final matches = stored == computed;
      return MediaIntegrityResult(
        state: matches ? IntegrityState.verified : IntegrityState.tampered,
        storedHash: stored,
        computedHash: computed,
      );
    } catch (e) {
      debugPrint('StorageService verifyMediaIntegrity error: $e');
      return const MediaIntegrityResult(state: IntegrityState.unverified);
    }
  }

  /// Update ONLY the editable fieldwork note in `<file.path>.meta.json`.
  /// Timestamp, GPS coordinates, address, and SHA-256 remain 100% locked.
  Future<MediaMetadata?> updateMediaNote(File file, String newNote) async {
    if (kIsWeb) return null;
    try {
      if (!await file.exists()) return null;
      final existing = await loadMediaMetadata(file);
      final trimmed = newNote.trim();
      final MediaMetadata updated;
      if (existing != null) {
        updated = existing.copyWith(
          customNote: trimmed,
          showCustomNote: trimmed.isNotEmpty,
        );
      } else {
        DateTime ts;
        try {
          ts = await file.lastModified();
        } catch (_) {
          ts = DateTime.now();
        }
        updated = MediaMetadata(
          timestamp: ts,
          customNote: trimmed,
          showCustomNote: trimmed.isNotEmpty,
        );
      }
      final metaFile = File(metadataPathFor(file.path));
      await _writeMetadataAtomically(metaFile, updated);
      _putMetaCache(file.path, updated);
      return updated;
    } catch (e) {
      debugPrint('StorageService updateMediaNote error: $e');
      return null;
    }
  }

  /// Atomically persist an updated [MediaMetadata] sidecar and update the
  /// in-memory metadata cache.
  Future<bool> savePhotoMetadataUpdate(File file, MediaMetadata updated) async {
    if (kIsWeb) return false;
    try {
      if (!await file.exists()) return false;
      final metaFile = File(metadataPathFor(file.path));
      await _writeMetadataAtomically(metaFile, updated);
      _putMetaCache(file.path, updated);
      return true;
    } catch (e) {
      debugPrint('StorageService savePhotoMetadataUpdate error: $e');
      return false;
    }
  }

  /// Calculate real local storage usage across Fulook offline storage.
  Future<StorageStats> getLocalStorageStats() async {
    if (kIsWeb) {
      return const StorageStats(totalBytes: 0, photoCount: 0, videoCount: 0);
    }
    try {
      final dir = await _photosDirectory;
      if (!await dir.exists()) {
        return const StorageStats(totalBytes: 0, photoCount: 0, videoCount: 0);
      }

      int totalBytes = 0;
      int photoCount = 0;
      int videoCount = 0;
      final rootNormalized = dir.path.replaceAll('\\', '/');

      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        int fileLen = 0;
        try {
          fileLen = await entity.length();
          totalBytes += fileLen;
        } catch (_) {}

        // Count non-empty user-visible photos & videos in top-level Fulook/ directory only
        final parentNorm = entity.parent.path.replaceAll('\\', '/');
        if (parentNorm == rootNormalized && fileLen > 0) {
          final lower = entity.path.toLowerCase();
          final fileName = lower.split(RegExp(r'[/\\]')).last;
          if (fileName.startsWith('.') ||
              lower.endsWith('.tmp') ||
              lower.endsWith('.part') ||
              lower.endsWith('.meta.json') ||
              lower.endsWith('.json') ||
              lower.endsWith('.pdf')) {
            continue;
          }
          if (isVideo(lower)) {
            videoCount++;
          } else if (lower.endsWith('.jpg') ||
              lower.endsWith('.jpeg') ||
              lower.endsWith('.png')) {
            photoCount++;
          }
        }
      }

      final stats = StorageStats(
        totalBytes: totalBytes,
        photoCount: photoCount,
        videoCount: videoCount,
      );
      _cachedStats = stats;
      return stats;
    } catch (e) {
      debugPrint('StorageService getLocalStorageStats error: $e');
      return const StorageStats(totalBytes: 0, photoCount: 0, videoCount: 0);
    }
  }

  /// Helper to check if a file path is a video (.mp4 or .mov).
  static bool isVideo(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') || lower.endsWith('.mov');
  }

  /// Helper to check if a file is a video.
  static bool isVideoFile(File file) => isVideo(file.path);

  /// List all saved photos and videos from top-level local storage, sorted newest first.
  /// Strictly skips `Originals/` & `Reports/` subdirectories and `.meta.json`/`.pdf` files.
  Future<List<File>> getSavedPhotos() async {
    if (kIsWeb) return [];
    try {
      final dir = await _photosDirectory;
      if (!await dir.exists()) return [];

      final entities =
          await dir.list(recursive: false, followLinks: false).toList();
      final candidateFiles = entities.whereType<File>().where((f) {
        final lower = f.path.toLowerCase();
        final fileName = lower.split(RegExp(r'[/\\]')).last;
        if (fileName.startsWith('.') ||
            lower.endsWith('.tmp') ||
            lower.endsWith('.part') ||
            lower.endsWith('.meta.json') ||
            lower.endsWith('.json') ||
            lower.endsWith('.pdf')) {
          return false;
        }
        return lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png') ||
            lower.endsWith('.mp4') ||
            lower.endsWith('.mov');
      }).toList();

      // Pre-fetch length & modified timestamps once per file (excludes 0-byte corrupt files)
      final entries = (await Future.wait(
        candidateFiles.map((f) async {
          try {
            final len = await f.length();
            if (len <= 0) return null;
            final modified = await f.lastModified();
            return (file: f, modified: modified);
          } catch (_) {
            return null;
          }
        }),
      ))
          .whereType<({File file, DateTime modified})>()
          .toList();

      // Sort descending by last modified date (newest first), tie-break by path
      entries.sort((a, b) {
        final cmp = b.modified.compareTo(a.modified);
        if (cmp != 0) return cmp;
        return b.file.path.compareTo(a.file.path);
      });

      final result = entries.map((e) => e.file).toList();
      _cachedPhotos = List<File>.of(result);
      return result;
    } catch (e) {
      debugPrint('StorageService getSavedPhotos error: $e');
      return [];
    }
  }

  /// Get path of the latest captured photo or video for thumbnail preview.
  Future<String?> getLatestPhotoPath() async {
    if (kIsWeb) return null;
    final photos = await getSavedPhotos();
    if (photos.isNotEmpty) {
      return photos.first.path;
    }
    return null;
  }

  Future<void> _writeBytesAtomically(File target, Uint8List bytes) async {
    final tmpFile = File('${target.path}.tmp');
    try {
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(target.path);
    } catch (e) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  Future<String> _hashBytes(File file, Uint8List bytes) async {
    if (bytes.length <= _fullHashMaxBytes) {
      if (bytes.length > 256 * 1024 && !kIsWeb) {
        return compute(_computeSha256Isolate, bytes);
      }
      return computeSha256Hex(bytes);
    }
    return computeFileSha256Hex(file);
  }

  Future<File?> _transformPhoto(File file, _PhotoTransformOp op) async {
    if (kIsWeb) return null;
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;

    final isPng = (bytes.length >= 4 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47) ||
        file.path.toLowerCase().endsWith('.png');

    final outBytes = await compute(
      _transformPhotoIsolate,
      _PhotoTransformRequest(bytes, isPng: isPng, op: op),
    );
    if (outBytes == null || outBytes.isEmpty) return null;

    await _writeBytesAtomically(file, outBytes);
    _adjustCachedStats(deltaBytes: outBytes.length - bytes.length);

    final metaFile = File(metadataPathFor(file.path));
    if (await metaFile.exists()) {
      final existing = await loadMediaMetadata(file);
      if (existing != null) {
        final newHash = await _hashBytes(file, outBytes);
        final updatedMeta = existing.copyWith(sha256Hash: newHash);
        await _writeMetadataAtomically(metaFile, updatedMeta);
        _putMetaCache(file.path, updatedMeta);
      }
    }

    return file;
  }

  /// Rotate a saved photo 90° clockwise off-thread, persist atomically, and
  /// update `.meta.json` `sha256Hash` + memory cache if a sidecar exists.
  Future<File?> rotatePhoto90(File file) async {
    try {
      return await _transformPhoto(file, _PhotoTransformOp.rotate90);
    } catch (e) {
      debugPrint('StorageService rotatePhoto90 error: $e');
      return null;
    }
  }

  /// Mirror-flip a saved photo horizontally off-thread, persist atomically,
  /// and update `.meta.json` `sha256Hash` + memory cache if a sidecar exists.
  Future<File?> flipPhotoHorizontal(File file) async {
    try {
      return await _transformPhoto(file, _PhotoTransformOp.flipHorizontal);
    } catch (e) {
      debugPrint('StorageService flipPhotoHorizontal error: $e');
      return null;
    }
  }

  /// Re-apply or bake watermark onto a saved photo 100% offline using
  /// archived `originalPath` source bytes when available (falling back to
  /// [photoFile] bytes), then update sidecar `burnedIn`, `sha256Hash`, and
  /// the memory cache atomically.
  Future<File?> retroApplyWatermark(
    File photoFile,
    SettingsModel settings,
  ) async {
    if (kIsWeb) return null;
    try {
      if (!await photoFile.exists()) return null;
      final oldLen = await photoFile.length();
      final existing = await loadMediaMetadata(photoFile);

      Uint8List? sourceBytes;
      final origPath = existing?.originalPath;
      if (origPath != null && origPath.isNotEmpty) {
        final origFile = File(origPath);
        if (await origFile.exists()) {
          final raw = await origFile.readAsBytes();
          if (raw.isNotEmpty) {
            sourceBytes = raw;
          }
        }
      }
      sourceBytes ??= await photoFile.readAsBytes();
      if (sourceBytes.isEmpty) return null;

      final DateTime timestamp;
      if (existing != null) {
        timestamp = existing.timestamp;
      } else {
        DateTime fallbackTs;
        try {
          fallbackTs = await photoFile.lastModified();
        } catch (_) {
          fallbackTs = DateTime.now();
        }
        timestamp = fallbackTs;
      }

      Position? pos;
      final lat = existing?.latitude;
      final lng = existing?.longitude;
      if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
        final needsGeoidOffset = kIsWeb ||
            (defaultTargetPlatform != TargetPlatform.iOS &&
                defaultTargetPlatform != TargetPlatform.macOS);
        final rawWgsAlt = existing?.altitude != null
            ? existing!.altitude! +
                (needsGeoidOffset
                    ? LocationService.estimateGeoidUndulation(lat, lng)
                    : 0.0)
            : 0.0;
        pos = Position(
          latitude: lat,
          longitude: lng,
          timestamp: timestamp,
          accuracy: existing?.accuracy ?? 0.0,
          altitude: rawWgsAlt,
          altitudeAccuracy: existing?.altitude != null ? 5.0 : 0.0,
          heading: -1.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        );
      }

      GnssSnapshot? gnss;
      final satSummary = existing?.satelliteSummary?.trim();
      if (satSummary != null && satSummary.contains('/')) {
        final parts = satSummary.split('/');
        if (parts.length == 2) {
          final used = int.tryParse(parts[0].trim());
          final total = int.tryParse(parts[1].trim());
          if (used != null && total != null) {
            gnss = GnssSnapshot(usedCount: used, totalCount: total);
          }
        }
      }

      final shortHash = (settings.showHash &&
              existing?.sha256Hash != null &&
              existing!.sha256Hash!.isNotEmpty)
          ? shortSha256(existing.sha256Hash!)
          : null;

      final stampedBytes = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: sourceBytes,
        settings: settings,
        position: pos,
        address: existing?.address,
        compassHeading: existing?.heading,
        timestamp: timestamp,
        gnss: gnss,
        shortHash: shortHash,
      );
      if (stampedBytes.isEmpty) return null;

      await _writeBytesAtomically(photoFile, stampedBytes);
      _adjustCachedStats(deltaBytes: stampedBytes.length - oldLen);

      final newHash = await _hashBytes(photoFile, stampedBytes);
      final updatedMeta = (existing ?? MediaMetadata(timestamp: timestamp))
          .copyWith(
        burnedIn: settings.showWatermark,
        sha256Hash: newHash,
        watermarkPosition: settings.watermarkPosition,
        watermarkStyle: settings.watermarkStyle,
        coordinateFormat: settings.coordinateFormat.name,
      );
      await _writeMetadataAtomically(
        File(metadataPathFor(photoFile.path)),
        updatedMeta,
      );
      _putMetaCache(photoFile.path, updatedMeta);

      return photoFile;
    } catch (e) {
      debugPrint('StorageService retroApplyWatermark error: $e');
      return null;
    }
  }

  /// Delete a photo or video from local app storage, along with its `.meta.json`
  /// sidecar file if present so no orphan files remain.
  Future<bool> deletePhoto(File photoFile) async {
    if (kIsWeb) return true;
    int removedBytes = 0;
    final wasVideo = isVideoFile(photoFile);
    try {
      if (await photoFile.exists()) {
        removedBytes = await photoFile.length();
      }
    } catch (_) {}

    bool deleted = false;
    try {
      if (await photoFile.exists()) {
        await photoFile.delete();
        deleted = true;
      }
    } catch (e) {
      debugPrint('StorageService deletePhoto error: $e');
    }

    // Always clean up associated sidecar metadata if it exists
    try {
      final metaFile = File(metadataPathFor(photoFile.path));
      if (await metaFile.exists()) {
        try {
          removedBytes += await metaFile.length();
        } catch (_) {}
        await metaFile.delete();
      }
    } catch (e) {
      debugPrint('StorageService deletePhoto sidecar cleanup error: $e');
    }

    _removeCachedPhoto(photoFile.path);
    _removeMetaCache(photoFile.path);
    if (deleted) {
      _adjustCachedStats(
        deltaBytes: -removedBytes,
        deltaPhotos: wasVideo ? 0 : -1,
        deltaVideos: wasVideo ? -1 : 0,
      );
    }

    return deleted;
  }

  /// Delete a photo or video by file path.
  Future<bool> deletePhotoByPath(String path) async {
    return deletePhoto(File(path));
  }
}
