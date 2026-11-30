import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:gal/gal.dart';

/// Service responsible for local device storage and photo gallery synchronization.
/// 100% offline, zero server dependency.
class StorageService {
  static final StorageService instance = StorageService._();
  StorageService._();

  factory StorageService() => instance;

  static const String albumName = 'Fulook';

  /// Get the dedicated local directory where Fulook photos are stored.
  Future<Directory> get _photosDirectory async {
    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory('${appDir.path}/Fulook');
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }
    return photosDir;
  }

  /// Save photo file to app directory and into the native device Photo Gallery/Album.
  Future<File> savePhoto(File imageFile) async {
    if (kIsWeb) return imageFile;
    final dir = await _photosDirectory;
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final millis = DateTime.now().millisecond;
    final ext = imageFile.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    final fileName = 'FUL_${timestamp}_$millis.$ext';
    final destinationPath = '${dir.path}/$fileName';

    // Copy stamped photo to permanent app storage
    final savedFile = await imageFile.copy(destinationPath);

    // Save directly to the device native photo album asynchronously in background (zero UI blocking)
    Gal.putImage(savedFile.path, album: albumName).catchError((e) {
      // Graceful fallback: file is preserved in app storage even if Gal permission is missing
      debugPrint('StorageService: Gal.putImage warning (offline save persisted): $e');
    });

    return savedFile;
  }

  /// Save recorded video file to app directory and into the native device Photo Gallery/Album.
  Future<File> saveVideo(File videoFile) async {
    if (kIsWeb) return videoFile;
    final dir = await _photosDirectory;
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final millis = DateTime.now().millisecond;
    final fileName = 'VID_${timestamp}_$millis.mp4';
    final destinationPath = '${dir.path}/$fileName';

    // Copy video to permanent app storage
    final savedFile = await videoFile.copy(destinationPath);

    // Save directly to the device native video album asynchronously in background (zero UI blocking)
    Gal.putVideo(savedFile.path, album: albumName).catchError((e) {
      // Graceful fallback: file is preserved in app storage even if Gal permission is missing
      debugPrint('StorageService: Gal.putVideo warning (offline save persisted): $e');
    });

    return savedFile;
  }

  /// Helper to check if a file path is a video (.mp4 or .mov).
  static bool isVideo(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') || lower.endsWith('.mov');
  }

  /// Helper to check if a file is a video.
  static bool isVideoFile(File file) => isVideo(file.path);

  /// List all saved photos and videos from local storage, sorted newest first.
  Future<List<File>> getSavedPhotos() async {
    if (kIsWeb) return [];
    try {
      final dir = await _photosDirectory;
      if (!await dir.exists()) return [];

      final entities = dir.listSync();
      final files = entities
          .whereType<File>()
          .where((f) {
            final ext = f.path.toLowerCase();
            return ext.endsWith('.jpg') ||
                ext.endsWith('.jpeg') ||
                ext.endsWith('.png') ||
                ext.endsWith('.mp4') ||
                ext.endsWith('.mov');
          })
          .toList();

      // Sort descending by last modified date (newest first)
      files.sort((a, b) {
        try {
          return b.lastModifiedSync().compareTo(a.lastModifiedSync());
        } catch (_) {
          return b.path.compareTo(a.path);
        }
      });

      return files;
    } catch (e) {
      debugPrint('StorageService getSavedPhotos error: $e');
      return [];
    }
  }

  /// Get path of the latest captured photo for thumbnail preview.
  Future<String?> getLatestPhotoPath() async {
    if (kIsWeb) return null;
    final photos = await getSavedPhotos();
    if (photos.isNotEmpty) {
      return photos.first.path;
    }
    return null;
  }

  /// Delete a photo from local app storage.
  Future<bool> deletePhoto(File photoFile) async {
    if (kIsWeb) return true;
    try {
      if (await photoFile.exists()) {
        await photoFile.delete();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('StorageService deletePhoto error: $e');
      return false;
    }
  }

  /// Delete a photo or video by file path.
  Future<bool> deletePhotoByPath(String path) async {
    return deletePhoto(File(path));
  }
}
