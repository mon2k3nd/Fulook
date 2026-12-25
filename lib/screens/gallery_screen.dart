import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/report_modal.dart';
import 'package:fulook/services/gallery_album_service.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/logo_picker.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/gallery/gallery_batch_audit_sheet.dart';
import 'package:fulook/widgets/gallery/gallery_video_player.dart';
import 'package:fulook/widgets/gallery/offline_map_view.dart';

String _computeExternalStrippedSha256Isolate(Uint8List bytes) {
  final stripped = StorageService.stripFulookEmbeddedMetadataFromBytes(bytes);
  return StorageService.computeBytesSha256(stripped ?? bytes);
}

enum GalleryViewMode { photos, map }

enum GalleryFilter {
  all,
  fulook,
  favorites,
  photosOnly,
  videos,
  pdfs,
  compare,
  verified,
  project,
  today,
  noted,
}

Widget _buildGalleryPhotoImage(
  File file, {
  Key? key,
  BoxFit fit = BoxFit.cover,
  double? width,
  double? height,
  int? cacheWidth,
  int? cacheHeight,
  ImageFrameBuilder? frameBuilder,
  bool fadeIn = false,
  required ImageErrorWidgetBuilder errorBuilder,
}) {
  final effectiveFrameBuilder =
      frameBuilder ??
      (fadeIn
          ? (
              BuildContext context,
              Widget child,
              int? frame,
              bool wasSynchronouslyLoaded,
            ) {
              if (wasSynchronouslyLoaded) return child;
              return AnimatedOpacity(
                opacity: frame == null ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: child,
              );
            }
          : null);
  return Image.file(
    file,
    key: key,
    fit: fit,
    width: width,
    height: height,
    cacheWidth: cacheWidth,
    cacheHeight: cacheHeight,
    gaplessPlayback: true,
    frameBuilder: effectiveFrameBuilder,
    errorBuilder: errorBuilder,
  );
}

Future<void> _evictGalleryPhotoFileCache(File file) async {
  final provider = FileImage(file);
  try {
    await provider.evict();
  } catch (_) {}
  for (final width in const [144, 160, 320, 640]) {
    try {
      await ResizeImage(provider, width: width).evict();
    } catch (_) {}
  }
}

String _extractFileName(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.isNotEmpty ? parts.last : path;
}

String _formatFileSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}

String _formatVideoDuration(Duration duration) {
  if (duration.inMilliseconds <= 0) return '00:00';
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

String _extractProjectPrefix(String projectName) {
  final trimmed = projectName.trim();
  if (trimmed.isEmpty) return AppStrings.t('Dự án', 'Project');
  final parts = trimmed.split(RegExp(r'\s*[•|—]\s*'));
  final prefix = parts
      .firstWhere((p) => p.trim().isNotEmpty, orElse: () => trimmed)
      .trim();
  return prefix.length <= 18 ? prefix : '${prefix.substring(0, 16)}…';
}

String _extractProjectFilterNeedle(String projectName) {
  final trimmed = projectName.trim();
  if (trimmed.isEmpty) return '';
  final parts = trimmed.split(RegExp(r'\s*[•|—]\s*'));
  return parts
      .firstWhere((p) => p.trim().isNotEmpty, orElse: () => trimmed)
      .trim()
      .toLowerCase();
}

String _shortLocationLabel(MediaMetadata? metadata, DateTime? fallbackDate) {
  final rawAddr = metadata?.address?.trim() ?? '';
  if (rawAddr.isNotEmpty) {
    final firstSegment = rawAddr.split(',').first.trim();
    if (firstSegment.isNotEmpty) return firstSegment;
    return rawAddr;
  }
  final ts = metadata?.timestamp ?? fallbackDate;
  if (ts != null) {
    return DateFormat('dd/MM · HH:mm').format(ts);
  }
  return 'FULOOK';
}

class _VideoGridInfo {
  final Duration? duration;
  final Size? resolution;
  final MediaMetadata? metadata;
  final Uint8List? thumbnailBytes;
  final bool metadataLoaded;
  final bool durationProbed;

  const _VideoGridInfo({
    this.duration,
    this.resolution,
    this.metadata,
    this.thumbnailBytes,
    this.metadataLoaded = false,
    this.durationProbed = false,
  });

  _VideoGridInfo copyWith({
    Duration? duration,
    Size? resolution,
    MediaMetadata? metadata,
    Uint8List? thumbnailBytes,
    bool? metadataLoaded,
    bool? durationProbed,
  }) {
    return _VideoGridInfo(
      duration: duration ?? this.duration,
      resolution: resolution ?? this.resolution,
      metadata: metadata ?? this.metadata,
      thumbnailBytes: thumbnailBytes ?? this.thumbnailBytes,
      metadataLoaded: metadataLoaded ?? this.metadataLoaded,
      durationProbed: durationProbed ?? this.durationProbed,
    );
  }
}

/// Serialized single-concurrency video metadata & duration prober.
class _VideoGridInfoCache {
  static const int _maxCacheEntries = 60;
  static final Map<String, _VideoGridInfo> _cache = {};
  static final Queue<File> _probeQueue = Queue<File>();
  static final Set<String> _queuedPaths = {};
  static final Map<String, List<VoidCallback>> _listeners = {};
  static bool _isProbing = false;
  static bool _isPaused = false;

  static final Map<String, int> _pathGenerations = {};

  static _VideoGridInfo? get(String path) => _cache[path];

  static void addListener(String path, VoidCallback cb) {
    _listeners.putIfAbsent(path, () => []).add(cb);
  }

  static void removeListener(String path, VoidCallback cb) {
    final list = _listeners[path];
    if (list == null) return;
    list.remove(cb);
    if (list.isEmpty) _listeners.remove(path);
  }

  static void _notify(String path) {
    final list = _listeners[path];
    if (list == null) return;
    for (final cb in List<VoidCallback>.from(list)) {
      cb();
    }
  }

  static void _enforceCacheLimit() {
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Releases decoded video thumbnail buffers on OS memory-pressure warnings.
  static void trimMemoryCaches() {
    _cache.removeWhere((path, _) => !_listeners.containsKey(path));
  }

  static void putKnownInfo(
    String path, {
    Duration? duration,
    Size? resolution,
    MediaMetadata? metadata,
    bool? metadataLoaded,
    bool? durationProbed,
  }) {
    final prev = _cache.remove(path) ?? const _VideoGridInfo();
    _cache[path] = prev.copyWith(
      duration: duration,
      resolution: resolution,
      metadata: metadata,
      metadataLoaded:
          metadataLoaded ?? (metadata != null ? true : prev.metadataLoaded),
      durationProbed:
          durationProbed ?? (duration != null ? true : prev.durationProbed),
    );
    _enforceCacheLimit();
    _notify(path);
  }

  static void evict(String path) {
    _pathGenerations[path] = (_pathGenerations[path] ?? 0) + 1;
    _cache.remove(path);
    _queuedPaths.remove(path);
    _probeQueue.removeWhere((f) => f.path == path);
  }

  static void setPaused(bool paused) {
    _isPaused = paused;
    if (!paused) _drainProbeQueue();
  }

  static void cancelPending() {
    _probeQueue.clear();
    _queuedPaths.clear();
  }

  static Future<void> requestInfo(File file) async {
    final path = file.path;
    final gen = _pathGenerations[path] ?? 0;
    final existing = _cache[path];

    if (existing == null || !existing.metadataLoaded) {
      try {
        final meta = await StorageService.instance.loadMediaMetadata(file);
        if ((_pathGenerations[path] ?? 0) != gen) return;
        final current = _cache.remove(path) ?? const _VideoGridInfo();
        _cache[path] = current.copyWith(metadata: meta, metadataLoaded: true);
        _enforceCacheLimit();
        _notify(path);
      } catch (_) {
        if ((_pathGenerations[path] ?? 0) != gen) return;
        final current = _cache.remove(path) ?? const _VideoGridInfo();
        _cache[path] = current.copyWith(metadataLoaded: true);
        _enforceCacheLimit();
        _notify(path);
      }
    }

    final afterMeta = _cache[path];
    if (afterMeta != null && afterMeta.durationProbed) return;

    if (_queuedPaths.add(path)) {
      _probeQueue.add(file);
      _drainProbeQueue();
    }
  }

  static Future<void> _drainProbeQueue() async {
    if (_isProbing || _isPaused || _probeQueue.isEmpty) return;
    _isProbing = true;
    try {
      while (!_isPaused && _probeQueue.isNotEmpty) {
        final file = _probeQueue.removeFirst();
        final path = file.path;
        final gen = _pathGenerations[path] ?? 0;
        _queuedPaths.remove(path);

        final cached = _cache[path];
        if (cached != null && cached.durationProbed) continue;

        Duration? duration;
        Size? resolution;
        Uint8List? thumbBytes;
        VideoPlayerController? controller;
        try {
          if (await file.exists()) {
            if (Platform.isAndroid || Platform.isIOS) {
              thumbBytes = await StorageService.instance
                  .extractVideoFrame(path, 0, maxWidth: 360)
                  .timeout(const Duration(seconds: 2))
                  .catchError((_) => null);
            }
            controller = VideoPlayerController.file(file);
            await controller.initialize().timeout(const Duration(seconds: 3));
            if (controller.value.isInitialized) {
              duration = controller.value.duration;
              resolution = controller.value.size;
            }
          }
        } catch (_) {
        } finally {
          try {
            await controller?.dispose();
          } catch (_) {}
        }

        if ((_pathGenerations[path] ?? 0) != gen) continue;
        final prev = _cache.remove(path) ?? const _VideoGridInfo();
        _cache[path] = prev.copyWith(
          duration: duration,
          resolution: resolution,
          thumbnailBytes: thumbBytes,
          durationProbed: true,
        );
        _enforceCacheLimit();
        _notify(path);
      }
    } finally {
      _isProbing = false;
    }
  }
}

/// Screen 3: Gallery & Offline Coordinate Map.
/// Returns a photo [String] path when user triggers `"Đối chiếu"` Ghost handoff.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  /// Evicts non-visible cached video thumbnails under OS memory pressure.
  static void trimMemoryCaches() => _VideoGridInfoCache.trimMemoryCaches();

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen>
    with WidgetsBindingObserver {
  final StorageService _storageService = StorageService.instance;

  List<File> _photos = [];
  final Map<String, DateTime> _photoDateCache = {};
  final Map<String, MediaMetadata?> _metadataCache = {};

  bool _isLoading = true;
  bool _isSearchOpen = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  int _gridImageRevision = 0;
  int _loadGeneration = 0;

  GalleryViewMode _viewMode = GalleryViewMode.photos;
  GalleryFilter _activeFilter = GalleryFilter.all;
  String? _activeCustomAlbum;
  List<File> _savedPdfs = const [];
  bool _mediaPermissionGranted = true;
  PermissionStatus? _lastMediaPermStatus;
  bool _isRequestingMediaPerm = false;
  bool _sortNewestFirst = true;
  bool _isSelectionMode = false;
  final Set<String> _selectedPaths = {};
  final List<String> _selectionOrder = [];
  bool _isStitching = false;

  final GlobalKey _coachSelectKey = GlobalKey();
  final GlobalKey _coachMapKey = GlobalKey();
  OverlayEntry? _coachOverlayEntry;
  Timer? _coachTimer;
  bool _pendingCoachAfterLoad = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(GalleryAlbumService.instance.load());
    GalleryAlbumService.instance.addListener(_onAlbumServiceChanged);
    _storageService.mediaVersionNotifier
        .addListener(_onStorageMediaVersionChanged);
    unawaited(_checkAndRequestMediaPermission());
    final cached = _storageService.peekCachedPhotos;
    if (cached != null) {
      _photos = cached;
      for (final f in cached) {
        final meta = _storageService.peekCachedMetadata(f.path);
        if (meta != null) {
          _metadataCache[f.path] = meta;
          _photoDateCache[f.path] = meta.timestamp;
          if (StorageService.isVideoFile(f)) {
            _VideoGridInfoCache.putKnownInfo(
              f.path,
              metadata: meta,
              metadataLoaded: true,
            );
          }
        }
      }
      _isLoading = false;
      _loadPhotos(showSpinner: false);
    } else {
      _loadPhotos(showSpinner: true);
    }
    _coachTimer = Timer(
      const Duration(milliseconds: 450),
      _maybeShowGalleryCoachMarks,
    );
  }

  void _removeCoachOverlay() {
    _coachOverlayEntry?.remove();
    _coachOverlayEntry = null;
  }

  Future<void> _maybeShowGalleryCoachMarks() async {
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    if (_isLoading) {
      _pendingCoachAfterLoad = true;
      return;
    }
    _pendingCoachAfterLoad = false;
    if (!await FulookCoachMarksOverlay.shouldShowForScreen('gallery')) return;
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final steps = <CoachMarkStep>[
      if (_coachSelectKey.currentContext != null)
        CoachMarkStep(
          targetKey: _coachSelectKey,
          title: AppStrings.t('Chọn nhiều mục', 'Multi-select'),
          description: AppStrings.t('Chọn nhiều ảnh/video để ghép hoặc xuất PDF', 'Select multiple photos/videos to stitch or export PDF'),
        ),
      if (_coachMapKey.currentContext != null)
        CoachMarkStep(
          targetKey: _coachMapKey,
          title: AppStrings.t('Bản đồ Offline', 'Offline Map'),
          description: AppStrings.t('Mở bản đồ xem vị trí ảnh đã chụp', 'Open map to view captured photo locations'),
        ),
    ];
    if (steps.isEmpty) return;
    await FulookCoachMarksOverlay.markScreenSeen('gallery');
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    _coachOverlayEntry = OverlayEntry(
      builder: (_) => FulookCoachMarksOverlay(
        steps: steps,
        onFinish: _removeCoachOverlay,
      ),
    );
    overlay.insert(_coachOverlayEntry!);
  }

  @override
  void dispose() {
    _coachTimer?.cancel();
    _removeCoachOverlay();
    WidgetsBinding.instance.removeObserver(this);
    GalleryAlbumService.instance.removeListener(_onAlbumServiceChanged);
    _storageService.mediaVersionNotifier
        .removeListener(_onStorageMediaVersionChanged);
    _VideoGridInfoCache.cancelPending();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkAndRequestMediaPermission(fromResume: true));
    }
  }

  void _onAlbumServiceChanged() {
    if (mounted) setState(() {});
  }

  void _onStorageMediaVersionChanged() {
    if (!mounted || _isLoading) return;
    unawaited(_loadPhotos(showSpinner: false));
  }

  int? _cachedAndroidSdkInt;

  Future<int> _getAndroidSdkInt() async {
    if (_cachedAndroidSdkInt != null) return _cachedAndroidSdkInt!;
    try {
      final info = await const MethodChannel('com.fulook.fulook/app_update')
          .invokeMapMethod<String, dynamic>('getAppBuildInfo');
      final sdk = (info?['sdkInt'] as num?)?.toInt();
      if (sdk != null && sdk > 0) {
        _cachedAndroidSdkInt = sdk;
        return sdk;
      }
    } catch (_) {}
    // Default to API 33+ when channel is unavailable so modern scoped-storage
    // devices never show a dead READ_MEDIA_* permission banner.
    return 33;
  }

  Future<void> _checkAndRequestMediaPermission({
    bool userTapped = false,
    bool fromResume = false,
  }) async {
    if (!Platform.isAndroid || _isRequestingMediaPerm) return;
    _isRequestingMediaPerm = true;
    try {
      // Android 13+ (API 33+): Fulook intentionally omits broad READ_MEDIA_*
      // permissions for Google Play compliance and reads its own captures from
      // app-private storage + writes DCIM/Fulook via permissionless MediaStore.
      final sdkInt = await _getAndroidSdkInt();
      if (sdkInt >= 33) {
        _lastMediaPermStatus = PermissionStatus.granted;
        if (mounted && !_mediaPermissionGranted) {
          setState(() => _mediaPermissionGranted = true);
        }
        return;
      }

      // Legacy Android <= 12 (API <= 32): READ_EXTERNAL_STORAGE is declared.
      var status = await Permission.storage.status;
      if (!status.isGranted && !fromResume) {
        if (userTapped && status.isPermanentlyDenied) {
          await _openAppSettingsSafely();
          return;
        }
        status = await Permission.storage.request();
      }
      final granted = status.isGranted || status.isLimited;
      final statusChanged = _lastMediaPermStatus != status;
      _lastMediaPermStatus = status;
      if (mounted) {
        setState(() => _mediaPermissionGranted = granted);
        if (granted && (statusChanged || fromResume)) {
          unawaited(_loadPhotos(showSpinner: false));
        }
      }
    } catch (_) {
    } finally {
      _isRequestingMediaPerm = false;
    }
  }

  Future<void> _openAppSettingsSafely() async {
    try {
      final opened = await openAppSettings();
      if (!opened && mounted) {
        FulookFeedback.showWarning(
          context,
          AppStrings.t('Không thể mở Cài đặt ứng dụng trên thiết bị này', 'Unable to open App Settings on this device'),
        );
      }
    } catch (_) {
      if (mounted) {
        FulookFeedback.showWarning(
          context,
          AppStrings.t('Không thể mở Cài đặt ứng dụng trên thiết bị này', 'Unable to open App Settings on this device'),
        );
      }
    }
  }

  Rect? _shareOriginRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.attached) {
      final origin = box.localToGlobal(Offset.zero);
      if (box.size.width > 0 && box.size.height > 0) {
        return origin & box.size;
      }
    }
    final size = MediaQuery.maybeSizeOf(context);
    if (size == null || size.width <= 0 || size.height <= 0) return null;
    return Rect.fromLTWH(size.width * 0.5 - 1, size.height * 0.5 - 1, 2, 2);
  }

  Future<void> _loadSavedPdfs() async {
    try {
      final pdfs = await _storageService.getSavedPdfs();
      if (mounted) setState(() => _savedPdfs = pdfs);
    } catch (_) {}
  }

  DateTime? _parseCaptureDateFromFilename(String path) {
    final name = _extractFileName(path);
    final match = RegExp(
      r'(?:^|[^\d])(20\d{2})(\d{2})(\d{2})[_-]?(\d{2})(\d{2})(\d{2})(?:[^\d]|$)',
    ).firstMatch(name);
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    final hour = int.tryParse(match.group(4)!);
    final minute = int.tryParse(match.group(5)!);
    final second = int.tryParse(match.group(6)!);
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31) {
      return null;
    }
    return DateTime(year, month, day, hour, minute, second);
  }

  DateTime? _captureDateFor(File file) {
    final meta = _metadataCache[file.path];
    if (meta != null) return meta.timestamp;
    return _parseCaptureDateFromFilename(file.path) ??
        _photoDateCache[file.path];
  }

  Future<void> _loadPhotos({bool showSpinner = false}) async {
    final gen = ++_loadGeneration;
    if (showSpinner && mounted) setState(() => _isLoading = true);
    try {
      final photos = await _storageService.getSavedPhotos();
      if (!mounted || gen != _loadGeneration) return;
      unawaited(_loadSavedPdfs());
      final dateCache = <String, DateTime>{};
      final metaCache = <String, MediaMetadata?>{};

      const int batchSize = 20;
      for (int i = 0; i < photos.length; i += batchSize) {
        if (!mounted || gen != _loadGeneration) return;
        final end = math.min(i + batchSize, photos.length);
        final batch = photos.sublist(i, end);
        await Future.wait(
          batch.map((p) async {
            try {
              if (await p.exists()) {
                dateCache[p.path] = await p.lastModified();
              }
            } catch (_) {}
            try {
              final meta = await _storageService.loadMediaMetadata(p);
              metaCache[p.path] = meta;
              if (meta != null) {
                dateCache[p.path] = meta.timestamp;
                if (StorageService.isVideoFile(p)) {
                  _VideoGridInfoCache.putKnownInfo(
                    p.path,
                    metadata: meta,
                    metadataLoaded: true,
                  );
                }
              }
            } catch (_) {
              metaCache[p.path] = null;
            }
          }),
        );
      }

      if (!mounted || gen != _loadGeneration) return;
      final existingPaths = photos.map((e) => e.path).toSet();
      setState(() {
        _photos = photos;
        _photoDateCache
          ..clear()
          ..addAll(dateCache);
        _metadataCache
          ..clear()
          ..addAll(metaCache);
        _selectedPaths.retainAll(existingPaths);
        _selectionOrder.removeWhere((p) => !existingPaths.contains(p));
        if (_selectedPaths.isEmpty && _isSelectionMode && photos.isEmpty) {
          _isSelectionMode = false;
        }
        _isLoading = false;
      });
      if (_pendingCoachAfterLoad) {
        _pendingCoachAfterLoad = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_maybeShowGalleryCoachMarks());
        });
      }
    } catch (e) {
      debugPrint('GalleryScreen _loadPhotos error: $e');
      if (mounted && gen == _loadGeneration) {
        setState(() {
          _photos = [];
          _photoDateCache.clear();
          _metadataCache.clear();
          _selectedPaths.clear();
          _selectionOrder.clear();
          _isSelectionMode = false;
          _isLoading = false;
        });
        if (_pendingCoachAfterLoad) {
          _pendingCoachAfterLoad = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_maybeShowGalleryCoachMarks());
          });
        }
      }
    }
  }

  List<File> _computeFilteredPhotos(SettingsModel settings) {
    final now = DateTime.now();
    final List<File> byChip;
    if (_activeCustomAlbum != null) {
      byChip = _photos
          .where(
            (f) => GalleryAlbumService.instance.albumContainsPath(
              _activeCustomAlbum!,
              f.path,
            ),
          )
          .toList();
    } else {
      switch (_activeFilter) {
        case GalleryFilter.all:
          byChip = _photos;
          break;
        case GalleryFilter.fulook:
          byChip = _photos
              .where((f) => StorageService.isFulookCapturedPath(f.path))
              .toList();
          break;
        case GalleryFilter.favorites:
          byChip = _photos
              .where((f) => GalleryAlbumService.instance.isFavorite(f.path))
              .toList();
          break;
        case GalleryFilter.photosOnly:
          byChip = _photos.where((f) => !StorageService.isVideoFile(f)).toList();
          break;
        case GalleryFilter.pdfs:
          byChip = const <File>[];
          break;
        case GalleryFilter.compare:
          byChip = _photos.where((f) {
            final name = _extractFileName(f.path).toUpperCase();
            return !StorageService.isVideoFile(f) &&
                (name.contains('CMP') || name.contains('_BA'));
          }).toList();
          break;
        case GalleryFilter.verified:
          byChip = _photos.where((f) {
            final hash = _metadataCache[f.path]?.sha256Hash ?? '';
            return hash.trim().isNotEmpty;
          }).toList();
          break;
        case GalleryFilter.project:
          final needle = _extractProjectFilterNeedle(settings.projectName);
          byChip = _photos.where((f) {
            final proj = _metadataCache[f.path]?.projectName.trim() ?? '';
            if (needle.isEmpty) return proj.isNotEmpty;
            return proj.toLowerCase().contains(needle);
          }).toList();
          break;
        case GalleryFilter.today:
          byChip = _photos.where((f) {
            final d = _captureDateFor(f);
            return d != null &&
                d.year == now.year &&
                d.month == now.month &&
                d.day == now.day;
          }).toList();
          break;
        case GalleryFilter.noted:
          byChip = _photos.where((f) {
            final note = _metadataCache[f.path]?.customNote.trim() ?? '';
            return note.isNotEmpty;
          }).toList();
          break;
        case GalleryFilter.videos:
          byChip = _photos.where(StorageService.isVideoFile).toList();
          break;
      }
    }

    final q = _searchQuery.trim().toLowerCase();
    final List<File> matched;
    if (q.isEmpty) {
      matched = byChip;
    } else {
      matched = byChip.where((f) {
        final meta = _metadataCache[f.path];
        final addr = meta?.address?.toLowerCase() ?? '';
        if (addr.contains(q)) return true;
        final note = meta?.customNote.toLowerCase() ?? '';
        if (note.contains(q)) return true;
        final proj = meta?.projectName.toLowerCase() ?? '';
        if (proj.contains(q)) return true;
        final inspector = meta?.inspectorName.toLowerCase() ?? '';
        if (inspector.contains(q)) return true;

        final dt = _captureDateFor(f);
        if (dt != null) {
          final dateStr = DateFormat('dd/MM/yyyy HH:mm yyyy-MM-dd').format(dt);
          if (dateStr.contains(q)) return true;
        }
        return _extractFileName(f.path).toLowerCase().contains(q);
      }).toList();
    }

    if (_sortNewestFirst || matched.length <= 1) {
      return matched;
    }

    final indexed = <({File file, int idx, DateTime? dt})>[
      for (int i = 0; i < matched.length; i++)
        (
          file: matched[i],
          idx: i,
          dt: _captureDateFor(matched[i]),
        ),
    ];
    indexed.sort((a, b) {
      if (a.dt != null && b.dt != null) {
        final cmp = a.dt!.compareTo(b.dt!);
        if (cmp != 0) return cmp;
      }
      return b.idx.compareTo(a.idx);
    });
    return indexed.map((e) => e.file).toList();
  }

  void _toggleSearch() {
    HapticFeedback.selectionClick();
    setState(() {
      _isSearchOpen = !_isSearchOpen;
      if (_isSearchOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isSearchOpen) _searchFocusNode.requestFocus();
        });
      } else {
        _searchFocusNode.unfocus();
        _searchController.clear();
        _searchQuery = '';
      }
    });
  }

  void _clearSearch() {
    HapticFeedback.selectionClick();
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  void _enterSelectionMode([String? initialPath]) {
    HapticFeedback.mediumImpact();
    setState(() {
      _viewMode = GalleryViewMode.photos;
      _isSelectionMode = true;
      if (initialPath != null) {
        _selectedPaths.add(initialPath);
        if (!_selectionOrder.contains(initialPath)) {
          _selectionOrder.add(initialPath);
        }
      }
    });
  }

  void _toggleSelection(String path) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
        _selectionOrder.remove(path);
      } else {
        _selectedPaths.add(path);
        _selectionOrder.add(path);
      }
    });
  }

  void _selectAllFiltered(List<File> filtered) {
    if (filtered.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _viewMode = GalleryViewMode.photos;
      _isSelectionMode = true;
      for (final f in filtered) {
        if (_selectedPaths.add(f.path)) {
          _selectionOrder.add(f.path);
        }
      }
    });
  }

  void _toggleSelectAllFiltered(List<File> filtered) {
    if (filtered.isEmpty) return;
    HapticFeedback.selectionClick();
    final allSelected =
        filtered.every((f) => _selectedPaths.contains(f.path));
    setState(() {
      if (allSelected) {
        _selectedPaths.clear();
        _selectionOrder.clear();
      } else {
        for (final f in filtered) {
          if (_selectedPaths.add(f.path)) {
            _selectionOrder.add(f.path);
          }
        }
      }
    });
  }

  Future<void> _toggleBatchFavorites() async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.selectionClick();
    final targets = List<String>.from(_selectedPaths);
    final allFav = targets.every(GalleryAlbumService.instance.isFavorite);
    for (final path in targets) {
      final isFav = GalleryAlbumService.instance.isFavorite(path);
      if (allFav ? isFav : !isFav) {
        await GalleryAlbumService.instance.toggleFavorite(path);
      }
    }
    if (!mounted) return;
    setState(() {});
    FulookFeedback.showSuccess(
      context,
      allFav
          ? AppStrings.t('Đã bỏ yêu thích ${targets.length} mục', 'Removed ${targets.length} items from favorites')
          : AppStrings.t('Đã thêm ${targets.length} mục vào Yêu thích', 'Added ${targets.length} items to favorites'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _showAddToAlbumSheet() async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.selectionClick();
    final c = context.fulook;
    final albums = GalleryAlbumService.instance.customAlbums.keys.toList();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: c.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    AppStrings.t('Thêm ${_selectedPaths.length} mục vào Album', 'Add ${_selectedPaths.length} items to Album'),
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                if (_activeCustomAlbum != null)
                  ListTile(
                    leading: Icon(
                      Icons.folder_off_outlined,
                      color: c.danger,
                    ),
                    title: Text(
                      AppStrings.t(
                        'Gỡ ${_selectedPaths.length} mục khỏi "$_activeCustomAlbum"',
                        'Remove ${_selectedPaths.length} items from "$_activeCustomAlbum"',
                      ),
                      style: TextStyle(
                        color: c.danger,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onTap: () => Navigator.of(sheetCtx).pop('__remove_active__'),
                  ),
                for (final name in albums)
                  ListTile(
                    leading: Icon(Icons.folder_outlined, color: c.skyText),
                    title: Text(
                      name,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: AppStrings.t('Xóa album', 'Delete album'),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: c.muted,
                      ),
                      onPressed: () =>
                          Navigator.of(sheetCtx).pop('__delete__:$name'),
                    ),
                    onTap: () => Navigator.of(sheetCtx).pop(name),
                  ),
                ListTile(
                  leading: Icon(
                    Icons.create_new_folder_outlined,
                    color: c.skyDeep,
                  ),
                  title: Text(
                    AppStrings.t('Tạo album mới...', 'Create new album...'),
                    style: TextStyle(
                      color: c.skyDeep,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () => Navigator.of(sheetCtx).pop('__create__'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    if (chosen == '__remove_active__' && _activeCustomAlbum != null) {
      final album = _activeCustomAlbum!;
      final count = _selectedPaths.length;
      await GalleryAlbumService.instance.removePathsFromAlbum(
        album,
        _selectedPaths,
      );
      if (!mounted) return;
      _exitSelectionMode();
      FulookFeedback.showSuccess(
        context,
        AppStrings.t(
          'Đã gỡ $count mục khỏi "$album"',
          'Removed $count items from "$album"',
        ),
        duration: const Duration(seconds: 2),
      );
      return;
    }
    if (chosen.startsWith('__delete__:')) {
      final albumToDelete = chosen.substring('__delete__:'.length);
      await _confirmDeleteAlbum(albumToDelete);
      return;
    }
    String? targetAlbum = chosen;
    if (chosen == '__create__') {
      if (GalleryAlbumService.instance.customAlbums.isNotEmpty &&
          !await ProService.requirePro(
            context,
            featureTitle: AppStrings.t(
              'Tạo không giới hạn Album',
              'Create unlimited Albums',
            ),
          )) {
        return;
      }
      if (!mounted) return;
      final created = await showDialog<String>(
        context: context,
        builder: (_) => const _CreateAlbumDialog(),
      );
      if (created == null || created.isEmpty || !mounted) return;
      await GalleryAlbumService.instance.createAlbum(created);
      targetAlbum = created;
    }
    await GalleryAlbumService.instance.addPathsToAlbum(
      targetAlbum,
      _selectedPaths,
    );
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      AppStrings.t('Đã thêm ${_selectedPaths.length} mục vào "$targetAlbum"', 'Added ${_selectedPaths.length} items to "$targetAlbum"'),
      duration: const Duration(seconds: 2),
    );
  }

  void _exitSelectionMode() {
    if (!_isSelectionMode) return;
    HapticFeedback.lightImpact();
    setState(() {
      _isSelectionMode = false;
      _selectedPaths.clear();
      _selectionOrder.clear();
    });
  }

  Future<void> _exportSelectedReport(SettingsModel settings) async {
    if (_selectedPaths.isEmpty) return;
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t('Xuất báo cáo PDF hiện trường', 'Export field PDF report'),
    )) {
      return;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    final selectedFiles = _photos
        .where((f) => _selectedPaths.contains(f.path))
        .toList();
    if (selectedFiles.isEmpty) return;

    final items = selectedFiles
        .map(
          (f) => ReportEvidenceItem(
            file: f,
            metadata: _metadataCache[f.path],
            isVideo: StorageService.isVideoFile(f),
          ),
        )
        .toList();

    final createdPdf = await showOfflineReportModal(
      context,
      projectName: settings.projectName,
      items: items,
      inspectorName: settings.inspectorName,
    );
    if (createdPdf != null && mounted) {
      unawaited(_loadSavedPdfs());
    }
  }

  Future<void> _copySelectedGps(SettingsModel settings) async {
    if (_selectedPaths.isEmpty) return;
    final lines = <String>[];
    for (final f in _photos) {
      if (!_selectedPaths.contains(f.path)) continue;
      final meta = _metadataCache[f.path];
      if (meta?.latitude == null || meta?.longitude == null) continue;
      final coords = LocationService.formatCoordinatesFromLatLngWithFormat(
        meta!.latitude!,
        meta.longitude!,
        settings.coordinateFormat,
      );
      final addr = meta.address?.trim() ?? '';
      lines.add(addr.isNotEmpty ? '$coords · $addr' : coords);
    }
    if (lines.isEmpty) return;
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      AppStrings.t('Đã chép ${lines.length} tọa độ GPS', 'Copied ${lines.length} GPS coordinates'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _exportSelectedCsv() async {
    if (_selectedPaths.isEmpty) return;
    final selectedFiles = _photos
        .where((f) => _selectedPaths.contains(f.path))
        .toList();
    if (selectedFiles.isEmpty) return;
    HapticFeedback.selectionClick();
    final csv = _storageService.buildCsvLocationLog(
      selectedFiles,
      _metadataCache,
    );
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      AppStrings.t('Đã chép CSV (${selectedFiles.length} mục) vào bộ nhớ tạm', 'Copied CSV (${selectedFiles.length} items) to clipboard'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _stitchSelectedPhotos(File beforeFile, File afterFile) async {
    if (_isStitching) return;
    HapticFeedback.mediumImpact();
    setState(() => _isStitching = true);
    try {
      final stitched = await _storageService.stitchBeforeAfterPhotos(
        beforeFile,
        afterFile,
      );
      if (!mounted) return;
      if (stitched == null) {
        setState(() => _isStitching = false);
        FulookFeedback.showWarning(
          context,
          AppStrings.t('Không thể ghép 2 ảnh', 'Unable to stitch 2 photos'),
          duration: const Duration(seconds: 2),
        );
        return;
      }
      final meta =
          _storageService.peekCachedMetadata(stitched.path) ??
          await _storageService.loadMediaMetadata(stitched);
      if (!mounted) return;
      setState(() {
        if (!_photos.any((f) => f.path == stitched.path)) {
          _photos = [stitched, ..._photos];
        }
        _metadataCache[stitched.path] = meta;
        _photoDateCache[stitched.path] = meta?.timestamp ?? DateTime.now();
        _gridImageRevision++;
        _isSelectionMode = false;
        _selectedPaths.clear();
        _selectionOrder.clear();
        _isStitching = false;
      });
      FulookFeedback.showSuccess(
        context,
        AppStrings.t('Đã ghép 2 ảnh đối chiếu', 'Stitched 2 comparison photos'),
        duration: const Duration(seconds: 2),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isStitching = false);
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t('Không thể ghép 2 ảnh lúc này.', 'Unable to stitch 2 photos right now.'),
      );
    }
  }

  XFile _xFileForMedia(File file) => XFile(file.path);

  Future<void> _shareSelected() async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.lightImpact();
    final files = _photos
        .where((f) => _selectedPaths.contains(f.path))
        .map(_xFileForMedia)
        .toList();
    if (files.isEmpty) return;
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: files,
          text: AppStrings.t('${files.length} tệp từ FULOOK', '${files.length} files from FULOOK'),
          sharePositionOrigin: _shareOriginRect(),
        ),
      );
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể chia sẻ tệp lúc này.', 'Unable to share files right now.'),
        );
      }
    }
  }

  Future<void> _confirmBatchDelete() async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.heavyImpact();
    final count = _selectedPaths.length;
    final c = context.fulook;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: c.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          title: Text(
            AppStrings.t('Xóa $count mục đã chọn?', 'Delete $count selected items?'),
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            AppStrings.t('Các mục này sẽ bị xóa khỏi thiết bị.', 'These items will be deleted from this device.'),
            style: TextStyle(color: c.muted, fontSize: 13.5, height: 1.4),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(AppStrings.t(AppStrings.t('Hủy', 'Cancel'), 'Cancel'), style: TextStyle(color: c.ink2)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: c.danger,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                AppStrings.t('Xóa', 'Delete'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    final targets = _photos
        .where((f) => _selectedPaths.contains(f.path))
        .toList();
    final deletedFiles = await _storageService.deletePhotos(targets);
    final deletedCount = deletedFiles.length;
    for (final file in deletedFiles) {
      await GalleryAlbumService.instance.removePathEverywhere(file.path);
      _VideoGridInfoCache.evict(file.path);
      if (!StorageService.isVideoFile(file)) {
        await _evictGalleryPhotoFileCache(file);
      }
    }

    if (!mounted) return;
    _exitSelectionMode();
    await _loadPhotos(showSpinner: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            deletedCount > 0
                ? AppStrings.t(
                    'Đã xóa $deletedCount mục',
                    'Deleted $deletedCount items',
                  )
                : AppStrings.t(
                    'Không thể xóa tệp đã chọn',
                    'Unable to delete selected files',
                  ),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openViewer(List<File> filtered, int initialIndex) async {
    HapticFeedback.selectionClick();
    if (filtered.isEmpty) return;
    final safeIndex = initialIndex.clamp(0, filtered.length - 1);

    _VideoGridInfoCache.setPaused(true);
    Object? result;
    bool didMutate = false;
    try {
      result = await Navigator.of(context).push<Object?>(
        FulookTransitions.fadeScaleRoute<Object?>(
          page: FullScreenPhotoViewer(
            photos: List<File>.from(filtered),
            initialIndex: safeIndex,
            initialMetadata: Map<String, MediaMetadata?>.from(_metadataCache),
            onMutated: () => didMutate = true,
          ),
        ),
      );
    } finally {
      _VideoGridInfoCache.setPaused(false);
    }

    if (!mounted) return;
    if (result is String && result.isNotEmpty) {
      Navigator.of(context).pop(result);
      return;
    }
    if (result == true || didMutate) {
      final viewedFile = filtered[safeIndex];
      if (!StorageService.isVideoFile(viewedFile)) {
        await _evictGalleryPhotoFileCache(viewedFile);
      }
      if (!mounted) return;
      setState(() => _gridImageRevision++);
      await _loadPhotos(showSpinner: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SettingsController.instance,
      builder: (context, _) {
        final c = context.fulook;
        final settings = SettingsController.instance.settings;
        final filtered = _computeFilteredPhotos(settings);
        final size = MediaQuery.sizeOf(context);
        final padding = MediaQuery.paddingOf(context);
        final isLandscape = size.width > size.height;
        final isCompactBar = size.height < 460;

        return PopScope(
          canPop: !_isSelectionMode,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _isSelectionMode) _exitSelectionMode();
          },
          child: Scaffold(
            backgroundColor: c.bgChrome,
            body: Column(
              children: [
                Container(
                  padding: EdgeInsets.only(top: padding.top),
                  color: c.bgChrome,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeader(
                        c,
                        padding,
                        filtered,
                        compact: isCompactBar,
                      ),
                      _buildSearchDrawer(c, padding),
                      _buildFilterChips(c, padding, settings),
                      if (!_mediaPermissionGranted)
                        _buildMediaPermissionBanner(c, padding)
                      else if (_lastMediaPermStatus == PermissionStatus.limited)
                        _buildLimitedMediaBanner(c, padding),
                    ],
                  ),
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: _isLoading
                              ? Center(
                                  key: const ValueKey('gallery_loading'),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: c.skyDeep,
                                  ),
                                )
                              : _viewMode == GalleryViewMode.photos
                              ? KeyedSubtree(
                                  key: const ValueKey('gallery_mode_photos'),
                                  child: _buildPhotosGrid(
                                    c: c,
                                    filtered: filtered,
                                    isLandscape: isLandscape,
                                    padding: padding,
                                  ),
                                )
                              : KeyedSubtree(
                                  key: const ValueKey('gallery_mode_map'),
                                  child: OfflineMapView(
                                    mediaFiles: filtered,
                                    metadataByPath: _metadataCache,
                                    coordinateFormat: settings.coordinateFormat,
                                    safePadding: padding,
                                    onRefresh: () => Future.wait([
                                      LocationService.instance
                                          .refreshLocationNow(),
                                      _loadPhotos(showSpinner: false),
                                    ]),
                                    onOpenMedia: (idx) =>
                                        _openViewer(filtered, idx),
                                    photoThumbnailBuilder: (
                                      file, {
                                      width,
                                      height,
                                      cacheWidth,
                                    }) =>
                                        _buildGalleryPhotoImage(
                                      file,
                                      width: width,
                                      height: height,
                                      fit: BoxFit.cover,
                                      cacheWidth: cacheWidth,
                                      fadeIn: true,
                                      errorBuilder: (_, _, _) => Container(
                                        color: c.bgControl,
                                        child: Icon(
                                          Icons.broken_image_outlined,
                                          color: c.muted,
                                          size: 20,
                                        ),
                                      ),
                                    ),
                                    locationLabelBuilder: _shortLocationLabel,
                                    fileNameBuilder: _extractFileName,
                                  ),
                                ),
                        ),
                      ),
                      if (!_isLoading &&
                          !_isSelectionMode &&
                          ((_viewMode == GalleryViewMode.photos &&
                                  _activeFilter != GalleryFilter.pdfs &&
                                  filtered.isNotEmpty) ||
                              _viewMode == GalleryViewMode.map))
                        Positioned(
                          left: _viewMode == GalleryViewMode.map
                              ? padding.left + 12
                              : null,
                          top: _viewMode == GalleryViewMode.map ? 12 : null,
                          right: _viewMode == GalleryViewMode.map
                              ? null
                              : padding.right + 16,
                          bottom: _viewMode == GalleryViewMode.map
                              ? null
                              : padding.bottom + 16,
                          child: Material(
                            key: _coachMapKey,
                            color: c.skyDeep,
                            elevation: 4,
                            shadowColor: Colors.black.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(28),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: const ValueKey('gallery_floating_map_btn'),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _isSelectionMode = false;
                                  _selectedPaths.clear();
                                  _selectionOrder.clear();
                                  _viewMode =
                                      _viewMode == GalleryViewMode.photos
                                          ? GalleryViewMode.map
                                          : GalleryViewMode.photos;
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _viewMode == GalleryViewMode.photos
                                          ? Icons.map_outlined
                                          : Icons.grid_view_rounded,
                                      color: c.onAccent,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _viewMode == GalleryViewMode.photos
                                          ? AppStrings.t('Bản đồ', 'Map')
                                          : AppStrings.t('Xem ảnh', 'Photos'),
                                      style: TextStyle(
                                        color: c.onAccent,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.bottomCenter,
                  child: (_isSelectionMode && _viewMode == GalleryViewMode.photos)
                      ? _buildMultiSelectBar(c, settings, padding)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    FulookColors c,
    EdgeInsets padding,
    List<File> filtered, {
    bool compact = false,
  }) {
    final canSelect = !_isLoading && filtered.isNotEmpty;
    final allSelected =
        filtered.isNotEmpty &&
        filtered.every((f) => _selectedPaths.contains(f.path));
    return Container(
      height: compact ? 44 : 48,
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 0.8),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: padding.left + 4,
          right: padding.right + 8,
        ),
        child: Row(
          children: [
            IconButton(
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: c.ink,
                size: 19,
              ),
              tooltip: AppStrings.t('Quay lại', 'Back'),
              onPressed: () {
                HapticFeedback.lightImpact();
                if (_isSelectionMode) {
                  _exitSelectionMode();
                } else {
                  Navigator.of(context).pop();
                }
              },
            ),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  _isSelectionMode
                      ? AppStrings.t('Đã chọn ${_selectedPaths.length}', 'Selected ${_selectedPaths.length}')
                      : AppStrings.t('Thư viện', 'Gallery'),
                  maxLines: 1,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ),
            if (!_isSelectionMode) ...[
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  key: const ValueKey('gallery_header_search_btn'),
                  tooltip: _isSearchOpen ? AppStrings.t('Đóng tìm kiếm', 'Close search') : AppStrings.t('Tìm kiếm', 'Search'),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    _isSearchOpen ? Icons.close_rounded : Icons.search_rounded,
                    color: _isSearchOpen ? c.skyDeep : c.ink,
                    size: 21,
                  ),
                  onPressed: _toggleSearch,
                ),
              ),
              SizedBox(
                key: _coachSelectKey,
                width: 44,
                height: 44,
                child: IconButton(
                  key: const ValueKey('gallery_header_select_btn'),
                  tooltip: AppStrings.t('Chọn nhiều mục', 'Multi-select'),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.checklist_rounded,
                    color: canSelect ? c.ink : c.muted,
                    size: 21,
                  ),
                  onPressed: canSelect ? _enterSelectionMode : null,
                ),
              ),
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  key: const ValueKey('gallery_more_menu_btn'),
                  tooltip: AppStrings.t('Tùy chọn', 'Options'),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: c.ink,
                    size: 21,
                  ),
                  onPressed: () => _showGalleryMoreBottomSheet(c, filtered),
                ),
              ),
            ] else ...[
              if (filtered.isNotEmpty)
                TextButton(
                  key: const ValueKey('gallery_select_all_btn'),
                  onPressed: () => _toggleSelectAllFiltered(filtered),
                  style: TextButton.styleFrom(
                    foregroundColor: c.skyText,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(44, 40),
                  ),
                  child: Text(
                    allSelected ? AppStrings.t('Bỏ chọn', 'Deselect') : AppStrings.t('Chọn tất cả', 'Select all'),
                    style: TextStyle(
                      color: c.skyText,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              TextButton(
                onPressed: _exitSelectionMode,
                style: TextButton.styleFrom(
                  foregroundColor: c.skyDeep,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(44, 40),
                ),
                child: Text(
                  AppStrings.t('Hủy', 'Cancel'),
                  style: TextStyle(
                    color: c.skyDeep,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showGalleryMoreBottomSheet(
    FulookColors c,
    List<File> filtered,
  ) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final isPro = ProService.instance.isPro;
        Widget sheetItem({
          required IconData icon,
          required String title,
          Color? iconColor,
          bool enabled = true,
          bool showProBadge = false,
          required VoidCallback onTap,
        }) {
          return ListTile(
            enabled: enabled,
            leading: Icon(
              icon,
              size: 22,
              color: enabled ? (iconColor ?? c.ink) : c.muted,
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: enabled ? c.ink : c.muted,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (showProBadge) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyDeep,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'PRO',
                      style: TextStyle(
                        color: c.onAccent,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            onTap: !enabled
                ? null
                : () {
                    Navigator.of(sheetCtx).pop();
                    onTap();
                  },
          );
        }

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: c.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  sheetItem(
                    icon: Icons.select_all_rounded,
                    title: AppStrings.t('Chọn tất cả (${filtered.length})', 'Select all (${filtered.length})'),
                    enabled:
                        filtered.isNotEmpty && _viewMode == GalleryViewMode.photos,
                    onTap: () => _selectAllFiltered(filtered),
                  ),
                  sheetItem(
                    icon: Icons.create_new_folder_outlined,
                    title: AppStrings.t('Tạo Album mới', 'Create new album'),
                    showProBadge: !isPro &&
                        GalleryAlbumService.instance.customAlbums.isNotEmpty,
                    onTap: () => unawaited(_createCustomAlbumDialog()),
                  ),
                  sheetItem(
                    icon: Icons.summarize_outlined,
                    title: AppStrings.t('Xuất báo cáo PDF hôm nay', 'Export today’s PDF report'),
                    iconColor: c.skyText,
                    enabled: _photos.isNotEmpty,
                    showProBadge: !isPro,
                    onTap: () => unawaited(_exportTodayPdfReport()),
                  ),
                  sheetItem(
                    icon: Icons.verified_user_outlined,
                    title: AppStrings.t('Kiểm tra toàn vẹn SHA-256', 'SHA-256 Integrity Audit'),
                    iconColor: c.skyText,
                    enabled: _photos.isNotEmpty,
                    showProBadge: !isPro,
                    onTap: () => unawaited(_showBatchIntegrityAuditSheet()),
                  ),
                  sheetItem(
                    icon: Icons.document_scanner_outlined,
                    title: AppStrings.t('Kiểm tra ảnh Fulook từ máy', 'Scan Fulook photos on device'),
                    showProBadge: !isPro,
                    onTap: () => unawaited(_inspectExternalFulookPhoto()),
                  ),
                  sheetItem(
                    icon: Icons.cleaning_services_outlined,
                    title: AppStrings.t('Dung lượng & dọn bản gốc', 'Storage & clean originals'),
                    onTap: () => unawaited(_showStorageCleanupSheet()),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _exportTodayPdfReport() async {
    final now = DateTime.now();
    final todayFiles = _photos.where((f) {
      final d = _captureDateFor(f);
      return d != null &&
          d.year == now.year &&
          d.month == now.month &&
          d.day == now.day;
    }).toList();
    if (todayFiles.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppStrings.t('Hôm nay chưa có ảnh hoặc video nào', 'No photos or videos today yet'))),
        );
      }
      return;
    }
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t('Xuất báo cáo PDF tổng hợp cuối ngày', 'Export daily summary PDF report'),
    )) {
      return;
    }
    if (!mounted) return;
    final settings = SettingsController.instance.settings;
    final items = todayFiles
        .map(
          (f) => ReportEvidenceItem(
            file: f,
            metadata: _metadataCache[f.path],
            isVideo: StorageService.isVideoFile(f),
          ),
        )
        .toList();
    final createdPdf = await showOfflineReportModal(
      context,
      projectName: settings.projectName,
      items: items,
      inspectorName: settings.inspectorName,
    );
    if (createdPdf != null && mounted) {
      unawaited(_loadSavedPdfs());
    }
  }

  Future<void> _inspectExternalFulookPhoto() async {
    HapticFeedback.selectionClick();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Kiểm tra ảnh Fulook từ ngoài thiết bị',
        'Inspect external Fulook photo',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    final picked = await pickImageBytesDetailed(
      preserveMetadata: true,
      maxBytes: defaultMaxInspectPickerBytes,
    );
    if (!mounted) return;
    if (picked.tooLarge) {
      FulookFeedback.showError(
        context,
        AppStrings.t(
          'Ảnh vượt quá giới hạn 32 MB nên không thể kiểm tra metadata.',
          'Photo exceeds the 32 MB inspection limit.',
        ),
        duration: const Duration(seconds: 3),
      );
      return;
    }
    final bytes = picked.bytes;
    if (bytes == null || bytes.isEmpty) return;
    final meta = StorageService.extractFulookMetadataFromImageBytes(bytes);
    bool? hashMatches;
    String? liveHash;
    final storedHash = meta?.sha256Hash?.trim() ?? '';
    if (meta != null && storedHash.isNotEmpty) {
      try {
        final computedHash = await compute(
          _computeExternalStrippedSha256Isolate,
          bytes,
        );
        liveHash = computedHash;
        hashMatches = computedHash.toLowerCase() == storedHash.toLowerCase();
      } catch (_) {
        hashMatches = null;
      }
    }
    if (!mounted) return;
    final c = context.fulook;
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          meta != null
              ? AppStrings.t('Đã đọc thông số Fulook', 'Fulook metadata found')
              : AppStrings.t('Không thấy thông số Fulook', 'No Fulook metadata found'),
          style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: meta == null
            ? Text(
                AppStrings.t('Ảnh này chưa có dữ liệu gốc nhúng của Fulook (có thể đã bị nén lại qua mạng xã hội hoặc chụp bằng app khác).', 'This photo has no embedded Fulook metadata (it may have been compressed by social apps or taken with another camera).'),
                style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.t('Thời gian: ${DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp)}', 'Time: ${DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp)}'),
                    style: TextStyle(color: c.ink, fontSize: 13),
                  ),
                  if ((meta.address ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t('Địa chỉ: ${meta.address!.trim()}', 'Address: ${meta.address!.trim()}'),
                      style: TextStyle(color: c.ink, fontSize: 13),
                    ),
                  ],
                  if (meta.latitude != null && meta.longitude != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t('Tọa độ: ${meta.latitude!.toStringAsFixed(6)}, ${meta.longitude!.toStringAsFixed(6)}', 'Coordinates: ${meta.latitude!.toStringAsFixed(6)}, ${meta.longitude!.toStringAsFixed(6)}'),
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 12.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                  if (meta.projectName.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t('Dự án: ${meta.projectName.trim()}', 'Project: ${meta.projectName.trim()}'),
                      style: TextStyle(color: c.ink2, fontSize: 12.5),
                    ),
                  ],
                  if (storedHash.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: hashMatches == true
                            ? c.emeraldTint
                            : (hashMatches == false ? c.dangerTint : c.bgControl),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                hashMatches == true
                                    ? Icons.verified_rounded
                                    : (hashMatches == false
                                        ? Icons.gpp_bad_rounded
                                        : Icons.info_outline_rounded),
                                size: 16,
                                color: hashMatches == true
                                    ? c.emerald
                                    : (hashMatches == false ? c.danger : c.ink2),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  hashMatches == true
                                      ? AppStrings.t(
                                          'SHA-256 hợp lệ · Ảnh nguyên bản',
                                          'SHA-256 verified · Unaltered pixels',
                                        )
                                      : (hashMatches == false
                                          ? AppStrings.t(
                                              'CẢNH BÁO: SHA-256 không khớp — Ảnh đã bị chỉnh sửa hoặc nén lại!',
                                              'WARNING: SHA-256 mismatch — Photo pixels were altered or re-encoded!',
                                            )
                                          : AppStrings.t(
                                              'SHA-256 chưa thể xác thực trực tiếp',
                                              'SHA-256 could not be verified',
                                            )),
                                  style: TextStyle(
                                    color: hashMatches == true
                                        ? c.emerald
                                        : (hashMatches == false
                                            ? c.danger
                                            : c.ink),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'SHA-256: ${storedHash.substring(0, math.min(16, storedHash.length))}...',
                            style: TextStyle(
                              color: hashMatches == true
                                  ? c.emerald
                                  : (hashMatches == false ? c.danger : c.ink2),
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                          if (hashMatches == false &&
                              liveHash != null &&
                              liveHash.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${AppStrings.t('Thực tế', 'Actual')}: ${liveHash.substring(0, math.min(16, liveHash.length))}...',
                              style: TextStyle(
                                color: c.danger,
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(AppStrings.t('Đóng', 'Close'), style: TextStyle(color: c.skyText)),
          ),
        ],
      ),
    );
  }

  Future<void> _showStorageCleanupSheet() async {
    HapticFeedback.selectionClick();
    final stats = await StorageService.instance.getLocalStorageStats();
    var orig = await StorageService.instance.getOriginalsStats();
    if (!mounted) return;
    final c = context.fulook;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.t('Dung lượng & Dọn dẹp', 'Storage & Cleanup'),
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  AppStrings.t('Tổng dung lượng Fulook: ${_formatFileSize(stats.totalBytes)} (${stats.photoCount} ảnh, ${stats.videoCount} video)', 'Total Fulook storage: ${_formatFileSize(stats.totalBytes)} (${stats.photoCount} photos, ${stats.videoCount} videos)'),
                  style: TextStyle(color: c.ink, fontSize: 13.5),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.bgChrome,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.hairline),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppStrings.t('Ảnh/Video gốc dự phòng (Originals)', 'Backup Originals'),
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              AppStrings.t('${orig.count} tệp • ${_formatFileSize(orig.bytes)} (vẫn giữ ảnh đã đóng tem)', '${orig.count} files • ${_formatFileSize(orig.bytes)} (stamped copies kept)'),
                              style: TextStyle(color: c.ink2, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        onPressed: orig.count == 0
                            ? null
                            : () async {
                                final purged = await StorageService.instance
                                    .purgeAllOriginals();
                                orig = await StorageService.instance
                                    .getOriginalsStats();
                                if (ctx.mounted) setSheetState(() {});
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        AppStrings.t('Đã dọn ${purged.count} bản gốc (${_formatFileSize(purged.bytes)})', 'Cleaned ${purged.count} originals (${_formatFileSize(purged.bytes)})'),
                                      ),
                                    ),
                                  );
                                }
                              },
                        style: TextButton.styleFrom(
                          foregroundColor: c.danger,
                        ),
                        child: Text(
                          AppStrings.t('Dọn bản gốc', 'Clean originals'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showBatchIntegrityAuditSheet() async {
    HapticFeedback.selectionClick();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Kiểm định toàn vẹn SHA-256 hàng loạt',
        'Batch SHA-256 Integrity Audit',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BatchIntegrityAuditSheet(files: _photos),
    );
  }

  Widget _buildSearchDrawer(FulookColors c, EdgeInsets padding) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !_isSearchOpen
          ? const SizedBox.shrink()
          : Padding(
              padding: EdgeInsets.fromLTRB(
                padding.left + 16,
                2,
                padding.right + 16,
                8,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    onChanged: (val) {
                      setState(() {
                        _searchQuery = val;
                      });
                    },
                    textInputAction: TextInputAction.search,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      hintText: AppStrings.t('Tìm địa chỉ, ghi chú, dự án, ngày...', 'Search address, notes, project, date...'),
                      hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
                      filled: true,
                      fillColor: c.bgCard,
                      isDense: true,
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: c.muted,
                        size: 18,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              onPressed: _clearSearch,
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                Icons.cancel_rounded,
                                color: c.muted,
                                size: 17,
                              ),
                            )
                          : null,
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildMediaPermissionBanner(FulookColors c, EdgeInsets padding) {
    return Container(
      margin: EdgeInsets.fromLTRB(
        padding.left + 16,
        2,
        padding.right + 16,
        8,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: c.skyTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.skyDeep.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Icon(Icons.photo_library_outlined, color: c.skyText, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              AppStrings.t('Cấp quyền đọc ảnh để hiển thị toàn bộ ảnh trên máy', 'Grant photo access to show all photos on device'),
              style: TextStyle(
                color: c.ink,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () =>
                unawaited(_checkAndRequestMediaPermission(userTapped: true)),
            style: TextButton.styleFrom(
              backgroundColor: c.skyDeep,
              foregroundColor: c.onAccent,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 32),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: Text(
              AppStrings.t('Cấp quyền', 'Grant'),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLimitedMediaBanner(FulookColors c, EdgeInsets padding) {
    return Container(
      key: const ValueKey('gallery_limited_media_banner'),
      margin: EdgeInsets.fromLTRB(
        padding.left + 16,
        2,
        padding.right + 16,
        6,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: c.skyTint,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.skyDeep.withValues(alpha: 0.24)),
      ),
      child: Row(
        children: [
          Icon(Icons.photo_library_outlined, color: c.skyText, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              AppStrings.t('Đang chỉ cấp quyền một số ảnh • Mở rộng', 'Limited photo access • Expand'),
              style: TextStyle(
                color: c.ink,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: () => unawaited(_openAppSettingsSafely()),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: c.skyDeep,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                AppStrings.t('Mở rộng', 'Expand'),
                style: TextStyle(
                  color: c.onAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteAlbum(String albumName) async {
    HapticFeedback.selectionClick();
    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          AppStrings.t('Xóa album "$albumName"?', 'Delete album "$albumName"?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t(
            'Chỉ xóa danh sách album, ảnh và video gốc trong thư viện vẫn được giữ nguyên.',
            'Only the album grouping is removed. Your photos and videos stay intact.',
          ),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(
              AppStrings.t('Hủy', 'Cancel'),
              style: TextStyle(color: c.muted),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(
              AppStrings.t('Xóa album', 'Delete album'),
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await GalleryAlbumService.instance.deleteAlbum(albumName);
    if (!mounted) return;
    if (_activeCustomAlbum == albumName) {
      setState(() => _activeCustomAlbum = null);
    }
    FulookFeedback.showSuccess(
      context,
      AppStrings.t('Đã xóa album "$albumName"', 'Deleted album "$albumName"'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _createCustomAlbumDialog() async {
    if (GalleryAlbumService.instance.customAlbums.isNotEmpty &&
        !await ProService.requirePro(
          context,
          featureTitle: AppStrings.t(
            'Tạo không giới hạn Album',
            'Create unlimited Albums',
          ),
        )) {
      return;
    }
    if (!mounted) return;
    final created = await showDialog<String>(
      context: context,
      builder: (_) => const _CreateAlbumDialog(),
    );
    if (created != null && created.isNotEmpty) {
      await GalleryAlbumService.instance.createAlbum(created);
      if (mounted) {
        setState(() => _activeCustomAlbum = created);
      }
    }
  }

  Widget _buildPdfListView({
    required FulookColors c,
    required EdgeInsets padding,
  }) {
    final q = _searchQuery.trim().toLowerCase();
    final filteredPdfs = _savedPdfs.where((pdf) {
      if (q.isNotEmpty &&
          !_extractFileName(pdf.path).toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();

    if (filteredPdfs.isEmpty) {
      final isFiltered = _savedPdfs.isNotEmpty && q.isNotEmpty;
      return RefreshIndicator(
        color: c.skyDeep,
        backgroundColor: c.bgCard,
        onRefresh: _loadSavedPdfs,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            padding.left + 24,
            64,
            padding.right + 24,
            24,
          ),
          children: [
            Icon(Icons.picture_as_pdf_outlined, size: 44, color: c.muted),
            const SizedBox(height: 12),
            Text(
              isFiltered
                  ? AppStrings.t('Không tìm thấy tệp PDF phù hợp', 'No matching PDF files found')
                  : AppStrings.t('Chưa có tệp PDF nào', 'No PDF files yet'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: c.ink,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isFiltered
                  ? AppStrings.t('Thử từ khóa khác.', 'Try another keyword.')
                  : AppStrings.t('Tài liệu Scan hoặc Báo cáo PDF xuất ra sẽ hiển thị tại đây.', 'Scanned documents or exported PDF reports will appear here.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted, fontSize: 12.5),
            ),
            if (isFiltered) ...[
              const SizedBox(height: 14),
              Center(
                child: TextButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _searchController.clear();
                      _searchQuery = '';
                    });
                  },
                  style: TextButton.styleFrom(
                    backgroundColor: c.skyTint,
                    foregroundColor: c.skyText,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    AppStrings.t('Xóa tìm kiếm', 'Clear search'),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: c.skyDeep,
      backgroundColor: c.bgCard,
      onRefresh: _loadSavedPdfs,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(
              padding.left + 16,
              8,
              padding.right + 16,
              padding.bottom + 24,
            ),
            itemCount: filteredPdfs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final pdf = filteredPdfs[index];
              final name = _extractFileName(pdf.path);
              return Material(
                color: c.bgCard,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    try {
                      await SharePlus.instance.share(
                        ShareParams(
                          files: [XFile(pdf.path)],
                          text: name,
                          sharePositionOrigin: _shareOriginRect(),
                        ),
                      );
                    } catch (e) {
                      if (context.mounted) {
                        FulookFeedback.showError(
                          context,
                          e,
                          fallback: AppStrings.t(
                            'Không thể mở tệp PDF lúc này.',
                            'Unable to open PDF file right now.',
                          ),
                        );
                      }
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.hairline),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: c.skyTint,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.picture_as_pdf_rounded,
                            color: c.skyText,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                AppStrings.t(
                                  'Chạm để mở / chia sẻ',
                                  'Tap to open / share',
                                ),
                                style: TextStyle(
                                  color: c.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: AppStrings.t('Chia sẻ PDF', 'Share PDF'),
                          icon: Icon(
                            Icons.ios_share_rounded,
                            color: c.ink,
                            size: 18,
                          ),
                          onPressed: () async {
                            try {
                              await SharePlus.instance.share(
                                ShareParams(
                                  files: [XFile(pdf.path)],
                                  sharePositionOrigin: _shareOriginRect(),
                                ),
                              );
                            } catch (e) {
                              if (context.mounted) {
                                FulookFeedback.showError(
                                  context,
                                  e,
                                  fallback: AppStrings.t(
                                    'Không thể chia sẻ tệp PDF lúc này.',
                                    'Unable to share PDF file right now.',
                                  ),
                                );
                              }
                            }
                          },
                        ),
                        IconButton(
                          tooltip: AppStrings.t('Xóa PDF', 'Delete PDF'),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            color: c.danger,
                            size: 18,
                          ),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: c.bgCard,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                title: Text(
                                  AppStrings.t('Xóa tệp PDF này?', 'Delete this PDF?'),
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                content: Text(
                                  name,
                                  style: TextStyle(color: c.ink2, fontSize: 13),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.of(ctx).pop(false),
                                    child: Text(
                                      AppStrings.t('Hủy', 'Cancel'),
                                      style: TextStyle(color: c.ink2),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.of(ctx).pop(true),
                                    child: Text(
                                      AppStrings.t('Xóa', 'Delete'),
                                      style: TextStyle(
                                        color: c.danger,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                            if (confirm != true) return;
                            await _storageService.deleteSavedPdf(pdf);
                            unawaited(_loadSavedPdfs());
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChips(
    FulookColors c,
    EdgeInsets padding,
    SettingsModel settings,
  ) {
    final projectChip = _extractProjectPrefix(settings.projectName);
    final primaryChips = <(GalleryFilter, String)>[
      (GalleryFilter.all, AppStrings.t('Tất cả', 'All')),
      (GalleryFilter.photosOnly, AppStrings.t('Ảnh', 'Photos')),
      (GalleryFilter.videos, 'Video'),
      (GalleryFilter.pdfs, 'PDF'),
      (GalleryFilter.favorites, AppStrings.t('Yêu thích', 'Favorites')),
      (GalleryFilter.compare, AppStrings.t('Trước–Sau', 'Before–After')),
    ];
    final secondaryChips = <(GalleryFilter, String)>[
      (GalleryFilter.fulook, 'Fulook'),
      (GalleryFilter.today, AppStrings.t('Hôm nay', 'Today')),
      (GalleryFilter.project, projectChip),
      (GalleryFilter.noted, AppStrings.t('Có ghi chú', 'Noted')),
      (GalleryFilter.verified, 'SHA-256'),
    ];
    final activeSecondary = _activeCustomAlbum == null
        ? secondaryChips.where((e) => e.$1 == _activeFilter).firstOrNull
        : null;
    final customAlbumNames =
        GalleryAlbumService.instance.customAlbums.keys.toList();

    return SizedBox(
      height: 40,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(
              padding.left + 16,
              0,
              padding.right + 16,
              8,
            ),
            child: Row(
              children: [
                _buildSortChipItem(c),
                const SizedBox(width: 8),
                for (int i = 0; i < primaryChips.length; i++) ...[
                  _buildFilterChipItem(
                    c: c,
                    filter: primaryChips[i].$1,
                    label: primaryChips[i].$2,
                    settings: settings,
                  ),
                  const SizedBox(width: 8),
                ],
                GestureDetector(
                  key: const ValueKey('gallery_more_filters_chip'),
                  onTap: () => _showMoreFiltersSheet(c, secondaryChips, settings),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: activeSecondary != null ? c.skyDeep : c.bgControl,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          activeSecondary != null ? activeSecondary.$2 : AppStrings.t('Thêm', 'More'),
                          maxLines: 1,
                          style: TextStyle(
                            color: activeSecondary != null
                                ? c.onAccent
                                : c.ink2,
                            fontSize: 12,
                            fontWeight: activeSecondary != null
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 15,
                          color: activeSecondary != null
                              ? c.onAccent
                              : c.ink2,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                for (final album in customAlbumNames) ...[
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _activeCustomAlbum =
                            _activeCustomAlbum == album ? null : album;
                      });
                    },
                    onLongPress: () => unawaited(_confirmDeleteAlbum(album)),
                    child: Container(
                      height: 32,
                      padding: EdgeInsets.only(
                        left: 12,
                        right: _activeCustomAlbum == album ? 6 : 12,
                      ),
                      decoration: BoxDecoration(
                        color: _activeCustomAlbum == album
                            ? c.skyDeep
                            : c.bgControl,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            album,
                            style: TextStyle(
                              color: _activeCustomAlbum == album
                                  ? c.onAccent
                                  : c.ink,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (_activeCustomAlbum == album) ...[
                            const SizedBox(width: 4),
                            GestureDetector(
                              key: ValueKey('gallery_delete_album_$album'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  unawaited(_confirmDeleteAlbum(album)),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 14,
                                  color: c.onAccent.withValues(alpha: 0.9),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                GestureDetector(
                  onTap: _createCustomAlbumDialog,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 15, color: c.skyText),
                        const SizedBox(width: 3),
                        Text(
                          'Album',
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _selectGalleryFilter(GalleryFilter filter, SettingsModel settings) {
    if (_activeCustomAlbum != null || _activeFilter != filter) {
      HapticFeedback.selectionClick();
      setState(() {
        _activeCustomAlbum = null;
        _activeFilter = filter;
        if (_isSelectionMode) {
          final valid = _computeFilteredPhotos(settings)
              .map((f) => f.path)
              .toSet();
          _selectedPaths.retainAll(valid);
          _selectionOrder.removeWhere((p) => !valid.contains(p));
        }
      });
    }
  }

  Future<void> _showMoreFiltersSheet(
    FulookColors c,
    List<(GalleryFilter, String)> secondaryChips,
    SettingsModel settings,
  ) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: c.hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                AppStrings.t('Bộ lọc bổ sung', 'Additional Filters'),
                style: TextStyle(
                  color: c.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in secondaryChips)
                    GestureDetector(
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        _selectGalleryFilter(item.$1, settings);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: (_activeCustomAlbum == null &&
                                  _activeFilter == item.$1)
                              ? c.skyDeep
                              : c.bgControl,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          item.$2,
                          style: TextStyle(
                            color: (_activeCustomAlbum == null &&
                                    _activeFilter == item.$1)
                                ? c.onAccent
                                : c.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSortChipItem(FulookColors c) {
    final activeOldest = !_sortNewestFirst;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _sortNewestFirst = !_sortNewestFirst);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: activeOldest ? c.skyTint : c.bgControl,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.swap_vert_rounded,
              size: 14,
              color: activeOldest ? c.skyText : c.ink2,
            ),
            const SizedBox(width: 4),
            Text(
              _sortNewestFirst ? AppStrings.t('Mới nhất', 'Newest') : AppStrings.t('Cũ nhất', 'Oldest'),
              maxLines: 1,
              style: TextStyle(
                color: activeOldest ? c.skyText : c.ink2,
                fontSize: 12,
                fontWeight: activeOldest ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChipItem({
    required FulookColors c,
    required GalleryFilter filter,
    required String label,
    required SettingsModel settings,
  }) {
    final selected = _activeCustomAlbum == null && _activeFilter == filter;
    return GestureDetector(
      onTap: () {
        if (_activeCustomAlbum != null || _activeFilter != filter) {
          HapticFeedback.selectionClick();
          setState(() {
            _activeCustomAlbum = null;
            _activeFilter = filter;
            if (_isSelectionMode) {
              final valid = _computeFilteredPhotos(settings)
                  .map((f) => f.path)
                  .toSet();
              _selectedPaths.retainAll(valid);
              _selectionOrder.removeWhere((p) => !valid.contains(p));
            }
          });
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            color: selected ? c.onAccent : c.ink2,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  static int _gridColumnCountForWidth(double usableWidth) {
    if (usableWidth >= 1000) return 6;
    if (usableWidth >= 800) return 5;
    if (usableWidth >= 540) return 4;
    return 3;
  }

  Widget _buildPhotosGrid({
    required FulookColors c,
    required List<File> filtered,
    required bool isLandscape,
    required EdgeInsets padding,
  }) {
    if (_activeFilter == GalleryFilter.pdfs && _activeCustomAlbum == null) {
      return _buildPdfListView(c: c, padding: padding);
    }
    if (filtered.isEmpty) {
      return RefreshIndicator(
        color: c.skyDeep,
        backgroundColor: c.bgCard,
        onRefresh: () => _loadPhotos(showSpinner: false),
        child: _buildEmptyState(c, isLandscape),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final usableWidth = math.max(
          1.0,
          constraints.maxWidth - padding.left - padding.right,
        );
        final crossAxisCount = _gridColumnCountForWidth(usableWidth);

        return RefreshIndicator(
          color: c.skyDeep,
          backgroundColor: c.bgCard,
          onRefresh: () => _loadPhotos(showSpinner: false),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: _buildGroupedDateSlivers(
              c: c,
              filtered: filtered,
              crossAxisCount: crossAxisCount,
              padding: padding,
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildGroupedDateSlivers({
    required FulookColors c,
    required List<File> filtered,
    required int crossAxisCount,
    required EdgeInsets padding,
  }) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final grouped = <DateTime?, List<(File, int)>>{};

    for (int i = 0; i < filtered.length; i++) {
      final f = filtered[i];
      final dt = _captureDateFor(f);
      final dayKey = dt != null ? DateTime(dt.year, dt.month, dt.day) : null;
      grouped.putIfAbsent(dayKey, () => []).add((f, i));
    }

    String labelForDay(DateTime? day) {
      if (day == null) return AppStrings.t('Khác', 'Other');
      if (day == today) return AppStrings.t('Hôm nay', 'Today');
      if (day == yesterday) return AppStrings.t('Hôm qua', 'Yesterday');
      return DateFormat('dd/MM/yyyy').format(day);
    }

    final entries = grouped.entries.toList();
    final slivers = <Widget>[];
    final bottomPad = _isSelectionMode ? 12.0 : padding.bottom + 72.0;

    for (int g = 0; g < entries.length; g++) {
      final group = entries[g];
      final isLast = g == entries.length - 1;
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            padding.left + 12,
            g == 0 ? 8 : 14,
            padding.right + 12,
            6,
          ),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  labelForDay(group.key),
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  AppStrings.t('${group.value.length} mục', '${group.value.length} items'),
                  style: TextStyle(
                    color: c.muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            padding.left + 2,
            0,
            padding.right + 2,
            isLast ? bottomPad : 2,
          ),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 2,
              mainAxisSpacing: 2,
              childAspectRatio: 1.0,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, idx) {
                final item = group.value[idx];
                return _buildGridTile(c, filtered, item.$1, item.$2);
              },
              childCount: group.value.length,
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  Widget _buildGridTile(
    FulookColors c,
    List<File> filtered,
    File file,
    int index,
  ) {
    final isVideo = StorageService.isVideoFile(file);
    final isSelected = _selectedPaths.contains(file.path);
    final meta = _metadataCache[file.path];
    final fileDate = _photoDateCache[file.path];
    final locationLabel = _shortLocationLabel(meta, fileDate);
    final hasGps = meta != null && (meta.latitude != null || meta.burnedIn);

    Widget tile = Container(
      decoration: BoxDecoration(
        color: c.bgControl,
        border: isSelected ? Border.all(color: c.skyDeep, width: 2.5) : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isVideo)
            _VideoGridCard(
              key: ValueKey('video_tile_${file.path}'),
              videoFile: file,
              fileDate: fileDate,
              initialMetadata: meta,
              locationLabel: locationLabel,
            )
          else ...[
            _buildGalleryPhotoImage(
              file,
              key: ValueKey('grid_${file.path}_$_gridImageRevision'),
              fit: BoxFit.cover,
              cacheWidth: 320,
              fadeIn: true,
              errorBuilder: (_, _, _) => Container(
                color: c.bgControl,
                child: Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: c.muted,
                    size: 24,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.65),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    if (hasGps) ...[
                      Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF34D399),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (GalleryAlbumService.instance.isFavorite(file.path)) ...[
                      const Icon(
                        Icons.favorite_rounded,
                        size: 11,
                        color: Color(0xFFFB7185),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        locationLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_isSelectionMode) ...[
            Container(
              color: isSelected
                  ? c.skyDeep.withValues(alpha: 0.22)
                  : Colors.black.withValues(alpha: 0.12),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? c.skyDeep
                      : Colors.black.withValues(alpha: 0.48),
                ),
                child: isSelected
                    ? Center(
                        child: () {
                          final orderIdx = _selectionOrder.indexOf(file.path);
                          if (orderIdx >= 0 && _selectedPaths.length <= 9) {
                            return Text(
                              '${orderIdx + 1}',
                              style: TextStyle(
                                color: c.onAccent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            );
                          }
                          return Icon(
                            Icons.check_rounded,
                            color: c.onAccent,
                            size: 14,
                          );
                        }(),
                      )
                    : null,
              ),
            ),
          ],
        ],
      ),
    );

    if (!isVideo && !_isSelectionMode) {
      tile = Hero(tag: 'gallery_photo_${file.path}', child: tile);
    }

    return RepaintBoundary(
      child: _TactileGridTilePress(
        onTap: () {
          HapticFeedback.selectionClick();
          if (_isSelectionMode) {
            _toggleSelection(file.path);
          } else {
            _openViewer(filtered, index);
          }
        },
        onLongPress: () {
          if (!_isSelectionMode) {
            _enterSelectionMode(file.path);
          } else {
            _toggleSelection(file.path);
          }
        },
        child: tile,
      ),
    );
  }

  Widget _buildMultiSelectBar(
    FulookColors c,
    SettingsModel settings,
    EdgeInsets padding,
  ) {
    final hasSelection = _selectedPaths.isNotEmpty;
    final hasGpsSelection = _photos.any((f) {
      if (!_selectedPaths.contains(f.path)) return false;
      final m = _metadataCache[f.path];
      return m?.latitude != null && m?.longitude != null;
    });
    final selectedPhotoPair = <File>[];
    if (_selectedPaths.length == 2) {
      final byPath = {for (final f in _photos) f.path: f};
      for (final p in _selectionOrder) {
        if (!_selectedPaths.contains(p)) continue;
        final f = byPath[p];
        if (f != null && !StorageService.isVideoFile(f)) {
          selectedPhotoPair.add(f);
        }
      }
      if (selectedPhotoPair.length != 2) {
        selectedPhotoPair
          ..clear()
          ..addAll(
            _photos.where(
              (f) =>
                  _selectedPaths.contains(f.path) &&
                  !StorageService.isVideoFile(f),
            ),
          );
      }
    }
    final canStitch =
        _selectedPaths.length == 2 && selectedPhotoPair.length == 2;
    return Container(
      padding: EdgeInsets.only(
        bottom: padding.bottom,
        left: padding.left + 12,
        right: padding.right + 12,
      ),
      color: c.bgChrome,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SizedBox(
            height: 54,
            child: Row(
              children: [
                GestureDetector(
                  onTap: hasSelection
                      ? () => _exportSelectedReport(settings)
                      : null,
                  child: Opacity(
                    opacity: hasSelection ? 1.0 : 0.45,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: c.skyDeep,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.description_outlined,
                              color: c.onAccent,
                              size: 15,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              ProService.instance.isPro
                                  ? AppStrings.t('Xuất PDF', 'Export PDF')
                                  : AppStrings.t('Xuất PDF PRO', 'Export PDF PRO'),
                              maxLines: 1,
                              style: TextStyle(
                                color: c.onAccent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (canStitch)
                            TextButton(
                              onPressed: _isStitching
                                  ? null
                                  : () => _stitchSelectedPhotos(
                                        selectedPhotoPair[0],
                                        selectedPhotoPair[1],
                                      ),
                              style: TextButton.styleFrom(
                                foregroundColor: c.skyText,
                                disabledForegroundColor: c.muted,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: const Size(36, 38),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_isStitching) ...[
                                    SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: c.skyDeep,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                  ],
                                  Text(
                                    _isStitching ? AppStrings.t('Đang ghép...', 'Stitching...') : AppStrings.t(AppStrings.t('Ghép 2 ảnh', 'Stitch 2'), 'Stitch 2'),
                                    style: TextStyle(
                                      color: _isStitching ? c.muted : c.skyText,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else if (_selectedPaths.length == 2)
                            Tooltip(
                              message: AppStrings.t(AppStrings.t('Chỉ ghép được 2 ảnh tĩnh (không gồm video)', 'Can only stitch 2 still photos (no videos)'), 'Can only stitch 2 still photos (no videos)'),
                              child: TextButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  ScaffoldMessenger.of(context)
                                    ..clearSnackBars()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          AppStrings.t('Chỉ ghép được 2 ảnh tĩnh (không gồm video)', 'Can only stitch 2 still photos (no videos)'),
                                        ),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                },
                                style: TextButton.styleFrom(
                                  foregroundColor: c.muted,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  minimumSize: const Size(36, 38),
                                ),
                                child: Text(
                                  AppStrings.t('Ghép 2 ảnh', 'Stitch 2'),
                                  style: TextStyle(
                                    color: c.muted,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          TextButton(
                            onPressed:
                                hasSelection ? _toggleBatchFavorites : null,
                            style: TextButton.styleFrom(
                              foregroundColor: c.skyText,
                              disabledForegroundColor: c.muted,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: const Size(36, 38),
                            ),
                            child: Text(
                              AppStrings.t('Yêu thích', 'Favorite'),
                              style: TextStyle(
                                color: hasSelection ? c.skyText : c.muted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed:
                                hasSelection ? _showAddToAlbumSheet : null,
                            style: TextButton.styleFrom(
                              foregroundColor: c.skyText,
                              disabledForegroundColor: c.muted,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: const Size(36, 38),
                            ),
                            child: Text(
                              'Album',
                              style: TextStyle(
                                color: hasSelection ? c.skyText : c.muted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: hasSelection ? _exportSelectedCsv : null,
                            style: TextButton.styleFrom(
                              foregroundColor: c.skyText,
                              disabledForegroundColor: c.muted,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: const Size(36, 38),
                            ),
                            child: Text(
                              AppStrings.t('Chép CSV', 'Copy CSV'),
                              style: TextStyle(
                                color: hasSelection ? c.skyText : c.muted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (hasGpsSelection)
                            TextButton(
                              onPressed: () => _copySelectedGps(settings),
                              style: TextButton.styleFrom(
                                foregroundColor: c.skyText,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: const Size(36, 38),
                              ),
                              child: Text(
                                AppStrings.t('Chép GPS', 'Copy GPS'),
                                style: TextStyle(
                                  color: c.skyText,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: AppStrings.t('Chia sẻ', 'Share'),
                  onPressed: hasSelection ? _shareSelected : null,
                  icon: Icon(
                    Icons.ios_share_rounded,
                    color: hasSelection ? c.ink : c.muted,
                    size: 20,
                  ),
                  constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                  padding: EdgeInsets.zero,
                ),
                IconButton(
                  tooltip: AppStrings.t('Xóa', 'Delete'),
                  onPressed: hasSelection ? _confirmBatchDelete : null,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: hasSelection ? c.danger : c.muted,
                    size: 20,
                  ),
                  constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(FulookColors c, bool isLandscape) {
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final hasCustomAlbum = _activeCustomAlbum != null;
    final String emptyTitle;
    final bool isFilteredEmpty =
        _photos.isNotEmpty &&
        (_activeFilter != GalleryFilter.all || hasSearch || hasCustomAlbum);

    if (hasSearch) {
      emptyTitle = AppStrings.t('Không tìm thấy kết quả phù hợp', 'No matching results found');
    } else {
      switch (_activeFilter) {
        case GalleryFilter.all:
          emptyTitle = AppStrings.t('Chưa có ảnh hay video nào', 'No photos or videos yet');
          break;
        case GalleryFilter.fulook:
          emptyTitle = AppStrings.t('Chưa có ảnh chụp bằng Fulook', 'No Fulook photos yet');
          break;
        case GalleryFilter.favorites:
          emptyTitle = AppStrings.t('Chưa có mục yêu thích nào', 'No favorites yet');
          break;
        case GalleryFilter.photosOnly:
          emptyTitle = AppStrings.t('Chưa có ảnh nào', 'No photos yet');
          break;
        case GalleryFilter.pdfs:
          emptyTitle = AppStrings.t('Chưa có tệp PDF nào', 'No PDF files yet');
          break;
        case GalleryFilter.compare:
          emptyTitle = AppStrings.t('Chưa có ảnh Trước–Sau nào', 'No Before–After photos yet');
          break;
        case GalleryFilter.verified:
          emptyTitle = AppStrings.t('Chưa có tệp nào có mã SHA-256', 'No SHA-256 sealed files yet');
          break;
        case GalleryFilter.project:
          emptyTitle = AppStrings.t('Chưa có ảnh thuộc dự án này', 'No photos in this project yet');
          break;
        case GalleryFilter.today:
          emptyTitle = AppStrings.t('Chưa có ảnh chụp hôm nay', 'No photos taken today yet');
          break;
        case GalleryFilter.noted:
          emptyTitle = AppStrings.t('Chưa có ảnh kèm ghi chú', 'No noted photos yet');
          break;
        case GalleryFilter.videos:
          emptyTitle = AppStrings.t('Chưa có video nào', 'No videos yet');
          break;
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: isLandscape ? 12 : 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.photo_library_outlined,
                      size: isLandscape ? 36 : 44,
                      color: c.muted,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      emptyTitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: isLandscape ? 15 : 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (isFilteredEmpty)
                      TextButton(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _activeFilter = GalleryFilter.all;
                            _activeCustomAlbum = null;
                            _searchController.clear();
                            _searchQuery = '';
                          });
                        },
                        style: TextButton.styleFrom(
                          backgroundColor: c.skyTint,
                          foregroundColor: c.skyText,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          hasSearch ? AppStrings.t('Xóa tìm kiếm', 'Clear search') : AppStrings.t('Xem tất cả', 'View all'),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: c.skyDeep,
                          foregroundColor: c.onAccent,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.camera_alt_rounded, size: 17),
                        label: Text(
                          AppStrings.t('Mở máy ảnh', 'Open Camera'),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VideoGridCard extends StatefulWidget {
  final File videoFile;
  final DateTime? fileDate;
  final MediaMetadata? initialMetadata;
  final String locationLabel;

  const _VideoGridCard({
    super.key,
    required this.videoFile,
    this.fileDate,
    this.initialMetadata,
    required this.locationLabel,
  });

  @override
  State<_VideoGridCard> createState() => _VideoGridCardState();
}

class _VideoGridCardState extends State<_VideoGridCard> {
  _VideoGridInfo? _info;

  @override
  void initState() {
    super.initState();
    _attachAndRequest(widget.videoFile);
  }

  @override
  void didUpdateWidget(covariant _VideoGridCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoFile.path != widget.videoFile.path) {
      _VideoGridInfoCache.removeListener(
        oldWidget.videoFile.path,
        _onCacheUpdated,
      );
      _attachAndRequest(widget.videoFile);
    }
  }

  void _attachAndRequest(File file) {
    _info = _VideoGridInfoCache.get(file.path);
    _VideoGridInfoCache.addListener(file.path, _onCacheUpdated);
    _VideoGridInfoCache.requestInfo(file);
  }

  void _onCacheUpdated() {
    if (!mounted) return;
    setState(() => _info = _VideoGridInfoCache.get(widget.videoFile.path));
  }

  @override
  void dispose() {
    _VideoGridInfoCache.removeListener(widget.videoFile.path, _onCacheUpdated);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = _info?.duration;
    final durationLabel = (duration != null && duration.inMilliseconds > 0)
        ? _formatVideoDuration(duration)
        : 'VIDEO';

    final thumb = _info?.thumbnailBytes;

    return Container(
      color: const Color(0xFF0F172A),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (thumb != null && thumb.isNotEmpty)
            Image.memory(
              thumb,
              fit: BoxFit.cover,
              cacheWidth: 260,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black.withValues(alpha: 0.45),
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(5, 10, 5, 4),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.72),
                  ],
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.locationLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    durationLabel,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Screen 4: Clean unobstructed Photo/Video viewer with Info drawer,
/// Note drawer, `"Đối chiếu"` Ghost handoff, and PDF export.
class FullScreenPhotoViewer extends StatefulWidget {
  final List<File> photos;
  final int initialIndex;
  final Map<String, MediaMetadata?>? initialMetadata;
  final VoidCallback? onMutated;

  const FullScreenPhotoViewer({
    super.key,
    required this.photos,
    required this.initialIndex,
    this.initialMetadata,
    this.onMutated,
  });

  @override
  State<FullScreenPhotoViewer> createState() => _FullScreenPhotoViewerState();
}

class _FullScreenPhotoViewerState extends State<FullScreenPhotoViewer> {
  late PageController _pageController;
  late int _currentIndex;
  late List<File> _photos;

  bool _hasMutated = false;
  bool _isRotating = false;
  bool _isFlipping = false;
  bool _isStamping = false;
  bool _isCropping = false;
  bool _isEnhancing = false;
  bool _isPhotoZoomed = false;

  bool get _isPhotoActionBusy =>
      _isRotating ||
      _isFlipping ||
      _isStamping ||
      _isCropping ||
      _isEnhancing;
  bool _showExifDrawer = false;
  bool _showNoteDrawer = false;
  bool _isEditFooterOpen = false;
  bool _isSavingNote = false;
  bool _videoControlsVisible = true;
  final Map<String, int> _photoRevisionMap = {};

  final ValueNotifier<int> _pauseSignal = ValueNotifier<int>(0);
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _noteFocusNode = FocusNode();

  final Map<String, MediaMetadata?> _metadataMap = {};
  final Map<String, DateTime> _fileDateMap = {};
  final Map<String, int> _fileSizeMap = {};
  final Map<String, ({Duration duration, Size size, MediaMetadata? metadata})>
  _videoInfoMap = {};
  final Map<String, MediaIntegrityReport> _integrityMap = {};
  final Set<String> _verifyingPaths = {};
  final Set<String> _sealingPaths = {};

  @override
  void initState() {
    super.initState();
    _photos = List<File>.from(widget.photos);
    _currentIndex = _photos.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, _photos.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
    if (widget.initialMetadata != null) {
      _metadataMap.addAll(widget.initialMetadata!);
    }
    for (final f in _photos) {
      if (!_metadataMap.containsKey(f.path)) {
        final cached = StorageService.instance.peekCachedMetadata(f.path);
        if (cached != null) _metadataMap[f.path] = cached;
      }
    }
    if (_photos.isNotEmpty) {
      _loadPageDetails(_photos[_currentIndex]);
    }
    if ((Platform.isAndroid || Platform.isIOS) &&
        SettingsController.instance.settings.fieldGloveMode) {
      unawaited(
        const MethodChannel('com.fulook.fulook/camera_lens')
            .invokeMethod('setWindowBrightness', {'brightness': 0.92})
            .catchError((_) {}),
      );
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid || Platform.isIOS) {
      unawaited(
        const MethodChannel('com.fulook.fulook/camera_lens')
            .invokeMethod('setWindowBrightness', {'brightness': -1.0})
            .catchError((_) {}),
      );
    }
    _pageController.dispose();
    _pauseSignal.dispose();
    _noteController.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  void _pauseActiveVideo() => _pauseSignal.value++;

  Future<void> _loadPageDetails(File file) async {
    final path = file.path;

    if (!_fileDateMap.containsKey(path) || !_fileSizeMap.containsKey(path)) {
      try {
        if (await file.exists()) {
          final stat = await file.stat();
          if (mounted) {
            setState(() {
              _fileDateMap[path] = stat.modified;
              _fileSizeMap[path] = stat.size;
            });
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;

    if (!_metadataMap.containsKey(path)) {
      try {
        final loaded = await StorageService.instance.loadMediaMetadata(file);
        if (mounted) {
          setState(() => _metadataMap[path] = loaded);
          if (_photos.isNotEmpty && _photos[_currentIndex].path == path) {
            _syncNoteTextForCurrent();
          }
        }
      } catch (_) {
        if (mounted) setState(() => _metadataMap[path] = null);
      }
    } else if (_photos.isNotEmpty && _photos[_currentIndex].path == path) {
      _syncNoteTextForCurrent();
    }

    if (mounted) {
      unawaited(_verifyMediaFile(file));
    }
  }

  Future<void> _verifyMediaFile(File file, {bool showToast = false}) async {
    final path = file.path;
    if (_verifyingPaths.contains(path)) return;
    if (mounted) {
      setState(() => _verifyingPaths.add(path));
    }
    try {
      final report = await StorageService.instance.verifyMediaIntegrity(file);
      if (!mounted) return;
      setState(() {
        _verifyingPaths.remove(path);
        _integrityMap[path] = report;
      });
      if (showToast) {
        final uiMeta = galleryIntegrityUiMeta(context.fulook, report.status);
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(uiMeta.label),
              duration: const Duration(seconds: 2),
            ),
          );
      }
    } catch (_) {
      if (mounted) setState(() => _verifyingPaths.remove(path));
    }
  }

  Future<void> _sealCurrentMedia(File file) async {
    final path = file.path;
    if (_sealingPaths.contains(path)) return;
    HapticFeedback.mediumImpact();
    setState(() => _sealingPaths.add(path));
    try {
      final updated = await StorageService.instance.sealExistingMedia(file);
      if (!mounted) return;
      if (updated != null) {
        _metadataMap[path] = updated;
      }
      _integrityMap.remove(path);
      setState(() => _sealingPaths.remove(path));
      await _verifyMediaFile(file, showToast: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sealingPaths.remove(path));
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t('Không thể niêm phong tệp lúc này.', 'Unable to seal file right now.'),
      );
    }
  }

  Future<void> _copySha256Sum(
    File file,
    MediaIntegrityReport? report,
    MediaMetadata? meta,
  ) async {
    final hash = report?.liveSha256 ?? report?.storedSha256 ?? meta?.sha256Hash;
    if (hash == null || hash.trim().isEmpty) return;
    HapticFeedback.selectionClick();
    final line = StorageService.formatSha256SumLine(hash, file.path);
    await Clipboard.setData(ClipboardData(text: line));
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      AppStrings.t('Đã sao chép chuỗi sha256sum', 'Copied sha256sum string'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _exportProofCertificate(
    File file,
    MediaMetadata? meta,
    MediaIntegrityReport? report,
  ) async {
    HapticFeedback.selectionClick();
    final effectiveReport =
        report ?? await StorageService.instance.verifyMediaIntegrity(file);
    if (!mounted) return;
    final jsonText = StorageService.instance.buildProofCertificateJson(
      file,
      meta,
      effectiveReport,
    );
    try {
      final fileName = '${_extractFileName(file.path)}.proof.json';
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(utf8.encode(jsonText)),
              mimeType: 'application/json',
              name: fileName,
            ),
          ],
          text: AppStrings.t('Chứng thư SHA-256 FULOOK: ${_extractFileName(file.path)}', 'FULOOK SHA-256 Certificate: ${_extractFileName(file.path)}'),
          sharePositionOrigin: _viewerShareOriginRect(),
        ),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: jsonText));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(AppStrings.t('Đã sao chép chứng thư SHA-256 JSON vào bộ nhớ tạm', 'Copied SHA-256 JSON certificate to clipboard')),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  void _syncNoteTextForCurrent() {
    if (!mounted || _photos.isEmpty) return;
    final note = _metadataMap[_photos[_currentIndex].path]?.customNote ?? '';
    if (_noteController.text != note) {
      _noteController.value = TextEditingValue(
        text: note,
        selection: TextSelection.collapsed(offset: note.length),
      );
    }
  }

  void _toggleExifDrawer() {
    HapticFeedback.selectionClick();
    _noteFocusNode.unfocus();
    setState(() {
      _showExifDrawer = !_showExifDrawer;
      if (_showExifDrawer) _showNoteDrawer = false;
    });
  }

  void _toggleNoteDrawer() {
    HapticFeedback.selectionClick();
    final nextOpen = !_showNoteDrawer;
    if (nextOpen) {
      _syncNoteTextForCurrent();
    } else {
      _noteFocusNode.unfocus();
    }
    setState(() {
      _showNoteDrawer = nextOpen;
      if (_showNoteDrawer) _showExifDrawer = false;
    });
  }

  Future<void> _saveFieldNote() async {
    if (_photos.isEmpty || _isSavingNote) return;
    HapticFeedback.mediumImpact();
    final currentFile = _photos[_currentIndex];
    final text = _noteController.text.trim();

    setState(() => _isSavingNote = true);
    try {
      final updated = await StorageService.instance.updateMediaNote(
        currentFile,
        text,
      );
      if (!mounted) return;
      _noteFocusNode.unfocus();
      setState(() {
        if (updated != null) {
          _metadataMap[currentFile.path] = updated;
          if (StorageService.isVideoFile(currentFile)) {
            _VideoGridInfoCache.putKnownInfo(
              currentFile.path,
              metadata: updated,
              metadataLoaded: true,
            );
          }
        }
        _integrityMap.remove(currentFile.path);
        _hasMutated = true;
        widget.onMutated?.call();
        _isSavingNote = false;
        _showNoteDrawer = false;
      });
      unawaited(_verifyMediaFile(currentFile));
      FulookFeedback.showSuccess(
        context,
        AppStrings.t('Đã lưu ghi chú', 'Note saved'),
        duration: const Duration(seconds: 2),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingNote = false);
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t('Không thể lưu ghi chú lúc này.', 'Unable to save note right now.'),
      );
    }
  }

  Future<void> _applyPhotoTransformResult(
    File originalFile,
    File targetFile, {
    MediaMetadata? updatedMeta,
    String? snackMessage,
  }) async {
    await _evictGalleryPhotoFileCache(originalFile);
    if (targetFile.path != originalFile.path) {
      await _evictGalleryPhotoFileCache(targetFile);
    }
    final refreshedMeta =
        updatedMeta ?? await StorageService.instance.loadMediaMetadata(targetFile);
    if (!mounted) return;
    setState(() {
      final targetIdx = _photos.indexWhere((f) => f.path == originalFile.path);
      final updateIdx = targetIdx != -1 ? targetIdx : _currentIndex;
      if (updateIdx >= 0 && updateIdx < _photos.length) {
        _photos[updateIdx] = targetFile;
      }
      if (refreshedMeta != null) {
        _metadataMap[targetFile.path] = refreshedMeta;
      }
      _photoRevisionMap[targetFile.path] =
          (_photoRevisionMap[targetFile.path] ?? 0) + 1;
      _fileSizeMap.remove(targetFile.path);
      _integrityMap.remove(originalFile.path);
      _integrityMap.remove(targetFile.path);
      _hasMutated = true;
      widget.onMutated?.call();
    });
    await _loadPageDetails(targetFile);
    if (mounted && snackMessage != null) {
      FulookFeedback.showSuccess(
        context,
        snackMessage,
        duration: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _rotateCurrentPhoto() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;

    HapticFeedback.mediumImpact();
    setState(() => _isRotating = true);
    try {
      final rotated = await StorageService.instance.rotatePhoto90(currentFile);
      if (!mounted) return;
      if (rotated == null) {
        FulookFeedback.showWarning(context, AppStrings.t('Không thể xoay ảnh', 'Unable to rotate photo'));
        return;
      }
      await _applyPhotoTransformResult(currentFile, rotated);
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể xoay ảnh lúc này.', 'Unable to rotate photo right now.'),
        );
      }
    } finally {
      if (mounted) setState(() => _isRotating = false);
    }
  }

  Future<void> _flipCurrentPhoto() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;

    HapticFeedback.mediumImpact();
    setState(() => _isFlipping = true);
    try {
      final flipped = await StorageService.instance.flipPhotoHorizontal(
        currentFile,
      );
      if (!mounted) return;
      if (flipped == null) {
        FulookFeedback.showWarning(context, AppStrings.t('Không thể lật ngang ảnh', 'Unable to flip photo'));
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        flipped,
        snackMessage: AppStrings.t('Đã lật ngang ảnh', 'Photo flipped horizontally'),
      );
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể lật ngang ảnh lúc này.', 'Unable to flip photo right now.'),
        );
      }
    } finally {
      if (mounted) setState(() => _isFlipping = false);
    }
  }

  Future<void> _retroStampCurrentPhoto() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t('Đóng tem GPS lên ảnh đã chụp', 'Add GPS stamp to existing photo'),
    )) {
      return;
    }
    if (!mounted) return;

    HapticFeedback.mediumImpact();
    setState(() => _isStamping = true);
    try {
      final settings = SettingsController.instance.settings;
      final effectiveSettings = settings.showWatermark
          ? settings
          : settings.copyWith(showWatermark: true);
      final stamped = await StorageService.instance.retroApplyWatermark(
        currentFile,
        effectiveSettings,
      );
      if (!mounted) return;
      if (stamped == null) {
        FulookFeedback.showWarning(context, AppStrings.t('Không thể đóng tem lên ảnh', 'Unable to stamp photo'));
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        stamped,
        snackMessage: AppStrings.t('Đã đóng tem lên ảnh', 'Stamp added to photo'),
      );
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể đóng tem lên ảnh lúc này.', 'Unable to stamp photo right now.'),
        );
      }
    } finally {
      if (mounted) setState(() => _isStamping = false);
    }
  }

  Future<void> _showCropAspectSheet() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;

    HapticFeedback.selectionClick();
    final c = context.fulook;
    final chosen = await showModalBottomSheet<CameraAspectRatio>(
      context: context,
      backgroundColor: c.bgChrome,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        const options = <(CameraAspectRatio ratio, String label)>[
          (CameraAspectRatio.ratio1_1, '1:1'),
          (CameraAspectRatio.ratio4_3, '4:3'),
          (CameraAspectRatio.ratio16_9, '16:9'),
        ];
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.t('Cắt tỉ lệ khung hình', 'Crop aspect ratio'),
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final opt in options)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.of(sheetCtx).pop(opt.$1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: c.skyTint,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            opt.$2,
                            style: TextStyle(
                              color: c.skyText,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (chosen == null || !mounted) return;
    await _cropCurrentPhoto(chosen);
  }

  Future<void> _cropCurrentPhoto(CameraAspectRatio ratio) async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;

    HapticFeedback.mediumImpact();
    setState(() => _isCropping = true);
    try {
      final cropped = await StorageService.instance.cropPhotoToAspectRatio(
        currentFile,
        ratio,
      );
      if (!mounted) return;
      if (cropped == null) {
        FulookFeedback.showWarning(context, AppStrings.t('Không thể cắt ảnh', 'Unable to crop photo'));
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        cropped,
        snackMessage: AppStrings.t('Đã cắt ảnh ${ratio.displayName}', 'Cropped photo ${ratio.displayName}'),
      );
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể cắt ảnh lúc này.', 'Unable to crop photo right now.'),
        );
      }
    } finally {
      if (mounted) setState(() => _isCropping = false);
    }
  }

  Future<void> _enhanceCurrentPhoto() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t('Làm nét & tăng tương phản ảnh', 'Sharpen & enhance photo contrast'),
    )) {
      return;
    }
    if (!mounted) return;

    HapticFeedback.mediumImpact();
    setState(() => _isEnhancing = true);
    try {
      final enhanced = await StorageService.instance.enhancePhotoClarity(
        currentFile,
      );
      if (!mounted) return;
      if (enhanced == null) {
        FulookFeedback.showWarning(context, AppStrings.t('Không thể làm nét ảnh', 'Unable to sharpen photo'));
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        enhanced,
        snackMessage: AppStrings.t('Đã tăng độ nét & tương phản ảnh', 'Enhanced photo sharpness & contrast'),
      );
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể làm nét ảnh lúc này.', 'Unable to sharpen photo right now.'),
        );
      }
    } finally {
      if (mounted) setState(() => _isEnhancing = false);
    }
  }

  Rect? _viewerShareOriginRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.attached) {
      final origin = box.localToGlobal(Offset.zero);
      if (box.size.width > 0 && box.size.height > 0) {
        return origin & box.size;
      }
    }
    final size = MediaQuery.maybeSizeOf(context);
    if (size == null || size.width <= 0 || size.height <= 0) return null;
    return Rect.fromLTWH(size.width * 0.5 - 1, size.height * 0.5 - 1, 2, 2);
  }

  Future<void> _shareCurrentMedia() async {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
    _pauseActiveVideo();
    final currentFile = _photos[_currentIndex];
    final xfile = XFile(currentFile.path);
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [xfile],
          sharePositionOrigin: _viewerShareOriginRect(),
        ),
      );
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể chia sẻ tệp lúc này.', 'Unable to share files right now.'),
        );
      }
    }
  }

  Future<void> _confirmDelete() async {
    HapticFeedback.heavyImpact();
    if (_photos.isEmpty) return;
    _pauseActiveVideo();
    final currentFile = _photos[_currentIndex];
    final isVideo = StorageService.isVideoFile(currentFile);
    final c = context.fulook;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: c.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          title: Text(
            isVideo ? AppStrings.t('Xóa video này?', 'Delete this video?') : AppStrings.t('Xóa ảnh này?', 'Delete this photo?'),
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            isVideo
                ? AppStrings.t('Video sẽ bị xóa khỏi thiết bị.', 'This video will be deleted from this device.')
                : AppStrings.t('Ảnh sẽ bị xóa khỏi thiết bị.', 'This photo will be deleted from this device.'),
            style: TextStyle(color: c.muted, fontSize: 13.5, height: 1.4),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(AppStrings.t(AppStrings.t('Hủy', 'Cancel'), 'Cancel'), style: TextStyle(color: c.ink2)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: c.danger,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                AppStrings.t('Xóa', 'Delete'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    final deleted = await StorageService.instance.deletePhoto(currentFile);
    if (!deleted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.t(
                'Không thể xóa tệp này trên thiết bị',
                'Unable to delete this file on device',
              ),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    await GalleryAlbumService.instance.removePathEverywhere(currentFile.path);
    _VideoGridInfoCache.evict(currentFile.path);
    _videoInfoMap.remove(currentFile.path);
    _metadataMap.remove(currentFile.path);
    if (!isVideo) {
      await _evictGalleryPhotoFileCache(currentFile);
    }

    _hasMutated = true;
    widget.onMutated?.call();
    if (!mounted) return;

    final removedIdx = _photos.indexWhere((f) => f.path == currentFile.path);
    final updatedPhotos = List<File>.from(_photos)
      ..removeWhere((f) => f.path == currentFile.path);
    if (updatedPhotos.isEmpty) {
      Navigator.of(context).pop(true);
      return;
    }

    final adjustedIndex = (removedIdx >= 0 && removedIdx < _currentIndex)
        ? _currentIndex - 1
        : _currentIndex;
    final nextIndex = adjustedIndex.clamp(0, updatedPhotos.length - 1);
    setState(() {
      _photos = updatedPhotos;
      _currentIndex = nextIndex;
      _isPhotoZoomed = false;
      _showNoteDrawer = false;
    });

    _loadPageDetails(updatedPhotos[nextIndex]);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pageController.hasClients) {
        _pageController.jumpToPage(nextIndex);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    if (_photos.isEmpty) {
      return PopScope(
        canPop: widget.onMutated != null || !_hasMutated,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_hasMutated);
        },
        child: Scaffold(
          backgroundColor: c.bgChrome,
          body: Center(
            child: Text(
              AppStrings.t('Không có phương tiện', 'No media'),
              style: TextStyle(color: c.ink2),
            ),
          ),
        ),
      );
    }

    final settings = SettingsController.instance.settings;
    final mediaQuery = MediaQuery.of(context);
    final size = mediaQuery.size;
    final padding = mediaQuery.padding;
    final isLandscape = size.width > size.height;
    final isCompactBar = size.height < 460;

    final currentFile = _photos[_currentIndex];
    final currentIsVideo = StorageService.isVideoFile(currentFile);
    final currentMeta =
        _metadataMap[currentFile.path] ??
        _videoInfoMap[currentFile.path]?.metadata;
    final effectiveTimestamp =
        currentMeta?.timestamp ?? _fileDateMap[currentFile.path];
    final headerTimeStr = effectiveTimestamp != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(effectiveTimestamp)
        : _extractFileName(currentFile.path);

    return PopScope(
      canPop: widget.onMutated != null || !_hasMutated,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_hasMutated);
      },
      child: Scaffold(
        backgroundColor: c.bgChrome,
        resizeToAvoidBottomInset: true,
        body: Column(
          children: [
            Container(
              padding: EdgeInsets.only(top: padding.top),
              color: c.bgChrome,
              child: SizedBox(
                height: isCompactBar ? 44 : 48,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: padding.left + 4,
                    right: padding.right + 8,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: c.ink,
                          size: 20,
                        ),
                        tooltip: AppStrings.t('Quay lại', 'Back'),
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          Navigator.of(context).pop(_hasMutated);
                        },
                      ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              headerTimeStr,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (_photos.length > 1) ...[
                              const SizedBox(height: 1),
                              Text(
                                '${_currentIndex + 1} / ${_photos.length}',
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: IconButton(
                          key: const ValueKey('viewer_header_more_btn'),
                          tooltip: AppStrings.t('Tùy chọn', 'Options'),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.more_vert_rounded,
                            color: c.ink,
                            size: 21,
                          ),
                          onPressed: () => _showViewerMoreBottomSheet(
                            c,
                            currentFile,
                            currentIsVideo,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Clean unobstructed photo / video stage
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  PageView.builder(
                    controller: _pageController,
                    physics: (_isPhotoZoomed || _isPhotoActionBusy)
                        ? const NeverScrollableScrollPhysics()
                        : const BouncingScrollPhysics(),
                    itemCount: _photos.length,
                    onPageChanged: (index) {
                      _noteFocusNode.unfocus();
                      setState(() {
                        _currentIndex = index;
                        _isPhotoZoomed = false;
                        _showNoteDrawer = false;
                        _videoControlsVisible = true;
                      });
                      _loadPageDetails(_photos[index]);
                    },
                    itemBuilder: (context, index) {
                      final mediaFile = _photos[index];
                      if (StorageService.isVideoFile(mediaFile)) {
                        return FulookInAppVideoPlayer(
                          key: ValueKey(mediaFile.path),
                          videoFile: mediaFile,
                          isActive: index == _currentIndex,
                          showControls: _videoControlsVisible,
                          pauseSignal: _pauseSignal,
                          bottomInset: 14.0,
                          onControlsVisibilityChanged: (visible) {
                            if (mounted && _videoControlsVisible != visible) {
                              setState(() => _videoControlsVisible = visible);
                            }
                          },
                          onVideoInfoReady: (duration, size, metadata) {
                            _VideoGridInfoCache.putKnownInfo(
                              mediaFile.path,
                              duration: duration,
                              resolution: size,
                              metadata: metadata,
                              metadataLoaded: true,
                              durationProbed: true,
                            );
                            _videoInfoMap[mediaFile.path] = (
                              duration: duration,
                              size: size,
                              metadata: metadata,
                            );
                            if (metadata != null) {
                              _metadataMap[mediaFile.path] = metadata;
                            }
                            if (mounted && index == _currentIndex) {
                              setState(() {});
                            }
                          },
                        );
                      }

                      return _ZoomablePhotoPage(
                        key: ValueKey('photo_${mediaFile.path}'),
                        photoFile: mediaFile,
                        revision: _photoRevisionMap[mediaFile.path] ?? 0,
                        isActive: index == _currentIndex,
                        onTap: () {
                          if (_showNoteDrawer) {
                            _noteFocusNode.unfocus();
                            setState(() => _showNoteDrawer = false);
                          }
                        },
                        onZoomChanged: (zoomed) {
                          if (index == _currentIndex &&
                              _isPhotoZoomed != zoomed &&
                              mounted) {
                            setState(() => _isPhotoZoomed = zoomed);
                          }
                        },
                      );
                    },
                  ),
                  if (_isPhotoActionBusy)
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                _isStamping
                                    ? AppStrings.t('Đang đóng tem...', 'Applying stamp...')
                                    : AppStrings.t('Đang xử lý ảnh...', 'Processing photo...'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            if (_showExifDrawer)
              _buildExifDrawer(
                c: c,
                file: currentFile,
                isVideo: currentIsVideo,
                meta: currentMeta,
                timestamp: effectiveTimestamp,
                settings: settings,
                isLandscape: isLandscape,
                screenHeight: size.height,
                padding: padding,
              ),

            if (_showNoteDrawer) _buildNoteDrawer(c: c, padding: padding),

            if (mediaQuery.viewInsets.bottom <= 80)
              _buildBottomActionBar(
                c: c,
                isVideo: currentIsVideo,
                isLandscape: isLandscape,
                padding: padding,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildExifDrawer({
    required FulookColors c,
    required File file,
    required bool isVideo,
    required MediaMetadata? meta,
    required DateTime? timestamp,
    required SettingsModel settings,
    required bool isLandscape,
    required double screenHeight,
    required EdgeInsets padding,
  }) {
    final hasCoords = meta?.latitude != null && meta?.longitude != null;
    final formattedCoords = hasCoords
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            meta!.latitude!,
            meta.longitude!,
            settings.coordinateFormat,
          )
        : AppStrings.t('Chưa có tọa độ', 'No coordinates');

    final zoom = meta?.zoomLevel ?? 1.0;
    final focalMm = (24.0 * zoom).round();
    final ratio = (meta?.aspectRatio.trim().isNotEmpty ?? false)
        ? meta!.aspectRatio.trim()
        : '4:3';
    final lensSummary = '${zoom.toStringAsFixed(1)}× (${focalMm}mm) • $ratio';

    final locationText =
        (meta?.address != null && meta!.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : _extractFileName(file.path);
    final timestampText = timestamp != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(timestamp)
        : null;

    final fileSizeBytes = _fileSizeMap[file.path] ?? 0;
    final videoInfo = _videoInfoMap[file.path];

    final extraChips = <String>[
      if (meta?.altitude != null)
        AppStrings.t('Cao độ ${LocationService.formatAltitudeFromNum(meta!.altitude!)}', 'Alt ${LocationService.formatAltitudeFromNum(meta.altitude!)}'),
      if (meta?.accuracy != null && meta!.accuracy! > 0)
        AppStrings.t('Sai số ${LocationService.formatAccuracy(meta.accuracy)}', 'Acc ${LocationService.formatAccuracy(meta.accuracy)}'),
      if (meta?.heading != null && meta!.heading! >= 0)
        AppStrings.t('La bàn ${LocationService.formatHeading(meta.heading)}', 'Compass ${LocationService.formatHeading(meta.heading)}'),
      if (meta != null && meta.projectName.trim().isNotEmpty)
        AppStrings.t(AppStrings.t('Dự án: ${meta.projectName.trim()}', 'Project: ${meta.projectName.trim()}'), 'Project: ${meta.projectName.trim()}'),
      if (meta != null && meta.inspectorName.trim().isNotEmpty)
        AppStrings.t('Người chụp: ${meta.inspectorName.trim()}', 'By: ${meta.inspectorName.trim()}'),
      if (videoInfo != null && videoInfo.duration.inMilliseconds > 0)
        AppStrings.t('Thời lượng ${_formatVideoDuration(videoInfo.duration)}', 'Duration ${_formatVideoDuration(videoInfo.duration)}'),
      if (videoInfo != null &&
          videoInfo.size.width > 0 &&
          videoInfo.size.height > 0)
        '${videoInfo.size.width.round()}×${videoInfo.size.height.round()}',
      if (fileSizeBytes > 0) _formatFileSize(fileSizeBytes),
    ];

    final availHeight = math.max(
      80.0,
      screenHeight - padding.top - padding.bottom - 140.0,
    );

    return Container(
      constraints: BoxConstraints(
        maxHeight: math.min(
          availHeight,
          math.max(120.0, screenHeight * (isLandscape ? 0.42 : 0.40)),
        ),
      ),
      color: c.bgChrome,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              padding.left + 16,
              10,
              padding.right + 16,
              10,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: _toggleExifDrawer,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 58,
                          height: 58,
                          child: isVideo
                              ? (() {
                                  final vThumb = _VideoGridInfoCache.get(
                                    file.path,
                                  )?.thumbnailBytes;
                                  if (vThumb != null && vThumb.isNotEmpty) {
                                    return Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        Image.memory(
                                          vThumb,
                                          fit: BoxFit.cover,
                                          cacheWidth: 160,
                                        ),
                                        Center(
                                          child: Container(
                                            width: 24,
                                            height: 24,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: Colors.black
                                                  .withValues(alpha: 0.55),
                                            ),
                                            child: const Icon(
                                              Icons.play_arrow_rounded,
                                              color: Colors.white,
                                              size: 16,
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  }
                                  return Container(
                                    color: c.bgControl,
                                    alignment: Alignment.center,
                                    child: Icon(
                                      Icons.videocam_rounded,
                                      color: c.skyText,
                                      size: 26,
                                    ),
                                  );
                                })()
                              : _buildGalleryPhotoImage(
                                  file,
                                  fit: BoxFit.cover,
                                  width: 58,
                                  height: 58,
                                  cacheWidth: 160,
                                  errorBuilder: (_, _, _) => Container(
                                    color: c.bgControl,
                                    alignment: Alignment.center,
                                    child: Icon(
                                      Icons.broken_image_outlined,
                                      color: c.muted,
                                      size: 22,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            locationText,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          if (timestampText != null) ...[
                            const SizedBox(height: 3),
                            Text(
                              timestampText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink2,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Divider(height: 1, thickness: 0.7, color: c.hairline),
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: !hasCoords
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          Clipboard.setData(
                            ClipboardData(text: formattedCoords),
                          );
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(AppStrings.t('Đã sao chép: $formattedCoords', 'Copied: $formattedCoords')),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                        },
                  child: Row(
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(
                          AppStrings.t('Tọa độ', 'Coordinates'),
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          formattedCoords,
                          style: TextStyle(
                            color: hasCoords ? c.skyText : c.ink2,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                      if (hasCoords)
                        Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color: c.skyText,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(
                      width: 96,
                      child: Text(
                        AppStrings.t('Thông số', 'Info'),
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        [
                          lensSummary,
                          if (fileSizeBytes > 0) _formatFileSize(fileSizeBytes),
                        ].join(' • '),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                if (extraChips.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(
                          AppStrings.t('Chi tiết', 'Details'),
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          extraChips.join(' · '),
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (meta != null && meta.customNote.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 96,
                        child: Text(
                          AppStrings.t('Ghi chú', 'Note'),
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          meta.customNote.trim(),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 12.5,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                _buildViewerIntegrityCard(c, file, meta),
                if (StorageService.instance.isRecoveredFromEmbeddedMetadata(
                      file.path,
                    ) &&
                    !ProService.instance.isPro) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: c.skyText.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 18,
                          color: c.skyText,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.t('Đã khôi phục thông số gốc từ ảnh', 'Restored original photo metadata'),
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                AppStrings.t('Đồng bộ & quản lý ảnh hiện trường chuyên nghiệp với Pro', 'Sync & manage field photos professionally with Pro'),
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 11,
                                  height: 1.25,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () async {
                            HapticFeedback.selectionClick();
                            await ProService.requirePro(
                              context,
                              featureTitle:
                                  AppStrings.t('Đồng bộ & quản lý ảnh hiện trường chuyên nghiệp', 'Sync & manage field photos professionally'),
                            );
                            if (mounted) setState(() {});
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyDeep,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              AppStrings.t('Mở Pro', 'Unlock Pro'),
                              style: TextStyle(
                                color: c.onAccent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildViewerIntegrityCard(
    FulookColors c,
    File file,
    MediaMetadata? meta,
  ) {
    final report = _integrityMap[file.path];
    final isVerifying = _verifyingPaths.contains(file.path);
    final isSealing = _sealingPaths.contains(file.path);
    final uiMeta = galleryIntegrityUiMeta(c, report?.status);
    final displayHash =
        report?.liveSha256 ?? report?.storedSha256 ?? meta?.sha256Hash;
    final hasAnyHash = displayHash != null && displayHash.trim().isNotEmpty;

    Widget subPill(String label, bool? ok) {
      final fg = ok == true ? c.emerald : (ok == false ? c.danger : c.ink2);
      final bg = ok == true
          ? c.emeraldTint
          : (ok == false ? c.dangerTint : c.bgChrome);
      final stateText = ok == true ? '✓' : (ok == false ? '✕' : '•');
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '$stateText $label',
          style: TextStyle(
            color: fg,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    Widget actionPill({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      Color? fg,
      Color? bg,
    }) {
      return GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: bg ?? c.bgChrome,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: fg ?? c.skyText),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: fg ?? c.skyText,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('viewer_integrity_card'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Container(
                  key: const ValueKey('viewer_integrity_badge'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: uiMeta.bg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isVerifying)
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: uiMeta.fg,
                          ),
                        )
                      else
                        Icon(uiMeta.icon, size: 13.5, color: uiMeta.fg),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          isVerifying ? AppStrings.t('Đang kiểm tra SHA-256...', 'Checking SHA-256...') : uiMeta.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: uiMeta.fg,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (hasAnyHash) ...[
            const SizedBox(height: 6),
            Text(
              'SHA-256: $displayHash',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 10,
                fontFamily: 'monospace',
                height: 1.3,
              ),
            ),
          ],
          if (report != null &&
              report.storedSha256 != null &&
              report.liveSha256 != null &&
              report.storedSha256!.toUpperCase() !=
                  report.liveSha256!.toUpperCase()) ...[
            const SizedBox(height: 3),
            Text(
              AppStrings.t('Đã lưu: ${report.storedSha256}', 'Saved: ${report.storedSha256}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.danger,
                fontSize: 10,
                fontFamily: 'monospace',
              ),
            ),
          ],
          if (report != null &&
              (report.captureSealValid != null ||
                  report.metadataSealValid != null ||
                  report.hmacValid != null ||
                  report.originalValid != null)) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                if (report.captureSealValid != null)
                  subPill(AppStrings.t('Niêm phong chụp', 'Capture seal'), report.captureSealValid),
                if (report.metadataSealValid != null)
                  subPill('Metadata', report.metadataSealValid),
                if (report.hmacValid != null)
                  subPill(AppStrings.t('HMAC thiết bị', 'Device HMAC'), report.hmacValid),
                if (report.originalValid != null)
                  subPill(AppStrings.t('Ảnh gốc', 'Original'), report.originalValid),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              actionPill(
                key: const ValueKey('viewer_verify_sha256_btn'),
                icon: Icons.verified_user_outlined,
                label: AppStrings.t('Xác minh SHA-256', 'Verify SHA-256'),
                onTap: isVerifying
                    ? null
                    : () => _verifyMediaFile(file, showToast: true),
              ),
              if (hasAnyHash)
                actionPill(
                  key: const ValueKey('viewer_copy_sha256_btn'),
                  icon: Icons.copy_rounded,
                  label: AppStrings.t('Sao chép SHA-256', 'Copy SHA-256'),
                  onTap: () => _copySha256Sum(file, report, meta),
                ),
              actionPill(
                key: const ValueKey('viewer_export_proof_btn'),
                icon: Icons.article_outlined,
                label: AppStrings.t('Xuất chứng thư JSON', 'Export JSON Certificate'),
                onTap: () => _exportProofCertificate(file, meta, report),
              ),
              if (report?.status == IntegrityStatus.unsealed)
                actionPill(
                  key: const ValueKey('viewer_seal_now_btn'),
                  icon: Icons.lock_outline_rounded,
                  label: isSealing ? AppStrings.t('Đang niêm phong...', 'Sealing...') : AppStrings.t('Niêm phong ngay', 'Seal Now'),
                  fg: c.onAccent,
                  bg: c.skyDeep,
                  onTap: isSealing ? null : () => _sealCurrentMedia(file),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoteDrawer({
    required FulookColors c,
    required EdgeInsets padding,
  }) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        padding.left + 16,
        10,
        padding.right + 16,
        10,
      ),
      color: c.bgChrome,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextField(
                  controller: _noteController,
                  focusNode: _noteFocusNode,
                  minLines: 1,
                  maxLines: 2,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _saveFieldNote(),
                  style: TextStyle(color: c.ink, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: AppStrings.t('Nhập ghi chú...', 'Enter note...'),
                    hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
                    filled: true,
                    fillColor: c.bgControl,
                    isDense: true,
                    suffixIcon: _noteController.text.isNotEmpty
                        ? IconButton(
                            key: const ValueKey('gallery_clear_note_btn'),
                            tooltip: AppStrings.t('Xóa ghi chú', 'Clear note'),
                            padding: EdgeInsets.zero,
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              setState(() => _noteController.clear());
                            },
                            icon: Icon(
                              Icons.cancel_rounded,
                              color: c.muted,
                              size: 17,
                            ),
                          )
                        : null,
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _isSavingNote ? null : _saveFieldNote,
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.skyDeep,
                  foregroundColor: c.onAccent,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  minimumSize: const Size(56, 40),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isSavingNote
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.onAccent,
                        ),
                      )
                    : Text(
                        AppStrings.t('Lưu', 'Save'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showViewerMoreBottomSheet(
    FulookColors c,
    File currentFile,
    bool currentIsVideo,
  ) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        Widget item({
          required IconData icon,
          required String title,
          Color? iconColor,
          required VoidCallback onTap,
        }) {
          return ListTile(
            leading: Icon(icon, size: 22, color: iconColor ?? c.ink),
            title: Text(
              title,
              style: TextStyle(
                color: c.ink,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () {
              Navigator.of(sheetCtx).pop();
              onTap();
            },
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: c.hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                item(
                  icon: Icons.info_outline_rounded,
                  title: AppStrings.t('Chi tiết & Thông số ảnh', 'Photo Details & Info'),
                  onTap: _toggleExifDrawer,
                ),
                item(
                  icon: Icons.verified_user_outlined,
                  title: AppStrings.t('Kiểm tra tính toàn vẹn', 'Integrity Verification'),
                  iconColor: c.emerald,
                  onTap: () {
                    if (!_showExifDrawer && mounted) {
                      setState(() => _showExifDrawer = true);
                    }
                    unawaited(
                      _verifyMediaFile(currentFile, showToast: true),
                    );
                  },
                ),
                if (!currentIsVideo)
                  item(
                    icon: Icons.compare_rounded,
                    title: AppStrings.t('Đối chiếu Trước – Sau', 'Before – After Compare'),
                    iconColor: c.skyDeep,
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      Navigator.of(context).pop(currentFile.path);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomActionBar({
    required FulookColors c,
    required bool isVideo,
    required bool isLandscape,
    required EdgeInsets padding,
  }) {
    final barHeight = isLandscape ? 48.0 : 60.0;
    final actions = <Widget>[
      _buildBottomAction(
        icon: Icons.info_outline_rounded,
        label: AppStrings.t('Thông số', 'Info'),
        tooltip: AppStrings.t('Thông số', 'Info'),
        color: _showExifDrawer ? c.skyDeep : c.ink,
        isActive: _showExifDrawer,
        activeTint: c.skyTint,
        compact: isLandscape,
        onTap: _toggleExifDrawer,
      ),
      _buildBottomAction(
        icon: Icons.edit_outlined,
        label: AppStrings.t('Chỉnh sửa', 'Edit'),
        tooltip: AppStrings.t('Chỉnh sửa ảnh', 'Edit photo'),
        color: (_isEditFooterOpen || _showNoteDrawer) ? c.skyDeep : c.ink,
        isActive: _isEditFooterOpen || _showNoteDrawer,
        activeTint: c.skyTint,
        compact: isLandscape,
        onTap: () {
          HapticFeedback.selectionClick();
          if (isVideo) {
            _toggleNoteDrawer();
          } else {
            setState(() => _isEditFooterOpen = !_isEditFooterOpen);
          }
        },
      ),
      _buildBottomAction(
        icon: GalleryAlbumService.instance.isFavorite(
                _photos[_currentIndex].path,
              )
            ? Icons.favorite_rounded
            : Icons.favorite_border_rounded,
        label: AppStrings.t('Yêu thích', 'Favorite'),
        tooltip: AppStrings.t('Yêu thích', 'Favorite'),
        color: GalleryAlbumService.instance.isFavorite(
                _photos[_currentIndex].path,
              )
            ? const Color(0xFFFB7185)
            : c.ink,
        compact: isLandscape,
        onTap: () async {
          HapticFeedback.selectionClick();
          await GalleryAlbumService.instance.toggleFavorite(
            _photos[_currentIndex].path,
          );
          if (mounted) setState(() {});
        },
      ),
      _buildBottomAction(
        icon: Icons.ios_share_rounded,
        label: AppStrings.t('Chia sẻ', 'Share'),
        tooltip: AppStrings.t('Chia sẻ', 'Share'),
        color: c.ink,
        compact: isLandscape,
        onTap: _shareCurrentMedia,
      ),
      _buildBottomAction(
        icon: Icons.delete_outline_rounded,
        label: AppStrings.t('Xóa', 'Delete'),
        tooltip: AppStrings.t('Xóa', 'Delete'),
        color: c.danger,
        compact: isLandscape,
        onTap: _confirmDelete,
      ),
    ];

    final minItemWidth = isLandscape ? 48.0 : 62.0;

    return Container(
      padding: EdgeInsets.only(
        bottom: padding.bottom,
        left: padding.left + 4,
        right: padding.right + 4,
      ),
      color: c.bgChrome,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SizedBox(
            height: barHeight,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: (_isEditFooterOpen && !isVideo)
                  ? Row(
                      key: const ValueKey('viewer_inline_edit_footer'),
                      children: [
                        _buildBottomAction(
                          icon: Icons.check_rounded,
                          label: AppStrings.t('Xong', 'Done'),
                          tooltip: AppStrings.t('Xong chỉnh sửa', 'Done editing'),
                          color: c.skyDeep,
                          isActive: true,
                          activeTint: c.skyTint,
                          compact: isLandscape,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _isEditFooterOpen = false);
                          },
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: ListenableBuilder(
                            listenable: ProService.instance,
                            builder: (context, _) {
                              final isPro = ProService.instance.isPro;
                              return SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: minItemWidth + 4,
                                      child: _buildBottomAction(
                                        icon: Icons.rotate_90_degrees_cw_rounded,
                                        label: AppStrings.t('Xoay 90°', 'Rotate 90°'),
                                        tooltip: AppStrings.t('Xoay 90°', 'Rotate 90°'),
                                        color: _isRotating ? c.muted : c.ink,
                                        compact: isLandscape,
                                        onTap: _rotateCurrentPhoto,
                                      ),
                                    ),
                                    SizedBox(
                                      width: minItemWidth + 4,
                                      child: _buildBottomAction(
                                        icon: Icons.crop_rounded,
                                        label: AppStrings.t('Cắt khung', 'Crop'),
                                        tooltip: AppStrings.t('Cắt khung ảnh', 'Crop photo'),
                                        color: _isCropping ? c.muted : c.ink,
                                        compact: isLandscape,
                                        onTap: _showCropAspectSheet,
                                      ),
                                    ),
                                    SizedBox(
                                      width: minItemWidth + 4,
                                      child: _buildBottomAction(
                                        icon: Icons.deblur_rounded,
                                        label: isPro ? AppStrings.t('Làm nét', 'Sharpen') : AppStrings.t('Làm nét ★', 'Sharpen ★'),
                                        tooltip: AppStrings.t('Làm nét ảnh', 'Sharpen photo'),
                                        color: _isEnhancing ? c.muted : c.ink,
                                        compact: isLandscape,
                                        onTap: _enhanceCurrentPhoto,
                                      ),
                                    ),
                                    SizedBox(
                                      width: minItemWidth + 4,
                                      child: _buildBottomAction(
                                        icon: Icons.flip_rounded,
                                        label: AppStrings.t('Lật ngang', 'Flip H'),
                                        tooltip: AppStrings.t('Lật ngang', 'Flip horizontally'),
                                        color: _isFlipping ? c.muted : c.ink,
                                        compact: isLandscape,
                                        onTap: _flipCurrentPhoto,
                                      ),
                                    ),
                                    SizedBox(
                                      width: minItemWidth + 4,
                                      child: _buildBottomAction(
                                        icon: Icons.branding_watermark_outlined,
                                        label:
                                            isPro ? AppStrings.t('Đóng tem', 'Stamp') : AppStrings.t('Đóng tem ★', 'Stamp ★'),
                                        tooltip: AppStrings.t('Đóng tem GPS lên ảnh', 'Add GPS stamp to photo'),
                                        color: _isStamping ? c.muted : c.ink,
                                        compact: isLandscape,
                                        onTap: _retroStampCurrentPhoto,
                                      ),
                                    ),
                                    SizedBox(
                                      width: minItemWidth + 4,
                                      child: _buildBottomAction(
                                        icon: Icons.note_alt_outlined,
                                        label: AppStrings.t('Ghi chú', 'Note'),
                                        tooltip: AppStrings.t('Ghi chú', 'Note'),
                                        color:
                                            _showNoteDrawer ? c.skyDeep : c.ink,
                                        isActive: _showNoteDrawer,
                                        activeTint: c.skyTint,
                                        compact: isLandscape,
                                        onTap: _toggleNoteDrawer,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    )
                  : LayoutBuilder(
                      key: const ValueKey('viewer_main_footer'),
                      builder: (context, constraints) {
                        final canSpread = constraints.maxWidth >=
                            actions.length * minItemWidth;
                        if (canSpread) {
                          return Row(
                            children: [
                              for (final action in actions)
                                Expanded(child: action),
                            ],
                          );
                        }
                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(
                            children: [
                              for (final action in actions)
                                SizedBox(width: minItemWidth, child: action),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomAction({
    required IconData icon,
    required String label,
    required String tooltip,
    required Color color,
    required VoidCallback onTap,
    bool isActive = false,
    Color? activeTint,
    bool compact = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 4 : 3,
              vertical: compact ? 5 : 4,
            ),
            decoration: isActive && activeTint != null
                ? BoxDecoration(
                    color: activeTint,
                    borderRadius: BorderRadius.circular(10),
                  )
                : null,
            child: compact
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Icon(icon, color: color, size: 20),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, color: color, size: 19),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          maxLines: 1,
                          style: TextStyle(
                            color: color,
                            fontSize: 10,
                            fontWeight: isActive
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _ZoomablePhotoPage extends StatefulWidget {
  final File photoFile;
  final int revision;
  final bool isActive;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomablePhotoPage({
    super.key,
    required this.photoFile,
    this.revision = 0,
    required this.isActive,
    required this.onTap,
    required this.onZoomChanged,
  });

  @override
  State<_ZoomablePhotoPage> createState() => _ZoomablePhotoPageState();
}

class _ZoomablePhotoPageState extends State<_ZoomablePhotoPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformController =
      TransformationController();
  late final AnimationController _zoomAnimController;
  Animation<Matrix4>? _zoomAnimation;
  TapDownDetails? _doubleTapDetails;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _zoomAnimController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 160),
        )..addListener(() {
          if (_zoomAnimation != null) {
            _transformController.value = _zoomAnimation!.value;
          }
        });
    _transformController.addListener(_onTransformChanged);
  }

  @override
  void didUpdateWidget(covariant _ZoomablePhotoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isActive && oldWidget.isActive && _isZoomed) {
      _zoomAnimController.stop();
      _isZoomed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.isActive) {
          _transformController.value = Matrix4.identity();
        }
      });
    }
  }

  void _onTransformChanged() {
    final zoomed = _transformController.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed != _isZoomed) {
      setState(() => _isZoomed = zoomed);
      widget.onZoomChanged(zoomed);
    }
  }

  void _handleDoubleTap(Size viewportSize) {
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    final Matrix4 target;

    if (currentScale > 1.05) {
      target = Matrix4.identity();
    } else {
      const double scale = 2.5;
      final tap =
          _doubleTapDetails?.localPosition ??
          Offset(viewportSize.width / 2, viewportSize.height / 2);
      final dx = (-tap.dx * (scale - 1.0)).clamp(
        -viewportSize.width * (scale - 1.0),
        0.0,
      );
      final dy = (-tap.dy * (scale - 1.0)).clamp(
        -viewportSize.height * (scale - 1.0),
        0.0,
      );
      target = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
    }

    _zoomAnimation =
        Matrix4Tween(begin: _transformController.value, end: target).animate(
          CurvedAnimation(
            parent: _zoomAnimController,
            curve: Curves.easeOutCubic,
          ),
        );
    _zoomAnimController.forward(from: 0.0);
  }

  @override
  void dispose() {
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _zoomAnimController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTapDown: (details) => _doubleTapDetails = details,
          onDoubleTap: () => _handleDoubleTap(viewportSize),
          child: InteractiveViewer(
            transformationController: _transformController,
            onInteractionStart: (_) => _zoomAnimController.stop(),
            panEnabled: _isZoomed,
            scaleEnabled: true,
            minScale: 1.0,
            maxScale: 4.5,
            child: Center(
              child: Hero(
                tag: 'gallery_photo_${widget.photoFile.path}',
                child: _buildGalleryPhotoImage(
                  widget.photoFile,
                  key: ValueKey(
                    'img_${widget.photoFile.path}_${widget.revision}',
                  ),
                  fit: BoxFit.contain,
                  cacheWidth: (MediaQuery.sizeOf(context).width *
                          MediaQuery.devicePixelRatioOf(context) *
                          2.0)
                      .round()
                      .clamp(1080, 2160),
                  errorBuilder: (_, _, _) => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          color: c.muted,
                          size: 44,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          AppStrings.t('Không thể hiển thị ảnh', 'Unable to display photo'),
                          style: TextStyle(color: c.ink2, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Fast in-app video player with smooth scrubbing, mute, replay, and recorded
/// watermark overlay when video was saved unburned.
class _TactileGridTilePress extends StatefulWidget {
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Widget child;

  const _TactileGridTilePress({
    required this.onTap,
    required this.onLongPress,
    required this.child,
  });

  @override
  State<_TactileGridTilePress> createState() => _TactileGridTilePressState();
}

class _TactileGridTilePressState extends State<_TactileGridTilePress> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap,
      onLongPress: () {
        _setPressed(false);
        widget.onLongPress();
      },
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class _CreateAlbumDialog extends StatefulWidget {
  const _CreateAlbumDialog();

  @override
  State<_CreateAlbumDialog> createState() => _CreateAlbumDialogState();
}

class _CreateAlbumDialogState extends State<_CreateAlbumDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        AppStrings.t('Tạo album mới', 'Create new album'),
        style: TextStyle(
          color: c.ink,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        style: TextStyle(color: c.ink),
        decoration: InputDecoration(
          hintText: AppStrings.t('Ví dụ: Công trình, Hóa đơn...', 'e.g. Site A, Invoices...'),
          hintStyle: TextStyle(color: c.muted),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(AppStrings.t('Hủy', 'Cancel'), 'Cancel'), style: TextStyle(color: c.ink2)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          style: FilledButton.styleFrom(backgroundColor: c.skyDeep),
          child: Text(AppStrings.t('Tạo', 'Create'), style: TextStyle(color: c.onAccent)),
        ),
      ],
    );
  }
}
