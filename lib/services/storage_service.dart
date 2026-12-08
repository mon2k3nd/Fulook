import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/settings_model.dart';
import 'location_service.dart';
import 'watermark_service.dart';

/// Legacy 3-state integrity enum (kept for backwards compatibility).
enum IntegrityState {
  verified,
  tampered,
  unverified,
}

/// Detailed cryptographic verification status for local media files.
enum IntegrityStatus {
  verified,
  fileTampered,
  metadataTampered,
  unsealed,
  missingFile,
}

/// Detailed cryptographic verification report for a local media file and its
/// tamper-evident sidecar metadata.
@immutable
class MediaIntegrityReport {
  final IntegrityStatus status;
  final String? liveSha256;
  final String? storedSha256;
  final String? originalLiveSha256;
  final String? originalStoredSha256;
  final bool? originalValid;
  final bool? captureSealValid;
  final bool? metadataSealValid;
  final bool? hmacValid;
  final bool? chainValid;
  final DateTime checkedAt;
  final String? detail;

  const MediaIntegrityReport({
    required this.status,
    this.liveSha256,
    this.storedSha256,
    this.originalLiveSha256,
    this.originalStoredSha256,
    this.originalValid,
    this.captureSealValid,
    this.metadataSealValid,
    this.hmacValid,
    this.chainValid,
    required this.checkedAt,
    this.detail,
  });

  IntegrityState get state {
    switch (status) {
      case IntegrityStatus.verified:
        return IntegrityState.verified;
      case IntegrityStatus.fileTampered:
      case IntegrityStatus.metadataTampered:
        return IntegrityState.tampered;
      case IntegrityStatus.unsealed:
      case IntegrityStatus.missingFile:
        return IntegrityState.unverified;
    }
  }

  String? get storedHash => storedSha256;
  String? get computedHash => liveSha256;
  bool get isVerified => status == IntegrityStatus.verified;
  bool get isTampered =>
      status == IntegrityStatus.fileTampered ||
      status == IntegrityStatus.metadataTampered;
  bool get hasFullSeal =>
      captureSealValid == true && metadataSealValid == true;
}

/// Backwards-compatible typedef for callers referencing [MediaIntegrityResult].
typedef MediaIntegrityResult = MediaIntegrityReport;

/// Per-file item inside a [BatchIntegritySummary] audit.
@immutable
class BatchIntegrityItem {
  final File file;
  final MediaMetadata? metadata;
  final MediaIntegrityReport report;

  const BatchIntegrityItem({
    required this.file,
    this.metadata,
    required this.report,
  });
}

/// Summary of a gallery-wide cryptographic SHA-256 & seal audit.
@immutable
class BatchIntegritySummary {
  final int totalChecked;
  final int verifiedCount;
  final int fileTamperedCount;
  final int metadataTamperedCount;
  final int unsealedCount;
  final int missingCount;
  final List<BatchIntegrityItem> items;
  final DateTime checkedAt;
  final String manifestSha256;

  const BatchIntegritySummary({
    required this.totalChecked,
    required this.verifiedCount,
    required this.fileTamperedCount,
    required this.metadataTamperedCount,
    required this.unsealedCount,
    required this.missingCount,
    required this.items,
    required this.checkedAt,
    required this.manifestSha256,
  });

  int get tamperedCount => fileTamperedCount + metadataTamperedCount;
  bool get allVerified =>
      totalChecked > 0 &&
      tamperedCount == 0 &&
      unsealedCount == 0 &&
      missingCount == 0;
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

  // FULOOK fieldwork and integrity metadata fields
  final String? sha256Hash;
  final String? originalSha256;
  final String? captureSealSha256;
  final String? metadataSealSha256;
  final String? deviceHmacSha256;
  final String? hmacProvider;
  final String? prevChainSha256;
  final int? chainIndex;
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
    this.originalSha256,
    this.captureSealSha256,
    this.metadataSealSha256,
    this.deviceHmacSha256,
    this.hmacProvider,
    this.prevChainSha256,
    this.chainIndex,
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
    String? originalSha256,
    String? captureSealSha256,
    String? metadataSealSha256,
    String? deviceHmacSha256,
    String? hmacProvider,
    String? prevChainSha256,
    int? chainIndex,
    String? projectName,
    String? inspectorName,
    double? zoomLevel,
    String? aspectRatio,
    int? watermarkStyle,
    String? coordinateFormat,
    String? satelliteSummary,
    String? originalPath,
    bool clearOriginalPath = false,
    bool clearOriginalSha256 = false,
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
      originalSha256: clearOriginalSha256
          ? null
          : (originalSha256 ?? this.originalSha256),
      captureSealSha256: captureSealSha256 ?? this.captureSealSha256,
      metadataSealSha256: metadataSealSha256 ?? this.metadataSealSha256,
      deviceHmacSha256: deviceHmacSha256 ?? this.deviceHmacSha256,
      hmacProvider: hmacProvider ?? this.hmacProvider,
      prevChainSha256: prevChainSha256 ?? this.prevChainSha256,
      chainIndex: chainIndex ?? this.chainIndex,
      projectName: projectName ?? this.projectName,
      inspectorName: inspectorName ?? this.inspectorName,
      zoomLevel: zoomLevel ?? this.zoomLevel,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      watermarkStyle: (watermarkStyle ?? this.watermarkStyle).clamp(0, 4),
      coordinateFormat: coordinateFormat ?? this.coordinateFormat,
      satelliteSummary: satelliteSummary ?? this.satelliteSummary,
      originalPath:
          clearOriginalPath ? null : (originalPath ?? this.originalPath),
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
      if (originalSha256 != null) 'originalSha256': originalSha256,
      if (captureSealSha256 != null) 'captureSealSha256': captureSealSha256,
      if (metadataSealSha256 != null) 'metadataSealSha256': metadataSealSha256,
      if (deviceHmacSha256 != null) 'deviceHmacSha256': deviceHmacSha256,
      if (hmacProvider != null) 'hmacProvider': hmacProvider,
      if (prevChainSha256 != null) 'prevChainSha256': prevChainSha256,
      if (chainIndex != null) 'chainIndex': chainIndex,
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

    String? readOptStr(String key) {
      final v = map[key];
      if (v is! String) return null;
      final t = v.trim();
      return t.isEmpty ? null : t;
    }

    final rawZoom = readDouble('zoomLevel');
    final rawStyle = map['watermarkStyle'];
    final rawChainIdx = map['chainIndex'];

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
      originalSha256: readOptStr('originalSha256'),
      captureSealSha256: readOptStr('captureSealSha256'),
      metadataSealSha256: readOptStr('metadataSealSha256'),
      deviceHmacSha256: readOptStr('deviceHmacSha256'),
      hmacProvider: readOptStr('hmacProvider'),
      prevChainSha256: readOptStr('prevChainSha256'),
      chainIndex: rawChainIdx is num ? rawChainIdx.toInt() : null,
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

  bool hasSameSeals(MediaMetadata other) =>
      originalSha256 == other.originalSha256 &&
      captureSealSha256 == other.captureSealSha256 &&
      metadataSealSha256 == other.metadataSealSha256 &&
      deviceHmacSha256 == other.deviceHmacSha256 &&
      hmacProvider == other.hmacProvider &&
      prevChainSha256 == other.prevChainSha256 &&
      chainIndex == other.chainIndex;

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

/// Streaming pure-Dart FIPS 180-4 SHA-256 & RFC 2104 HMAC-SHA256 engine
/// (zero external packages, constant memory regardless of file size).
class _Sha256Accumulator {
  static final Uint32List _initHash = _buildInitHash();
  static final Uint32List _roundK = _buildRoundConstants();

  final Uint32List _h = Uint32List.fromList(_initHash);
  final Uint8List _block = Uint8List(64);
  final Uint32List _w = Uint32List(64);
  int _blockOffset = 0;
  int _totalBytes = 0;
  bool _closed = false;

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

  void _compressBlock(List<int> block, int offset) {
    final w = _w;
    final k = _roundK;

    for (int i = 0; i < 16; i++) {
      final j = offset + i * 4;
      w[i] = (((block[j] & 0xFF) << 24) |
              ((block[j + 1] & 0xFF) << 16) |
              ((block[j + 2] & 0xFF) << 8) |
              (block[j + 3] & 0xFF)) &
          0xFFFFFFFF;
    }
    for (int i = 16; i < 64; i++) {
      final v15 = w[i - 15];
      final v2 = w[i - 2];
      final s0 = _rotr32(v15, 7) ^ _rotr32(v15, 18) ^ (v15 >>> 3);
      final s1 = _rotr32(v2, 17) ^ _rotr32(v2, 19) ^ (v2 >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }

    int a = _h[0];
    int b = _h[1];
    int c = _h[2];
    int d = _h[3];
    int e = _h[4];
    int f = _h[5];
    int g = _h[6];
    int h = _h[7];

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

    _h[0] = (_h[0] + a) & 0xFFFFFFFF;
    _h[1] = (_h[1] + b) & 0xFFFFFFFF;
    _h[2] = (_h[2] + c) & 0xFFFFFFFF;
    _h[3] = (_h[3] + d) & 0xFFFFFFFF;
    _h[4] = (_h[4] + e) & 0xFFFFFFFF;
    _h[5] = (_h[5] + f) & 0xFFFFFFFF;
    _h[6] = (_h[6] + g) & 0xFFFFFFFF;
    _h[7] = (_h[7] + h) & 0xFFFFFFFF;
  }

  void add(List<int> chunk, [int start = 0, int? end]) {
    if (_closed) {
      throw StateError('SHA-256 accumulator already finalized.');
    }
    final limit = end ?? chunk.length;
    int pos = start;
    final len = limit - pos;
    if (len <= 0) return;
    _totalBytes += len;

    if (_blockOffset > 0) {
      final needed = 64 - _blockOffset;
      if (len < needed) {
        _block.setRange(_blockOffset, _blockOffset + len, chunk, pos);
        _blockOffset += len;
        return;
      }
      _block.setRange(_blockOffset, 64, chunk, pos);
      _compressBlock(_block, 0);
      pos += needed;
      _blockOffset = 0;
    }

    while (limit - pos >= 64) {
      _compressBlock(chunk, pos);
      pos += 64;
    }

    final remaining = limit - pos;
    if (remaining > 0) {
      _block.setRange(0, remaining, chunk, pos);
      _blockOffset = remaining;
    }
  }

  Uint8List finishBytes() {
    if (!_closed) {
      _closed = true;
      _block[_blockOffset++] = 0x80;
      if (_blockOffset > 56) {
        _block.fillRange(_blockOffset, 64, 0);
        _compressBlock(_block, 0);
        _blockOffset = 0;
      }
      _block.fillRange(_blockOffset, 56, 0);

      // 64-bit big-endian bit length (safe on both 64-bit Dart VM and JS/Web).
      final high32 = (_totalBytes ~/ 0x20000000) & 0xFFFFFFFF;
      final low32 = ((_totalBytes & 0x1FFFFFFF) << 3) & 0xFFFFFFFF;
      _block[56] = (high32 >>> 24) & 0xFF;
      _block[57] = (high32 >>> 16) & 0xFF;
      _block[58] = (high32 >>> 8) & 0xFF;
      _block[59] = high32 & 0xFF;
      _block[60] = (low32 >>> 24) & 0xFF;
      _block[61] = (low32 >>> 16) & 0xFF;
      _block[62] = (low32 >>> 8) & 0xFF;
      _block[63] = low32 & 0xFF;
      _compressBlock(_block, 0);
    }

    final out = Uint8List(32);
    for (int i = 0; i < 8; i++) {
      final word = _h[i];
      out[i * 4] = (word >>> 24) & 0xFF;
      out[i * 4 + 1] = (word >>> 16) & 0xFF;
      out[i * 4 + 2] = (word >>> 8) & 0xFF;
      out[i * 4 + 3] = word & 0xFF;
    }
    return out;
  }

  String finishHex() {
    final digest = finishBytes();
    final buf = StringBuffer();
    for (final byte in digest) {
      buf.write(byte.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return buf.toString();
  }
}

class _Sha256Engine {
  static Uint8List digestBytes(List<int> input) {
    final acc = _Sha256Accumulator()..add(input);
    return acc.finishBytes();
  }

  static String digestHex(List<int> input) {
    final acc = _Sha256Accumulator()..add(input);
    return acc.finishHex();
  }

  static String hmacSha256Hex(List<int> key, List<int> message) {
    final Uint8List k0 = key.length > 64
        ? digestBytes(key)
        : Uint8List.fromList(key);
    final paddedKey = Uint8List(64);
    paddedKey.setRange(0, k0.length, k0);

    final ipad = Uint8List(64);
    final opad = Uint8List(64);
    for (int i = 0; i < 64; i++) {
      ipad[i] = paddedKey[i] ^ 0x36;
      opad[i] = paddedKey[i] ^ 0x5C;
    }

    final inner = _Sha256Accumulator()
      ..add(ipad)
      ..add(message);
    final innerDigest = inner.finishBytes();

    final outer = _Sha256Accumulator()
      ..add(opad)
      ..add(innerDigest);
    return outer.finishHex();
  }
}

String _computeSha256Isolate(Uint8List bytes) => _Sha256Engine.digestHex(bytes);

Future<String> _computeFileSha256Isolate(String filePath) async {
  final acc = _Sha256Accumulator();
  final raf = await File(filePath).open(mode: FileMode.read);
  try {
    const chunkSize = 256 * 1024;
    final buffer = Uint8List(chunkSize);
    while (true) {
      final bytesRead = await raf.readInto(buffer);
      if (bytesRead <= 0) break;
      acc.add(buffer, 0, bytesRead);
    }
  } finally {
    await raf.close();
  }
  return acc.finishHex();
}

enum _PhotoTransformOp {
  rotate90,
  flipHorizontal,
  cropAspectRatio,
  enhanceClarity,
}

class _PhotoTransformRequest {
  final Uint8List bytes;
  final bool isPng;
  final _PhotoTransformOp op;
  final CameraAspectRatio? cropRatio;

  const _PhotoTransformRequest(
    this.bytes, {
    required this.isPng,
    required this.op,
    this.cropRatio,
  });
}

Uint8List? _transformPhotoIsolate(_PhotoTransformRequest req) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) return null;
  final baked = img.bakeOrientation(decoded);
  final img.Image transformed;
  switch (req.op) {
    case _PhotoTransformOp.rotate90:
      transformed = img.copyRotate(baked, angle: 90);
      break;
    case _PhotoTransformOp.flipHorizontal:
      transformed = img.flipHorizontal(baked);
      break;
    case _PhotoTransformOp.cropAspectRatio:
      final ratio = req.cropRatio;
      if (ratio == null || ratio == CameraAspectRatio.ratioFull) {
        transformed = baked;
      } else {
        final w = baked.width;
        final h = baked.height;
        final isLandscape = w >= h;
        final double targetAspect;
        switch (ratio) {
          case CameraAspectRatio.ratio4_3:
            targetAspect = isLandscape ? 4.0 / 3.0 : 3.0 / 4.0;
            break;
          case CameraAspectRatio.ratio16_9:
            targetAspect = isLandscape ? 16.0 / 9.0 : 9.0 / 16.0;
            break;
          case CameraAspectRatio.ratio1_1:
            targetAspect = 1.0;
            break;
          case CameraAspectRatio.ratioFull:
            targetAspect = w / math.max(1, h);
            break;
        }
        final currentAspect = w / math.max(1, h);
        final int cropW;
        final int cropH;
        if (currentAspect > targetAspect) {
          cropH = h;
          cropW = (h * targetAspect).round().clamp(1, w);
        } else {
          cropW = w;
          cropH = (w / targetAspect).round().clamp(1, h);
        }
        final offsetX = ((w - cropW) ~/ 2).clamp(0, w - cropW);
        final offsetY = ((h - cropH) ~/ 2).clamp(0, h - cropH);
        transformed = img.copyCrop(
          baked,
          x: offsetX,
          y: offsetY,
          width: cropW,
          height: cropH,
        );
      }
      break;
    case _PhotoTransformOp.enhanceClarity:
      transformed = img.adjustColor(
        baked,
        contrast: 1.16,
        brightness: 1.04,
        saturation: 1.08,
      );
      break;
  }
  if (req.isPng) {
    return Uint8List.fromList(img.encodePng(transformed));
  }
  return Uint8List.fromList(img.encodeJpg(transformed, quality: 92));
}

class _StitchRequest {
  final Uint8List beforeBytes;
  final Uint8List afterBytes;

  const _StitchRequest(this.beforeBytes, this.afterBytes);
}

Uint8List? _stitchBeforeAfterIsolate(_StitchRequest req) {
  final decodedBefore = img.decodeImage(req.beforeBytes);
  final decodedAfter = img.decodeImage(req.afterBytes);
  if (decodedBefore == null || decodedAfter == null) return null;

  final before = img.bakeOrientation(decodedBefore);
  final after = img.bakeOrientation(decodedAfter);

  const int maxTotalWidth = 1600;
  const int dividerWidth = 8;

  int targetH = math.min(before.height, after.height);
  if (targetH <= 0) return null;

  int wBefore =
      math.max(1, (before.width * (targetH / before.height)).round());
  int wAfter = math.max(1, (after.width * (targetH / after.height)).round());

  if (wBefore + dividerWidth + wAfter > maxTotalWidth) {
    const maxContentWidth = maxTotalWidth - dividerWidth;
    final sumAspect = (before.width / math.max(1, before.height)) +
        (after.width / math.max(1, after.height));
    targetH = math.max(1, (maxContentWidth / sumAspect).floor());
    wBefore = math.max(1, (before.width * (targetH / before.height)).round());
    wAfter = math.max(1, (after.width * (targetH / after.height)).round());
    final overflow = wBefore + dividerWidth + wAfter - maxTotalWidth;
    if (overflow > 0) {
      if (wBefore >= wAfter && wBefore - overflow >= 1) {
        wBefore -= overflow;
      } else if (wAfter - overflow >= 1) {
        wAfter -= overflow;
      }
    }
  }

  final resizedBefore = (before.width == wBefore && before.height == targetH)
      ? before
      : img.copyResize(
          before,
          width: wBefore,
          height: targetH,
          interpolation: img.Interpolation.linear,
        );
  final resizedAfter = (after.width == wAfter && after.height == targetH)
      ? after
      : img.copyResize(
          after,
          width: wAfter,
          height: targetH,
          interpolation: img.Interpolation.linear,
        );

  final canvas = img.Image(
    width: wBefore + dividerWidth + wAfter,
    height: targetH,
  );
  img.fill(canvas, color: img.ColorRgba8(15, 23, 42, 255));
  img.compositeImage(
    canvas,
    resizedBefore,
    dstX: 0,
    dstY: 0,
    blend: img.BlendMode.alpha,
  );
  img.compositeImage(
    canvas,
    resizedAfter,
    dstX: wBefore + dividerWidth,
    dstY: 0,
    blend: img.BlendMode.alpha,
  );

  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}

class _WebMediaEntry {
  final File file;
  Uint8List bytes;
  MediaMetadata metadata;

  _WebMediaEntry({
    required this.file,
    required this.bytes,
    required this.metadata,
  });

  bool get isVideo => StorageService.isVideo(file.path);
}

/// Service responsible for local device storage, cryptographic SHA-256 seals,
/// sidecar metadata, and photo gallery synchronization. 100% offline.
class StorageService {
  static final StorageService instance = StorageService._();
  StorageService._();

  factory StorageService() => instance;

  static const String albumName = 'Fulook';
  static const int _fullHashMaxBytes = 30 * 1024 * 1024;
  static const int _maxMetaMemoryCacheEntries = 300;
  static const int _prewarmMetadataLimit = 30;
  static const MethodChannel _integrityChannel =
      MethodChannel('com.fulook.fulook/integrity');
  static const String _keyDeviceHmacSecret = 'fulook_device_hmac_secret_v1';
  static const String _keyChainLastHash = 'fulook_integrity_chain_last_hash_v1';
  static const String _keyChainLastIndex = 'fulook_integrity_chain_last_index_v1';
  static const String _hmacProviderKeystore = 'android_keystore';
  static const String _hmacProviderApp = 'app_hmac_v1';

  // In-memory index and metadata cache
  List<File>? _cachedPhotos;
  StorageStats? _cachedStats;
  final Map<String, MediaMetadata> _metaMemoryCache = <String, MediaMetadata>{};
  bool _prewarmed = false;
  Future<void>? _prewarmInFlight;
  int _cacheMutationEpoch = 0;
  int _tempFileSeq = 0;
  final Set<String> _reservedPaths = <String>{};
  Uint8List? _cachedHmacKeyBytes;
  String? _chainTipSha256;
  int? _chainTipIndex;
  Future<void> _chainQueue = Future<void>.value();

  // Pure-local in-memory Web store (`web://FUL_...jpg`)
  final List<_WebMediaEntry> _webEntries = <_WebMediaEntry>[];
  final Map<String, _WebMediaEntry> _webEntriesMap = <String, _WebMediaEntry>{};
  int _webSequenceCounter = 0;

  static String _cacheKey(String path) => path.replaceAll('\\', '/');
  static bool _isWebPath(String path) => path.startsWith('web://');
  static bool _useWebStore(String path) => kIsWeb || _isWebPath(path);

  static bool _isPngBytes(Uint8List bytes, {String? path}) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return false;
    }
    return path != null && path.toLowerCase().endsWith('.png');
  }

  /// Synchronous access to warm gallery photo/video list (`null` if cold).
  List<File>? get peekCachedPhotos =>
      _cachedPhotos == null ? null : List<File>.of(_cachedPhotos!);

  /// Synchronous access to warm local storage stats (`null` if cold).
  StorageStats? get peekCachedStats => _cachedStats;

  /// Synchronous access to cached [MediaMetadata] for [path] (`null` if absent).
  MediaMetadata? peekCachedMetadata(String path) =>
      _metaMemoryCache[_cacheKey(path)];

  /// Synchronous access to stored JPEG/PNG bytes for a Web memory photo (`null` if absent).
  Uint8List? peekWebPhotoBytes(String path) =>
      _webEntriesMap[_cacheKey(path)]?.bytes;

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

  /// Clear in-memory photo, stats, metadata, and Web memory store caches for
  /// isolated unit tests.
  @visibleForTesting
  void clearMemoryCacheForTest() {
    _cachedPhotos = null;
    _cachedStats = null;
    _metaMemoryCache.clear();
    _webEntries.clear();
    _webEntriesMap.clear();
    _webSequenceCounter = 0;
    _prewarmed = false;
    _prewarmInFlight = null;
    _cacheMutationEpoch = 0;
    _reservedPaths.clear();
    _cachedHmacKeyBytes = null;
    _chainTipSha256 = null;
    _chainTipIndex = null;
    _chainQueue = Future<void>.value();
  }

  /// Idempotently pre-warm the saved media index, metadata for the first 30
  /// items, and local storage stats so Gallery, Settings, and OfflineHub open
  /// with zero loading spinners even on first visit.
  Future<void> prewarmIndex() async {
    if (_prewarmed && _cachedPhotos != null && _cachedStats != null) {
      return;
    }
    final inFlight = _prewarmInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _runPrewarmIndex();
    _prewarmInFlight = future;
    try {
      await future;
      _prewarmed = true;
    } finally {
      if (identical(_prewarmInFlight, future)) {
        _prewarmInFlight = null;
      }
    }
  }

  Future<void> _runPrewarmIndex() async {
    try {
      final photos = await getSavedPhotos();
      final topItems = photos.take(_prewarmMetadataLimit).toList();
      await Future.wait([
        for (final file in topItems)
          if (peekCachedMetadata(file.path) == null)
            loadMediaMetadata(file).catchError((Object _) => null),
        getLocalStorageStats().catchError(
          (Object _) => const StorageStats(
            totalBytes: 0,
            photoCount: 0,
            videoCount: 0,
          ),
        ),
      ]);
    } catch (e) {
      debugPrint('StorageService prewarmIndex error: $e');
    }
  }

  /// Sidecar metadata path for a given media file path.
  static String metadataPathFor(String mediaPath) => '$mediaPath.meta.json';

  /// Compute real FIPS 180-4 64-character uppercase hex SHA-256 digest.
  static String computeBytesSha256(Uint8List bytes) =>
      _Sha256Engine.digestHex(bytes);

  /// Alias for [computeBytesSha256].
  static String computeSha256Hex(Uint8List bytes) =>
      computeBytesSha256(bytes);

  /// Compute real FIPS 180-4 SHA-256 digest over an arbitrary byte stream.
  static Future<String> computeStreamSha256(Stream<List<int>> stream) async {
    final acc = _Sha256Accumulator();
    await for (final chunk in stream) {
      if (chunk.isNotEmpty) {
        acc.add(chunk);
      }
    }
    return acc.finishHex();
  }

  /// Compute RFC 2104 HMAC-SHA256 64-character uppercase hex digest.
  static String computeHmacSha256Hex(List<int> key, List<int> message) =>
      _Sha256Engine.hmacSha256Hex(key, message);

  /// Standard `sha256sum` line format: `<64-lowercase-hex>  <filename>`.
  static String formatSha256SumLine(String sha256Hex, String filePathOrName) {
    final cleanHex = sha256Hex.trim().toLowerCase();
    final baseName = filePathOrName.split(RegExp(r'[/\\]')).last;
    return '$cleanHex  $baseName';
  }

  /// Compact watermark display form: `SHA256:XXXXXXXX...YYYY`.
  static String shortSha256(String fullHex) {
    final clean = fullHex.trim().toUpperCase();
    if (clean.length >= 12) {
      return 'SHA256:${clean.substring(0, 8)}...${clean.substring(clean.length - 4)}';
    }
    return 'SHA256:$clean';
  }

  /// True streaming FIPS 180-4 SHA-256 of every byte of [file] (safe for large
  /// videos in constant ~256 KB buffer memory, offloaded to an isolate above 256 KB).
  static Future<String> computeFileSha256(File file) async {
    if (kIsWeb) {
      throw UnsupportedError('computeFileSha256 requires a local File.');
    }
    final fileLength = await file.length();
    if (fileLength <= 256 * 1024) {
      final bytes = await file.readAsBytes();
      return computeBytesSha256(bytes);
    }
    return compute(_computeFileSha256Isolate, file.path);
  }

  /// Alias for [computeFileSha256].
  static Future<String> computeFileSha256Hex(File file) =>
      computeFileSha256(file);

  static bool _constantTimeHexEquals(String a, String b) {
    final normA = a.trim().toUpperCase();
    final normB = b.trim().toUpperCase();
    if (normA.length != normB.length || normA.isEmpty) return false;
    int diff = 0;
    for (int i = 0; i < normA.length; i++) {
      diff |= normA.codeUnitAt(i) ^ normB.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String _fmtOptNum(double? v, int decimals) =>
      (v != null && v.isFinite) ? v.toStringAsFixed(decimals) : '';

  /// Canonical immutable capture payload (excludes editable `customNote`).
  static String _canonicalCapturePayload(MediaMetadata meta) {
    return jsonEncode({
      'v': 1,
      'sha256': (meta.sha256Hash ?? '').trim().toUpperCase(),
      'origSha256': (meta.originalSha256 ?? '').trim().toUpperCase(),
      'ts': meta.timestamp.toUtc().toIso8601String(),
      'lat': _fmtOptNum(meta.latitude, 6),
      'lng': _fmtOptNum(meta.longitude, 6),
      'alt': _fmtOptNum(meta.altitude, 2),
      'acc': _fmtOptNum(meta.accuracy, 2),
      'hdg': _fmtOptNum(meta.heading, 2),
      'addr': meta.address ?? '',
      'app': meta.appName,
      'showApp': meta.showAppName,
      'pos': meta.watermarkPosition.name,
      'burned': meta.burnedIn,
      'proj': meta.projectName,
      'insp': meta.inspectorName,
      'zoom': meta.zoomLevel.toStringAsFixed(2),
      'ar': meta.aspectRatio,
      'style': meta.watermarkStyle,
      'coordFmt': meta.coordinateFormat,
      'sat': meta.satelliteSummary ?? '',
      'prevChain': (meta.prevChainSha256 ?? '').trim().toUpperCase(),
      'chainIdx': meta.chainIndex,
    });
  }

  /// Canonical full record payload (binds immutable capture seal + editable note).
  static String _canonicalMetadataPayload(
    MediaMetadata meta,
    String captureSeal,
  ) {
    return jsonEncode({
      'v': 1,
      'captureSeal': captureSeal.trim().toUpperCase(),
      'sha256': (meta.sha256Hash ?? '').trim().toUpperCase(),
      'origSha256': (meta.originalSha256 ?? '').trim().toUpperCase(),
      'note': meta.customNote,
      'showNote': meta.showCustomNote,
    });
  }

  static String _hmacPayloadFor(
    String captureSeal,
    String metadataSeal,
    String? fileSha256,
  ) {
    return '${captureSeal.trim().toUpperCase()}|'
        '${metadataSeal.trim().toUpperCase()}|'
        '${(fileSha256 ?? '').trim().toUpperCase()}';
  }

  Future<Uint8List> _getOrCreateDeviceHmacKey() async {
    final cached = _cachedHmacKeyBytes;
    if (cached != null) return cached;

    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_keyDeviceHmacSecret);
      if (stored != null && stored.length == 64) {
        final decoded = Uint8List.fromList([
          for (int i = 0; i < 64; i += 2)
            int.parse(stored.substring(i, i + 2), radix: 16),
        ]);
        _cachedHmacKeyBytes = decoded;
        return decoded;
      }

      final rng = math.Random.secure();
      final fresh = Uint8List(32);
      for (int i = 0; i < fresh.length; i++) {
        fresh[i] = rng.nextInt(256);
      }
      final hex = fresh
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join();
      await prefs.setString(_keyDeviceHmacSecret, hex);
      _cachedHmacKeyBytes = fresh;
      return fresh;
    } catch (_) {
      final rng = math.Random.secure();
      final ephemeral = Uint8List(32);
      for (int i = 0; i < ephemeral.length; i++) {
        ephemeral[i] = rng.nextInt(256);
      }
      _cachedHmacKeyBytes = ephemeral;
      return ephemeral;
    }
  }

  Future<({String hmacHex, String provider})> _signHmacPayload(
    String payload,
  ) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final nativeHmac = await _integrityChannel
            .invokeMethod<String>('signHmacSha256', {'message': payload})
            .timeout(const Duration(milliseconds: 500));
        if (nativeHmac != null && nativeHmac.trim().length == 64) {
          return (
            hmacHex: nativeHmac.trim().toUpperCase(),
            provider: _hmacProviderKeystore,
          );
        }
      } catch (_) {}
    }
    final key = await _getOrCreateDeviceHmacKey();
    final mac = computeHmacSha256Hex(key, utf8.encode(payload));
    return (hmacHex: mac, provider: _hmacProviderApp);
  }

  Future<bool?> _verifyHmacPayload(
    String payload,
    String? storedHmac,
    String? provider,
  ) async {
    final clean = storedHmac?.trim().toUpperCase();
    if (clean == null || clean.isEmpty) return null;
    if (clean.length != 64) return false;

    if (provider == _hmacProviderKeystore) {
      if (kIsWeb || !Platform.isAndroid) return null;
      try {
        final verified = await _integrityChannel
            .invokeMethod<bool>('verifyHmacSha256', {
          'message': payload,
          'hmacHex': clean,
        }).timeout(const Duration(milliseconds: 500));
        return verified;
      } catch (_) {
        return null;
      }
    }

    final key = await _getOrCreateDeviceHmacKey();
    final expected = computeHmacSha256Hex(key, utf8.encode(payload));
    return _constantTimeHexEquals(expected, clean);
  }

  Future<T> _withChainLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _chainQueue = _chainQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<({String prevHash, int index})> _readChainTip() async {
    if (_chainTipSha256 != null && _chainTipIndex != null) {
      return (prevHash: _chainTipSha256!, index: _chainTipIndex!);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastHash = prefs.getString(_keyChainLastHash) ?? 'GENESIS';
      final lastIdx = prefs.getInt(_keyChainLastIndex) ?? 0;
      _chainTipSha256 = lastHash;
      _chainTipIndex = lastIdx;
      return (prevHash: lastHash, index: lastIdx);
    } catch (_) {
      return (prevHash: 'GENESIS', index: 0);
    }
  }

  Future<void> _advanceChainTip(String sealHash, int nextIndex) async {
    _chainTipSha256 = sealHash;
    _chainTipIndex = nextIndex;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyChainLastHash, sealHash);
      await prefs.setInt(_keyChainLastIndex, nextIndex);
    } catch (_) {}
  }

  /// Seal [meta] at capture time (or after pixel transforms) with chain link,
  /// immutable capture SHA-256 seal, current metadata seal, and device HMAC.
  Future<MediaMetadata> _sealNewCaptureMetadata(MediaMetadata meta) {
    return _withChainLock(() async {
      final tip = await _readChainTip();
      final nextIndex = tip.index + 1;
      final chained = meta.copyWith(
        prevChainSha256: tip.prevHash,
        chainIndex: nextIndex,
      );
      final captureSeal = computeBytesSha256(
        Uint8List.fromList(utf8.encode(_canonicalCapturePayload(chained))),
      );
      final metadataSeal = computeBytesSha256(
        Uint8List.fromList(
          utf8.encode(_canonicalMetadataPayload(chained, captureSeal)),
        ),
      );
      final signed = await _signHmacPayload(
        _hmacPayloadFor(captureSeal, metadataSeal, chained.sha256Hash),
      );
      await _advanceChainTip(metadataSeal, nextIndex);
      return chained.copyWith(
        captureSealSha256: captureSeal,
        metadataSealSha256: metadataSeal,
        deviceHmacSha256: signed.hmacHex,
        hmacProvider: signed.provider,
      );
    });
  }

  /// Re-seal [meta] after an authorized in-app edit to `customNote`, preserving
  /// the original immutable [MediaMetadata.captureSealSha256].
  Future<MediaMetadata> _resealMetadataAfterNoteEdit(
    MediaMetadata meta,
  ) async {
    final existingCaptureSeal = meta.captureSealSha256?.trim().toUpperCase();
    if (existingCaptureSeal == null || existingCaptureSeal.isEmpty) {
      return _sealNewCaptureMetadata(meta);
    }
    final metadataSeal = computeBytesSha256(
      Uint8List.fromList(
        utf8.encode(_canonicalMetadataPayload(meta, existingCaptureSeal)),
      ),
    );
    final signed = await _signHmacPayload(
      _hmacPayloadFor(existingCaptureSeal, metadataSeal, meta.sha256Hash),
    );
    return meta.copyWith(
      metadataSealSha256: metadataSeal,
      deviceHmacSha256: signed.hmacHex,
      hmacProvider: signed.provider,
    );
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
    final seq = ++_tempFileSeq;
    final tmpFile = File('${metaFile.path}.$seq.tmp');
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
    while (true) {
      final key = _cacheKey(candidate);
      if (_reservedPaths.add(key)) {
        if (!await File(candidate).exists()) {
          return candidate;
        }
        _reservedPaths.remove(key);
      }
      candidate = '${dir.path}/${prefix}_${timestamp}_${millis}_$counter.$ext';
      counter++;
    }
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

  String _uniqueWebPath(String ext) {
    final now = DateTime.now();
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(now);
    final millis = now.millisecond.toString().padLeft(3, '0');
    var candidate = 'web://FUL_${timestamp}_$millis.$ext';
    while (_webEntriesMap.containsKey(_cacheKey(candidate))) {
      _webSequenceCounter++;
      candidate = 'web://FUL_${timestamp}_${millis}_$_webSequenceCounter.$ext';
    }
    return candidate;
  }

  StorageStats _computeWebStorageStats() {
    int totalBytes = 0;
    int photoCount = 0;
    int videoCount = 0;
    for (final entry in _webEntries) {
      totalBytes += entry.bytes.length;
      if (entry.isVideo) {
        videoCount++;
      } else {
        photoCount++;
      }
    }
    return StorageStats(
      totalBytes: totalBytes,
      photoCount: photoCount,
      videoCount: videoCount,
    );
  }

  /// Store captured or imported Web photo bytes in the pure-local in-memory
  /// store (`web://FUL_...jpg`), returning a synthetic [File] and updating the
  /// memory list, stats, and metadata cache synchronously.
  Future<File> savePhotoBytesForWeb(
    Uint8List bytes, {
    MediaMetadata? metadata,
  }) async {
    final storedBytes = Uint8List.fromList(bytes);
    final ext = _isPngBytes(storedBytes) ? 'png' : 'jpg';
    final virtualPath = _uniqueWebPath(ext);
    final file = File(virtualPath);
    final sha256 = await _hashBytesInMemory(storedBytes);
    final baseMeta = metadata ?? MediaMetadata(timestamp: DateTime.now());
    final finalMeta = await _sealNewCaptureMetadata(
      baseMeta.copyWith(sha256Hash: sha256),
    );

    final entry = _WebMediaEntry(
      file: file,
      bytes: storedBytes,
      metadata: finalMeta,
    );
    _webEntries.insert(0, entry);
    _webEntriesMap[_cacheKey(virtualPath)] = entry;
    _putMetaCache(virtualPath, finalMeta);
    _cacheMutationEpoch++;

    if (kIsWeb && _cachedPhotos == null) {
      _cachedPhotos = _webEntries.map((e) => e.file).toList();
    } else {
      _prependCachedPhoto(file);
    }

    if (kIsWeb && _cachedStats == null) {
      _cachedStats = _computeWebStorageStats();
    } else {
      _adjustCachedStats(deltaBytes: storedBytes.length, deltaPhotos: 1);
    }

    return file;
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

    Future<({String? path, String? sha256})> archiveOriginal() async {
      String? savedOriginalPath = metadata?.originalPath;
      String? savedOriginalSha256 = metadata?.originalSha256;
      if (originalRawFile == null) {
        if (savedOriginalPath != null &&
            savedOriginalSha256 == null &&
            await File(savedOriginalPath).exists()) {
          try {
            savedOriginalSha256 =
                await computeFileSha256(File(savedOriginalPath));
          } catch (_) {}
        }
        return (path: savedOriginalPath, sha256: savedOriginalSha256);
      }
      String? reservedOrigDest;
      try {
        if (await originalRawFile.exists()) {
          final origDir = await _originalsDirectory;
          final origExt = await _detectImageExtension(originalRawFile);
          final origDest = await _uniquePath(origDir, 'ORIG', origExt);
          reservedOrigDest = origDest;
          final copiedOrig = await originalRawFile.copy(origDest);
          final origHash = await computeFileSha256(copiedOrig);
          return (path: copiedOrig.path, sha256: origHash);
        }
      } catch (e) {
        debugPrint('StorageService: original raw archive warning: $e');
      } finally {
        if (reservedOrigDest != null) {
          _reservedPaths.remove(_cacheKey(reservedOrigDest));
        }
      }
      return (path: savedOriginalPath, sha256: savedOriginalSha256);
    }

    final File savedFile;
    final String sha256;
    final String? savedOriginalPath;
    final String? savedOriginalSha256;

    if (fileLen <= _fullHashMaxBytes) {
      // Single read in memory -> detect header + write + isolate hash + archive concurrently
      final bytes = await imageFile.readAsBytes();
      final ext = _isPngBytes(bytes, path: imageFile.path) ? 'png' : 'jpg';
      final destinationPath = await _uniquePath(dir, 'FUL', ext);
      savedFile = File(destinationPath);

      try {
        final writeFuture = savedFile.writeAsBytes(bytes, flush: false);
        final hashFuture = _hashBytesInMemory(bytes);
        final origFuture = archiveOriginal();

        final results = await Future.wait([writeFuture, hashFuture, origFuture]);
        sha256 = results[1] as String;
        final origRes = results[2] as ({String? path, String? sha256});
        savedOriginalPath = origRes.path;
        savedOriginalSha256 = origRes.sha256;
      } finally {
        _reservedPaths.remove(_cacheKey(destinationPath));
      }
    } else {
      final ext = await _detectImageExtension(imageFile);
      final destinationPath = await _uniquePath(dir, 'FUL', ext);
      try {
        savedFile = await imageFile.copy(destinationPath);
        final results = await Future.wait([
          computeFileSha256(savedFile),
          archiveOriginal(),
        ]);
        sha256 = results[0] as String;
        final origRes = results[1] as ({String? path, String? sha256});
        savedOriginalPath = origRes.path;
        savedOriginalSha256 = origRes.sha256;
      } finally {
        _reservedPaths.remove(_cacheKey(destinationPath));
      }
    }

    await _finalizeAndIndexSavedPhoto(
      savedFile: savedFile,
      sha256: sha256,
      metadata: metadata,
      savedOriginalPath: savedOriginalPath,
      savedOriginalSha256: savedOriginalSha256,
      fallbackBytesLength: fileLen,
      syncToGallery: true,
    );

    return savedFile;
  }

  /// Save scanned document image bytes directly to local app storage with full
  /// SHA-256 digest, optional archived pre-stamp/original backup,
  /// tamper-evident capture/metadata seals, and device HMAC.
  Future<File> saveScannedPhotoBytes(
    Uint8List bytes, {
    MediaMetadata? metadata,
    Uint8List? originalRawBytes,
    File? originalRawFile,
    bool syncToGallery = true,
    @visibleForTesting Directory? targetDirectory,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('Dữ liệu ảnh quét không được rỗng.');
    }
    if (kIsWeb) {
      return savePhotoBytesForWeb(bytes, metadata: metadata);
    }

    final dir = targetDirectory ?? await _photosDirectory;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final ext = _isPngBytes(bytes) ? 'png' : 'jpg';
    final destinationPath = await _uniquePath(dir, 'SCAN', ext);
    final savedFile = File(destinationPath);

    Future<({String? path, String? sha256})> archiveScanOriginal() async {
      String? savedOriginalPath = metadata?.originalPath;
      String? savedOriginalSha256 = metadata?.originalSha256;

      if (originalRawBytes != null && originalRawBytes.isNotEmpty) {
        String? reservedOrigDest;
        try {
          final origDir = targetDirectory != null
              ? Directory('${targetDirectory.path}/Originals')
              : await _originalsDirectory;
          if (!await origDir.exists()) {
            await origDir.create(recursive: true);
          }
          final origExt = _isPngBytes(originalRawBytes) ? 'png' : 'jpg';
          final origDest = await _uniquePath(origDir, 'ORIG', origExt);
          reservedOrigDest = origDest;
          final origFile = File(origDest);
          final origHash = await Future.wait([
            origFile.writeAsBytes(originalRawBytes, flush: false),
            _hashBytesInMemory(originalRawBytes),
          ]);
          return (path: origFile.path, sha256: origHash[1] as String);
        } catch (e) {
          debugPrint('StorageService: scan original bytes archive warning: $e');
        } finally {
          if (reservedOrigDest != null) {
            _reservedPaths.remove(_cacheKey(reservedOrigDest));
          }
        }
      }

      if (originalRawFile != null) {
        String? reservedOrigDest;
        try {
          if (await originalRawFile.exists()) {
            final origDir = targetDirectory != null
                ? Directory('${targetDirectory.path}/Originals')
                : await _originalsDirectory;
            if (!await origDir.exists()) {
              await origDir.create(recursive: true);
            }
            final origExt = await _detectImageExtension(originalRawFile);
            final origDest = await _uniquePath(origDir, 'ORIG', origExt);
            reservedOrigDest = origDest;
            final copiedOrig = await originalRawFile.copy(origDest);
            final origHash = await computeFileSha256(copiedOrig);
            return (path: copiedOrig.path, sha256: origHash);
          }
        } catch (e) {
          debugPrint('StorageService: scan original file archive warning: $e');
        } finally {
          if (reservedOrigDest != null) {
            _reservedPaths.remove(_cacheKey(reservedOrigDest));
          }
        }
      }

      return (path: savedOriginalPath, sha256: savedOriginalSha256);
    }

    final String sha256;
    final String? savedOriginalPath;
    final String? savedOriginalSha256;

    try {
      final results = await Future.wait([
        savedFile.writeAsBytes(bytes, flush: false),
        _hashBytesInMemory(bytes),
        archiveScanOriginal(),
      ]);
      sha256 = results[1] as String;
      final origRes = results[2] as ({String? path, String? sha256});
      savedOriginalPath = origRes.path;
      savedOriginalSha256 = origRes.sha256;
    } finally {
      _reservedPaths.remove(_cacheKey(destinationPath));
    }

    await _finalizeAndIndexSavedPhoto(
      savedFile: savedFile,
      sha256: sha256,
      metadata: metadata,
      savedOriginalPath: savedOriginalPath,
      savedOriginalSha256: savedOriginalSha256,
      fallbackBytesLength: bytes.length,
      syncToGallery: syncToGallery,
    );

    return savedFile;
  }

  Future<void> _finalizeAndIndexSavedPhoto({
    required File savedFile,
    required String sha256,
    required MediaMetadata? metadata,
    required String? savedOriginalPath,
    required String? savedOriginalSha256,
    required int fallbackBytesLength,
    required bool syncToGallery,
  }) async {
    try {
      final baseMeta = metadata ?? MediaMetadata(timestamp: DateTime.now());
      final finalMeta = await _sealNewCaptureMetadata(
        baseMeta.copyWith(
          sha256Hash: sha256,
          originalPath: savedOriginalPath,
          originalSha256: savedOriginalSha256,
        ),
      );
      await _writeMetadataAtomically(
        File(metadataPathFor(savedFile.path)),
        finalMeta,
      );
      _putMetaCache(savedFile.path, finalMeta);
    } catch (e) {
      debugPrint('StorageService: Failed to write photo metadata sidecar: $e');
    }

    _cacheMutationEpoch++;
    _prependCachedPhoto(savedFile);
    if (_cachedStats != null) {
      int addedBytes = fallbackBytesLength;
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

    if (syncToGallery) {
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
    }
  }

  /// Save recorded video file to app directory, compute SHA-256 digest,
  /// persist sidecar `<savedPath>.meta.json`, and sync to device album non-blocking.
  Future<File> saveVideo(File videoFile, {MediaMetadata? metadata}) async {
    if (kIsWeb) return videoFile;
    final dir = await _photosDirectory;
    final destinationPath = await _uniquePath(dir, 'VID', 'mp4');
    final File savedFile;
    try {
      savedFile = await videoFile.copy(destinationPath);
    } finally {
      _reservedPaths.remove(_cacheKey(destinationPath));
    }

    try {
      final sha256 = await computeFileSha256(savedFile);
      final baseMeta = metadata ?? MediaMetadata(timestamp: DateTime.now());
      final finalMeta = await _sealNewCaptureMetadata(
        baseMeta.copyWith(sha256Hash: sha256),
      );
      await _writeMetadataAtomically(
        File(metadataPathFor(savedFile.path)),
        finalMeta,
      );
      _putMetaCache(savedFile.path, finalMeta);
    } catch (e) {
      debugPrint('StorageService: Failed to write video metadata sidecar: $e');
    }

    _cacheMutationEpoch++;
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

  /// Load sidecar [MediaMetadata] from `<file.path>.meta.json` (or Web memory
  /// store) if present.
  Future<MediaMetadata?> loadMediaMetadata(File file) async {
    if (_useWebStore(file.path)) {
      final entry = _webEntriesMap[_cacheKey(file.path)];
      if (entry == null) {
        _removeMetaCache(file.path);
        return null;
      }
      _putMetaCache(file.path, entry.metadata);
      return entry.metadata;
    }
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

  /// Re-read [file] bytes via streaming SHA-256, verify archived original if
  /// tracked, validate immutable capture seal + metadata seal + device HMAC,
  /// and return a detailed [MediaIntegrityReport].
  Future<MediaIntegrityReport> verifyMediaIntegrity(File file) async {
    final checkedAt = DateTime.now();
    if (_useWebStore(file.path)) {
      final entry = _webEntriesMap[_cacheKey(file.path)];
      if (entry == null) {
        return MediaIntegrityReport(
          status: IntegrityStatus.missingFile,
          checkedAt: checkedAt,
          detail: 'Không tìm thấy tệp trong bộ nhớ cục bộ.',
        );
      }
      final liveSha = await _hashBytesInMemory(entry.bytes);
      return _evaluateMetadataAgainstLiveHash(
        meta: entry.metadata,
        liveSha256: liveSha,
        checkedAt: checkedAt,
        checkOriginalFile: false,
      );
    }

    try {
      if (!await file.exists()) {
        return MediaIntegrityReport(
          status: IntegrityStatus.missingFile,
          checkedAt: checkedAt,
          detail: 'Tệp không tồn tại trên thiết bị.',
        );
      }
      final meta = await loadMediaMetadata(file);
      final liveSha = await computeFileSha256(file);
      return await _evaluateMetadataAgainstLiveHash(
        meta: meta,
        liveSha256: liveSha,
        checkedAt: checkedAt,
        checkOriginalFile: true,
      );
    } catch (e) {
      debugPrint('StorageService verifyMediaIntegrity error: $e');
      return MediaIntegrityReport(
        status: IntegrityStatus.unsealed,
        checkedAt: checkedAt,
        detail: 'Lỗi kiểm tra toàn vẹn: $e',
      );
    }
  }

  Future<MediaIntegrityReport> _evaluateMetadataAgainstLiveHash({
    required MediaMetadata? meta,
    required String liveSha256,
    required DateTime checkedAt,
    required bool checkOriginalFile,
  }) async {
    final storedSha = meta?.sha256Hash?.trim().toUpperCase();
    if (meta == null || storedSha == null || storedSha.isEmpty) {
      return MediaIntegrityReport(
        status: IntegrityStatus.unsealed,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        checkedAt: checkedAt,
        detail: 'Tệp chưa có dữ liệu niêm phong SHA-256.',
      );
    }

    if (!_constantTimeHexEquals(storedSha, liveSha256)) {
      return MediaIntegrityReport(
        status: IntegrityStatus.fileTampered,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalStoredSha256: meta.originalSha256,
        checkedAt: checkedAt,
        detail: 'SHA-256 tệp thực tế không khớp dấu vân tay đã lưu.',
      );
    }

    // Verify archived pre-watermark original file when dual-hash is present.
    String? origLiveSha;
    final origStoredSha = meta.originalSha256?.trim().toUpperCase();
    bool? origValid;
    if (checkOriginalFile &&
        origStoredSha != null &&
        origStoredSha.isNotEmpty &&
        meta.originalPath != null &&
        meta.originalPath!.isNotEmpty) {
      final origFile = File(meta.originalPath!);
      if (await origFile.exists()) {
        origLiveSha = await computeFileSha256(origFile);
        origValid = _constantTimeHexEquals(origStoredSha, origLiveSha);
        if (!origValid) {
          return MediaIntegrityReport(
            status: IntegrityStatus.fileTampered,
            liveSha256: liveSha256,
            storedSha256: storedSha,
            originalLiveSha256: origLiveSha,
            originalStoredSha256: origStoredSha,
            originalValid: false,
            checkedAt: checkedAt,
            detail: 'Tệp ảnh gốc lưu trữ đã bị sửa đổi.',
          );
        }
      }
    }

    final storedCaptureSeal = meta.captureSealSha256?.trim().toUpperCase();
    final storedMetaSeal = meta.metadataSealSha256?.trim().toUpperCase();
    final storedHmac = meta.deviceHmacSha256?.trim().toUpperCase();

    // Legacy hash-only sidecar (created before seals existed).
    if (storedCaptureSeal == null &&
        storedMetaSeal == null &&
        storedHmac == null) {
      return MediaIntegrityReport(
        status: IntegrityStatus.verified,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalLiveSha256: origLiveSha,
        originalStoredSha256: origStoredSha,
        originalValid: origValid,
        checkedAt: checkedAt,
        detail: 'Khớp SHA-256 tệp (chế độ chỉ mục cũ).',
      );
    }

    if (storedCaptureSeal == null ||
        storedCaptureSeal.isEmpty ||
        storedMetaSeal == null ||
        storedMetaSeal.isEmpty) {
      return MediaIntegrityReport(
        status: IntegrityStatus.metadataTampered,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalLiveSha256: origLiveSha,
        originalStoredSha256: origStoredSha,
        originalValid: origValid,
        captureSealValid: false,
        metadataSealValid: false,
        checkedAt: checkedAt,
        detail: 'Thiếu trường niêm phong metadata bắt buộc.',
      );
    }

    final expectedCaptureSeal = computeBytesSha256(
      Uint8List.fromList(utf8.encode(_canonicalCapturePayload(meta))),
    );
    final captureOk =
        _constantTimeHexEquals(expectedCaptureSeal, storedCaptureSeal);

    final expectedMetaSeal = computeBytesSha256(
      Uint8List.fromList(
        utf8.encode(_canonicalMetadataPayload(meta, storedCaptureSeal)),
      ),
    );
    final metaOk = _constantTimeHexEquals(expectedMetaSeal, storedMetaSeal);

    bool? hmacOk;
    if (storedHmac != null && storedHmac.isNotEmpty) {
      hmacOk = await _verifyHmacPayload(
        _hmacPayloadFor(storedCaptureSeal, storedMetaSeal, storedSha),
        storedHmac,
        meta.hmacProvider,
      );
    }

    final tamperedMetadata = !captureOk || !metaOk || (hmacOk == false);
    if (tamperedMetadata) {
      return MediaIntegrityReport(
        status: IntegrityStatus.metadataTampered,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalLiveSha256: origLiveSha,
        originalStoredSha256: origStoredSha,
        originalValid: origValid,
        captureSealValid: captureOk,
        metadataSealValid: metaOk,
        hmacValid: hmacOk,
        checkedAt: checkedAt,
        detail: 'Metadata hoặc niêm phong HMAC không khớp.',
      );
    }

    return MediaIntegrityReport(
      status: IntegrityStatus.verified,
      liveSha256: liveSha256,
      storedSha256: storedSha,
      originalLiveSha256: origLiveSha,
      originalStoredSha256: origStoredSha,
      originalValid: origValid,
      captureSealValid: captureOk,
      metadataSealValid: metaOk,
      hmacValid: hmacOk,
      chainValid: meta.prevChainSha256 != null,
      checkedAt: checkedAt,
      detail: 'Toàn vẹn tệp và niêm phong metadata hợp lệ.',
    );
  }

  /// Batch-verify all saved media (or [files]) and compute a manifest SHA-256.
  Future<BatchIntegritySummary> verifyAllMediaIntegrity({
    List<File>? files,
  }) async {
    final targetFiles = files ?? await getSavedPhotos();
    final checkedAt = DateTime.now();
    final results = <BatchIntegrityItem>[];

    int verified = 0;
    int fileTampered = 0;
    int metadataTampered = 0;
    int unsealed = 0;
    int missing = 0;

    for (final file in targetFiles) {
      final report = await verifyMediaIntegrity(file);
      final meta = peekCachedMetadata(file.path) ??
          await loadMediaMetadata(file).catchError((_) => null);
      results.add(
        BatchIntegrityItem(file: file, metadata: meta, report: report),
      );
      switch (report.status) {
        case IntegrityStatus.verified:
          verified++;
          break;
        case IntegrityStatus.fileTampered:
          fileTampered++;
          break;
        case IntegrityStatus.metadataTampered:
          metadataTampered++;
          break;
        case IntegrityStatus.unsealed:
          unsealed++;
          break;
        case IntegrityStatus.missingFile:
          missing++;
          break;
      }
    }

    final manifestEntries = results.map((item) {
      final name = item.file.path.split(RegExp(r'[/\\]')).last;
      return {
        'file': name,
        'status': item.report.status.name,
        'sha256': item.report.liveSha256 ?? item.report.storedSha256 ?? '',
        'captureSeal': item.metadata?.captureSealSha256 ?? '',
      };
    }).toList()
      ..sort((a, b) => (a['file'] as String).compareTo(b['file'] as String));

    final manifestSha256 = computeBytesSha256(
      Uint8List.fromList(utf8.encode(jsonEncode(manifestEntries))),
    );

    return BatchIntegritySummary(
      totalChecked: results.length,
      verifiedCount: verified,
      fileTamperedCount: fileTampered,
      metadataTamperedCount: metadataTampered,
      unsealedCount: unsealed,
      missingCount: missing,
      items: List<BatchIntegrityItem>.unmodifiable(results),
      checkedAt: checkedAt,
      manifestSha256: manifestSha256,
    );
  }

  /// Seal an existing unsealed or legacy media file with full SHA-256 + HMAC
  /// seals without altering pixel bytes.
  Future<MediaMetadata?> sealExistingMedia(File file) async {
    if (_useWebStore(file.path)) {
      final entry = _webEntriesMap[_cacheKey(file.path)];
      if (entry == null) return null;
      final sha = await _hashBytesInMemory(entry.bytes);
      final sealed = await _sealNewCaptureMetadata(
        entry.metadata.copyWith(sha256Hash: sha),
      );
      entry.metadata = sealed;
      _putMetaCache(file.path, sealed);
      return sealed;
    }

    if (!await file.exists()) return null;
    final sha = await computeFileSha256(file);
    final existing = await loadMediaMetadata(file) ??
        MediaMetadata(timestamp: await _resolveFallbackTimestamp(file));
    String? origSha = existing.originalSha256;
    if (origSha == null &&
        existing.originalPath != null &&
        existing.originalPath!.isNotEmpty) {
      final origFile = File(existing.originalPath!);
      if (await origFile.exists()) {
        origSha = await computeFileSha256(origFile);
      }
    }
    final sealed = await _sealNewCaptureMetadata(
      existing.copyWith(sha256Hash: sha, originalSha256: origSha),
    );
    await _writeMetadataAtomically(File(metadataPathFor(file.path)), sealed);
    _putMetaCache(file.path, sealed);
    return sealed;
  }

  /// Build a self-contained verifiable JSON proof certificate for a media item.
  String buildProofCertificateJson(
    File file,
    MediaMetadata? meta,
    MediaIntegrityReport report,
  ) {
    final fileName = file.path.split(RegExp(r'[/\\]')).last;
    final effectiveSha = report.liveSha256 ?? report.storedSha256;
    final payload = <String, dynamic>{
      'schema': 'fulook.integrity.proof.v1',
      'fileName': fileName,
      'status': report.status.name,
      'checkedAt': report.checkedAt.toUtc().toIso8601String(),
      'sha256': effectiveSha,
      'storedSha256': report.storedSha256,
      if (effectiveSha != null && effectiveSha.isNotEmpty)
        'sha256sum': formatSha256SumLine(effectiveSha, fileName),
      'originalSha256': meta?.originalSha256 ?? report.originalStoredSha256,
      'captureSealSha256': meta?.captureSealSha256,
      'metadataSealSha256': meta?.metadataSealSha256,
      'deviceHmacSha256': meta?.deviceHmacSha256,
      'hmacProvider': meta?.hmacProvider,
      'captureSealValid': report.captureSealValid,
      'metadataSealValid': report.metadataSealValid,
      'hmacValid': report.hmacValid,
      'chainIndex': meta?.chainIndex,
      'prevChainSha256': meta?.prevChainSha256,
      'metadata': meta == null
          ? null
          : {
              'timestamp': meta.timestamp.toUtc().toIso8601String(),
              'latitude': meta.latitude,
              'longitude': meta.longitude,
              'altitude': meta.altitude,
              'accuracy': meta.accuracy,
              'heading': meta.heading,
              'address': meta.address,
              'projectName': meta.projectName,
              'inspectorName': meta.inspectorName,
              'customNote': meta.customNote,
            },
    };
    final certHash = computeBytesSha256(
      Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
    payload['certificateSha256'] = certHash;
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Update ONLY the editable fieldwork note in `<file.path>.meta.json` (or Web
  /// memory store). Timestamp, GPS coordinates, address, SHA-256, and
  /// [MediaMetadata.captureSealSha256] remain locked.
  Future<MediaMetadata?> updateMediaNote(File file, String newNote) async {
    final trimmed = newNote.trim();
    if (_useWebStore(file.path)) {
      final entry = _webEntriesMap[_cacheKey(file.path)];
      if (entry == null) return null;
      final edited = entry.metadata.copyWith(
        customNote: trimmed,
        showCustomNote: trimmed.isNotEmpty,
      );
      final updated = await _resealMetadataAfterNoteEdit(edited);
      entry.metadata = updated;
      _putMetaCache(file.path, updated);
      return updated;
    }
    try {
      if (!await file.exists()) return null;
      final existing = await loadMediaMetadata(file);
      final MediaMetadata updated;
      if (existing != null) {
        final edited = existing.copyWith(
          customNote: trimmed,
          showCustomNote: trimmed.isNotEmpty,
        );
        updated = await _resealMetadataAfterNoteEdit(edited);
      } else {
        DateTime ts;
        try {
          ts = await file.lastModified();
        } catch (_) {
          ts = DateTime.now();
        }
        final sha = await computeFileSha256(file);
        updated = await _sealNewCaptureMetadata(
          MediaMetadata(
            timestamp: ts,
            sha256Hash: sha,
            customNote: trimmed,
            showCustomNote: trimmed.isNotEmpty,
          ),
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

  /// Atomically persist an updated [MediaMetadata] sidecar (or Web memory
  /// entry), refreshing metadata seal & HMAC, and update the memory cache.
  Future<bool> savePhotoMetadataUpdate(File file, MediaMetadata updated) async {
    final sealed = await _resealMetadataAfterNoteEdit(updated);
    if (_useWebStore(file.path)) {
      final entry = _webEntriesMap[_cacheKey(file.path)];
      if (entry == null) return false;
      entry.metadata = sealed;
      _putMetaCache(file.path, sealed);
      return true;
    }
    try {
      if (!await file.exists()) return false;
      final metaFile = File(metadataPathFor(file.path));
      await _writeMetadataAtomically(metaFile, sealed);
      _putMetaCache(file.path, sealed);
      return true;
    } catch (e) {
      debugPrint('StorageService savePhotoMetadataUpdate error: $e');
      return false;
    }
  }

  /// Calculate real local storage usage across Fulook offline storage (or Web
  /// in-memory store).
  Future<StorageStats> getLocalStorageStats() async {
    if (kIsWeb) {
      final stats = _computeWebStorageStats();
      _cachedStats = stats;
      return stats;
    }
    try {
      final startEpoch = _cacheMutationEpoch;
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
      if (_cacheMutationEpoch == startEpoch || _cachedStats == null) {
        _cachedStats = stats;
      }
      return _cachedStats!;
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

  /// List all saved photos and videos from top-level local storage (or Web
  /// memory store), sorted newest first. Strictly skips `Originals/` &
  /// `Reports/` subdirectories and `.meta.json`/`.pdf` files.
  Future<List<File>> getSavedPhotos() async {
    if (kIsWeb) {
      final result = _webEntries.map((e) => e.file).toList();
      _cachedPhotos = List<File>.of(result);
      return result;
    }
    try {
      final dir = await _photosDirectory;
      if (!await dir.exists()) return [];

      for (int attempt = 0; attempt < 2; attempt++) {
        final startEpoch = _cacheMutationEpoch;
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
        if (_cacheMutationEpoch == startEpoch) {
          _cachedPhotos = List<File>.of(result);
          return result;
        }
        if (attempt == 1) {
          return _cachedPhotos != null
              ? List<File>.of(_cachedPhotos!)
              : result;
        }
      }
      return const [];
    } catch (e) {
      debugPrint('StorageService getSavedPhotos error: $e');
      return [];
    }
  }

  /// Get path of the latest captured photo or video for thumbnail preview.
  Future<String?> getLatestPhotoPath() async {
    final photos = await getSavedPhotos();
    if (photos.isNotEmpty) {
      return photos.first.path;
    }
    return null;
  }

  Future<void> _writeBytesAtomically(File target, Uint8List bytes) async {
    final seq = ++_tempFileSeq;
    final tmpFile = File('${target.path}.$seq.tmp');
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

  Future<String> _hashBytesInMemory(Uint8List bytes) async {
    if (bytes.length > 256 * 1024 && !kIsWeb) {
      return compute(_computeSha256Isolate, bytes);
    }
    return computeSha256Hex(bytes);
  }

  Future<String> _hashBytes(File file, Uint8List bytes) async {
    if (bytes.length <= _fullHashMaxBytes) {
      return _hashBytesInMemory(bytes);
    }
    return computeFileSha256(file);
  }

  Future<Uint8List?> _readPhotoBytes(File file) async {
    if (_useWebStore(file.path)) {
      return _webEntriesMap[_cacheKey(file.path)]?.bytes;
    }
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  }

  Future<DateTime> _resolveFallbackTimestamp(File file) async {
    if (_useWebStore(file.path)) {
      return _webEntriesMap[_cacheKey(file.path)]?.metadata.timestamp ??
          DateTime.now();
    }
    try {
      return await file.lastModified();
    } catch (_) {
      return DateTime.now();
    }
  }

  Future<File?> _applyPhotoTransform(
    File file,
    _PhotoTransformOp op, {
    CameraAspectRatio? cropRatio,
    bool createSidecarIfMissing = false,
  }) async {
    final isWebEntry = _useWebStore(file.path);
    if (op == _PhotoTransformOp.cropAspectRatio &&
        cropRatio == CameraAspectRatio.ratioFull) {
      if (isWebEntry) {
        return _webEntriesMap.containsKey(_cacheKey(file.path)) ? file : null;
      }
      return await file.exists() ? file : null;
    }

    final bytes = await _readPhotoBytes(file);
    if (bytes == null || bytes.isEmpty) return null;

    final isPng = _isPngBytes(bytes, path: file.path);
    final outBytes = await compute(
      _transformPhotoIsolate,
      _PhotoTransformRequest(
        bytes,
        isPng: isPng,
        op: op,
        cropRatio: cropRatio,
      ),
    );
    if (outBytes == null || outBytes.isEmpty) return null;

    if (isWebEntry) {
      final entry = _webEntriesMap[_cacheKey(file.path)];
      if (entry == null) return null;
      final oldLen = entry.bytes.length;
      entry.bytes = outBytes;
      _adjustCachedStats(deltaBytes: outBytes.length - oldLen);
      final newHash = await _hashBytesInMemory(outBytes);
      final updatedMeta = await _sealNewCaptureMetadata(
        entry.metadata.copyWith(
          sha256Hash: newHash,
          aspectRatio:
              (op == _PhotoTransformOp.cropAspectRatio && cropRatio != null)
                  ? cropRatio.displayName
                  : null,
        ),
      );
      entry.metadata = updatedMeta;
      _putMetaCache(file.path, updatedMeta);
      return file;
    }

    await _writeBytesAtomically(file, outBytes);
    _cacheMutationEpoch++;
    _adjustCachedStats(deltaBytes: outBytes.length - bytes.length);

    final metaFile = File(metadataPathFor(file.path));
    final hasSidecar = await metaFile.exists();
    if (hasSidecar || createSidecarIfMissing) {
      final existing = hasSidecar ? await loadMediaMetadata(file) : null;
      final baseMeta = existing ??
          (createSidecarIfMissing
              ? MediaMetadata(timestamp: await _resolveFallbackTimestamp(file))
              : null);
      if (baseMeta != null) {
        var clearOriginal = false;
        String? updatedOrigHash = baseMeta.originalSha256;
        final origPath = baseMeta.originalPath;
        if (origPath != null && origPath.isNotEmpty) {
          var origSynced = false;
          try {
            final origFile = File(origPath);
            if (await origFile.exists()) {
              final origBytes = await origFile.readAsBytes();
              if (origBytes.isNotEmpty) {
                final origOutBytes = await compute(
                  _transformPhotoIsolate,
                  _PhotoTransformRequest(
                    origBytes,
                    isPng: _isPngBytes(origBytes, path: origPath),
                    op: op,
                    cropRatio: cropRatio,
                  ),
                );
                if (origOutBytes != null && origOutBytes.isNotEmpty) {
                  await _writeBytesAtomically(origFile, origOutBytes);
                  updatedOrigHash = await _hashBytesInMemory(origOutBytes);
                  _adjustCachedStats(
                    deltaBytes: origOutBytes.length - origBytes.length,
                  );
                  origSynced = true;
                }
              }
            }
          } catch (e) {
            debugPrint('StorageService original sync warning: $e');
          }
          if (!origSynced) {
            clearOriginal = true;
          }
        }

        final newHash = await _hashBytes(file, outBytes);
        final updatedMeta = await _sealNewCaptureMetadata(
          baseMeta.copyWith(
            sha256Hash: newHash,
            originalSha256: clearOriginal ? null : updatedOrigHash,
            aspectRatio:
                (op == _PhotoTransformOp.cropAspectRatio && cropRatio != null)
                    ? cropRatio.displayName
                    : null,
            clearOriginalPath: clearOriginal,
            clearOriginalSha256: clearOriginal,
          ),
        );
        await _writeMetadataAtomically(metaFile, updatedMeta);
        _putMetaCache(file.path, updatedMeta);
      }
    }

    return file;
  }

  /// Rotate a saved photo 90° clockwise off-thread, persist atomically, and
  /// update `.meta.json` `sha256Hash` + memory cache (or Web store).
  Future<File?> rotatePhoto90(File file) async {
    try {
      return await _applyPhotoTransform(file, _PhotoTransformOp.rotate90);
    } catch (e) {
      debugPrint('StorageService rotatePhoto90 error: $e');
      return null;
    }
  }

  /// Mirror-flip a saved photo horizontally off-thread, persist atomically,
  /// and update `.meta.json` `sha256Hash` + memory cache (or Web store).
  Future<File?> flipPhotoHorizontal(File file) async {
    try {
      return await _applyPhotoTransform(
        file,
        _PhotoTransformOp.flipHorizontal,
      );
    } catch (e) {
      debugPrint('StorageService flipPhotoHorizontal error: $e');
      return null;
    }
  }

  /// Crop a saved photo centered to [ratio] (`ratio4_3`, `ratio16_9`, `ratio1_1`,
  /// or no-op for `ratioFull`) off-thread, overwrite atomically, and update
  /// `sha256Hash` + `aspectRatio` in `.meta.json` + memory cache (or Web store).
  Future<File?> cropPhotoToAspectRatio(
    File file,
    CameraAspectRatio ratio,
  ) async {
    try {
      return await _applyPhotoTransform(
        file,
        _PhotoTransformOp.cropAspectRatio,
        cropRatio: ratio,
        createSidecarIfMissing: true,
      );
    } catch (e) {
      debugPrint('StorageService cropPhotoToAspectRatio error: $e');
      return null;
    }
  }

  /// Enhance photo clarity off-thread (`contrast: 1.16, brightness: 1.04,
  /// saturation: 1.08`), overwrite atomically, and update `.meta.json` +
  /// memory cache (or Web store).
  Future<File?> enhancePhotoClarity(File file) async {
    try {
      return await _applyPhotoTransform(
        file,
        _PhotoTransformOp.enhanceClarity,
        createSidecarIfMissing: true,
      );
    } catch (e) {
      debugPrint('StorageService enhancePhotoClarity error: $e');
      return null;
    }
  }

  /// Stitch [beforeFile] and [afterFile] side-by-side at uniform height
  /// (`width <= 1600`) with an `8px` dark center divider, encode JPEG, save with
  /// note `'Đối chiếu Trước – Sau'`, and return the new stitched [File].
  Future<File?> stitchBeforeAfterPhotos(
    File beforeFile,
    File afterFile,
  ) async {
    try {
      final results = await Future.wait([
        _readPhotoBytes(beforeFile),
        _readPhotoBytes(afterFile),
        loadMediaMetadata(beforeFile),
        loadMediaMetadata(afterFile),
      ]);
      final beforeBytes = results[0] as Uint8List?;
      final afterBytes = results[1] as Uint8List?;
      if (beforeBytes == null ||
          beforeBytes.isEmpty ||
          afterBytes == null ||
          afterBytes.isEmpty) {
        return null;
      }
      final beforeMeta = results[2] as MediaMetadata?;
      final afterMeta = results[3] as MediaMetadata?;

      final stitchedBytes = await compute(
        _stitchBeforeAfterIsolate,
        _StitchRequest(beforeBytes, afterBytes),
      );
      if (stitchedBytes == null || stitchedBytes.isEmpty) return null;

      String? pickNonEmpty(String? primary, String? fallback) {
        if (primary != null && primary.trim().isNotEmpty) return primary;
        if (fallback != null && fallback.trim().isNotEmpty) return fallback;
        return null;
      }

      final baseMeta = afterMeta ?? beforeMeta;
      final mergedMeta = MediaMetadata(
        timestamp: DateTime.now(),
        latitude: afterMeta?.latitude ?? beforeMeta?.latitude,
        longitude: afterMeta?.longitude ?? beforeMeta?.longitude,
        altitude: afterMeta?.altitude ?? beforeMeta?.altitude,
        accuracy: afterMeta?.accuracy ?? beforeMeta?.accuracy,
        heading: afterMeta?.heading ?? beforeMeta?.heading,
        address: pickNonEmpty(afterMeta?.address, beforeMeta?.address),
        appName: pickNonEmpty(baseMeta?.appName, beforeMeta?.appName) ?? 'FULOOK',
        showAppName: baseMeta?.showAppName ?? true,
        customNote: 'Đối chiếu Trước – Sau',
        showCustomNote: true,
        watermarkPosition:
            baseMeta?.watermarkPosition ?? WatermarkPosition.bottomLeft,
        burnedIn: (beforeMeta?.burnedIn ?? false) ||
            (afterMeta?.burnedIn ?? false),
        projectName:
            pickNonEmpty(afterMeta?.projectName, beforeMeta?.projectName) ?? '',
        inspectorName:
            pickNonEmpty(afterMeta?.inspectorName, beforeMeta?.inspectorName) ??
                '',
        watermarkStyle: baseMeta?.watermarkStyle ?? 0,
        coordinateFormat: baseMeta?.coordinateFormat ?? 'dec',
        satelliteSummary: pickNonEmpty(
          afterMeta?.satelliteSummary,
          beforeMeta?.satelliteSummary,
        ),
      );

      if (kIsWeb ||
          _isWebPath(beforeFile.path) ||
          _isWebPath(afterFile.path)) {
        return await savePhotoBytesForWeb(stitchedBytes, metadata: mergedMeta);
      }

      final dir = await _photosDirectory;
      final tmpFile = File(
        '${dir.path}/.stitch_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      try {
        await tmpFile.writeAsBytes(stitchedBytes, flush: true);
        return await savePhoto(tmpFile, metadata: mergedMeta);
      } finally {
        try {
          if (await tmpFile.exists()) {
            await tmpFile.delete();
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('StorageService stitchBeforeAfterPhotos error: $e');
      return null;
    }
  }

  static String _csvEscape(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  /// Build a UTF-8 CSV location log (`STT,Tep,ThoiGian,ViDo,KinhDo,DiaChi,GhiChu`)
  /// 100% offline with RFC-4180 quote escaping.
  String buildCsvLocationLog(
    List<File> files,
    Map<String, MediaMetadata?> metadataMap,
  ) {
    final lines = <String>[
      'STT,Tep,ThoiGian,ViDo,KinhDo,DiaChi,GhiChu',
    ];
    for (int i = 0; i < files.length; i++) {
      final file = files[i];
      final meta = metadataMap[file.path] ??
          metadataMap[_cacheKey(file.path)] ??
          peekCachedMetadata(file.path);
      final fileName = file.path.split(RegExp(r'[/\\]')).last;
      final timeStr = meta != null
          ? DateFormat('yyyy-MM-dd HH:mm:ss').format(meta.timestamp)
          : '';
      final lat = meta?.latitude;
      final lng = meta?.longitude;
      final latStr = (lat != null && lat.isFinite)
          ? lat.toStringAsFixed(6)
          : '';
      final lngStr = (lng != null && lng.isFinite)
          ? lng.toStringAsFixed(6)
          : '';
      final addrStr = meta?.address ?? '';
      final noteStr = meta?.customNote ?? '';

      lines.add(
        [
          '${i + 1}',
          _csvEscape(fileName),
          _csvEscape(timeStr),
          latStr,
          lngStr,
          _csvEscape(addrStr),
          _csvEscape(noteStr),
        ].join(','),
      );
    }
    return lines.join('\n');
  }

  /// Re-apply or bake watermark onto a saved photo 100% offline using
  /// archived `originalPath` source bytes when available (falling back to
  /// [photoFile] bytes or Web memory bytes), then update sidecar `burnedIn`,
  /// `sha256Hash`, and the memory cache atomically.
  Future<File?> retroApplyWatermark(
    File photoFile,
    SettingsModel settings,
  ) async {
    final isWebEntry = _useWebStore(photoFile.path);
    try {
      final _WebMediaEntry? webEntry;
      final MediaMetadata? existing;
      final int oldLen;
      Uint8List? sourceBytes;
      bool usedOriginalFile = false;

      if (isWebEntry) {
        webEntry = _webEntriesMap[_cacheKey(photoFile.path)];
        if (webEntry == null || webEntry.bytes.isEmpty) return null;
        existing = webEntry.metadata;
        oldLen = webEntry.bytes.length;
        sourceBytes = webEntry.bytes;
      } else {
        webEntry = null;
        if (!await photoFile.exists()) return null;
        oldLen = await photoFile.length();
        existing = await loadMediaMetadata(photoFile);

        final origPath = existing?.originalPath;
        if (origPath != null && origPath.isNotEmpty) {
          final origFile = File(origPath);
          if (await origFile.exists()) {
            final raw = await origFile.readAsBytes();
            if (raw.isNotEmpty) {
              sourceBytes = raw;
              usedOriginalFile = true;
            }
          }
        }
        sourceBytes ??= await photoFile.readAsBytes();
      }
      if (sourceBytes.isEmpty) return null;

      final DateTime timestamp =
          existing?.timestamp ?? await _resolveFallbackTimestamp(photoFile);

      Position? pos;
      final lat = existing?.latitude;
      final lng = existing?.longitude;
      if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
        final needsGeoidOffset = kIsWeb ||
            (defaultTargetPlatform != TargetPlatform.iOS &&
                defaultTargetPlatform != TargetPlatform.macOS);
        final hasValidAlt =
            existing?.altitude != null && existing!.altitude!.isFinite;
        final rawWgsAlt = hasValidAlt
            ? existing.altitude! +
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
          altitudeAccuracy: hasValidAlt ? 5.0 : 0.0,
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

      String? shortHash;
      if (settings.showHash) {
        final rawHash = existing?.sha256Hash;
        if (rawHash != null && rawHash.isNotEmpty) {
          shortHash = shortSha256(rawHash);
        } else {
          shortHash = shortSha256(await _hashBytesInMemory(sourceBytes));
        }
      }

      final preservedNote = (settings.showCustomNote &&
              settings.customNote.trim().isEmpty &&
              existing != null &&
              existing.customNote.trim().isNotEmpty)
          ? existing.customNote.trim()
          : null;
      final preservedProject = (settings.showProject &&
              settings.projectName.trim().isEmpty &&
              existing != null &&
              existing.projectName.trim().isNotEmpty)
          ? existing.projectName.trim()
          : null;
      final preservedInspector = (settings.showInspector &&
              settings.inspectorName.trim().isEmpty &&
              existing != null &&
              existing.inspectorName.trim().isNotEmpty)
          ? existing.inspectorName.trim()
          : null;

      final effectiveStampSettings = settings.copyWith(
        aspectRatio: CameraAspectRatio.ratioFull,
        colorFilter: CameraFilterPreset.none,
        customNote: preservedNote,
        projectName: preservedProject,
        inspectorName: preservedInspector,
      );
      final stampedBytes = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: sourceBytes,
        settings: effectiveStampSettings,
        position: pos,
        address: existing?.address,
        compassHeading: existing?.heading,
        timestamp: timestamp,
        gnss: gnss,
        shortHash: shortHash,
      );
      if (stampedBytes.isEmpty) return null;

      final nextBurnedIn = settings.showWatermark ||
          (!usedOriginalFile && (existing?.burnedIn ?? false));

      if (webEntry != null) {
        webEntry.bytes = stampedBytes;
        _adjustCachedStats(deltaBytes: stampedBytes.length - oldLen);
        final newHash = await _hashBytesInMemory(stampedBytes);
        final updatedMeta = await _sealNewCaptureMetadata(
          webEntry.metadata.copyWith(
            burnedIn: nextBurnedIn,
            sha256Hash: newHash,
            watermarkPosition: settings.watermarkPosition,
            watermarkStyle: settings.watermarkStyle,
            coordinateFormat: settings.coordinateFormat.name,
          ),
        );
        webEntry.metadata = updatedMeta;
        _putMetaCache(photoFile.path, updatedMeta);
        return photoFile;
      }

      await _writeBytesAtomically(photoFile, stampedBytes);
      _cacheMutationEpoch++;
      _adjustCachedStats(deltaBytes: stampedBytes.length - oldLen);

      final newHash = await _hashBytes(photoFile, stampedBytes);
      final updatedMeta = await _sealNewCaptureMetadata(
        (existing ?? MediaMetadata(timestamp: timestamp)).copyWith(
          burnedIn: nextBurnedIn,
          sha256Hash: newHash,
          watermarkPosition: settings.watermarkPosition,
          watermarkStyle: settings.watermarkStyle,
          coordinateFormat: settings.coordinateFormat.name,
        ),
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

  /// Delete a photo or video from local app storage (or Web memory store),
  /// along with its `.meta.json` sidecar file if present so no orphan files remain.
  Future<bool> deletePhoto(File photoFile) async {
    if (_useWebStore(photoFile.path)) {
      final key = _cacheKey(photoFile.path);
      final removed = _webEntriesMap.remove(key);
      _webEntries.removeWhere((e) => _cacheKey(e.file.path) == key);
      _removeCachedPhoto(photoFile.path);
      _removeMetaCache(photoFile.path);
      if (removed == null) return false;
      _adjustCachedStats(
        deltaBytes: -removed.bytes.length,
        deltaPhotos: removed.isVideo ? 0 : -1,
        deltaVideos: removed.isVideo ? -1 : 0,
      );
      return true;
    }
    int removedBytes = 0;
    final wasVideo = isVideoFile(photoFile);
    final cachedOrDiskMeta =
        peekCachedMetadata(photoFile.path) ?? await loadMediaMetadata(photoFile);
    final archivedOriginalPath = cachedOrDiskMeta?.originalPath;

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

    // Clean up archived unwatermarked original if stored under Fulook/Originals
    if (archivedOriginalPath != null &&
        archivedOriginalPath.isNotEmpty &&
        _cacheKey(archivedOriginalPath) != _cacheKey(photoFile.path) &&
        _cacheKey(archivedOriginalPath).contains('/Originals/')) {
      try {
        final origFile = File(archivedOriginalPath);
        if (await origFile.exists()) {
          try {
            removedBytes += await origFile.length();
          } catch (_) {}
          await origFile.delete();
        }
      } catch (e) {
        debugPrint('StorageService deletePhoto original cleanup error: $e');
      }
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

    final key = _cacheKey(photoFile.path);
    final wasInCache = _cachedPhotos?.any((f) => _cacheKey(f.path) == key) ?? false;

    _cacheMutationEpoch++;
    _removeCachedPhoto(photoFile.path);
    _removeMetaCache(photoFile.path);
    if (deleted || wasInCache) {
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
