import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import '../models/settings_model.dart';

/// Recorded GPS, compass, timestamp, and watermark metadata persisted alongside
/// captured videos as `<videoPath>.meta.json`.
@immutable
class VideoMetadata {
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

  const VideoMetadata({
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
  });

  VideoMetadata copyWith({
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
  }) {
    return VideoMetadata(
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
    };
  }

  factory VideoMetadata.fromMap(Map<String, dynamic> map) {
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

    return VideoMetadata(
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
    );
  }

  String toJson() => jsonEncode(toMap());

  factory VideoMetadata.fromJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is Map<String, dynamic>) {
      return VideoMetadata.fromMap(decoded);
    }
    throw const FormatException('Invalid VideoMetadata JSON');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VideoMetadata &&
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
          burnedIn == other.burnedIn;

  @override
  int get hashCode => Object.hash(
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
      );
}

/// Service responsible for local device storage and photo gallery synchronization.
/// 100% offline, zero server dependency.
class StorageService {
  static final StorageService instance = StorageService._();
  StorageService._();

  factory StorageService() => instance;

  static const String albumName = 'Fulook';

  /// Sidecar metadata path for a given media file path.
  static String metadataPathFor(String mediaPath) => '$mediaPath.meta.json';

  /// Get the dedicated local directory where Fulook photos and videos are stored.
  Future<Directory> get _photosDirectory async {
    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory('${appDir.path}/Fulook');
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }
    return photosDir;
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

  /// Save photo file to app directory and into the native device Photo Gallery/Album.
  Future<File> savePhoto(File imageFile) async {
    if (kIsWeb) return imageFile;
    final dir = await _photosDirectory;
    final ext = await _detectImageExtension(imageFile);
    final destinationPath = await _uniquePath(dir, 'FUL', ext);

    // Copy stamped photo to permanent app storage
    final savedFile = await imageFile.copy(destinationPath);

    // Save directly to the device native photo album asynchronously in background (zero UI blocking)
    try {
      Gal.putImage(savedFile.path, album: albumName).catchError((Object e) {
        // Graceful fallback: file is preserved in app storage even if Gal permission is missing
        debugPrint(
            'StorageService: Gal.putImage warning (offline save persisted): $e');
      });
    } catch (e) {
      debugPrint('StorageService: Gal.putImage sync warning: $e');
    }

    return savedFile;
  }

  /// Save recorded video file to app directory, optionally persist sidecar
  /// [metadata] as `<savedPath>.meta.json`, and sync into the native device album.
  Future<File> saveVideo(File videoFile, {VideoMetadata? metadata}) async {
    if (kIsWeb) return videoFile;
    final dir = await _photosDirectory;
    final destinationPath = await _uniquePath(dir, 'VID', 'mp4');

    // Copy video to permanent app storage
    final savedFile = await videoFile.copy(destinationPath);

    // Persist sidecar metadata JSON if provided
    if (metadata != null) {
      try {
        final metaFile = File(metadataPathFor(savedFile.path));
        await metaFile.writeAsString(metadata.toJson(), flush: true);
      } catch (e) {
        debugPrint('StorageService: Failed to write video metadata sidecar: $e');
      }
    }

    // Save directly to the device native video album asynchronously in background (zero UI blocking)
    try {
      Gal.putVideo(savedFile.path, album: albumName).catchError((Object e) {
        // Graceful fallback: file is preserved in app storage even if Gal permission is missing
        debugPrint(
            'StorageService: Gal.putVideo warning (offline save persisted): $e');
      });
    } catch (e) {
      debugPrint('StorageService: Gal.putVideo sync warning: $e');
    }

    return savedFile;
  }

  /// Load sidecar [VideoMetadata] from `<videoFile.path>.meta.json` if present.
  Future<VideoMetadata?> loadVideoMetadata(File videoFile) async {
    if (kIsWeb) return null;
    try {
      final metaFile = File(metadataPathFor(videoFile.path));
      if (!await metaFile.exists()) return null;
      final raw = await metaFile.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return VideoMetadata.fromMap(decoded);
      }
      return null;
    } catch (e) {
      debugPrint('StorageService loadVideoMetadata error: $e');
      return null;
    }
  }

  /// Helper to check if a file path is a video (.mp4 or .mov).
  static bool isVideo(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') || lower.endsWith('.mov');
  }

  /// Helper to check if a file is a video.
  static bool isVideoFile(File file) => isVideo(file.path);

  /// List all saved photos and videos from local storage, sorted newest first.
  /// Sidecar `.meta.json` files are always excluded.
  Future<List<File>> getSavedPhotos() async {
    if (kIsWeb) return [];
    try {
      final dir = await _photosDirectory;
      if (!await dir.exists()) return [];

      final entities = await dir.list(followLinks: false).toList();
      final files = entities.whereType<File>().where((f) {
        final lower = f.path.toLowerCase();
        if (lower.endsWith('.meta.json') || lower.endsWith('.json')) {
          return false;
        }
        return lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.png') ||
            lower.endsWith('.mp4') ||
            lower.endsWith('.mov');
      }).toList();

      // Pre-fetch modified timestamps once per file (avoids O(N log N) sync syscalls)
      final entries = await Future.wait(
        files.map((f) async {
          DateTime modified;
          try {
            modified = await f.lastModified();
          } catch (_) {
            modified = DateTime.fromMillisecondsSinceEpoch(0);
          }
          return (file: f, modified: modified);
        }),
      );

      // Sort descending by last modified date (newest first), tie-break by path
      entries.sort((a, b) {
        final cmp = b.modified.compareTo(a.modified);
        if (cmp != 0) return cmp;
        return b.file.path.compareTo(a.file.path);
      });

      return entries.map((e) => e.file).toList();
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

  /// Delete a photo or video from local app storage, along with its `.meta.json`
  /// sidecar file if present so no orphan files remain.
  Future<bool> deletePhoto(File photoFile) async {
    if (kIsWeb) return true;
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
        await metaFile.delete();
      }
    } catch (e) {
      debugPrint('StorageService deletePhoto sidecar cleanup error: $e');
    }

    return deleted;
  }

  /// Delete a photo or video by file path.
  Future<bool> deletePhotoByPath(String path) async {
    return deletePhoto(File(path));
  }
}
