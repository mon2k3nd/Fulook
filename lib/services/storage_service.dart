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
import '../l10n/app_strings.dart';
import '../models/settings_model.dart';
import 'daily_reminder_service.dart';
import 'gallery_album_service.dart';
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
  final bool? watermarkSealValid;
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
    this.watermarkSealValid,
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
  /// Legacy brand text retained for backwards-compatible `.meta.json` decoding
  /// and historical capture-seal verification (logo-only watermark uses [showAppName]).
  final String appName;
  /// Whether the Fulook/custom brand logo is shown on the watermark.
  final bool showAppName;
  final String customNote;
  final bool showCustomNote;
  final WatermarkPosition watermarkPosition;
  final bool burnedIn;

  // FULOOK fieldwork and integrity metadata fields
  final String? sha256Hash;
  final String? originalSha256;
  final String? watermarkSealCode;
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
  /// Optional non-sealed UI snapshot of the stamp & Mini-Map configuration used
  /// when capturing this media, enabling 1-tap preset restoration in Compare mode.
  final Map<String, dynamic>? stampSnapshot;

  /// Pre-watermark raw SHA-256 alias (stored in [originalSha256] even when
  /// [originalPath] is not archived on disk).
  String? get rawSha256 => originalSha256;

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
    this.watermarkSealCode,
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
    this.stampSnapshot,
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
    String? watermarkSealCode,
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
    Map<String, dynamic>? stampSnapshot,
    bool clearOriginalPath = false,
    bool clearOriginalSha256 = false,
    bool clearWatermarkSealCode = false,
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
      watermarkSealCode: clearWatermarkSealCode
          ? null
          : (watermarkSealCode ?? this.watermarkSealCode),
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
      stampSnapshot: stampSnapshot ?? this.stampSnapshot,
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
      if (watermarkSealCode != null) 'watermarkSealCode': watermarkSealCode,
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
      if (stampSnapshot != null && stampSnapshot!.isNotEmpty)
        'stampSnapshot': stampSnapshot,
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
      originalSha256: readOptStr('originalSha256') ?? readOptStr('rawSha256'),
      watermarkSealCode: readOptStr('watermarkSealCode'),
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
      stampSnapshot: map['stampSnapshot'] is Map
          ? Map<String, dynamic>.from(map['stampSnapshot'] as Map)
          : null,
    );
  }

  /// Extracts a restorable stamp & Mini-Map snapshot from this metadata.
  /// Returns `null` if the photo was neither stamped nor recorded with a preset.
  Map<String, dynamic>? extractStampAndMapSnapshot() {
    if (stampSnapshot != null && stampSnapshot!.isNotEmpty) {
      final hasAnyStampOrMap = stampSnapshot!['showWatermark'] != false ||
          stampSnapshot!['showMiniMap'] == true;
      return hasAnyStampOrMap ? stampSnapshot : null;
    }
    if (!burnedIn) return null;
    return <String, dynamic>{
      'showWatermark': true,
      'watermarkStyle': watermarkStyle,
      'watermarkPosition': watermarkPosition.name,
      'aspectRatio': aspectRatio,
      'showAppName': showAppName,
      'coordinateFormat': coordinateFormat,
      'showMiniMap': watermarkStyle == 4,
      if (projectName.trim().isNotEmpty) 'showProject': true,
      if (projectName.trim().isNotEmpty) 'projectName': projectName.trim(),
      if (inspectorName.trim().isNotEmpty) 'showInspector': true,
      if (inspectorName.trim().isNotEmpty)
        'inspectorName': inspectorName.trim(),
      'showCustomNote': showCustomNote && customNote.trim().isNotEmpty,
      'customNote': customNote.trim(),
    };
  }

  bool hasSameSeals(MediaMetadata other) =>
      originalSha256 == other.originalSha256 &&
      watermarkSealCode == other.watermarkSealCode &&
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
          watermarkSealCode == other.watermarkSealCode &&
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
        watermarkSealCode,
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
  cropNormalizedRect,
  enhanceClarity,
}

class _PhotoTransformRequest {
  final Uint8List bytes;
  final bool isPng;
  final _PhotoTransformOp op;
  final CameraAspectRatio? cropRatio;
  final Rect? normalizedRect;

  const _PhotoTransformRequest(
    this.bytes, {
    required this.isPng,
    required this.op,
    this.cropRatio,
    this.normalizedRect,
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
    case _PhotoTransformOp.cropNormalizedRect:
      final r = req.normalizedRect;
      if (r == null) {
        transformed = baked;
      } else {
        final w = baked.width;
        final h = baked.height;
        final x1 = (r.left.clamp(0.0, 1.0) * w).round().clamp(0, w - 1);
        final y1 = (r.top.clamp(0.0, 1.0) * h).round().clamp(0, h - 1);
        final x2 = (r.right.clamp(0.0, 1.0) * w).round().clamp(x1 + 1, w);
        final y2 = (r.bottom.clamp(0.0, 1.0) * h).round().clamp(y1 + 1, h);
        transformed = img.copyCrop(
          baked,
          x: x1,
          y: y1,
          width: x2 - x1,
          height: y2 - y1,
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
  return Uint8List.fromList(img.encodeJpg(transformed, quality: 95));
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
  const int maxTotalHeight = 1600;
  const int dividerSize = 8;

  final bothLandscape =
      before.width > before.height && after.width > after.height;

  if (bothLandscape) {
    int targetW = math.min(before.width, after.width);
    if (targetW <= 0) return null;

    int hBefore =
        math.max(1, (before.height * (targetW / before.width)).round());
    int hAfter = math.max(1, (after.height * (targetW / after.width)).round());

    if (hBefore + dividerSize + hAfter > maxTotalHeight) {
      const maxContentHeight = maxTotalHeight - dividerSize;
      final sumInvAspect = (before.height / math.max(1, before.width)) +
          (after.height / math.max(1, after.width));
      targetW = math.max(1, (maxContentHeight / sumInvAspect).floor());
      hBefore =
          math.max(1, (before.height * (targetW / before.width)).round());
      hAfter = math.max(1, (after.height * (targetW / after.width)).round());
      final overflow = hBefore + dividerSize + hAfter - maxTotalHeight;
      if (overflow > 0) {
        if (hBefore >= hAfter && hBefore - overflow >= 1) {
          hBefore -= overflow;
        } else if (hAfter - overflow >= 1) {
          hAfter -= overflow;
        }
      }
    }

    final resizedBefore = (before.width == targetW && before.height == hBefore)
        ? before
        : img.copyResize(
            before,
            width: targetW,
            height: hBefore,
            interpolation: img.Interpolation.linear,
          );
    final resizedAfter = (after.width == targetW && after.height == hAfter)
        ? after
        : img.copyResize(
            after,
            width: targetW,
            height: hAfter,
            interpolation: img.Interpolation.linear,
          );

    final canvas = img.Image(
      width: targetW,
      height: hBefore + dividerSize + hAfter,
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
      dstX: 0,
      dstY: hBefore + dividerSize,
      blend: img.BlendMode.alpha,
    );

    return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
  }

  int targetH = math.min(before.height, after.height);
  if (targetH <= 0) return null;

  int wBefore =
      math.max(1, (before.width * (targetH / before.height)).round());
  int wAfter = math.max(1, (after.width * (targetH / after.height)).round());

  if (wBefore + dividerSize + wAfter > maxTotalWidth) {
    const maxContentWidth = maxTotalWidth - dividerSize;
    final sumAspect = (before.width / math.max(1, before.height)) +
        (after.width / math.max(1, after.height));
    targetH = math.max(1, (maxContentWidth / sumAspect).floor());
    wBefore = math.max(1, (before.width * (targetH / before.height)).round());
    wAfter = math.max(1, (after.width * (targetH / after.height)).round());
    final overflow = wBefore + dividerSize + wAfter - maxTotalWidth;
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
    width: wBefore + dividerSize + wAfter,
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
    dstX: wBefore + dividerSize,
    dstY: 0,
    blend: img.BlendMode.alpha,
  );

  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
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
  bool _cachedPhotosIncludesDeviceFolders = false;
  StorageStats? _cachedStats;
  final Map<String, MediaMetadata> _metaMemoryCache = <String, MediaMetadata>{};
  final Set<String> _embeddedRecoveredPaths = <String>{};

  bool isRecoveredFromEmbeddedMetadata(String path) =>
      _embeddedRecoveredPaths.contains(_cacheKey(path));
  bool _prewarmed = false;
  Future<void>? _prewarmInFlight;
  int _cacheMutationEpoch = 0;

  /// Notifies listeners (e.g. [GalleryScreen]) whenever a photo/video is saved,
  /// updated, or deleted so the gallery reloads automatically.
  final ValueNotifier<int> mediaVersionNotifier = ValueNotifier<int>(0);

  void _bumpMediaVersion() {
    _cacheMutationEpoch++;
    mediaVersionNotifier.value = _cacheMutationEpoch;
  }
  int _tempFileSeq = 0;
  final Set<String> _reservedPaths = <String>{};
  Uint8List? _cachedHmacKeyBytes;
  String? _chainTipSha256;
  int? _chainTipIndex;
  Future<void> _chainQueue = Future<void>.value();

  static String _cacheKey(String path) => path.replaceAll('\\', '/');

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

  void _putMetaCache(String path, MediaMetadata metadata) {
    final key = _cacheKey(path);
    _metaMemoryCache.remove(key);
    _metaMemoryCache[key] = metadata;
    while (_metaMemoryCache.length > _maxMetaMemoryCacheEntries) {
      final evicted = _metaMemoryCache.keys.first;
      _metaMemoryCache.remove(evicted);
      _embeddedRecoveredPaths.remove(evicted);
    }
  }

  void _removeMetaCache(String path) {
    final key = _cacheKey(path);
    _metaMemoryCache.remove(key);
    _embeddedRecoveredPaths.remove(key);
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
    _cachedPhotosIncludesDeviceFolders = false;
    _cachedStats = null;
    _metaMemoryCache.clear();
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
      final photos = await getSavedPhotos(includeDeviceMediaFolders: false);
      unawaited(
        DailyReminderService.instance
            .reconcileTodayCountFromFiles(photos, isVideoFile)
            .catchError((Object _) {}),
      );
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

  static const String _crockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static final RegExp _hexPattern = RegExp(r'^[0-9A-F]+$');
  static final List<int> _crockfordDecodeLut = _buildCrockfordDecodeLut();

  static List<int> _buildCrockfordDecodeLut() {
    final lut = List<int>.filled(128, -1);
    for (int i = 0; i < _crockfordAlphabet.length; i++) {
      final upper = _crockfordAlphabet.codeUnitAt(i);
      lut[upper] = i;
      if (upper >= 65 && upper <= 90) {
        lut[upper + 32] = i;
      }
    }
    // Crockford ambiguous-character normalization: O -> 0, I/L -> 1
    lut['O'.codeUnitAt(0)] = 0;
    lut['o'.codeUnitAt(0)] = 0;
    lut['I'.codeUnitAt(0)] = 1;
    lut['i'.codeUnitAt(0)] = 1;
    lut['L'.codeUnitAt(0)] = 1;
    lut['l'.codeUnitAt(0)] = 1;
    return lut;
  }

  static String? _normalizeOptionalHex(String? rawHex) {
    if (rawHex == null) return null;
    final clean = rawHex.trim().toUpperCase();
    if (clean.isEmpty || clean.length % 2 != 0 || !_hexPattern.hasMatch(clean)) {
      return null;
    }
    return clean;
  }

  static String? _normalizeOptionalSealCode(String? rawCode) {
    if (rawCode == null) return null;
    final clean = rawCode.trim().toUpperCase();
    return clean.isEmpty ? null : clean;
  }

  static Uint8List? _decodeHexPrefixBytes(String fullHex, int byteCount) {
    if (byteCount <= 0) return null;
    final clean = fullHex.trim().toUpperCase();
    if (clean.length < byteCount * 2 ||
        clean.length % 2 != 0 ||
        !_hexPattern.hasMatch(clean)) {
      return null;
    }
    final out = Uint8List(byteCount);
    for (int i = 0; i < byteCount; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String _encodeCrockfordBase32Grouped(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    final raw = StringBuffer();
    int buffer = 0;
    int bitsLeft = 0;
    for (final byte in bytes) {
      buffer = (buffer << 8) | (byte & 0xFF);
      bitsLeft += 8;
      while (bitsLeft >= 5) {
        bitsLeft -= 5;
        raw.write(_crockfordAlphabet[(buffer >> bitsLeft) & 0x1F]);
        buffer &= (1 << bitsLeft) - 1;
      }
    }
    if (bitsLeft > 0) {
      raw.write(_crockfordAlphabet[(buffer << (5 - bitsLeft)) & 0x1F]);
    }
    final ungrouped = raw.toString();
    final grouped = StringBuffer();
    for (int i = 0; i < ungrouped.length; i++) {
      if (i > 0 && i % 4 == 0) grouped.write('-');
      grouped.write(ungrouped[i]);
    }
    return grouped.toString();
  }

  static Uint8List? _decodeCrockfordBase32(
    String compactCode, {
    required int byteCount,
  }) {
    if (byteCount <= 0) return null;
    var norm = compactCode.trim().toUpperCase();
    if (norm.startsWith('SHA256:')) {
      norm = norm.substring(7);
    } else if (norm.startsWith('SHA-256:')) {
      norm = norm.substring(8);
    } else if (norm.startsWith('SHA:')) {
      norm = norm.substring(4);
    }
    norm = norm.replaceAll(RegExp(r'[-\s]+'), '');
    final expectedLen = (byteCount * 8 + 4) ~/ 5;
    if (norm.length != expectedLen) return null;

    final out = Uint8List(byteCount);
    int outIdx = 0;
    int buffer = 0;
    int bitsLeft = 0;
    for (int i = 0; i < norm.length; i++) {
      final cu = norm.codeUnitAt(i);
      if (cu >= 128) return null;
      final val = _crockfordDecodeLut[cu];
      if (val < 0) return null;
      buffer = (buffer << 5) | val;
      bitsLeft += 5;
      if (bitsLeft >= 8) {
        bitsLeft -= 8;
        if (outIdx >= byteCount) return null;
        out[outIdx++] = (buffer >> bitsLeft) & 0xFF;
        buffer &= (1 << bitsLeft) - 1;
      }
    }
    if (outIdx != byteCount) return null;
    if (bitsLeft > 0 && buffer != 0) return null;
    return out;
  }

  static bool _constantTimeBytesEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length || a.isEmpty) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Encode the leading [bits] (default 80-bit = 10-byte -> 16 Crockford Base32
  /// chars grouped as `XXXX-XXXX-XXXX-XXXX`) of [fullHex] without ellipsis.
  static String compactCodeFromSha256(String fullHex, {int bits = 80}) {
    if (bits <= 0 || bits > 256 || bits % 8 != 0) return '';
    final clean = fullHex.trim().toUpperCase();
    if (clean.length < 2 || !_hexPattern.hasMatch(clean)) return '';
    final targetBytes = bits ~/ 8;
    final availableBytes = clean.length ~/ 2;
    final byteCount = math.min(targetBytes, availableBytes);
    final bytes = _decodeHexPrefixBytes(clean, byteCount);
    if (bytes == null) return '';
    return _encodeCrockfordBase32Grouped(bytes);
  }

  /// Compact cryptographic watermark display form using 80-bit Crockford Base32:
  /// `SHA:XXXX-XXXX-XXXX-XXXX` (never uses `'…'` or `'...'`).
  static String shortSha256(String fullHex) {
    final code = compactCodeFromSha256(fullHex);
    if (code.isNotEmpty) {
      return 'SHA:$code';
    }
    final clean = fullHex.trim().toUpperCase();
    return clean.isEmpty ? '' : 'SHA:$clean';
  }

  /// Constant-time verification of a Crockford Base32 [compactCode] (with
  /// optional `SHA:` / `SHA256:` prefix, hyphens, spaces, and Crockford
  /// `O->0` / `I,L->1` tolerance) against the leading [bits] of [fullSha256Hex].
  static bool verifyCompactCode(
    String compactCode,
    String fullSha256Hex, {
    int bits = 80,
  }) {
    if (bits <= 0 || bits > 256 || bits % 8 != 0) return false;
    final byteCount = bits ~/ 8;
    final actualBytes =
        _decodeCrockfordBase32(compactCode, byteCount: byteCount);
    final expectedBytes = _decodeHexPrefixBytes(fullSha256Hex, byteCount);
    if (actualBytes == null || expectedBytes == null) return false;
    return _constantTimeBytesEquals(actualBytes, expectedBytes);
  }

  /// True streaming FIPS 180-4 SHA-256 of every byte of [file] (safe for large
  /// videos in constant ~256 KB buffer memory, offloaded to an isolate above 256 KB).
  static Future<String> computeFileSha256(File file) async {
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
      if (meta.watermarkSealCode != null &&
          meta.watermarkSealCode!.trim().isNotEmpty)
        'watermarkSealCode': meta.watermarkSealCode!.trim().toUpperCase(),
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
      final stored = prefs.getString(_keyDeviceHmacSecret)?.trim().toUpperCase();
      if (stored != null &&
          stored.length == 64 &&
          _hexPattern.hasMatch(stored)) {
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
    } catch (e) {
      debugPrint('StorageService _getOrCreateDeviceHmacKey error: $e');
      final rng = math.Random.secure();
      final ephemeral = Uint8List(32);
      for (int i = 0; i < ephemeral.length; i++) {
        ephemeral[i] = rng.nextInt(256);
      }
      return ephemeral;
    }
  }

  Future<({String hmacHex, String provider})> _signHmacPayload(
    String payload,
  ) async {
    if (Platform.isAndroid || Platform.isIOS) {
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
    String? provider, {
    bool allowCompactPrefix = false,
  }) async {
    final clean = storedHmac?.trim().toUpperCase();
    if (clean == null || clean.isEmpty) return null;
    if (clean.length % 2 != 0 || !_hexPattern.hasMatch(clean)) return false;
    if (allowCompactPrefix) {
      if (clean.length < 20 || clean.length > 64) return false;
    } else if (clean.length != 64) {
      return false;
    }

    if (provider == _hmacProviderKeystore) {
      if (!Platform.isAndroid && !Platform.isIOS) return null;
      try {
        final verified = await _integrityChannel
            .invokeMethod<bool>('verifyHmacSha256', {
          'message': payload,
          'hmacHex': clean,
          if (allowCompactPrefix) 'allowCompactPrefix': true,
        }).timeout(const Duration(milliseconds: 500));
        return verified;
      } catch (_) {
        return null;
      }
    }

    final key = await _getOrCreateDeviceHmacKey();
    final expected = computeHmacSha256Hex(key, utf8.encode(payload));
    final expectedSlice =
        clean.length == 64 ? expected : expected.substring(0, clean.length);
    return _constantTimeHexEquals(expectedSlice, clean);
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
    final base = await _photosDirectory;
    final dir = Directory('${base.path}/Reports');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Lists saved PDF documents/reports in `Fulook/Reports`, newest first.
  Future<List<File>> getSavedPdfs() async {
    try {
      final dir = await getReportsDirectory();
      if (!await dir.exists()) return const <File>[];
      final entities = await dir.list(followLinks: false).toList();
      final pdfs = <File>[];
      for (final entity in entities) {
        if (entity is File && entity.path.toLowerCase().endsWith('.pdf')) {
          pdfs.add(entity);
        }
      }
      pdfs.sort((a, b) {
        try {
          final ma = a.statSync().modified;
          final mb = b.statSync().modified;
          final cmp = mb.compareTo(ma);
          if (cmp != 0) return cmp;
        } catch (_) {}
        return b.path.compareTo(a.path);
      });
      return pdfs;
    } catch (e) {
      debugPrint('StorageService getSavedPdfs error: $e');
      return const <File>[];
    }
  }

  /// Deletes a saved PDF file and its optional `.sha256` sidecar.
  Future<bool> deleteSavedPdf(File pdfFile) async {
    try {
      if (await pdfFile.exists()) {
        await pdfFile.delete();
      }
      final sidecar = File('${pdfFile.path}.sha256');
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
      return true;
    } catch (e) {
      debugPrint('StorageService deleteSavedPdf error: $e');
      return false;
    }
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

  static const Map<String, String> _vietnameseAsciiMap = {
    'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
    'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
    'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
    'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
    'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
    'đ': 'd',
  };

  /// Sanitize a project name into an uppercase ASCII alphanumeric/underscore
  /// slug (max 10 characters), stripping Vietnamese diacritics and special
  /// characters cleanly (e.g. `"Dự án 01"` -> `"DU_AN_01"`).
  static String sanitizeProjectSlug(String raw) {
    final trimmed = raw.trim().toLowerCase();
    if (trimmed.isEmpty) return '';
    final buffer = StringBuffer();
    for (final rune in trimmed.runes) {
      final ch = String.fromCharCode(rune);
      buffer.write(_vietnameseAsciiMap[ch] ?? ch);
    }
    var slug = buffer
        .toString()
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.length > 10) {
      slug = slug.substring(0, 10).replaceAll(RegExp(r'_+$'), '');
    }
    return slug;
  }

  String _resolveProjectSlug({
    MediaMetadata? metadata,
    String? projectSlug,
  }) {
    if (projectSlug != null && projectSlug.trim().isNotEmpty) {
      return sanitizeProjectSlug(projectSlug);
    }
    final settings = SettingsController.instance.settings;
    if (!settings.includeProjectInFilename) return '';
    final metaProject = metadata?.projectName.trim() ?? '';
    final effectiveName =
        metaProject.isNotEmpty ? metaProject : settings.projectName;
    return sanitizeProjectSlug(effectiveName);
  }

  /// Build a unique file path inside [dir] using a short, standard timestamp
  /// (`<prefix>_YYYYMMDD_HHMMSS.<ext>`), appending `_1`, `_2`, ... only when
  /// that filename already exists or is reserved in-flight.
  Future<String> _uniquePath(
    Directory dir,
    String prefix,
    String ext, {
    DateTime? timestamp,
  }) async {
    final ts = DateFormat('yyyyMMdd_HHmmss').format(timestamp ?? DateTime.now());
    var candidate = '${dir.path}/${prefix}_$ts.$ext';
    var counter = 1;
    while (true) {
      final key = _cacheKey(candidate);
      if (_reservedPaths.add(key)) {
        if (!await File(candidate).exists()) {
          return candidate;
        }
        _reservedPaths.remove(key);
      }
      candidate = '${dir.path}/${prefix}_${ts}_$counter.$ext';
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

  /// Save stamped photo file to local app storage with minimal I/O, compute
  /// SHA-256 off-thread, optionally archive [originalRawFile], persist
  /// [rawSha256] / [watermarkSealCode] in sidecar `.meta.json` even when
  /// [originalRawFile] is omitted, and sync to device album non-blocking.
  Future<File> savePhoto(
    File imageFile, {
    MediaMetadata? metadata,
    File? originalRawFile,
    String? rawSha256,
    String? watermarkSealCode,
    String? projectSlug,
  }) async {
    final dir = await _photosDirectory;
    final fileLen = await imageFile.length();
    final resolvedSlug = _resolveProjectSlug(
      metadata: metadata,
      projectSlug: projectSlug,
    );
    final photoPrefix = resolvedSlug.isEmpty ? 'FUL' : 'FUL_$resolvedSlug';

    Future<({String? path, String? sha256})> archiveOriginal() =>
        _archiveOriginalMedia(
          metadata: metadata,
          originalRawFile: originalRawFile,
        );

    final File savedFile;
    final String sha256;
    final String? savedOriginalPath;
    final String? savedOriginalSha256;

    if (fileLen <= _fullHashMaxBytes) {
      // Single read in memory -> detect header + write + isolate hash + archive concurrently
      final bytes = await imageFile.readAsBytes();
      final ext = _isPngBytes(bytes, path: imageFile.path) ? 'png' : 'jpg';
      final destinationPath = await _uniquePath(
        dir,
        photoPrefix,
        ext,
        timestamp: metadata?.timestamp,
      );
      savedFile = File(destinationPath);

      try {
        final writeFuture = savedFile.writeAsBytes(bytes, flush: true);
        final hashFuture = _hashBytesInMemory(bytes);
        final origFuture = archiveOriginal();

        final results = await Future.wait([writeFuture, hashFuture, origFuture]);
        sha256 = results[1] as String;
        final origRes = results[2] as ({String? path, String? sha256});
        savedOriginalPath = origRes.path;
        savedOriginalSha256 = origRes.sha256;
      } catch (e) {
        try {
          if (await savedFile.exists()) await savedFile.delete();
        } catch (_) {}
        rethrow;
      } finally {
        _reservedPaths.remove(_cacheKey(destinationPath));
      }
    } else {
      final ext = await _detectImageExtension(imageFile);
      final destinationPath = await _uniquePath(
        dir,
        photoPrefix,
        ext,
        timestamp: metadata?.timestamp,
      );
      File? copiedFile;
      try {
        copiedFile = await imageFile.copy(destinationPath);
        savedFile = copiedFile;
        final results = await Future.wait([
          computeFileSha256(savedFile),
          archiveOriginal(),
        ]);
        sha256 = results[0] as String;
        final origRes = results[1] as ({String? path, String? sha256});
        savedOriginalPath = origRes.path;
        savedOriginalSha256 = origRes.sha256;
      } catch (e) {
        if (copiedFile != null) {
          try {
            if (await copiedFile.exists()) await copiedFile.delete();
          } catch (_) {}
        }
        rethrow;
      } finally {
        _reservedPaths.remove(_cacheKey(destinationPath));
      }
    }

    final effectiveOriginalSha256 = savedOriginalSha256 ??
        _normalizeOptionalHex(rawSha256) ??
        metadata?.originalSha256;
    final effectiveWatermarkSealCode =
        _normalizeOptionalSealCode(watermarkSealCode) ??
            _normalizeOptionalSealCode(metadata?.watermarkSealCode);

    await _finalizeAndIndexSavedPhoto(
      savedFile: savedFile,
      sha256: sha256,
      metadata: metadata,
      savedOriginalPath: savedOriginalPath,
      savedOriginalSha256: effectiveOriginalSha256,
      watermarkSealCode: effectiveWatermarkSealCode,
      fallbackBytesLength: fileLen,
      syncToGallery: true,
    );

    unawaited(
      DailyReminderService.instance
          .recordCapture(isVideo: false)
          .catchError((Object _) {}),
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
    String? rawSha256,
    String? watermarkSealCode,
    bool syncToGallery = true,
    @visibleForTesting Directory? targetDirectory,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError(
        AppStrings.t(
          'Dữ liệu ảnh quét không được rỗng.',
          'Scan image data cannot be empty.',
        ),
      );
    }

    final dir = targetDirectory ?? await _photosDirectory;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final ext = _isPngBytes(bytes) ? 'png' : 'jpg';
    final destinationPath = await _uniquePath(dir, 'SCAN', ext);
    final savedFile = File(destinationPath);

    final String sha256;
    final String? savedOriginalPath;
    final String? savedOriginalSha256;

    try {
      final results = await Future.wait([
        savedFile.writeAsBytes(bytes, flush: true),
        _hashBytesInMemory(bytes),
        _archiveOriginalMedia(
          metadata: metadata,
          originalRawBytes: originalRawBytes,
          originalRawFile: originalRawFile,
          targetDirectory: targetDirectory,
        ),
      ]);
      sha256 = results[1] as String;
      final origRes = results[2] as ({String? path, String? sha256});
      savedOriginalPath = origRes.path;
      savedOriginalSha256 = origRes.sha256;
    } catch (e) {
      try {
        if (await savedFile.exists()) await savedFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      _reservedPaths.remove(_cacheKey(destinationPath));
    }

    final effectiveOriginalSha256 = savedOriginalSha256 ??
        _normalizeOptionalHex(rawSha256) ??
        metadata?.originalSha256;
    final effectiveWatermarkSealCode =
        _normalizeOptionalSealCode(watermarkSealCode) ??
            _normalizeOptionalSealCode(metadata?.watermarkSealCode);

    await _finalizeAndIndexSavedPhoto(
      savedFile: savedFile,
      sha256: sha256,
      metadata: metadata,
      savedOriginalPath: savedOriginalPath,
      savedOriginalSha256: effectiveOriginalSha256,
      watermarkSealCode: effectiveWatermarkSealCode,
      fallbackBytesLength: bytes.length,
      syncToGallery: syncToGallery,
    );

    return savedFile;
  }

  Future<({String? path, String? sha256})> _archiveOriginalMedia({
    required MediaMetadata? metadata,
    Uint8List? originalRawBytes,
    File? originalRawFile,
    Directory? targetDirectory,
  }) async {
    final String? savedOriginalPath = metadata?.originalPath;
    String? savedOriginalSha256 = metadata?.originalSha256;

    Future<Directory> resolveOrigDir() async {
      final origDir = targetDirectory != null
          ? Directory('${targetDirectory.path}/Originals')
          : await _originalsDirectory;
      if (!await origDir.exists()) {
        await origDir.create(recursive: true);
      }
      return origDir;
    }

    if (originalRawBytes != null && originalRawBytes.isNotEmpty) {
      String? reservedOrigDest;
      try {
        final origDir = await resolveOrigDir();
        final origExt = _isPngBytes(originalRawBytes) ? 'png' : 'jpg';
        final origDest = await _uniquePath(origDir, 'ORIG', origExt);
        reservedOrigDest = origDest;
        final origFile = File(origDest);
        final results = await Future.wait([
          origFile.writeAsBytes(originalRawBytes, flush: false),
          _hashBytesInMemory(originalRawBytes),
        ]);
        return (path: origFile.path, sha256: results[1] as String);
      } catch (e) {
        debugPrint('StorageService: original raw bytes archive warning: $e');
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
          final origDir = await resolveOrigDir();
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
    } else if (savedOriginalPath != null &&
        savedOriginalSha256 == null &&
        await File(savedOriginalPath).exists()) {
      try {
        savedOriginalSha256 = await computeFileSha256(File(savedOriginalPath));
      } catch (_) {}
    }

    return (path: savedOriginalPath, sha256: savedOriginalSha256);
  }

  Future<void> _finalizeAndIndexSavedPhoto({
    required File savedFile,
    required String sha256,
    required MediaMetadata? metadata,
    required String? savedOriginalPath,
    required String? savedOriginalSha256,
    String? watermarkSealCode,
    required int fallbackBytesLength,
    required bool syncToGallery,
  }) async {
    MediaMetadata? finalMeta;
    try {
      final baseMeta = metadata ?? MediaMetadata(timestamp: DateTime.now());
      finalMeta = await _sealNewCaptureMetadata(
        baseMeta.copyWith(
          sha256Hash: sha256,
          originalPath: savedOriginalPath,
          originalSha256: savedOriginalSha256,
          watermarkSealCode: watermarkSealCode,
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

    _bumpMediaVersion();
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
      _syncMediaToGallery(
        savedFile.path,
        isVideo: false,
        portableMetadata: finalMeta ?? metadata,
      );
      if (savedOriginalPath != null && savedOriginalPath.isNotEmpty) {
        _syncMediaToGallery(
          savedOriginalPath,
          isVideo: false,
          targetAlbumName: '${albumName}_Originals',
        );
      }
    }
  }

  static const MethodChannel _dcimSyncCh =
      MethodChannel('com.fulook.fulook/camera_lens');

  /// Serializes iOS Apple Photos writes so concurrent burst saves never race
  /// inside `PHAssetCollectionChangeRequest` and spawn duplicate "Fulook" albums.
  Future<void> _iosGallerySyncQueue = Future<void>.value();

  void _syncMediaToGallery(
    String filePath, {
    required bool isVideo,
    MediaMetadata? portableMetadata,
    String? targetAlbumName,
  }) {
    if (!kIsWeb && Platform.isIOS) {
      _iosGallerySyncQueue = _iosGallerySyncQueue.then(
        (_) => _syncMediaToGalleryAsync(
          filePath,
          isVideo: isVideo,
          portableMetadata: portableMetadata,
          targetAlbumName: targetAlbumName,
        ),
      ).catchError((_) {});
      return;
    }
    unawaited(
      _syncMediaToGalleryAsync(
        filePath,
        isVideo: isVideo,
        portableMetadata: portableMetadata,
        targetAlbumName: targetAlbumName,
      ),
    );
  }

  Future<void> _syncMediaToGalleryAsync(
    String filePath, {
    required bool isVideo,
    MediaMetadata? portableMetadata,
    String? targetAlbumName,
  }) async {
    final resolvedAlbum =
        (targetAlbumName != null && targetAlbumName.trim().isNotEmpty)
            ? targetAlbumName.trim()
            : albumName;
    String syncPath = filePath;
    File? tempEmbeddedFile;
    if (!isVideo && portableMetadata != null) {
      try {
        final raw = await File(filePath).readAsBytes();
        final embedded = embedFulookMetadataInImageBytes(raw, portableMetadata);
        if (!identical(embedded, raw) && embedded.length != raw.length) {
          final tmpDir = await getTemporaryDirectory();
          final syncDir = Directory('${tmpDir.path}/fulook_sync');
          if (!await syncDir.exists()) {
            await syncDir.create(recursive: true);
          }
          final baseName = filePath.split(RegExp(r'[/\\]')).last;
          tempEmbeddedFile = File('${syncDir.path}/$baseName');
          await tempEmbeddedFile.writeAsBytes(embedded, flush: false);
          syncPath = tempEmbeddedFile.path;
        }
      } catch (_) {}
    }
    try {
      if (Platform.isAndroid) {
        try {
          final ok = await _dcimSyncCh.invokeMethod<bool>('saveToDcimAlbum', {
            'path': syncPath,
            'album': resolvedAlbum,
            'isVideo': isVideo,
          });
          if (ok == true) return;
        } on MissingPluginException {
          // Fall through to Gal in unit-test environments or if channel is absent.
        } catch (e) {
          debugPrint('StorageService: saveToDcimAlbum warning: $e');
        }
      }
      // Non-blocking native device album sync fallback (iOS & legacy Android).
      final String? targetAlbum =
          (isVideo && Platform.isAndroid) ? null : resolvedAlbum;
      try {
        await (isVideo
            ? Gal.putVideo(syncPath, album: targetAlbum)
            : Gal.putImage(syncPath, album: targetAlbum));
      } catch (e) {
        // Under iOS Limited Photos or Add-Only Photos permission, creating or
        // adding to a named PHAssetCollection ("Fulook") throws PHPhotosError.
        // Fall back to the default Recents library (album: null) so the user's
        // photo/video still appears in Apple Photos reliably.
        if (!kIsWeb && Platform.isIOS && targetAlbum != null) {
          try {
            await (isVideo
                ? Gal.putVideo(syncPath, album: null)
                : Gal.putImage(syncPath, album: null));
            return;
          } catch (fallbackErr) {
            final op = isVideo ? 'Gal.putVideo' : 'Gal.putImage';
            debugPrint(
              'StorageService: $op iOS default-library fallback warning: $fallbackErr',
            );
            return;
          }
        }
        final op = isVideo ? 'Gal.putVideo' : 'Gal.putImage';
        debugPrint(
          'StorageService: $op warning (offline save persisted): $e',
        );
      }
    } finally {
      if (tempEmbeddedFile != null) {
        try {
          if (await tempEmbeddedFile.exists()) {
            await tempEmbeddedFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  /// Save recorded video file to app directory, compute SHA-256 digest,
  /// persist sidecar `<savedPath>.meta.json`, and sync to device album non-blocking.
  Future<File> saveVideo(File videoFile, {MediaMetadata? metadata}) async {
    final dir = await _photosDirectory;
    final destinationPath = await _uniquePath(
      dir,
      'VID',
      'mp4',
      timestamp: metadata?.timestamp,
    );
    final File savedFile;
    try {
      savedFile = await videoFile.copy(destinationPath);
    } catch (e) {
      final partial = File(destinationPath);
      try {
        if (await partial.exists()) await partial.delete();
      } catch (_) {}
      rethrow;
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

    _bumpMediaVersion();
    _prependCachedPhoto(savedFile);
    if (_cachedStats != null) {
      int addedBytes = 0;
      try {
        addedBytes = await savedFile.length();
      } catch (_) {}
      _adjustCachedStats(deltaBytes: addedBytes, deltaVideos: 1);
    }

    _syncMediaToGallery(savedFile.path, isVideo: true);

    unawaited(
      DailyReminderService.instance
          .recordCapture(isVideo: true)
          .catchError((Object _) {}),
    );

    return savedFile;
  }

  static const String _pendingVideoDraftFilename =
      '_pending_video_draft.meta.json';

  Future<File> _pendingVideoDraftFile() async {
    final dir = await _photosDirectory;
    return File('${dir.path}${Platform.pathSeparator}$_pendingVideoDraftFilename');
  }

  /// Persist a video's start metadata immediately when recording begins so
  /// long recordings interrupted by battery loss or OS kill keep field data.
  Future<void> savePendingVideoDraftMetadata(MediaMetadata metadata) async {
    try {
      final draftFile = await _pendingVideoDraftFile();
      await _writeMetadataAtomically(draftFile, metadata);
    } catch (e) {
      debugPrint('StorageService savePendingVideoDraftMetadata error: $e');
    }
  }

  /// Remove the pending video draft once normal video saving completes.
  Future<void> clearPendingVideoDraftMetadata() async {
    try {
      final draftFile = await _pendingVideoDraftFile();
      if (await draftFile.exists()) {
        await draftFile.delete();
      }
    } catch (_) {}
  }

  /// Recover an interrupted recording's cached `.mp4` (if any) using the saved
  /// draft metadata, returning the saved [File] or null.
  Future<File?> recoverPendingVideoDraftIfNeeded() async {
    try {
      final draftFile = await _pendingVideoDraftFile();
      if (!await draftFile.exists()) return null;

      MediaMetadata? draftMeta;
      try {
        final raw = await draftFile.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            draftMeta = MediaMetadata.fromMap(decoded);
          }
        }
      } catch (_) {}

      if (draftMeta == null) {
        await clearPendingVideoDraftMetadata();
        return null;
      }

      final minModified = draftMeta.timestamp.subtract(
        const Duration(seconds: 5),
      );
      final searchDirs = <Directory>[];
      try {
        searchDirs.add(await getTemporaryDirectory());
      } catch (_) {
        searchDirs.add(Directory.systemTemp);
      }

      File? newestMp4;
      DateTime? newestMod;
      for (final dir in searchDirs) {
        try {
          if (!await dir.exists()) continue;
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is! File) continue;
            if (!entity.path.toLowerCase().endsWith('.mp4')) continue;
            try {
              final stat = await entity.stat();
              if (stat.size <= 16 * 1024) continue;
              if (stat.modified.isBefore(minModified)) continue;
              if (newestMod == null || stat.modified.isAfter(newestMod)) {
                newestMod = stat.modified;
                newestMp4 = entity;
              }
            } catch (_) {}
          }
        } catch (_) {}
      }

      if (newestMp4 == null) {
        await clearPendingVideoDraftMetadata();
        return null;
      }

      final recovered = await saveVideo(newestMp4, metadata: draftMeta);
      try {
        if (newestMp4.path != recovered.path && await newestMp4.exists()) {
          await newestMp4.delete();
        }
      } catch (_) {}
      await clearPendingVideoDraftMetadata();
      return recovered;
    } catch (e) {
      debugPrint('StorageService recoverPendingVideoDraftIfNeeded error: $e');
      await clearPendingVideoDraftMetadata();
      return null;
    }
  }

  /// Load sidecar [MediaMetadata] from in-memory cache first, then `<file.path>.meta.json`
  /// (or Web memory store) if present. Set [bypassCache] when performing
  /// cryptographic verification against disk.
  Future<MediaMetadata?> loadMediaMetadata(
    File file, {
    bool bypassCache = false,
  }) async {
    if (!bypassCache) {
      final cached = _metaMemoryCache[_cacheKey(file.path)];
      if (cached != null) return cached;
    }
    try {
      final metaFile = File(metadataPathFor(file.path));
      if (!await metaFile.exists()) {
        final embedded = await extractFulookMetadataFromFile(file);
        if (embedded != null) {
          _embeddedRecoveredPaths.add(_cacheKey(file.path));
          _putMetaCache(file.path, embedded);
          return embedded;
        }
        _embeddedRecoveredPaths.remove(_cacheKey(file.path));
        _removeMetaCache(file.path);
        return null;
      }
      _embeddedRecoveredPaths.remove(_cacheKey(file.path));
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

    try {
      if (!await file.exists()) {
        return MediaIntegrityReport(
          status: IntegrityStatus.missingFile,
          checkedAt: checkedAt,
          detail: AppStrings.t(
            'Tệp không tồn tại trên thiết bị.',
            'File does not exist on device.',
          ),
        );
      }
      final meta = await loadMediaMetadata(file, bypassCache: true);
      final liveSha = await computeFileSha256(file);
      return await _evaluateMetadataAgainstLiveHash(
        meta: meta,
        liveSha256: liveSha,
        checkedAt: checkedAt,
        checkOriginalFile: true,
        mediaFile: file,
      );
    } catch (e) {
      debugPrint('StorageService verifyMediaIntegrity error: $e');
      return MediaIntegrityReport(
        status: IntegrityStatus.unsealed,
        checkedAt: checkedAt,
        detail: AppStrings.t(
          'Không thể đọc hoặc kiểm tra tệp này.',
          'Unable to read or verify this file.',
        ),
      );
    }
  }

  Future<MediaIntegrityReport> _evaluateMetadataAgainstLiveHash({
    required MediaMetadata? meta,
    required String liveSha256,
    required DateTime checkedAt,
    required bool checkOriginalFile,
    File? mediaFile,
  }) async {
    final storedSha = meta?.sha256Hash?.trim().toUpperCase();
    if (meta == null || storedSha == null || storedSha.isEmpty) {
      return MediaIntegrityReport(
        status: IntegrityStatus.unsealed,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        checkedAt: checkedAt,
        detail: AppStrings.t(
          'Tệp chưa có dữ liệu niêm phong SHA-256.',
          'File does not have a SHA-256 seal yet.',
        ),
      );
    }

    bool liveMatchesStored = _constantTimeHexEquals(storedSha, liveSha256);
    if (!liveMatchesStored && mediaFile != null && !isVideoFile(mediaFile)) {
      try {
        final rawBytes = await mediaFile.readAsBytes();
        final stripped = stripFulookEmbeddedMetadataFromBytes(rawBytes);
        if (stripped != null) {
          final strippedSha = computeBytesSha256(stripped);
          if (_constantTimeHexEquals(storedSha, strippedSha)) {
            liveMatchesStored = true;
            liveSha256 = strippedSha;
          }
        }
      } catch (_) {}
    }

    if (!liveMatchesStored) {
      return MediaIntegrityReport(
        status: IntegrityStatus.fileTampered,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalStoredSha256: meta.originalSha256,
        checkedAt: checkedAt,
        detail: AppStrings.t(
          'SHA-256 tệp thực tế không khớp dấu vân tay đã lưu.',
          'Live file SHA-256 does not match the stored fingerprint.',
        ),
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
            detail: AppStrings.t(
              'Tệp ảnh gốc lưu trữ đã bị sửa đổi.',
              'Archived original photo file was modified.',
            ),
          );
        }
      }
    }

    final storedCaptureSeal = meta.captureSealSha256?.trim().toUpperCase();
    final storedMetaSeal = meta.metadataSealSha256?.trim().toUpperCase();
    final storedHmac = meta.deviceHmacSha256?.trim().toUpperCase();

    // Legacy hash-only sidecar (created before seals existed) lacks
    // cryptographic seals/HMAC, so report as unsealed rather than verified.
    if (storedCaptureSeal == null &&
        storedMetaSeal == null &&
        storedHmac == null) {
      return MediaIntegrityReport(
        status: IntegrityStatus.unsealed,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalLiveSha256: origLiveSha,
        originalStoredSha256: origStoredSha,
        originalValid: origValid,
        checkedAt: checkedAt,
        detail: AppStrings.t(
          'Tệp chỉ có mã SHA-256 cũ, chưa có niêm phong HMAC.',
          'File only has a legacy SHA-256 hash without an HMAC seal.',
        ),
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
        detail: AppStrings.t(
          'Thiếu trường niêm phong metadata bắt buộc.',
          'Required metadata seal fields are missing.',
        ),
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
    } else {
      hmacOk = false;
    }

    final storedWatermarkSeal = meta.watermarkSealCode?.trim().toUpperCase();
    bool? watermarkSealOk;
    if (storedWatermarkSeal != null && storedWatermarkSeal.isNotEmpty) {
      final sealAnchorHex =
          (origStoredSha != null && origStoredSha.isNotEmpty)
              ? origStoredSha
              : storedSha;
      watermarkSealOk =
          verifyCompactCode(storedWatermarkSeal, sealAnchorHex) ||
              verifyCompactCode(storedWatermarkSeal, storedSha);
    }

    final sealsBroken = !captureOk ||
        !metaOk ||
        (watermarkSealOk == false);
    if (sealsBroken) {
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
        watermarkSealValid: watermarkSealOk,
        checkedAt: checkedAt,
        detail: AppStrings.t(
          'Metadata hoặc niêm phong không khớp.',
          'Metadata or seal does not match.',
        ),
      );
    }

    if (hmacOk != true) {
      return MediaIntegrityReport(
        status: IntegrityStatus.unsealed,
        liveSha256: liveSha256,
        storedSha256: storedSha,
        originalLiveSha256: origLiveSha,
        originalStoredSha256: origStoredSha,
        originalValid: origValid,
        captureSealValid: captureOk,
        metadataSealValid: metaOk,
        hmacValid: hmacOk,
        watermarkSealValid: watermarkSealOk,
        checkedAt: checkedAt,
        detail: AppStrings.t(
          'Tệp và thông số nguyên vẹn, nhưng khóa thiết bị đã đổi (do cài lại app).',
          'File and metadata are intact, but the device key changed (e.g. after reinstalling the app).',
        ),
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
      watermarkSealValid: watermarkSealOk,
      checkedAt: checkedAt,
      detail: AppStrings.t(
        'Toàn vẹn tệp và niêm phong metadata hợp lệ.',
        'File integrity and metadata seal are valid.',
      ),
    );
  }

  /// Verify a saved media file's cryptographic integrity AND check that a
  /// user-supplied or OCR-read [compactCode] (e.g. `SHA:XXXX-XXXX-XXXX-XXXX`)
  /// matches the file's sealed SHA-256, pre-watermark raw SHA-256, capture
  /// seal, or device HMAC prefix.
  Future<MediaIntegrityReport> verifyMediaWithCompactCode(
    File file,
    String compactCode, {
    int bits = 80,
  }) async {
    final baseReport = await verifyMediaIntegrity(file);
    if (baseReport.status != IntegrityStatus.verified) {
      return baseReport;
    }

    final cleanCode = compactCode.trim();
    if (cleanCode.isEmpty) {
      return MediaIntegrityReport(
        status: IntegrityStatus.metadataTampered,
        liveSha256: baseReport.liveSha256,
        storedSha256: baseReport.storedSha256,
        originalLiveSha256: baseReport.originalLiveSha256,
        originalStoredSha256: baseReport.originalStoredSha256,
        originalValid: baseReport.originalValid,
        captureSealValid: baseReport.captureSealValid,
        metadataSealValid: baseReport.metadataSealValid,
        hmacValid: baseReport.hmacValid,
        chainValid: baseReport.chainValid,
        watermarkSealValid: false,
        checkedAt: DateTime.now(),
        detail: AppStrings.t(
          'Mã xác thực rút gọn rỗng.',
          'Verification code is empty.',
        ),
      );
    }

    final meta = await loadMediaMetadata(file, bypassCache: true);
    final candidates = <String>[
      if (baseReport.liveSha256 != null) baseReport.liveSha256!,
      if (baseReport.storedSha256 != null) baseReport.storedSha256!,
      if (meta?.originalSha256 != null) meta!.originalSha256!,
      if (meta?.captureSealSha256 != null) meta!.captureSealSha256!,
      if (meta?.deviceHmacSha256 != null) meta!.deviceHmacSha256!,
    ];

    var matched = candidates.any(
      (hex) => verifyCompactCode(cleanCode, hex, bits: bits),
    );

    if (!matched &&
        meta?.captureSealSha256 != null &&
        meta?.metadataSealSha256 != null &&
        _hexPattern.hasMatch(cleanCode.toUpperCase())) {
      final hmacMatch = await _verifyHmacPayload(
        _hmacPayloadFor(
          meta!.captureSealSha256!,
          meta.metadataSealSha256!,
          baseReport.storedSha256,
        ),
        cleanCode,
        meta.hmacProvider,
        allowCompactPrefix: true,
      );
      matched = hmacMatch == true;
    }

    if (!matched) {
      return MediaIntegrityReport(
        status: IntegrityStatus.metadataTampered,
        liveSha256: baseReport.liveSha256,
        storedSha256: baseReport.storedSha256,
        originalLiveSha256: baseReport.originalLiveSha256,
        originalStoredSha256: baseReport.originalStoredSha256,
        originalValid: baseReport.originalValid,
        captureSealValid: baseReport.captureSealValid,
        metadataSealValid: baseReport.metadataSealValid,
        hmacValid: baseReport.hmacValid,
        chainValid: baseReport.chainValid,
        watermarkSealValid: false,
        checkedAt: DateTime.now(),
        detail: AppStrings.t(
          'Mã xác thực rút gọn không khớp dấu vân tay SHA-256 của tệp.',
          'Verification code does not match the file SHA-256 fingerprint.',
        ),
      );
    }

    return MediaIntegrityReport(
      status: IntegrityStatus.verified,
      liveSha256: baseReport.liveSha256,
      storedSha256: baseReport.storedSha256,
      originalLiveSha256: baseReport.originalLiveSha256,
      originalStoredSha256: baseReport.originalStoredSha256,
      originalValid: baseReport.originalValid,
      captureSealValid: baseReport.captureSealValid,
      metadataSealValid: baseReport.metadataSealValid,
      hmacValid: baseReport.hmacValid,
      chainValid: baseReport.chainValid,
      watermarkSealValid: true,
      checkedAt: DateTime.now(),
      detail: AppStrings.t(
        'Toàn vẹn tệp và mã xác thực rút gọn hợp lệ.',
        'File integrity and verification code are valid.',
      ),
    );
  }

  /// Batch-verify all saved media (or [files]) and compute a manifest SHA-256.
  Future<BatchIntegritySummary> verifyAllMediaIntegrity({
    List<File>? files,
  }) async {
    final targetFiles =
        files ?? await getSavedPhotos(includeDeviceMediaFolders: false);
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
      'watermarkSealCode': meta?.watermarkSealCode,
      'watermarkSealValid': report.watermarkSealValid,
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
    MediaMetadata candidate = updated;
    if (candidate.captureSealSha256 == null ||
        candidate.captureSealSha256!.trim().isEmpty) {
      final existing = await loadMediaMetadata(file, bypassCache: true);
      if (existing?.captureSealSha256 != null &&
          existing!.captureSealSha256!.trim().isNotEmpty) {
        candidate = candidate.copyWith(
          captureSealSha256: existing.captureSealSha256,
        );
      }
    }
    final sealed = await _resealMetadataAfterNoteEdit(candidate);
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

        final parentNorm = entity.parent.path.replaceAll('\\', '/');
        if (parentNorm == rootNormalized &&
            fileLen > 0 &&
            _isUserVisibleMediaPath(entity.path)) {
          if (isVideo(entity.path)) {
            videoCount++;
          } else {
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

  static bool _isUserVisibleMediaPath(String path) {
    final lower = path.toLowerCase();
    final slash = math.max(lower.lastIndexOf('/'), lower.lastIndexOf('\\'));
    final fileName = slash >= 0 ? lower.substring(slash + 1) : lower;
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
  }

  /// Helper to check if a file path is a video (.mp4 or .mov).
  static bool isVideo(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') || lower.endsWith('.mov');
  }

  /// Returns true if [path] belongs to Fulook's own captures (app sandbox or
  /// Fulook public album folders / IMG_ / VID_ naming).
  static bool isFulookCapturedPath(String path) {
    final lower = path.toLowerCase();
    return lower.contains('fulook_photos') ||
        lower.contains('/fulook/') ||
        lower.contains('\\fulook\\');
  }

  /// Helper to check if a file is a video.
  static bool isVideoFile(File file) => isVideo(file.path);

  /// List all saved photos and videos from top-level local storage (or Web
  /// memory store), sorted newest first. Strictly skips `Originals/` &
  /// `Reports/` subdirectories and `.meta.json`/`.pdf` files.
  Future<List<File>> getSavedPhotos({
    bool includeDeviceMediaFolders = true,
  }) async {
    try {
      final dir = await _photosDirectory;
      if (!await dir.exists()) return [];

      for (int attempt = 0; attempt < 2; attempt++) {
        final startEpoch = _cacheMutationEpoch;
        final entities =
            await dir.list(recursive: false, followLinks: false).toList();
        final candidateFiles = entities
            .whereType<File>()
            .where((f) => _isUserVisibleMediaPath(f.path))
            .toList();

        // Also recover photos/videos saved in public Android album folders
        // (survives app uninstall/reinstall when media permission is granted).
        if (Platform.isAndroid) {
          final seenNames = candidateFiles
              .map((f) {
                final b = f.path.split(RegExp(r'[/\\]')).last.toLowerCase();
                return b.startsWith('sync_') ? b.substring(5) : b;
              })
              .toSet();
          final publicDirs = <String>[
            '/storage/emulated/0/Pictures/$albumName',
            '/storage/emulated/0/DCIM/$albumName',
            '/storage/emulated/0/Movies/$albumName',
            if (includeDeviceMediaFolders) ...[
              '/storage/emulated/0/DCIM/Camera',
              '/storage/emulated/0/Pictures',
            ],
          ];
          for (final publicDirPath in publicDirs) {
            try {
              final pubDir = Directory(publicDirPath);
              if (!await pubDir.exists()) continue;
              int scannedInDir = 0;
              await for (final entity in pubDir.list(
                recursive: false,
                followLinks: false,
              )) {
                if (entity is! File) continue;
                if (!_isUserVisibleMediaPath(entity.path)) continue;
                final rawName =
                    entity.path.split(RegExp(r'[/\\]')).last.toLowerCase();
                final name =
                    rawName.startsWith('sync_') ? rawName.substring(5) : rawName;
                if (seenNames.add(name)) {
                  candidateFiles.add(entity);
                  scannedInDir++;
                  if (scannedInDir >= 200) break;
                }
              }
            } catch (_) {
              // Ignore if scoped storage denies access without media permission.
            }
          }
          try {
            final msPaths = await _dcimSyncCh.invokeListMethod<String>(
              'listDcimAlbumPaths',
              {'album': albumName},
            );
            if (msPaths != null) {
              for (final p in msPaths) {
                if (!_isUserVisibleMediaPath(p)) continue;
                final f = File(p);
                final rawBase = p.split(RegExp(r'[/\\]')).last.toLowerCase();
                final base =
                    rawBase.startsWith('sync_') ? rawBase.substring(5) : rawBase;
                if (seenNames.add(base) && await f.exists()) {
                  candidateFiles.add(f);
                }
              }
            }
          } catch (_) {}
        }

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
          _cachedPhotosIncludesDeviceFolders = includeDeviceMediaFolders;
          return result;
        }
        if (attempt == 1) {
          return (_cachedPhotos != null &&
                  (!includeDeviceMediaFolders ||
                      _cachedPhotosIncludesDeviceFolders))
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
    if (bytes.length > 256 * 1024) {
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
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  }

  Future<DateTime> _resolveFallbackTimestamp(File file) async {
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
    Rect? normalizedRect,
    bool createSidecarIfMissing = false,
  }) async {
    if (op == _PhotoTransformOp.cropAspectRatio &&
        cropRatio == CameraAspectRatio.ratioFull) {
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
        normalizedRect: normalizedRect,
      ),
    );
    if (outBytes == null || outBytes.isEmpty) return null;

    await _writeBytesAtomically(file, outBytes);
    _bumpMediaVersion();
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
                    normalizedRect: normalizedRect,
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

  /// Crop a saved photo to an exact normalized `[0..1]` rectangle chosen by
  /// the user in the interactive crop editor.
  Future<File?> cropPhotoNormalizedRect(File file, Rect normalizedRect) async {
    try {
      return await _applyPhotoTransform(
        file,
        _PhotoTransformOp.cropNormalizedRect,
        normalizedRect: normalizedRect,
        createSidecarIfMissing: true,
      );
    } catch (e) {
      debugPrint('StorageService cropPhotoNormalizedRect error: $e');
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
        appName: 'FULOOK',
        showAppName: baseMeta?.showAppName ?? true,
        customNote: AppStrings.t(
          'Đối chiếu Trước – Sau',
          'Before – After Comparison',
        ),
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
    try {
      final MediaMetadata? existing;
      final int oldLen;
      Uint8List? sourceBytes;
      bool usedOriginalFile = false;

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
      if (sourceBytes.isEmpty) return null;

      final DateTime timestamp =
          existing?.timestamp ?? await _resolveFallbackTimestamp(photoFile);

      Position? pos;
      final lat = existing?.latitude;
      final lng = existing?.longitude;
      if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
        final needsGeoidOffset =
            defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.macOS;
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
          heading: existing?.heading ?? -1.0,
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

      final String canonicalSourceSha =
          _normalizeOptionalHex(existing?.originalSha256) ??
              await _hashBytesInMemory(sourceBytes);

      String? shortHash;
      if (settings.showWatermark && settings.showHash) {
        shortHash = shortSha256(canonicalSourceSha);
      }
      final shouldClearSealCode =
          usedOriginalFile && (!settings.showWatermark || !settings.showHash);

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

      await _writeBytesAtomically(photoFile, stampedBytes);
      _bumpMediaVersion();
      _adjustCachedStats(deltaBytes: stampedBytes.length - oldLen);

      final newHash = await _hashBytes(photoFile, stampedBytes);
      final updatedMeta = await _sealNewCaptureMetadata(
        (existing ?? MediaMetadata(timestamp: timestamp)).copyWith(
          burnedIn: nextBurnedIn,
          sha256Hash: newHash,
          originalSha256: canonicalSourceSha,
          watermarkSealCode: shortHash,
          clearWatermarkSealCode: shouldClearSealCode,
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
  Future<bool> deletePhoto(
    File photoFile, {
    bool syncDcimDelete = true,
  }) async {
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

    if (deleted) {
      unawaited(GalleryAlbumService.instance.removePathEverywhere(photoFile.path));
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

    if (deleted) {
      _bumpMediaVersion();
      _removeCachedPhoto(photoFile.path);
      _removeMetaCache(photoFile.path);
      _embeddedRecoveredPaths.remove(key);
      if (wasInCache || removedBytes > 0) {
        _adjustCachedStats(
          deltaBytes: -removedBytes,
          deltaPhotos: wasVideo ? 0 : -1,
          deltaVideos: wasVideo ? -1 : 0,
        );
      }
      unawaited(
        getSavedPhotos(includeDeviceMediaFolders: false)
            .then(
              (files) => DailyReminderService.instance
                  .reconcileTodayCountFromFiles(files, isVideoFile),
            )
            .then((_) => DailyReminderService.instance.refreshAndReschedule())
            .catchError((Object _) {}),
      );
    }

    if (syncDcimDelete && Platform.isAndroid) {
      final sepIdx = math.max(
        photoFile.path.lastIndexOf('/'),
        photoFile.path.lastIndexOf('\\'),
      );
      final fileName = sepIdx >= 0
          ? photoFile.path.substring(sepIdx + 1)
          : photoFile.path;
      if (fileName.isNotEmpty) {
        unawaited(
          _dcimSyncCh
              .invokeMethod<int>('deleteFromDcimAlbum', {
                'fileNames': [fileName, 'sync_$fileName'],
                'album': 'Fulook',
              })
              .then((_) {})
              .catchError((_) {}),
        );
      }
      if (archivedOriginalPath != null && archivedOriginalPath.isNotEmpty) {
        final origSep = math.max(
          archivedOriginalPath.lastIndexOf('/'),
          archivedOriginalPath.lastIndexOf('\\'),
        );
        final origName = origSep >= 0
            ? archivedOriginalPath.substring(origSep + 1)
            : archivedOriginalPath;
        if (origName.isNotEmpty) {
          unawaited(
            _dcimSyncCh
                .invokeMethod<int>('deleteFromDcimAlbum', {
                  'fileNames': [origName, 'sync_$origName'],
                  'album': 'Fulook_Originals',
                })
                .then((_) {})
                .catchError((_) {}),
          );
        }
      }
    }

    return deleted;
  }

  /// Batch-deletes multiple media files and consolidates Android MediaStore
  /// DCIM deletion into ONE request so Android 11+ system dialogs never collide.
  Future<List<File>> deletePhotos(List<File> files) async {
    final deletedFiles = <File>[];
    final dcimNames = <String>{};
    final dcimOriginalNames = <String>{};
    for (final file in files) {
      String? origPath;
      if (Platform.isAndroid) {
        try {
          origPath = (await loadMediaMetadata(file))?.originalPath;
        } catch (_) {}
      }
      final ok = await deletePhoto(file, syncDcimDelete: false);
      if (!ok) continue;
      deletedFiles.add(file);
      if (Platform.isAndroid) {
        final sepIdx = math.max(
          file.path.lastIndexOf('/'),
          file.path.lastIndexOf('\\'),
        );
        final fileName =
            sepIdx >= 0 ? file.path.substring(sepIdx + 1) : file.path;
        if (fileName.isNotEmpty) {
          dcimNames.add(fileName);
          dcimNames.add('sync_$fileName');
        }
        if (origPath != null && origPath.isNotEmpty) {
          final origSep = math.max(
            origPath.lastIndexOf('/'),
            origPath.lastIndexOf('\\'),
          );
          final origName =
              origSep >= 0 ? origPath.substring(origSep + 1) : origPath;
          if (origName.isNotEmpty) {
            dcimOriginalNames.add(origName);
            dcimOriginalNames.add('sync_$origName');
          }
        }
      }
    }
    if (Platform.isAndroid && dcimOriginalNames.isNotEmpty) {
      unawaited(
        _dcimSyncCh
            .invokeMethod<int>('deleteFromDcimAlbum', {
              'fileNames': dcimOriginalNames.toList(),
              'album': 'Fulook_Originals',
            })
            .then((_) {})
            .catchError((_) {}),
      );
    }
    if (Platform.isAndroid && dcimNames.isNotEmpty) {
      unawaited(
        _dcimSyncCh
            .invokeMethod<int>('deleteFromDcimAlbum', {
              'fileNames': dcimNames.toList(),
              'album': 'Fulook',
            })
            .then((_) {})
            .catchError((_) {}),
      );
    }
    return deletedFiles;
  }

  /// Save raw image bytes (Web or IO) with optional [metadata].
  Future<File> savePhotoBytes(
    Uint8List bytes, {
    MediaMetadata? metadata,
    File? originalRawFile,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final tmpFile = File(
      '${tmpDir.path}${Platform.pathSeparator}fulook_frame_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await tmpFile.writeAsBytes(bytes, flush: true);
    try {
      return await savePhoto(
        tmpFile,
        metadata: metadata,
        originalRawFile: originalRawFile,
      );
    } finally {
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
    }
  }

  /// Extract a JPEG frame from [videoPath] at [positionMs] using Android
  /// MediaMetadataRetriever or iOS AVAssetImageGenerator.
  Future<Uint8List?> extractVideoFrame(
    String videoPath,
    int positionMs, {
    int? maxWidth,
  }) async {
    if (!(Platform.isAndroid || Platform.isIOS)) return null;
    try {
      return await _dcimSyncCh.invokeMethod<Uint8List>('extractVideoFrame', {
        'videoPath': videoPath,
        'positionMs': positionMs,
        'maxWidth': ?maxWidth,
      });
    } catch (_) {
      return null;
    }
  }

  /// Return count and total bytes of unwatermarked originals in `Fulook/Originals`.
  Future<({int count, int bytes})> getOriginalsStats() async {
    try {
      final origDir = await _originalsDirectory;
      if (!await origDir.exists()) return (count: 0, bytes: 0);
      int count = 0;
      int bytes = 0;
      await for (final entity in origDir.list(followLinks: false)) {
        if (entity is File) {
          count += 1;
          try {
            bytes += await entity.length();
          } catch (_) {}
        }
      }
      return (count: count, bytes: bytes);
    } catch (_) {
      return (count: 0, bytes: 0);
    }
  }

  /// Delete all archived raw originals in `Fulook/Originals` while preserving
  /// stamped photos, videos, and `.meta.json` sidecars.
  Future<({int count, int bytes})> purgeAllOriginals() async {
    int removedCount = 0;
    int removedBytes = 0;
    try {
      final origDir = await _originalsDirectory;
      if (!await origDir.exists()) return (count: 0, bytes: 0);
      await for (final entity in origDir.list(followLinks: false)) {
        if (entity is File) {
          int len = 0;
          try {
            len = await entity.length();
          } catch (_) {}
          try {
            await entity.delete();
            removedCount += 1;
            removedBytes += len;
          } catch (_) {}
        }
      }
      if (removedBytes > 0) {
        _adjustCachedStats(deltaBytes: -removedBytes);
      }
    } catch (_) {}
    return (count: removedCount, bytes: removedBytes);
  }

  /// Delete a photo or video by file path.
  Future<bool> deletePhotoByPath(String path) async {
    return deletePhoto(File(path));
  }

  static const String _portableMetaPrefix = 'FULOOK1:';

  /// Embeds [metadata] as a portable UTF-8 JSON payload inside JPEG `COM`
  /// (`0xFF 0xFE`) or PNG `tEXt` chunk so details survive uninstall/reinstall
  /// and cross-device file transfers.
  static Uint8List embedFulookMetadataInImageBytes(
    Uint8List bytes,
    MediaMetadata metadata,
  ) {
    try {
      final jsonStr = jsonEncode(metadata.toMap());
      final payload = utf8.encode('$_portableMetaPrefix$jsonStr');
      if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
        if (payload.length + 2 > 0xFFFF) return bytes;
        // Insert COM after leading APP0 (JFIF) / APP1 (Exif) markers so strict
        // EXIF/JFIF decoders still see APP0/APP1 immediately following SOI.
        int insertAt = 2;
        while (insertAt + 4 <= bytes.length && bytes[insertAt] == 0xFF) {
          final marker = bytes[insertAt + 1];
          if (marker != 0xE0 && marker != 0xE1) break;
          final len = (bytes[insertAt + 2] << 8) | bytes[insertAt + 3];
          if (len < 2 || insertAt + 2 + len > bytes.length) break;
          insertAt += 2 + len;
        }
        final segLen = payload.length + 2;
        final out = BytesBuilder(copy: false);
        out.add(bytes.sublist(0, insertAt));
        out.addByte(0xFF);
        out.addByte(0xFE);
        out.addByte((segLen >> 8) & 0xFF);
        out.addByte(segLen & 0xFF);
        out.add(payload);
        out.add(bytes.sublist(insertAt));
        return out.toBytes();
      }
      if (bytes.length >= 16 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        int iendOffset = -1;
        int offset = 8;
        while (offset + 12 <= bytes.length) {
          final len = (bytes[offset] << 24) |
              (bytes[offset + 1] << 16) |
              (bytes[offset + 2] << 8) |
              bytes[offset + 3];
          final isIend = bytes[offset + 4] == 0x49 &&
              bytes[offset + 5] == 0x45 &&
              bytes[offset + 6] == 0x4E &&
              bytes[offset + 7] == 0x44;
          if (isIend) {
            iendOffset = offset;
            break;
          }
          if (len < 0 || offset + 12 + len > bytes.length) break;
          offset += 12 + len;
        }
        if (iendOffset > 8) {
          final chunkData = utf8.encode('FULOOK1\x00$jsonStr');
          final typeBytes = const [0x74, 0x45, 0x58, 0x74];
          final crc = _pngCrc32([...typeBytes, ...chunkData]);
          final out = BytesBuilder(copy: false);
          out.add(bytes.sublist(0, iendOffset));
          final dLen = chunkData.length;
          out.add([
            (dLen >> 24) & 0xFF,
            (dLen >> 16) & 0xFF,
            (dLen >> 8) & 0xFF,
            dLen & 0xFF,
          ]);
          out.add(typeBytes);
          out.add(chunkData);
          out.add([
            (crc >> 24) & 0xFF,
            (crc >> 16) & 0xFF,
            (crc >> 8) & 0xFF,
            crc & 0xFF,
          ]);
          out.add(bytes.sublist(iendOffset));
          return out.toBytes();
        }
      }
    } catch (_) {}
    return bytes;
  }

  static int _pngCrc32(List<int> data) {
    int crc = 0xFFFFFFFF;
    for (final b in data) {
      crc ^= b;
      for (int i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  /// Strips the embedded `FULOOK1:` JPEG `COM` or PNG `tEXt` metadata chunk
  /// if present so integrity verification can compare against the pre-embed hash.
  static Uint8List? stripFulookEmbeddedMetadataFromBytes(Uint8List bytes) {
    try {
      if (bytes.length >= 6 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
        int i = 2;
        while (i + 3 < bytes.length) {
          if (bytes[i] != 0xFF) {
            i++;
            continue;
          }
          final segStart = i;
          while (i < bytes.length && bytes[i] == 0xFF) {
            i++;
          }
          if (i >= bytes.length) break;
          final marker = bytes[i];
          i++;
          if (marker == 0xD9 || marker == 0xDA) break;
          if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
          if (i + 1 >= bytes.length) break;
          final segLen = (bytes[i] << 8) | bytes[i + 1];
          if (segLen < 2 || i + segLen > bytes.length) break;
          if (marker == 0xFE) {
            final payload = bytes.sublist(i + 2, i + segLen);
            final text = utf8.decode(payload, allowMalformed: true);
            if (text.startsWith(_portableMetaPrefix)) {
              final out = BytesBuilder(copy: false);
              out.add(bytes.sublist(0, segStart));
              out.add(bytes.sublist(i + segLen));
              return out.toBytes();
            }
          }
          i += segLen;
        }
      } else if (bytes.length >= 16 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        int offset = 8;
        while (offset + 12 <= bytes.length) {
          final len = (bytes[offset] << 24) |
              (bytes[offset + 1] << 16) |
              (bytes[offset + 2] << 8) |
              bytes[offset + 3];
          if (len < 0 || offset + 12 + len > bytes.length) break;
          final isText = bytes[offset + 4] == 0x74 &&
              bytes[offset + 5] == 0x45 &&
              bytes[offset + 6] == 0x58 &&
              bytes[offset + 7] == 0x74;
          if (isText && len >= 8) {
            final chunkData = bytes.sublist(offset + 8, offset + 8 + len);
            final nulIdx = chunkData.indexOf(0);
            if (nulIdx > 0 &&
                utf8.decode(chunkData.sublist(0, nulIdx), allowMalformed: true) ==
                    'FULOOK1') {
              final out = BytesBuilder(copy: false);
              out.add(bytes.sublist(0, offset));
              out.add(bytes.sublist(offset + 12 + len));
              return out.toBytes();
            }
          }
          offset += 12 + len;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Extracts portable [MediaMetadata] embedded in JPEG `COM` or PNG `tEXt`.
  static MediaMetadata? extractFulookMetadataFromImageBytes(Uint8List bytes) {
    try {
      if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
        int i = 2;
        while (i + 3 < bytes.length) {
          if (bytes[i] != 0xFF) {
            i++;
            continue;
          }
          while (i < bytes.length && bytes[i] == 0xFF) {
            i++;
          }
          if (i >= bytes.length) break;
          final marker = bytes[i++];
          if (marker == 0xD9 || marker == 0xDA) break;
          if (marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7)) continue;
          if (i + 1 >= bytes.length) break;
          final segLen = (bytes[i] << 8) | bytes[i + 1];
          if (segLen < 2 || i + segLen > bytes.length) break;
          if (marker == 0xFE) {
            final payload = utf8.decode(
              bytes.sublist(i + 2, i + segLen),
              allowMalformed: true,
            );
            if (payload.startsWith(_portableMetaPrefix)) {
              final rawJson = payload.substring(_portableMetaPrefix.length);
              final decoded = jsonDecode(rawJson);
              if (decoded is Map<String, dynamic>) {
                return MediaMetadata.fromMap(decoded);
              }
            }
          }
          i += segLen;
        }
      } else if (bytes.length >= 16 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        int offset = 8;
        while (offset + 12 <= bytes.length) {
          final len = (bytes[offset] << 24) |
              (bytes[offset + 1] << 16) |
              (bytes[offset + 2] << 8) |
              bytes[offset + 3];
          if (len < 0 || offset + 12 + len > bytes.length) break;
          final isText = bytes[offset + 4] == 0x74 &&
              bytes[offset + 5] == 0x45 &&
              bytes[offset + 6] == 0x58 &&
              bytes[offset + 7] == 0x74;
          if (isText) {
            final text = utf8.decode(
              bytes.sublist(offset + 8, offset + 8 + len),
              allowMalformed: true,
            );
            const pngPrefix = 'FULOOK1\x00';
            if (text.startsWith(pngPrefix)) {
              final decoded = jsonDecode(text.substring(pngPrefix.length));
              if (decoded is Map<String, dynamic>) {
                return MediaMetadata.fromMap(decoded);
              }
            }
          }
          offset += 12 + len;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Reads portable embedded [MediaMetadata] directly from [file].
  static Future<MediaMetadata?> extractFulookMetadataFromFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return extractFulookMetadataFromImageBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  /// Removes stale temporary capture/render files (`fulook_*`) older than 24h
  /// from the system temp/cache directory so low-storage devices stay clean.
  Future<int> cleanupStaleTempFiles({
    Duration maxAge = const Duration(hours: 24),
  }) async {
    int removed = 0;
    try {
      final tmp = await getTemporaryDirectory();
      if (!await tmp.exists()) return 0;
      final cutoff = DateTime.now().subtract(maxAge);
      await for (final entity in tmp.list(recursive: false, followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (!name.startsWith('fulook_cap_') &&
            !name.startsWith('fulook_stamped_') &&
            !name.startsWith('fulook_compare_') &&
            !name.startsWith('fulook_vid_') &&
            !name.startsWith('fulook_wm_overlay_') &&
            !name.startsWith('fulook_map_overlay_') &&
            !name.startsWith('fulook_compass_overlay_') &&
            !name.startsWith('fulook_frame_') &&
            !name.startsWith('fulook_exif_')) {
          continue;
        }
        try {
          final modified = await entity.lastModified();
          if (modified.isBefore(cutoff)) {
            await entity.delete();
            removed++;
          }
        } catch (_) {}
      }
      final syncDir = Directory('${tmp.path}/fulook_sync');
      if (await syncDir.exists()) {
        await for (final entity in syncDir.list(recursive: false, followLinks: false)) {
          if (entity is! File) continue;
          try {
            final modified = await entity.lastModified();
            if (modified.isBefore(cutoff)) {
              await entity.delete();
              removed++;
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
    return removed;
  }

  Future<File> _pendingCapturesFile() async {
    final base = await _photosDirectory;
    return File('${base.path}/pending_captures.json');
  }

  Future<void> _pendingCapturesLock = Future<void>.value();

  Future<T> _withPendingCapturesLock<T>(Future<T> Function() action) {
    final next = _pendingCapturesLock.then((_) => action(), onError: (_) => action());
    _pendingCapturesLock = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _writePendingCapturesAtomically(
    File f,
    List<Map<String, dynamic>> list,
  ) async {
    final tmp = File('${f.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
    await tmp.writeAsString(jsonEncode(list), flush: true);
    await tmp.rename(f.path);
  }

  Future<void> enqueuePendingCapture(Map<String, dynamic> entry) {
    return _withPendingCapturesLock(() async {
      try {
        final f = await _pendingCapturesFile();
        final list = await getPendingCaptures();
        final rawPath = entry['rawFilePath']?.toString();
        if (rawPath == null || rawPath.isEmpty) return;
        list.removeWhere((e) => e['rawFilePath'] == rawPath);
        list.add(entry);
        await _writePendingCapturesAtomically(f, list);
      } catch (_) {}
    });
  }

  Future<void> dequeuePendingCapture(String rawFilePath) {
    return _withPendingCapturesLock(() async {
      try {
        final f = await _pendingCapturesFile();
        if (!await f.exists()) return;
        final list = await getPendingCaptures();
        list.removeWhere((e) => e['rawFilePath'] == rawFilePath);
        if (list.isEmpty) {
          await f.delete();
        } else {
          await _writePendingCapturesAtomically(f, list);
        }
      } catch (_) {}
    });
  }

  Future<List<Map<String, dynamic>>> getPendingCaptures() async {
    try {
      final f = await _pendingCapturesFile();
      if (!await f.exists()) return [];
      final raw = await f.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
