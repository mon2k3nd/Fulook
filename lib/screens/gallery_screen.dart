import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/report_modal.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

/// Top-level Gallery display modes (Screen 3).
enum GalleryViewMode { photos, map }

/// Filter chips for Gallery & Offline Map.
enum GalleryFilter { all, project, today, noted, videos }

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
  if (hours > 0) {
    return '$hours:$minutes:$seconds';
  }
  return '$minutes:$seconds';
}

/// Extracts short project code prefix from [projectName], e.g. `'NT-CG26'` from
/// `'NT-CG26 • Nghiệm thu Cầu Giấy'`, for display in the filter chip.
String _extractProjectPrefix(String projectName) {
  final trimmed = projectName.trim();
  if (trimmed.isEmpty) return 'Dự án';
  final parts = trimmed.split(RegExp(r'\s*[•|—]\s*'));
  final prefix = parts.firstWhere(
    (p) => p.trim().isNotEmpty,
    orElse: () => trimmed,
  ).trim();
  if (prefix.length <= 18) return prefix;
  return '${prefix.substring(0, 16)}…';
}

/// Extracts the untruncated search needle from [projectName] for accurate
/// project filtering regardless of project name length.
String _extractProjectFilterNeedle(String projectName) {
  final trimmed = projectName.trim();
  if (trimmed.isEmpty) return '';
  final parts = trimmed.split(RegExp(r'\s*[•|—]\s*'));
  return parts.firstWhere(
    (p) => p.trim().isNotEmpty,
    orElse: () => trimmed,
  ).trim().toLowerCase();
}

/// Extracts the first concise location segment from [metadata.address], or
/// falls back to the item's date/time label.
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

/// Cached lightweight metadata & duration info for videos displayed in the gallery grid.
class _VideoGridInfo {
  final Duration? duration;
  final Size? resolution;
  final MediaMetadata? metadata;
  final bool metadataLoaded;
  final bool durationProbed;

  const _VideoGridInfo({
    this.duration,
    this.resolution,
    this.metadata,
    this.metadataLoaded = false,
    this.durationProbed = false,
  });

  _VideoGridInfo copyWith({
    Duration? duration,
    Size? resolution,
    MediaMetadata? metadata,
    bool? metadataLoaded,
    bool? durationProbed,
  }) {
    return _VideoGridInfo(
      duration: duration ?? this.duration,
      resolution: resolution ?? this.resolution,
      metadata: metadata ?? this.metadata,
      metadataLoaded: metadataLoaded ?? this.metadataLoaded,
      durationProbed: durationProbed ?? this.durationProbed,
    );
  }
}

/// Serialized, leak-free video metadata and duration prober for gallery tiles.
/// Guarantees at most 1 temporary [VideoPlayerController] exists at a time and
/// always disposes it in a finally block so hardware MediaCodecs never exhaust.
class _VideoGridInfoCache {
  static final Map<String, _VideoGridInfo> _cache = {};
  static final Queue<File> _probeQueue = Queue<File>();
  static final Set<String> _queuedPaths = {};
  static final Map<String, List<VoidCallback>> _listeners = {};
  static bool _isProbing = false;
  static bool _isPaused = false;

  static _VideoGridInfo? get(String path) => _cache[path];

  static void addListener(String path, VoidCallback cb) {
    _listeners.putIfAbsent(path, () => []).add(cb);
  }

  static void removeListener(String path, VoidCallback cb) {
    final list = _listeners[path];
    if (list == null) return;
    list.remove(cb);
    if (list.isEmpty) {
      _listeners.remove(path);
    }
  }

  static void _notify(String path) {
    final list = _listeners[path];
    if (list == null) return;
    for (final cb in List<VoidCallback>.from(list)) {
      cb();
    }
  }

  static void putKnownInfo(
    String path, {
    Duration? duration,
    Size? resolution,
    MediaMetadata? metadata,
    bool? metadataLoaded,
    bool? durationProbed,
  }) {
    final prev = _cache[path] ?? const _VideoGridInfo();
    _cache[path] = prev.copyWith(
      duration: duration,
      resolution: resolution,
      metadata: metadata,
      metadataLoaded:
          metadataLoaded ?? (metadata != null ? true : prev.metadataLoaded),
      durationProbed:
          durationProbed ?? (duration != null ? true : prev.durationProbed),
    );
    _notify(path);
  }

  static void evict(String path) {
    _cache.remove(path);
    _queuedPaths.remove(path);
    _probeQueue.removeWhere((f) => f.path == path);
  }

  static void setPaused(bool paused) {
    _isPaused = paused;
    if (!paused) {
      _drainProbeQueue();
    }
  }

  static void cancelPending() {
    _probeQueue.clear();
    _queuedPaths.clear();
  }

  /// Loads sidecar JSON metadata immediately and queues a single-concurrency duration probe.
  static Future<void> requestInfo(File file) async {
    final path = file.path;
    final existing = _cache[path];

    if (existing == null || !existing.metadataLoaded) {
      try {
        final meta = await StorageService.instance.loadMediaMetadata(file);
        final current = _cache[path] ?? const _VideoGridInfo();
        _cache[path] = current.copyWith(
          metadata: meta,
          metadataLoaded: true,
        );
        _notify(path);
      } catch (_) {
        final current = _cache[path] ?? const _VideoGridInfo();
        _cache[path] = current.copyWith(metadataLoaded: true);
        _notify(path);
      }
    }

    final afterMeta = _cache[path];
    if (kIsWeb || (afterMeta != null && afterMeta.durationProbed)) {
      return;
    }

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
        _queuedPaths.remove(path);

        final cached = _cache[path];
        if (cached != null && cached.durationProbed) {
          continue;
        }

        Duration? duration;
        Size? resolution;
        VideoPlayerController? controller;
        try {
          if (await file.exists()) {
            controller = VideoPlayerController.file(file);
            await controller.initialize().timeout(const Duration(seconds: 3));
            if (controller.value.isInitialized) {
              duration = controller.value.duration;
              resolution = controller.value.size;
            }
          }
        } catch (_) {
          // Graceful fallback in tests or for unreadable codecs
        } finally {
          try {
            await controller?.dispose();
          } catch (_) {}
        }

        final prev = _cache[path] ?? const _VideoGridInfo();
        _cache[path] = prev.copyWith(
          duration: duration,
          resolution: resolution,
          durationProbed: true,
        );
        _notify(path);
      }
    } finally {
      _isProbing = false;
    }
  }
}

/// Screen 3: FULOOK Offline Pro Gallery & Offline Vector Map.
/// Returns an optional [String] photo file path when the user triggers
/// `"Đối chiếu"` from the Photo Detail screen so [CameraScreen] activates Ghost Overlay.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  final StorageService _storageService = StorageService.instance;

  List<File> _photos = [];
  final Map<String, DateTime> _photoDateCache = {};
  final Map<String, MediaMetadata?> _metadataCache = {};

  bool _isLoading = true;
  GalleryViewMode _viewMode = GalleryViewMode.photos;
  GalleryFilter _activeFilter = GalleryFilter.all;
  bool _isSelectionMode = false;
  final Set<String> _selectedPaths = {};
  String? _selectedMapPinPath;
  final TransformationController _mapTransformController =
      TransformationController();

  @override
  void initState() {
    super.initState();
    _loadPhotos(showSpinner: true);
  }

  @override
  void dispose() {
    _VideoGridInfoCache.cancelPending();
    _mapTransformController.dispose();
    super.dispose();
  }

  Future<void> _loadPhotos({bool showSpinner = false}) async {
    if (showSpinner && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final photos = await _storageService.getSavedPhotos();
      final dateCache = <String, DateTime>{};
      final metaCache = <String, MediaMetadata?>{};

      // Load file mtimes and .meta.json sidecars in small bounded batches
      const int batchSize = 16;
      for (int i = 0; i < photos.length; i += batchSize) {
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

      if (!mounted) return;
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
        if (_selectedPaths.isEmpty && _isSelectionMode && photos.isEmpty) {
          _isSelectionMode = false;
        }
        if (_selectedMapPinPath != null &&
            !existingPaths.contains(_selectedMapPinPath)) {
          _selectedMapPinPath = null;
        }
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('GalleryScreen _loadPhotos error: $e');
      if (mounted) {
        setState(() {
          _photos = [];
          _photoDateCache.clear();
          _metadataCache.clear();
          _selectedPaths.clear();
          _isSelectionMode = false;
          _selectedMapPinPath = null;
          _isLoading = false;
        });
      }
    }
  }

  List<File> _computeFilteredPhotos(SettingsModel settings) {
    final now = DateTime.now();
    switch (_activeFilter) {
      case GalleryFilter.all:
        return _photos;
      case GalleryFilter.project:
        final needle = _extractProjectFilterNeedle(settings.projectName);
        if (needle.isEmpty) return const [];
        return _photos.where((f) {
          final proj = _metadataCache[f.path]?.projectName.toLowerCase() ?? '';
          return proj.contains(needle);
        }).toList();
      case GalleryFilter.today:
        return _photos.where((f) {
          final d = _photoDateCache[f.path];
          if (d == null) return false;
          return d.year == now.year && d.month == now.month && d.day == now.day;
        }).toList();
      case GalleryFilter.noted:
        return _photos.where((f) {
          final note = _metadataCache[f.path]?.customNote.trim() ?? '';
          return note.isNotEmpty;
        }).toList();
      case GalleryFilter.videos:
        return _photos.where(StorageService.isVideoFile).toList();
    }
  }

  void _enterSelectionMode([String? initialPath]) {
    HapticFeedback.mediumImpact();
    setState(() {
      _viewMode = GalleryViewMode.photos;
      _isSelectionMode = true;
      if (initialPath != null) {
        _selectedPaths.add(initialPath);
      }
    });
  }

  void _toggleSelection(String path) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
      } else {
        _selectedPaths.add(path);
      }
    });
  }

  void _exitSelectionMode() {
    if (!_isSelectionMode) return;
    HapticFeedback.lightImpact();
    setState(() {
      _isSelectionMode = false;
      _selectedPaths.clear();
    });
  }

  Future<void> _exportSelectedReport(SettingsModel settings) async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.mediumImpact();
    final selectedFiles =
        _photos.where((f) => _selectedPaths.contains(f.path)).toList();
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

    await showOfflineReportModal(
      context,
      projectName: settings.projectName,
      items: items,
      inspectorName: settings.inspectorName,
    );
  }

  Future<void> _shareSelected() async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.lightImpact();
    final files = _photos
        .where((f) => _selectedPaths.contains(f.path))
        .map((f) => XFile(f.path))
        .toList();
    if (files.isEmpty) return;
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: files,
          text: 'Chứng cứ từ FULOOK Offline Pro (${files.length} mục)',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi chia sẻ: $e')),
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
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: c.hairline, width: 1),
          ),
          title: Text(
            'Xóa $count mục đã chọn?',
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            'Các tệp đã chọn sẽ bị xóa vĩnh viễn khỏi bộ nhớ cục bộ của ứng dụng.',
            style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Hủy', style: TextStyle(color: c.ink2)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFEF4444),
              ),
              child: const Text(
                'Xóa',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    final targets =
        _photos.where((f) => _selectedPaths.contains(f.path)).toList();
    for (final file in targets) {
      await _storageService.deletePhoto(file);
      _VideoGridInfoCache.evict(file.path);
      if (!StorageService.isVideoFile(file)) {
        try {
          await FileImage(file).evict();
        } catch (_) {}
      }
    }

    if (!mounted) return;
    _exitSelectionMode();
    await _loadPhotos(showSpinner: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã xóa ${targets.length} mục'),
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
    try {
      result = await Navigator.of(context).push<Object?>(
        MaterialPageRoute<Object?>(
          builder: (context) => FullScreenPhotoViewer(
            photos: List<File>.from(filtered),
            initialIndex: safeIndex,
            initialMetadata: Map<String, MediaMetadata?>.from(_metadataCache),
          ),
        ),
      );
    } finally {
      _VideoGridInfoCache.setPaused(false);
    }

    if (!mounted) return;

    // Ghost Overlay handoff ("Đối chiếu") back to CameraScreen
    if (result is String && result.isNotEmpty) {
      Navigator.of(context).pop(result);
      return;
    }

    if (result == true) {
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
        final crossAxisCount = isLandscape ? 5 : 3;

        return PopScope(
          canPop: !_isSelectionMode,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _isSelectionMode) {
              _exitSelectionMode();
            }
          },
          child: Scaffold(
            backgroundColor: c.bgChrome,
            body: Column(
              children: [
                // Top Chrome: Header + Segmented Toggle + Filter Chips
                Container(
                  padding: EdgeInsets.only(top: padding.top),
                  decoration: BoxDecoration(
                    color: c.bgChrome,
                    border: Border(
                      bottom: BorderSide(color: c.hairline, width: 1),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeader(c, padding, filtered.isNotEmpty),
                      _buildSegmentedControl(c, padding),
                      _buildFilterChips(c, padding, settings),
                    ],
                  ),
                ),

                // Main Content Stage (Grid or Offline Vector Map)
                Expanded(
                  child: Container(
                    color: c.bgElevated,
                    width: double.infinity,
                    child: _isLoading
                        ? Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: c.skyDeep,
                            ),
                          )
                        : _viewMode == GalleryViewMode.photos
                            ? _buildPhotosGrid(
                                c: c,
                                filtered: filtered,
                                crossAxisCount: crossAxisCount,
                                isLandscape: isLandscape,
                                padding: padding,
                              )
                            : _buildOfflineVectorMap(
                                c: c,
                                filtered: filtered,
                                settings: settings,
                                padding: padding,
                              ),
                  ),
                ),

                // Multi-Select Bottom Action Bar (56px, t-chrome, top hairline)
                if (_isSelectionMode && _viewMode == GalleryViewMode.photos)
                  _buildMultiSelectBar(c, settings, padding),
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
    bool hasVisibleMedia,
  ) {
    final canSelect = !_isLoading && hasVisibleMedia;
    return SizedBox(
      height: 48,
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
              tooltip: 'Quay lại',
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
              child: Text(
                _isSelectionMode
                    ? 'Đã chọn ${_selectedPaths.length}'
                    : 'Thư viện & Dự án',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                ),
              ),
            ),
            TextButton(
              onPressed: _isSelectionMode
                  ? _exitSelectionMode
                  : (canSelect ? () => _enterSelectionMode() : null),
              style: TextButton.styleFrom(
                foregroundColor: c.skyDeep,
                disabledForegroundColor: c.muted,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(52, 40),
              ),
              child: Text(
                _isSelectionMode ? 'Hủy' : 'Chọn',
                style: TextStyle(
                  color: _isSelectionMode
                      ? c.skyDeep
                      : (canSelect ? c.skyDeep : c.muted),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentedControl(FulookColors c, EdgeInsets padding) {
    final isPhotos = _viewMode == GalleryViewMode.photos;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        padding.left + 16,
        2,
        padding.right + 16,
        8,
      ),
      child: Container(
        height: 36,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.bgControl,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Stack(
          children: [
            // Smooth sliding t-card pill
            AnimatedAlign(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment:
                  isPhotos ? Alignment.centerLeft : Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1.0,
                child: Container(
                  decoration: BoxDecoration(
                    color: c.bgCard,
                    borderRadius: BorderRadius.circular(7.5),
                    boxShadow: c.isDark
                        ? null
                        : [
                            BoxShadow(
                              color:
                                  const Color(0xFF0F172A).withValues(alpha: 0.08),
                              blurRadius: 6,
                              offset: const Offset(0, 1),
                            ),
                          ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (!isPhotos) {
                        HapticFeedback.selectionClick();
                        setState(() => _viewMode = GalleryViewMode.photos);
                      }
                    },
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.grid_view_rounded,
                              size: 14.5,
                              color: isPhotos ? c.ink : c.ink2,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                'Ảnh',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isPhotos ? c.ink : c.ink2,
                                  fontSize: 12.5,
                                  fontWeight:
                                      isPhotos ? FontWeight.w600 : FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (isPhotos) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _isSelectionMode = false;
                          _selectedPaths.clear();
                          _viewMode = GalleryViewMode.map;
                        });
                      }
                    },
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.map_outlined,
                              size: 14.5,
                              color: !isPhotos ? c.ink : c.ink2,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                'Bản đồ Offline',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: !isPhotos ? c.ink : c.ink2,
                                  fontSize: 12.5,
                                  fontWeight: !isPhotos
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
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
          ],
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
    final chips = <(GalleryFilter, String)>[
      (GalleryFilter.all, 'Tất cả'),
      (GalleryFilter.project, projectChip),
      (GalleryFilter.today, 'Hôm nay'),
      (GalleryFilter.noted, 'Có ghi chú'),
      (GalleryFilter.videos, 'Video'),
    ];

    return SizedBox(
      height: 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          padding.left + 16,
          0,
          padding.right + 16,
          8,
        ),
        child: Row(
          children: [
            for (int i = 0; i < chips.length; i++) ...[
              _buildFilterChipItem(
                c: c,
                filter: chips[i].$1,
                label: chips[i].$2,
                settings: settings,
              ),
              if (i < chips.length - 1) const SizedBox(width: 8),
            ],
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
    final selected = _activeFilter == filter;
    return GestureDetector(
      onTap: () {
        if (_activeFilter != filter) {
          HapticFeedback.selectionClick();
          setState(() {
            _activeFilter = filter;
            _selectedMapPinPath = null;
            if (_isSelectionMode) {
              final valid =
                  _computeFilteredPhotos(settings).map((f) => f.path).toSet();
              _selectedPaths.retainAll(valid);
            }
          });
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? c.skyDeep : c.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? c.skyDeep : c.hairline,
            width: 1,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            color: selected ? Colors.white : c.ink2,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildPhotosGrid({
    required FulookColors c,
    required List<File> filtered,
    required int crossAxisCount,
    required bool isLandscape,
    required EdgeInsets padding,
  }) {
    if (filtered.isEmpty) {
      return RefreshIndicator(
        color: c.skyDeep,
        backgroundColor: c.bgCard,
        onRefresh: () => _loadPhotos(showSpinner: false),
        child: _buildEmptyState(c, isLandscape),
      );
    }

    return RefreshIndicator(
      color: c.skyDeep,
      backgroundColor: c.bgCard,
      onRefresh: () => _loadPhotos(showSpinner: false),
      child: GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(
          padding.left + 2,
          2,
          padding.right + 2,
          (_isSelectionMode ? 12 : padding.bottom + 20),
        ),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: 2,
          mainAxisSpacing: 2,
          childAspectRatio: 1.0,
        ),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          return _buildGridTile(c, filtered, filtered[index], index);
        },
      ),
    );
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
        border: isSelected
            ? Border.all(color: c.skyDeep, width: 2.5)
            : null,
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
              hideTopRightBadge: _isSelectionMode,
            )
          else ...[
            Image.file(
              file,
              fit: BoxFit.cover,
              cacheWidth: 360,
              errorBuilder: (context, error, stackTrace) {
                return Container(
                  color: c.bgControl,
                  child: Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: c.muted,
                      size: 24,
                    ),
                  ),
                );
              },
            ),
            // Bottom subtle scrim with short location label
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 14, 6, 4),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.68),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    if (hasGps) ...[
                      Container(
                        width: 5.5,
                        height: 5.5,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF34D399),
                        ),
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
                          shadows: [
                            Shadow(
                              color: Colors.black54,
                              blurRadius: 3,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Selection tint & top-right circular checkbox
          if (_isSelectionMode) ...[
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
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
                  border: Border.all(
                    color: Colors.white,
                    width: 1.6,
                  ),
                ),
                child: isSelected
                    ? const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 14,
                      )
                    : null,
              ),
            ),
          ],
        ],
      ),
    );

    if (!isVideo && !_isSelectionMode) {
      tile = Hero(
        tag: 'gallery_photo_${file.path}',
        child: tile,
      );
    }

    return GestureDetector(
      onTap: () {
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
    );
  }

  Widget _buildMultiSelectBar(
    FulookColors c,
    SettingsModel settings,
    EdgeInsets padding,
  ) {
    final hasSelection = _selectedPaths.isNotEmpty;
    return Container(
      padding: EdgeInsets.only(
        bottom: padding.bottom,
        left: padding.left + 12,
        right: padding.right + 12,
      ),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(top: BorderSide(color: c.hairline, width: 1)),
      ),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            // Left: Sky #0EA5E9 pill button "Xuất báo cáo Offline"
            Flexible(
              flex: 5,
              child: GestureDetector(
                onTap:
                    hasSelection ? () => _exportSelectedReport(settings) : null,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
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
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.description_outlined,
                            color: Colors.white,
                            size: 15,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Xuất báo cáo Offline',
                            maxLines: 1,
                            style: TextStyle(
                              color: Colors.white,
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
            ),
            const SizedBox(width: 8),
            // Right: "Chia sẻ" + red "Xóa mục chọn"
            Flexible(
              flex: 4,
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: hasSelection ? _shareSelected : null,
                        style: TextButton.styleFrom(
                          foregroundColor: c.ink,
                          disabledForegroundColor: c.muted,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(44, 38),
                        ),
                        child: Text(
                          'Chia sẻ',
                          style: TextStyle(
                            color: hasSelection ? c.ink : c.muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: hasSelection ? _confirmBatchDelete : null,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFFEF4444),
                          disabledForegroundColor: c.muted,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(44, 38),
                        ),
                        child: Text(
                          'Xóa mục chọn',
                          style: TextStyle(
                            color: hasSelection
                                ? const Color(0xFFEF4444)
                                : c.muted,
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
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineVectorMap({
    required FulookColors c,
    required List<File> filtered,
    required SettingsModel settings,
    required EdgeInsets padding,
  }) {
    final geotagged = <_GeotaggedMediaItem>[];
    for (int i = 0; i < filtered.length; i++) {
      final f = filtered[i];
      final meta = _metadataCache[f.path];
      if (meta?.latitude != null &&
          meta?.longitude != null &&
          meta!.latitude!.isFinite &&
          meta.longitude!.isFinite &&
          (meta.latitude != 0.0 || meta.longitude != 0.0)) {
        geotagged.add(
          _GeotaggedMediaItem(
            file: f,
            metadata: meta,
            filteredIndex: i,
            isVideo: StorageService.isVideoFile(f),
          ),
        );
      }
    }

    _GeotaggedMediaItem? selectedPin;
    if (_selectedMapPinPath != null) {
      for (final item in geotagged) {
        if (item.file.path == _selectedMapPinPath) {
          selectedPin = item;
          break;
        }
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final mapWidth = math.max(1.0, constraints.maxWidth);
        final mapHeight = math.max(1.0, constraints.maxHeight);
        final bounds = _MapGeoBounds.fromItems(geotagged);
        final projected = _projectPins(
          geotagged,
          bounds,
          Size(mapWidth, mapHeight),
        );

        final sortedPins = List<_ProjectedPin>.from(projected);
        if (selectedPin != null) {
          final selPath = selectedPin.file.path;
          sortedPins.sort((a, b) {
            final aSel = a.item.file.path == selPath ? 1 : 0;
            final bSel = b.item.file.path == selPath ? 1 : 0;
            return aSel.compareTo(bSel);
          });
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            // Interactive Vector Map Canvas
            GestureDetector(
              onTap: () {
                if (_selectedMapPinPath != null) {
                  setState(() => _selectedMapPinPath = null);
                }
              },
              child: InteractiveViewer(
                transformationController: _mapTransformController,
                minScale: 1.0,
                maxScale: 4.5,
                boundaryMargin: const EdgeInsets.all(32),
                child: SizedBox(
                  width: mapWidth,
                  height: mapHeight,
                  child: ValueListenableBuilder<Matrix4>(
                    valueListenable: _mapTransformController,
                    builder: (context, matrix, _) {
                      final zoomScale =
                          matrix.getMaxScaleOnAxis().clamp(1.0, 4.5);
                      final pinInvScale = 1.0 / zoomScale;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _OfflineVectorMapPainter(
                                isDark: c.isDark,
                                bounds: bounds,
                              ),
                            ),
                          ),
                          for (final p in sortedPins)
                            _buildMapPin(
                              c: c,
                              projected: p,
                              invScale: pinInvScale,
                              isSelected:
                                  selectedPin?.file.path == p.item.file.path,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),

            // Top-left floating pill: "Bản đồ Vector Offline • [N] điểm GPS"
            Positioned(
              top: 12,
              left: padding.left + 12,
              right: padding.right + 12,
              child: Align(
                alignment: Alignment.topLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: c.bgCard.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: c.hairline, width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: geotagged.isNotEmpty
                              ? const Color(0xFF10B981)
                              : c.muted,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          'Bản đồ Vector Offline • ${geotagged.length} điểm GPS',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Clean centered empty-map state when no GPS media exists
            if (geotagged.isEmpty)
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 20,
                      ),
                      decoration: BoxDecoration(
                        color: c.bgCard.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: c.hairline, width: 1),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: c.isDark ? 0.35 : 0.08),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: c.skyTint,
                            ),
                            child: Icon(
                              Icons.location_on_outlined,
                              color: c.skyDeep,
                              size: 24,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Chưa có điểm GPS trên bản đồ',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Chụp ảnh có GPS để hiển thị ghim trên bản đồ Offline',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Floating bottom callout t-card when a pin is tapped
            if (selectedPin != null)
              Positioned(
                left: padding.left + 12,
                right: padding.right + 12,
                bottom: padding.bottom + 12,
                child: _buildMapCalloutCard(
                  c: c,
                  item: selectedPin,
                  filtered: filtered,
                  coordFormat: settings.coordinateFormat,
                ),
              ),
          ],
        );
      },
    );
  }

  List<_ProjectedPin> _projectPins(
    List<_GeotaggedMediaItem> items,
    _MapGeoBounds bounds,
    Size canvasSize,
  ) {
    if (items.isEmpty) return const [];
    final padLeft = math.min(48.0, canvasSize.width * 0.14);
    final padRight = math.min(48.0, canvasSize.width * 0.14);
    final padTop = math.min(72.0, canvasSize.height * 0.22);
    final padBottom = math.min(112.0, canvasSize.height * 0.30);

    final usableW = math.max(1.0, canvasSize.width - padLeft - padRight);
    final usableH = math.max(1.0, canvasSize.height - padTop - padBottom);

    final minClampX = math.min(padLeft * 0.5, canvasSize.width * 0.5);
    final maxClampX = math.max(minClampX, canvasSize.width - padRight * 0.5);
    final minClampY = math.min(padTop * 0.7, canvasSize.height * 0.5);
    final maxClampY = math.max(minClampY, canvasSize.height - padBottom * 0.5);
    const double minPinDistSq = 28.0 * 28.0;

    final result = <_ProjectedPin>[];
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final lat = item.metadata.latitude!;
      final lng = item.metadata.longitude!;

      final normX = ((lng - bounds.minLng) / bounds.lngSpan).clamp(0.0, 1.0);
      final normY =
          (1.0 - ((lat - bounds.minLat) / bounds.latSpan)).clamp(0.0, 1.0);

      final double basePx = padLeft + normX * usableW;
      final double basePy = padTop + normY * usableH;
      double px = basePx;
      double py = basePy;

      bool collides(double cx, double cy) {
        for (final existing in result) {
          final dx = existing.position.dx - cx;
          final dy = existing.position.dy - cy;
          if (dx * dx + dy * dy < minPinDistSq) {
            return true;
          }
        }
        return false;
      }

      if (collides(px, py)) {
        for (int step = 1; step <= 24; step++) {
          final angle = step * 2.399963229728653; // Golden angle spiral
          final radius = 28.0 + 10.0 * math.sqrt(step.toDouble());
          final candX =
              (basePx + math.cos(angle) * radius).clamp(minClampX, maxClampX);
          final candY =
              (basePy + math.sin(angle) * radius).clamp(minClampY, maxClampY);
          px = candX;
          py = candY;
          if (!collides(px, py)) break;
        }
      }

      result.add(_ProjectedPin(item: item, position: Offset(px, py)));
    }
    return result;
  }

  Widget _buildMapPin({
    required FulookColors c,
    required _ProjectedPin projected,
    required double invScale,
    required bool isSelected,
  }) {
    final item = projected.item;
    final label = _shortLocationLabel(item.metadata, item.metadata.timestamp);
    final pinHalo = isSelected ? 34.0 : 28.0;
    // Pin dot center sits at (54, 43) inside the 108×60 anchor box.
    const double anchorW = 108.0;
    const double anchorH = 60.0;
    const double dotCenterY = 43.0;

    return Positioned(
      left: projected.position.dx - (anchorW / 2),
      top: projected.position.dy - dotCenterY,
      width: anchorW,
      height: anchorH,
      child: Transform.scale(
        scale: invScale,
        alignment: const Alignment(0.0, (dotCenterY - anchorH / 2) / (anchorH / 2)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // Crisp white/card pill label (tappable)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _selectedMapPinPath = item.file.path);
              },
              child: Container(
                constraints: const BoxConstraints(maxWidth: 106),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isSelected ? c.skyDeep : c.bgCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected ? c.skyDeep : c.hairline,
                    width: 0.9,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: c.isDark ? 0.35 : 0.14),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? Colors.white : c.ink,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 3),
            // Sky-blue circular pin with translucent ring halo (tappable)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _selectedMapPinPath = item.file.path);
              },
              child: SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: pinHalo,
                    height: pinHalo,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.sky.withValues(alpha: isSelected ? 0.32 : 0.22),
                    ),
                    child: Center(
                      child: Container(
                        width: isSelected ? 16 : 13,
                        height: isSelected ? 16 : 13,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.skyDeep,
                          border: Border.all(color: Colors.white, width: 2.2),
                          boxShadow: [
                            BoxShadow(
                              color: c.skyDeep.withValues(alpha: 0.45),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMapCalloutCard({
    required FulookColors c,
    required _GeotaggedMediaItem item,
    required List<File> filtered,
    required CoordinateFormat coordFormat,
  }) {
    final meta = item.metadata;
    final addr = (meta.address != null && meta.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : _extractFileName(item.file.path);
    final tsStr = DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp);
    final zoomStr = '${meta.zoomLevel.toStringAsFixed(1)}×';
    final coordStr = LocationService.formatCoordinatesFromLatLngWithFormat(
      meta.latitude!,
      meta.longitude!,
      coordFormat,
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.42 : 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 54,
              height: 54,
              child: item.isVideo
                  ? Container(
                      color: const Color(0xFF0F172A),
                      child: const Icon(
                        Icons.play_circle_filled_rounded,
                        color: Color(0xFF38BDF8),
                        size: 28,
                      ),
                    )
                  : Image.file(
                      item.file,
                      width: 54,
                      height: 54,
                      fit: BoxFit.cover,
                      cacheWidth: 160,
                      errorBuilder: (context, error, stackTrace) {
                        return Container(
                          color: c.bgControl,
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: c.muted,
                            size: 20,
                          ),
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  addr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$tsStr • $zoomStr',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink2,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  coordStr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.skyText,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: () => _openViewer(filtered, item.filteredIndex),
            style: ElevatedButton.styleFrom(
              backgroundColor: c.skyDeep,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              minimumSize: const Size(52, 36),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text(
              'Xem',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(FulookColors c, bool isLandscape) {
    String emptyTitle;
    String emptyDesc;
    final bool isFilteredEmpty =
        _photos.isNotEmpty && _activeFilter != GalleryFilter.all;

    switch (_activeFilter) {
      case GalleryFilter.all:
        emptyTitle = 'Chưa có ảnh hay video nào';
        emptyDesc =
            'Ảnh và video chụp từ FULOOK Offline Pro kèm tọa độ GNSS & dấu SHA-256 sẽ hiển thị tại đây.';
        break;
      case GalleryFilter.project:
        emptyTitle = 'Chưa có ảnh thuộc dự án này';
        emptyDesc =
            'Các ảnh được chụp khi bật nhãn dự án hiện tại sẽ tự động phân loại vào mục này.';
        break;
      case GalleryFilter.today:
        emptyTitle = 'Chưa có ảnh chụp hôm nay';
        emptyDesc = 'Mở máy ảnh để ghi nhận hình ảnh hiện trường trong ngày.';
        break;
      case GalleryFilter.noted:
        emptyTitle = 'Chưa có ảnh kèm ghi chú';
        emptyDesc =
            'Bạn có thể thêm ghi chú khi chụp hoặc chỉnh sửa ghi chú ở màn hình chi tiết ảnh.';
        break;
      case GalleryFilter.videos:
        emptyTitle = 'Chưa có video nào';
        emptyDesc =
            'Chuyển sang chế độ VIDEO trên máy ảnh để quay video kèm đóng dấu GPS ngoại tuyến.';
        break;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: isLandscape ? 14 : 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: isLandscape ? 54 : 70,
                        height: isLandscape ? 54 : 70,
                        padding: EdgeInsets.all(isLandscape ? 11 : 15),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.bgCard,
                          border: Border.all(color: c.hairline, width: 1.2),
                          boxShadow: c.isDark
                              ? null
                              : [
                                  BoxShadow(
                                    color: const Color(0xFF0F172A)
                                        .withValues(alpha: 0.06),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                        ),
                        child: Image.asset(
                          'assets/images/fulook_icon.png',
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                      SizedBox(height: isLandscape ? 10 : 16),
                      Text(
                        emptyTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: isLandscape ? 15 : 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        emptyDesc,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 12.5,
                          height: 1.42,
                        ),
                      ),
                      SizedBox(height: isLandscape ? 12 : 18),
                      if (isFilteredEmpty)
                        OutlinedButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setState(() => _activeFilter = GalleryFilter.all);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.skyDeep,
                            side: BorderSide(color: c.skyDeep),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Xem tất cả ảnh',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      else
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: c.skyDeep,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 11,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: const Icon(Icons.camera_alt_rounded, size: 17),
                          label: const Text(
                            'Mở máy ảnh',
                            style: TextStyle(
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
          ),
        );
      },
    );
  }
}

class _GeotaggedMediaItem {
  final File file;
  final MediaMetadata metadata;
  final int filteredIndex;
  final bool isVideo;

  const _GeotaggedMediaItem({
    required this.file,
    required this.metadata,
    required this.filteredIndex,
    required this.isVideo,
  });
}

class _ProjectedPin {
  final _GeotaggedMediaItem item;
  final Offset position;

  const _ProjectedPin({
    required this.item,
    required this.position,
  });
}

class _MapGeoBounds {
  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;

  const _MapGeoBounds({
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
  });

  double get latSpan => math.max(0.0001, maxLat - minLat);
  double get lngSpan => math.max(0.0001, maxLng - minLng);

  factory _MapGeoBounds.fromItems(List<_GeotaggedMediaItem> items) {
    if (items.isEmpty) {
      // Default Hanoi center for empty offline map backdrop
      return const _MapGeoBounds(
        minLat: 21.0280,
        maxLat: 21.0440,
        minLng: 105.7820,
        maxLng: 105.8000,
      );
    }

    double minLat = items.first.metadata.latitude!;
    double maxLat = minLat;
    double minLng = items.first.metadata.longitude!;
    double maxLng = minLng;

    for (final item in items.skip(1)) {
      final lat = item.metadata.latitude!;
      final lng = item.metadata.longitude!;
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      if (lng < minLng) minLng = lng;
      if (lng > maxLng) maxLng = lng;
    }

    final rawLatSpan = maxLat - minLat;
    final rawLngSpan = maxLng - minLng;

    if (rawLatSpan < 0.004) {
      final mid = (minLat + maxLat) / 2.0;
      minLat = mid - 0.004;
      maxLat = mid + 0.004;
    } else {
      final pad = rawLatSpan * 0.16;
      minLat -= pad;
      maxLat += pad;
    }

    if (rawLngSpan < 0.004) {
      final mid = (minLng + maxLng) / 2.0;
      minLng = mid - 0.004;
      maxLng = mid + 0.004;
    } else {
      final pad = rawLngSpan * 0.16;
      minLng -= pad;
      maxLng += pad;
    }

    return _MapGeoBounds(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
    );
  }
}

/// Interactive daylight/dark offline vector cartography canvas with ground
/// (`#E3F2FD`), soft river, parks, road network, and real Lat/Lng grid lines.
class _OfflineVectorMapPainter extends CustomPainter {
  final bool isDark;
  final _MapGeoBounds bounds;

  const _OfflineVectorMapPainter({
    required this.isDark,
    required this.bounds,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Ground fill (#E3F2FD daylight / deep slate dark)
    final groundPaint = Paint()
      ..color = isDark ? const Color(0xFF0F1A26) : const Color(0xFFE3F2FD);
    canvas.drawRect(Offset.zero & size, groundPaint);

    // 2. Soft urban blocks
    final blockPaint = Paint()
      ..color = isDark ? const Color(0xFF142230) : const Color(0xFFEDF6FD);
    final blocks = [
      Rect.fromLTWH(w * 0.06, h * 0.12, w * 0.24, h * 0.18),
      Rect.fromLTWH(w * 0.36, h * 0.08, w * 0.28, h * 0.20),
      Rect.fromLTWH(w * 0.10, h * 0.44, w * 0.22, h * 0.24),
      Rect.fromLTWH(w * 0.42, h * 0.46, w * 0.26, h * 0.22),
      Rect.fromLTWH(w * 0.72, h * 0.28, w * 0.22, h * 0.26),
      Rect.fromLTWH(w * 0.18, h * 0.76, w * 0.34, h * 0.16),
    ];
    for (final r in blocks) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(8)),
        blockPaint,
      );
    }

    // 3. Soft park / green zones
    final parkPaint = Paint()
      ..color = isDark ? const Color(0xFF102A25) : const Color(0xFFD8F5E5);
    final parkPath1 = Path()
      ..moveTo(w * 0.04, h * 0.62)
      ..quadraticBezierTo(w * 0.16, h * 0.56, w * 0.26, h * 0.68)
      ..quadraticBezierTo(w * 0.22, h * 0.84, w * 0.06, h * 0.82)
      ..close();
    canvas.drawPath(parkPath1, parkPaint);

    final parkPath2 = Path()
      ..moveTo(w * 0.68, h * 0.06)
      ..quadraticBezierTo(w * 0.84, h * 0.05, w * 0.94, h * 0.18)
      ..quadraticBezierTo(w * 0.88, h * 0.30, w * 0.72, h * 0.24)
      ..close();
    canvas.drawPath(parkPath2, parkPaint);

    // 4. Soft river curve
    final riverPath = Path()
      ..moveTo(-w * 0.05, h * 0.34)
      ..cubicTo(
        w * 0.24,
        h * 0.26,
        w * 0.44,
        h * 0.54,
        w * 0.72,
        h * 0.42,
      )
      ..quadraticBezierTo(w * 0.90, h * 0.34, w * 1.08, h * 0.46);
    final riverPaint = Paint()
      ..color = isDark ? const Color(0xFF133452) : const Color(0xFFBAE6FD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(18.0, math.min(w, h) * 0.055)
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(riverPath, riverPaint);

    // 5. Secondary road network
    final minorRoadPaint = Paint()
      ..color = isDark
          ? const Color(0xFF1E2F40)
          : Colors.white.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final frac in [0.18, 0.34, 0.54, 0.74, 0.88]) {
      canvas.drawLine(
        Offset(0, h * frac),
        Offset(w, h * (frac + 0.03)),
        minorRoadPaint,
      );
    }
    for (final frac in [0.16, 0.38, 0.62, 0.82]) {
      canvas.drawLine(
        Offset(w * frac, 0),
        Offset(w * (frac - 0.03), h),
        minorRoadPaint,
      );
    }

    // 6. Primary arterial roads with subtle casing
    final arterialPath1 = Path()
      ..moveTo(0, h * 0.22)
      ..quadraticBezierTo(w * 0.46, h * 0.29, w, h * 0.16);
    final arterialPath2 = Path()
      ..moveTo(w * 0.28, 0)
      ..quadraticBezierTo(w * 0.36, h * 0.48, w * 0.52, h);
    final arterialPath3 = Path()
      ..moveTo(0, h * 0.72)
      ..quadraticBezierTo(w * 0.52, h * 0.66, w, h * 0.78);

    final casingPaint = Paint()
      ..color = isDark
          ? const Color(0xFF0A121C)
          : const Color(0xFFCBD5E1).withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.2;
    final roadPaint = Paint()
      ..color = isDark ? const Color(0xFF283D52) : Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2;

    for (final path in [arterialPath1, arterialPath2, arterialPath3]) {
      canvas.drawPath(path, casingPaint);
      canvas.drawPath(path, roadPaint);
    }

    // 7. Real Lat/Lng Graticule Grid Lines & Monospace Coordinate Labels
    final gridPaint = Paint()
      ..color = (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7))
          .withValues(alpha: 0.16)
      ..strokeWidth = 0.8;

    final labelStyle = TextStyle(
      color: (isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1))
          .withValues(alpha: 0.58),
      fontSize: 9.0,
      fontFamily: 'monospace',
      fontWeight: FontWeight.w500,
    );

    const int latLines = 4;
    for (int i = 1; i <= latLines; i++) {
      final frac = i / (latLines + 1);
      final y = h * frac;
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);

      final latVal = bounds.maxLat - frac * bounds.latSpan;
      final tp = TextPainter(
        text: TextSpan(
          text: '${latVal.abs().toStringAsFixed(4)}°${latVal >= 0 ? 'N' : 'S'}',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(8, y - tp.height - 2));
    }

    const int lngLines = 3;
    for (int i = 1; i <= lngLines; i++) {
      final frac = i / (lngLines + 1);
      final x = w * frac;
      canvas.drawLine(Offset(x, 0), Offset(x, h), gridPaint);

      final lngVal = bounds.minLng + frac * bounds.lngSpan;
      final tp = TextPainter(
        text: TextSpan(
          text: '${lngVal.abs().toStringAsFixed(4)}°${lngVal >= 0 ? 'E' : 'W'}',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (x + tp.width + 6 < w) {
        tp.paint(canvas, Offset(x + 4, h - tp.height - 6));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OfflineVectorMapPainter oldDelegate) {
    return oldDelegate.isDark != isDark ||
        oldDelegate.bounds.minLat != bounds.minLat ||
        oldDelegate.bounds.maxLat != bounds.maxLat ||
        oldDelegate.bounds.minLng != bounds.minLng ||
        oldDelegate.bounds.maxLng != bounds.maxLng;
  }
}

/// Clean modern video grid card displaying recorded time, emerald GPS dot,
/// centered play button, location scrim, and serialized duration badge with zero codec leaks.
class _VideoGridCard extends StatefulWidget {
  final File videoFile;
  final DateTime? fileDate;
  final MediaMetadata? initialMetadata;
  final String locationLabel;
  final bool hideTopRightBadge;

  const _VideoGridCard({
    super.key,
    required this.videoFile,
    this.fileDate,
    this.initialMetadata,
    required this.locationLabel,
    this.hideTopRightBadge = false,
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
    setState(() {
      _info = _VideoGridInfoCache.get(widget.videoFile.path);
    });
  }

  @override
  void dispose() {
    _VideoGridInfoCache.removeListener(widget.videoFile.path, _onCacheUpdated);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final meta = _info?.metadata ?? widget.initialMetadata;
    final duration = _info?.duration;
    final recordedTime = meta?.timestamp ?? widget.fileDate;
    final timeBadge =
        recordedTime != null ? DateFormat('HH:mm').format(recordedTime) : null;
    final hasGps = meta != null && (meta.burnedIn || meta.latitude != null);
    final durationLabel =
        (duration != null && duration.inMilliseconds > 0)
            ? 'VIDEO · ${_formatVideoDuration(duration)}'
            : 'VIDEO';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1A293B),
            Color(0xFF0F172A),
            Color(0xFF0B111E),
          ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Top-left recorded time chip
          if (timeBadge != null)
            Positioned(
              top: 5,
              left: 5,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.52),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  timeBadge,
                  style: const TextStyle(
                    color: Color(0xFFE2E8F0),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),

          // Top-right emerald GPS dot when video carries recorded GPS
          if (!widget.hideTopRightBadge && hasGps)
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF064E3B).withValues(alpha: 0.86),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.65),
                    width: 0.7,
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 5,
                      height: 5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF34D399),
                        ),
                      ),
                    ),
                    SizedBox(width: 3),
                    Text(
                      'GPS',
                      style: TextStyle(
                        color: Color(0xFF34D399),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Centered frosted Sky Play button
          Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0EA5E9).withValues(alpha: 0.28),
                border: Border.all(
                  color: const Color(0xFF38BDF8).withValues(alpha: 0.8),
                  width: 1.4,
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            ),
          ),

          // Bottom gradient scrim with short location & VIDEO / duration badge
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(5, 12, 5, 4),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.78),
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
                        color: Color(0xFFE2E8F0),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0EA5E9).withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      durationLabel,
                      maxLines: 1,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                      ),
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

/// Screen 4: Photo & Video Detail + Real SHA-256 Verification, EXIF/GNSS Drawer,
/// Editable Field Note Drawer (preserving locked time/address/GPS/SHA-256),
/// Ghost Overlay `"Đối chiếu"` handoff, and Instant Offline PDF Report export.
class FullScreenPhotoViewer extends StatefulWidget {
  final List<File> photos;
  final int initialIndex;
  final Map<String, MediaMetadata?>? initialMetadata;

  const FullScreenPhotoViewer({
    super.key,
    required this.photos,
    required this.initialIndex,
    this.initialMetadata,
  });

  @override
  State<FullScreenPhotoViewer> createState() => _FullScreenPhotoViewerState();
}

class _FullScreenPhotoViewerState extends State<FullScreenPhotoViewer> {
  late PageController _pageController;
  late int _currentIndex;
  late List<File> _photos;

  bool _hasMutated = false;
  bool _isPhotoZoomed = false;
  bool _showExifDrawer = false;
  bool _showNoteDrawer = false;
  bool _isSavingNote = false;
  bool _videoControlsVisible = true;

  final ValueNotifier<int> _pauseSignal = ValueNotifier<int>(0);
  final TextEditingController _noteController = TextEditingController();
  final FocusNode _noteFocusNode = FocusNode();

  final Map<String, MediaMetadata?> _metadataMap = {};
  final Map<String, DateTime> _fileDateMap = {};
  final Map<String, int> _fileSizeMap = {};
  final Map<String, MediaIntegrityResult> _integrityMap = {};
  final Set<String> _loadingIntegrity = {};
  final Map<String, ({Duration duration, Size size, MediaMetadata? metadata})>
      _videoInfoMap = {};

  @override
  void initState() {
    super.initState();
    _photos = List<File>.from(widget.photos);
    _currentIndex =
        _photos.isEmpty ? 0 : widget.initialIndex.clamp(0, _photos.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
    if (widget.initialMetadata != null) {
      _metadataMap.addAll(widget.initialMetadata!);
    }
    if (_photos.isNotEmpty) {
      _loadPageDetails(_photos[_currentIndex]);
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _pauseSignal.dispose();
    _noteController.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  void _pauseActiveVideo() {
    _pauseSignal.value++;
  }

  Future<void> _loadPageDetails(File file) async {
    final path = file.path;

    // 1. File stats (size & mtime)
    if (!_fileDateMap.containsKey(path) && !kIsWeb) {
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

    // 2. Sidecar MediaMetadata
    if (!_metadataMap.containsKey(path)) {
      try {
        final loaded = await StorageService.instance.loadMediaMetadata(file);
        if (mounted) {
          setState(() {
            _metadataMap[path] = loaded;
          });
          if (_photos.isNotEmpty && _photos[_currentIndex].path == path) {
            _syncNoteTextForCurrent();
          }
        }
      } catch (_) {
        if (mounted) {
          setState(() => _metadataMap[path] = null);
        }
      }
    } else if (_photos.isNotEmpty && _photos[_currentIndex].path == path) {
      _syncNoteTextForCurrent();
    }

    // 3. Real SHA-256 verification
    if (!_integrityMap.containsKey(path) && _loadingIntegrity.add(path)) {
      try {
        final result = await StorageService.instance.verifyMediaIntegrity(file);
        if (mounted) {
          setState(() {
            _integrityMap[path] = result;
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _integrityMap[path] = const MediaIntegrityResult(
              state: IntegrityState.unverified,
            );
          });
        }
      } finally {
        _loadingIntegrity.remove(path);
      }
    }
  }

  void _syncNoteTextForCurrent() {
    if (_photos.isEmpty) return;
    final currentPath = _photos[_currentIndex].path;
    final note = _metadataMap[currentPath]?.customNote ?? '';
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
      if (_showExifDrawer) {
        _showNoteDrawer = false;
      }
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
      if (_showNoteDrawer) {
        _showExifDrawer = false;
      }
    });
  }

  Future<void> _saveFieldNote() async {
    if (_photos.isEmpty || _isSavingNote) return;
    HapticFeedback.mediumImpact();
    final currentFile = _photos[_currentIndex];
    final text = _noteController.text.trim();

    setState(() => _isSavingNote = true);
    try {
      final updated =
          await StorageService.instance.updateMediaNote(currentFile, text);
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
        _hasMutated = true;
        _isSavingNote = false;
        _showNoteDrawer = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã lưu ghi chú hiện trường (khóa nguyên giờ & SHA-256)'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingNote = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể lưu ghi chú: $e')),
      );
    }
  }

  Future<void> _openSingleItemReport() async {
    if (_photos.isEmpty) return;
    HapticFeedback.mediumImpact();
    _pauseActiveVideo();
    final currentFile = _photos[_currentIndex];
    final meta = _metadataMap[currentFile.path];
    final settings = SettingsController.instance.settings;

    final projectName = (meta?.projectName.trim().isNotEmpty ?? false)
        ? meta!.projectName.trim()
        : settings.projectName;
    final inspectorName = (meta?.inspectorName.trim().isNotEmpty ?? false)
        ? meta!.inspectorName.trim()
        : settings.inspectorName;

    await showOfflineReportModal(
      context,
      projectName: projectName,
      inspectorName: inspectorName,
      items: [
        ReportEvidenceItem(
          file: currentFile,
          metadata: meta,
          isVideo: StorageService.isVideoFile(currentFile),
        ),
      ],
    );
  }

  Future<void> _shareCurrentMedia() async {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
    _pauseActiveVideo();
    final currentFile = _photos[_currentIndex];
    final isVideo = StorageService.isVideoFile(currentFile);
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(currentFile.path)],
          text: isVideo
              ? 'Video quay từ FULOOK Offline Pro'
              : 'Ảnh chụp từ FULOOK Offline Pro',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi chia sẻ: $e')),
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
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: c.hairline, width: 1),
          ),
          title: Text(
            isVideo ? 'Xóa video này?' : 'Xóa ảnh này?',
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            isVideo
                ? 'Video này cùng siêu dữ liệu sẽ bị xóa vĩnh viễn khỏi bộ nhớ máy.'
                : 'Ảnh này cùng dấu xác thực SHA-256 sẽ bị xóa vĩnh viễn khỏi bộ nhớ máy.',
            style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Hủy', style: TextStyle(color: c.ink2)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFEF4444),
              ),
              child: const Text(
                'Xóa',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    await StorageService.instance.deletePhoto(currentFile);
    _VideoGridInfoCache.evict(currentFile.path);
    _videoInfoMap.remove(currentFile.path);
    _metadataMap.remove(currentFile.path);
    _integrityMap.remove(currentFile.path);
    if (!isVideo) {
      try {
        await FileImage(currentFile).evict();
      } catch (_) {}
    }

    _hasMutated = true;
    if (!mounted) return;

    final updatedPhotos = List<File>.from(_photos)..removeAt(_currentIndex);
    if (updatedPhotos.isEmpty) {
      Navigator.of(context).pop(true);
      return;
    }

    final nextIndex = _currentIndex.clamp(0, updatedPhotos.length - 1);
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
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_hasMutated);
        },
        child: Scaffold(
          backgroundColor: c.bgChrome,
          body: Center(
            child: Text(
              'Không có phương tiện',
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

    final currentFile = _photos[_currentIndex];
    final currentIsVideo = StorageService.isVideoFile(currentFile);
    final currentMeta = _metadataMap[currentFile.path] ??
        _videoInfoMap[currentFile.path]?.metadata;
    final currentIntegrity = _integrityMap[currentFile.path];
    final effectiveTimestamp =
        currentMeta?.timestamp ?? _fileDateMap[currentFile.path];
    final headerTimeStr = effectiveTimestamp != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(effectiveTimestamp)
        : _extractFileName(currentFile.path);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_hasMutated);
        }
      },
      child: Scaffold(
        backgroundColor: c.bgChrome,
        resizeToAvoidBottomInset: true,
        body: Column(
          children: [
            // Header (48px below SafeArea top, t-chrome)
            Container(
              padding: EdgeInsets.only(top: padding.top),
              decoration: BoxDecoration(
                color: c.bgChrome,
                border: Border(
                  bottom: BorderSide(color: c.hairline, width: 1),
                ),
              ),
              child: SizedBox(
                height: 48,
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
                        tooltip: 'Quay lại',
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
                            if (_photos.length > 1)
                              Text(
                                '${_currentIndex + 1} / ${_photos.length}',
                                style: TextStyle(
                                  color: c.muted,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (!currentIsVideo)
                        TextButton(
                          onPressed: () {
                            HapticFeedback.mediumImpact();
                            Navigator.of(context).pop(currentFile.path);
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: c.skyDeep,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(64, 40),
                          ),
                          child: Text(
                            'Đối chiếu',
                            style: TextStyle(
                              color: c.skyDeep,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      else
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: c.skyTint,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'VIDEO',
                            style: TextStyle(
                              color: c.skyText,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),

            // Main Stage (Expanded, t-elevated)
            Expanded(
              child: Container(
                color: c.bgElevated,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PageView.builder(
                      controller: _pageController,
                      physics: _isPhotoZoomed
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
                        final isVideo = StorageService.isVideoFile(mediaFile);

                        if (isVideo) {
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

                    // Top-Left Real Tamper-Proof SHA-256 Verification Pill
                    Positioned(
                      top: 10,
                      left: padding.left + 12,
                      right: padding.right + 12,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: GestureDetector(
                          onTap: _toggleExifDrawer,
                          child: _buildIntegrityBadge(c, currentIntegrity),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Expandable EXIF & GNSS Telemetry Drawer
            if (_showExifDrawer)
              _buildExifDrawer(
                c: c,
                file: currentFile,
                isVideo: currentIsVideo,
                meta: currentMeta,
                integrity: currentIntegrity,
                settings: settings,
                isLandscape: isLandscape,
                screenHeight: size.height,
                padding: padding,
              ),

            // Expandable Editable Field Note Drawer
            if (_showNoteDrawer)
              _buildNoteDrawer(
                c: c,
                padding: padding,
              ),

            // Bottom Action Bar (hidden while keyboard is open to avoid cramped landscape overflow)
            if (mediaQuery.viewInsets.bottom <= 80)
              _buildBottomActionBar(
                c: c,
                isLandscape: isLandscape,
                padding: padding,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildIntegrityBadge(
    FulookColors c,
    MediaIntegrityResult? result,
  ) {
    final IntegrityState? state = result?.state;
    Color bg;
    Color fg;
    Color border;
    String text;

    if (state == null) {
      bg = c.bgCard.withValues(alpha: 0.92);
      fg = c.ink2;
      border = c.hairline;
      text = 'Đang xác thực SHA-256...';
    } else {
      switch (state) {
        case IntegrityState.verified:
          bg = c.isDark
              ? const Color(0xE6064E3B)
              : const Color(0xF0ECFDF5);
          fg = c.isDark
              ? const Color(0xFF34D399)
              : const Color(0xFF047857);
          border = const Color(0xFF10B981).withValues(alpha: 0.55);
          text = '✓ Hợp lệ • Khớp SHA-256 Offline';
          break;
        case IntegrityState.tampered:
          bg = c.isDark
              ? const Color(0xE67F1D1D)
              : const Color(0xF0FEF2F2);
          fg = c.isDark
              ? const Color(0xFFFCA5A5)
              : const Color(0xFFB91C1C);
          border = const Color(0xFFEF4444).withValues(alpha: 0.65);
          text = '⚠ Cảnh báo • Tệp đã thay đổi';
          break;
        case IntegrityState.unverified:
          bg = c.isDark
              ? const Color(0xE61E293B)
              : const Color(0xF0F1F5F9);
          fg = c.ink2;
          border = c.hairline;
          text = 'Ảnh cũ • Chưa có dấu SHA-256';
          break;
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.35 : 0.10),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExifDrawer({
    required FulookColors c,
    required File file,
    required bool isVideo,
    required MediaMetadata? meta,
    required MediaIntegrityResult? integrity,
    required SettingsModel settings,
    required bool isLandscape,
    required double screenHeight,
    required EdgeInsets padding,
  }) {
    final emeraldColor =
        c.isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final hasCoords = meta?.latitude != null && meta?.longitude != null;
    final formattedCoords = hasCoords
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            meta!.latitude!,
            meta.longitude!,
            settings.coordinateFormat,
          )
        : 'Chưa ghi tọa độ';

    final zoom = meta?.zoomLevel ?? 1.0;
    final focalMm = (24.0 * zoom).round();
    final ratio = (meta?.aspectRatio.trim().isNotEmpty ?? false)
        ? meta!.aspectRatio.trim()
        : '4:3';
    final lensSummary = '${zoom.toStringAsFixed(1)}× (${focalMm}mm) • $ratio';

    final fullHash = integrity?.storedHash ?? meta?.sha256Hash ?? '';
    final locationText = (meta?.address != null && meta!.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : _extractFileName(file.path);

    final fileSizeBytes = _fileSizeMap[file.path] ?? 0;
    final videoInfo = _videoInfoMap[file.path];

    final extraChips = <String>[
      if (meta?.altitude != null)
        'Cao độ ${LocationService.formatAltitudeFromNum(meta!.altitude!)}',
      if (meta?.accuracy != null && meta!.accuracy! > 0)
        'Sai số ${LocationService.formatAccuracy(meta.accuracy)}',
      if (meta?.heading != null && meta!.heading! >= 0)
        'La bàn ${LocationService.formatHeading(meta.heading)}',
      if (meta != null && meta.projectName.trim().isNotEmpty)
        'Dự án: ${meta.projectName.trim()}',
      if (meta != null && meta.inspectorName.trim().isNotEmpty)
        'NV: ${meta.inspectorName.trim()}',
      if (isVideo)
        (meta?.burnedIn == true
            ? 'Đã đóng dấu GPS vào video'
            : 'Siêu dữ liệu GPS (.meta.json)')
      else
        'Đóng dấu trực tiếp',
      if (videoInfo != null && videoInfo.duration.inMilliseconds > 0)
        'Thời lượng ${_formatVideoDuration(videoInfo.duration)}',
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
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(top: BorderSide(color: c.hairline, width: 1)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          padding.left + 16,
          12,
          padding.right + 16,
          12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top row: Location + SHA-256 + "Sao chép GPS" pill
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        fullHash.isNotEmpty
                            ? 'SHA256:$fullHash'
                            : 'Chưa có dấu xác thực SHA-256',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fullHash.isNotEmpty ? emeraldColor : c.muted,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasCoords) ...[
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Clipboard.setData(ClipboardData(text: formattedCoords));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Đã sao chép GPS: $formattedCoords'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: c.skyTint,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        'Sao chép GPS',
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),

            // 2-Column Telemetry Cards: TỌA ĐỘ GNSS & TIÊU CỰ & TỶ LỆ
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.bgCard,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TỌA ĐỘ GNSS (${settings.coordinateFormat.tag})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.muted,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          formattedCoords,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: hasCoords ? c.skyText : c.ink2,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'monospace',
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.bgCard,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TIÊU CỰ & TỶ LỆ',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.muted,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          lensSummary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            if (extraChips.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: extraChips.map((label) {
                  final isBurnBadge = label.contains('đóng dấu') ||
                      label.contains('Đóng dấu');
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isBurnBadge
                          ? const Color(0xFF10B981)
                              .withValues(alpha: c.isDark ? 0.16 : 0.10)
                          : c.bgCard,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isBurnBadge
                            ? const Color(0xFF10B981).withValues(alpha: 0.4)
                            : c.hairline,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: isBurnBadge ? emeraldColor : c.ink2,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],

            if (meta != null && meta.customNote.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: c.skyTint.withValues(alpha: c.isDark ? 0.6 : 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Ghi chú: ${meta.customNote.trim()}',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ],
        ),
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
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(top: BorderSide(color: c.hairline, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 12.5, color: c.muted),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Khóa nguyên giờ, địa chỉ, GPS & SHA-256 khi cập nhật ghi chú',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextField(
                  controller: _noteController,
                  focusNode: _noteFocusNode,
                  minLines: 1,
                  maxLines: 2,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _saveFieldNote(),
                  style: TextStyle(color: c.ink, fontSize: 13),
                  decoration: InputDecoration(
                    hintText:
                        'Thêm ghi chú hiện trường (không đổi giờ/địa chỉ)...',
                    hintStyle: TextStyle(color: c.muted, fontSize: 12),
                    filled: true,
                    fillColor: c.bgCard,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: c.hairline),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: c.hairline),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: c.skyDeep, width: 1.4),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _isSavingNote ? null : _saveFieldNote,
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.skyDeep,
                  foregroundColor: Colors.white,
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
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Lưu',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomActionBar({
    required FulookColors c,
    required bool isLandscape,
    required EdgeInsets padding,
  }) {
    final barHeight = isLandscape ? 50.0 : 64.0;
    return Container(
      padding: EdgeInsets.only(
        bottom: padding.bottom,
        left: padding.left + 6,
        right: padding.right + 6,
      ),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(top: BorderSide(color: c.hairline, width: 1)),
      ),
      child: SizedBox(
        height: barHeight,
        child: Row(
          children: [
            _buildBottomAction(
              icon: Icons.description_outlined,
              label: 'Báo cáo',
              tooltip: 'Xuất báo cáo Offline',
              color: c.ink,
              compact: isLandscape,
              onTap: _openSingleItemReport,
            ),
            _buildBottomAction(
              icon: Icons.info_outline_rounded,
              label: 'GNSS',
              tooltip: 'Thông số GNSS',
              color: _showExifDrawer ? c.skyDeep : c.ink,
              isActive: _showExifDrawer,
              activeTint: c.skyTint,
              compact: isLandscape,
              onTap: _toggleExifDrawer,
            ),
            _buildBottomAction(
              icon: Icons.edit_outlined,
              label: 'Ghi chú',
              tooltip: 'Sửa ghi chú',
              color: _showNoteDrawer ? c.skyDeep : c.ink,
              isActive: _showNoteDrawer,
              activeTint: c.skyTint,
              compact: isLandscape,
              onTap: _toggleNoteDrawer,
            ),
            _buildBottomAction(
              icon: Icons.ios_share_rounded,
              label: 'Chia sẻ',
              tooltip: 'Chia sẻ',
              color: c.ink,
              compact: isLandscape,
              onTap: _shareCurrentMedia,
            ),
            _buildBottomAction(
              icon: Icons.delete_outline_rounded,
              label: 'Xóa',
              tooltip: 'Xóa',
              color: const Color(0xFFEF4444),
              compact: isLandscape,
              onTap: _confirmDelete,
            ),
          ],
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
    return Expanded(
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 6,
                vertical: compact ? 5 : 4,
              ),
              decoration: isActive && activeTint != null
                  ? BoxDecoration(
                      color: activeTint,
                      borderRadius: BorderRadius.circular(10),
                    )
                  : null,
              child: compact
                  ? Icon(icon, color: color, size: 21)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, color: color, size: 22),
                        const SizedBox(height: 3),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: color,
                            fontSize: 10.5,
                            fontWeight:
                                isActive ? FontWeight.w700 : FontWeight.w500,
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

/// Isolated zoomable photo page with smooth animated double-tap zoom and
/// clean gesture handoff to [PageView] when unzoomed.
class _ZoomablePhotoPage extends StatefulWidget {
  final File photoFile;
  final bool isActive;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomablePhotoPage({
    super.key,
    required this.photoFile,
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
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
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
      _transformController.value = Matrix4.identity();
    }
  }

  void _onTransformChanged() {
    final scale = _transformController.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.02;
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
      final tap = _doubleTapDetails?.localPosition ??
          Offset(viewportSize.width / 2, viewportSize.height / 2);
      const double maxDx = 0.0;
      final minDx = -viewportSize.width * (scale - 1.0);
      const double maxDy = 0.0;
      final minDy = -viewportSize.height * (scale - 1.0);
      final dx = (-tap.dx * (scale - 1.0)).clamp(minDx, maxDx);
      final dy = (-tap.dy * (scale - 1.0)).clamp(minDy, maxDy);
      target = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
    }

    _zoomAnimation = Matrix4Tween(
      begin: _transformController.value,
      end: target,
    ).animate(
      CurvedAnimation(parent: _zoomAnimController, curve: Curves.easeOutCubic),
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
            panEnabled: _isZoomed,
            scaleEnabled: true,
            minScale: 1.0,
            maxScale: 4.5,
            child: Center(
              child: Hero(
                tag: 'gallery_photo_${widget.photoFile.path}',
                child: Image.file(
                  widget.photoFile,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            color: c.muted,
                            size: 48,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Không thể hiển thị ảnh này',
                            style: TextStyle(color: c.ink2, fontSize: 13),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Seamless high-performance in-app video player with smooth scrubbing slider,
/// mute toggle, replay, landscape-safe controls, and accurate sidecar GPS
/// watermark rendering via [FulookWatermarkWidget] (zero fake live GPS, zero
/// duplicate overlay when `burnedIn == true`).
class FulookInAppVideoPlayer extends StatefulWidget {
  final File videoFile;
  final bool isActive;
  final bool? showControls;
  final ValueChanged<bool>? onControlsVisibilityChanged;
  final ValueListenable<int>? pauseSignal;
  final double bottomInset;
  final void Function(Duration duration, Size size, MediaMetadata? metadata)?
      onVideoInfoReady;

  const FulookInAppVideoPlayer({
    super.key,
    required this.videoFile,
    this.isActive = true,
    this.showControls,
    this.onControlsVisibilityChanged,
    this.pauseSignal,
    this.bottomInset = 14.0,
    this.onVideoInfoReady,
  });

  @override
  State<FulookInAppVideoPlayer> createState() => _FulookInAppVideoPlayerState();
}

class _FulookInAppVideoPlayerState extends State<FulookInAppVideoPlayer> {
  VideoPlayerController? _controller;
  MediaMetadata? _metadata;
  bool _metadataLoaded = false;

  bool _isInitialized = false;
  bool _hasError = false;
  String _errorMessage = '';
  bool _localShowControls = true;
  bool _isMuted = false;
  bool _isScrubbing = false;
  double _scrubMs = 0.0;
  bool _wasEnded = false;
  Timer? _hideControlsTimer;
  int _loadGeneration = 0;

  bool get _controlsVisible => widget.showControls ?? _localShowControls;

  @override
  void initState() {
    super.initState();
    _localShowControls = widget.showControls ?? true;
    widget.pauseSignal?.addListener(_handleExternalPause);
    _loadMedia();
  }

  @override
  void didUpdateWidget(covariant FulookInAppVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.pauseSignal != widget.pauseSignal) {
      oldWidget.pauseSignal?.removeListener(_handleExternalPause);
      widget.pauseSignal?.addListener(_handleExternalPause);
    }

    if (oldWidget.videoFile.path != widget.videoFile.path) {
      _loadMedia();
      return;
    }

    if (!widget.isActive && oldWidget.isActive) {
      _hideControlsTimer?.cancel();
      _controller?.pause();
    } else if (widget.isActive && !oldWidget.isActive) {
      final c = _controller;
      if (c != null &&
          c.value.isInitialized &&
          !c.value.isPlaying &&
          !_wasEnded) {
        c.play();
        _startHideControlsTimer();
      }
    }

    if (widget.showControls != null &&
        widget.showControls != oldWidget.showControls) {
      _localShowControls = widget.showControls!;
      if (_localShowControls && (_controller?.value.isPlaying ?? false)) {
        _startHideControlsTimer();
      } else if (!_localShowControls) {
        _hideControlsTimer?.cancel();
      }
    }
  }

  void _handleExternalPause() {
    if (_controller?.value.isPlaying ?? false) {
      _controller?.pause();
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    }
  }

  Future<void> _loadMedia() async {
    final gen = ++_loadGeneration;
    _hideControlsTimer?.cancel();

    final oldController = _controller;
    _controller = null;
    oldController?.removeListener(_onVideoTick);
    if (oldController != null) {
      unawaited(oldController.dispose());
    }

    if (mounted) {
      setState(() {
        _metadata = null;
        _metadataLoaded = false;
        _isInitialized = false;
        _hasError = false;
        _errorMessage = '';
        _isScrubbing = false;
        _scrubMs = 0.0;
        _wasEnded = false;
      });
    }

    unawaited(_loadMetadata(gen));
    await _initPlayer(gen);
  }

  Future<void> _loadMetadata(int gen) async {
    MediaMetadata? loaded;
    try {
      loaded = await StorageService.instance.loadMediaMetadata(widget.videoFile);
    } catch (e) {
      debugPrint('FulookInAppVideoPlayer loadMediaMetadata error: $e');
    }

    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _metadata = loaded;
      _metadataLoaded = true;
    });
    _reportVideoInfo();
  }

  Future<void> _initPlayer(int gen) async {
    VideoPlayerController? controller;
    try {
      if (!kIsWeb && !await widget.videoFile.exists()) {
        if (!mounted || gen != _loadGeneration) return;
        setState(() {
          _hasError = true;
          _errorMessage = 'Tệp video không tồn tại hoặc đã bị xóa.';
        });
        return;
      }

      controller = VideoPlayerController.file(widget.videoFile);
      await controller.initialize();

      if (!mounted || gen != _loadGeneration) {
        await controller.dispose();
        return;
      }

      if (_isMuted) {
        await controller.setVolume(0.0);
      }

      controller.addListener(_onVideoTick);
      setState(() {
        _controller = controller;
        _isInitialized = true;
        _hasError = false;
      });

      _reportVideoInfo();

      if (widget.isActive) {
        await controller.play();
        if (mounted && gen == _loadGeneration) {
          _startHideControlsTimer();
        }
      }
    } catch (e) {
      try {
        await controller?.dispose();
      } catch (_) {}
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _hasError = true;
        _errorMessage = e.toString();
      });
    }
  }

  void _reportVideoInfo() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration;
    final sz = c.value.size;
    _VideoGridInfoCache.putKnownInfo(
      widget.videoFile.path,
      duration: dur,
      resolution: sz,
      metadata: _metadata,
      metadataLoaded: _metadataLoaded,
      durationProbed: true,
    );
    widget.onVideoInfoReady?.call(dur, sz, _metadata);
  }

  void _onVideoTick() {
    final c = _controller;
    if (!mounted || c == null) return;
    final value = c.value;

    if (value.hasError && !_hasError) {
      _hideControlsTimer?.cancel();
      setState(() {
        _hasError = true;
        _errorMessage = value.errorDescription ?? 'Lỗi giải mã video.';
      });
      return;
    }

    final duration = value.duration;
    final position = value.position;
    final isEnded = duration.inMilliseconds > 0 &&
        position.inMilliseconds >= duration.inMilliseconds - 80 &&
        !value.isPlaying;

    if (isEnded && !_wasEnded) {
      _wasEnded = true;
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    } else if (!isEnded && _wasEnded) {
      _wasEnded = false;
    }

    if (mounted) {
      setState(() {});
    }
  }

  void _setControlsVisible(bool visible) {
    if (_localShowControls != visible) {
      setState(() => _localShowControls = visible);
    }
    widget.onControlsVisibilityChanged?.call(visible);
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _isScrubbing) return;
      if (_controller?.value.isPlaying ?? false) {
        _setControlsVisible(false);
      }
    });
  }

  void _toggleControls() {
    final nextVisible = !_controlsVisible;
    _setControlsVisible(nextVisible);
    if (nextVisible && (_controller?.value.isPlaying ?? false)) {
      _startHideControlsTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _togglePlayPause() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final duration = c.value.duration;
    final position = c.value.position;
    final isEnded = duration.inMilliseconds > 0 &&
        position.inMilliseconds >= duration.inMilliseconds - 80;

    if (isEnded) {
      c.seekTo(Duration.zero);
      c.play();
      _wasEnded = false;
      _startHideControlsTimer();
      setState(() {});
      return;
    }

    if (c.value.isPlaying) {
      c.pause();
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    } else {
      c.play();
      _startHideControlsTimer();
    }
    setState(() {});
  }

  void _toggleMute() {
    final c = _controller;
    if (c == null) return;
    HapticFeedback.selectionClick();
    final nextMuted = !_isMuted;
    c.setVolume(nextMuted ? 0.0 : 1.0);
    setState(() {
      _isMuted = nextMuted;
    });
    if (c.value.isPlaying) {
      _startHideControlsTimer();
    }
  }

  Future<void> _openInSystemGallery() async {
    try {
      await Gal.open();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không thể mở thư viện hệ thống: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    widget.pauseSignal?.removeListener(_handleExternalPause);
    _hideControlsTimer?.cancel();
    _controller?.removeListener(_onVideoTick);
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    if (_hasError) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFEF4444).withValues(alpha: 0.14),
                    border: Border.all(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Icon(
                    Icons.error_outline_rounded,
                    color: Color(0xFFEF4444),
                    size: 30,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Không thể phát video này',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_errorMessage.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    _errorMessage,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.ink2, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loadMedia,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Thử lại'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.ink,
                        side: BorderSide(color: c.hairline),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _openInSystemGallery,
                      icon: const Icon(Icons.open_in_new_rounded, size: 17),
                      label: const Text('Mở trình phát khác'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.skyDeep,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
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

    final controller = _controller;
    if (!_isInitialized || controller == null) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          valueColor: AlwaysStoppedAnimation<Color>(c.skyDeep),
        ),
      );
    }

    final value = controller.value;
    final isPlaying = value.isPlaying;
    final duration = value.duration;
    final durationMs = duration.inMilliseconds.toDouble();
    final position = _isScrubbing
        ? Duration(milliseconds: _scrubMs.round())
        : value.position;
    final sliderValue = durationMs > 0
        ? position.inMilliseconds.toDouble().clamp(0.0, durationMs)
        : 0.0;
    final isEnded = duration.inMilliseconds > 0 &&
        value.position.inMilliseconds >= duration.inMilliseconds - 80 &&
        !isPlaying;

    final aspectRatio = (value.aspectRatio.isFinite && value.aspectRatio > 0)
        ? value.aspectRatio
        : 16 / 9;

    final padding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final showCenterButton = _controlsVisible || !isPlaying;

    return GestureDetector(
      onTap: _toggleControls,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Centered Video Frame + Frame-Anchored Recorded Watermark Overlay
          Center(
            child: AspectRatio(
              aspectRatio: aspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VideoPlayer(controller),
                  _buildRecordedWatermarkOverlay(),
                ],
              ),
            ),
          ),

          // Centered Play / Pause / Replay Button
          AnimatedOpacity(
            opacity: showCenterButton ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !showCenterButton,
              child: Center(
                child: GestureDetector(
                  onTap: _togglePlayPause,
                  child: Container(
                    width: isLandscape ? 54 : 64,
                    height: isLandscape ? 54 : 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.56),
                      border: Border.all(color: Colors.white24, width: 1.5),
                    ),
                    child: Icon(
                      isEnded
                          ? Icons.replay_rounded
                          : (isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded),
                      color: Colors.white,
                      size: isLandscape ? 30 : 36,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom Video Scrub Controller Bar (overflow-proof at 320px & landscape)
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            bottom: _controlsVisible ? widget.bottomInset : -130,
            left: padding.left + 12,
            right: padding.right + 12,
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: isLandscape ? 5 : 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.76),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white12, width: 0.8),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        GestureDetector(
                          onTap: _togglePlayPause,
                          behavior: HitTestBehavior.opaque,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              isEnded
                                  ? Icons.replay_rounded
                                  : (isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded),
                              color: Colors.white,
                              size: 23,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '${_formatVideoDuration(position)} / ${_formatVideoDuration(duration)}',
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_metadata?.burnedIn == true) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            fit: FlexFit.loose,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF064E3B)
                                    .withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: const Color(0xFF10B981)
                                      .withValues(alpha: 0.6),
                                  width: 0.8,
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.verified_rounded,
                                    color: Color(0xFF34D399),
                                    size: 11,
                                  ),
                                  SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'Đã đóng dấu GPS',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Color(0xFF34D399),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: _toggleMute,
                          behavior: HitTestBehavior.opaque,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              _isMuted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: _isMuted
                                  ? const Color(0xFF94A3B8)
                                  : Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.0,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6.0,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 13.0,
                        ),
                        activeTrackColor: c.skyDeep,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                        overlayColor: c.sky.withValues(alpha: 0.28),
                      ),
                      child: Slider(
                        min: 0.0,
                        max: durationMs > 0 ? durationMs : 1.0,
                        value: sliderValue,
                        onChangeStart: durationMs > 0
                            ? (val) {
                                _hideControlsTimer?.cancel();
                                setState(() {
                                  _isScrubbing = true;
                                  _scrubMs = val;
                                });
                              }
                            : null,
                        onChanged: durationMs > 0
                            ? (val) {
                                setState(() {
                                  _scrubMs = val;
                                });
                              }
                            : null,
                        onChangeEnd: durationMs > 0
                            ? (val) async {
                                try {
                                  await controller.seekTo(
                                    Duration(milliseconds: val.round()),
                                  );
                                } finally {
                                  if (mounted) {
                                    setState(() {
                                      _isScrubbing = false;
                                    });
                                    if (controller.value.isPlaying) {
                                      _startHideControlsTimer();
                                    }
                                  }
                                }
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Renders ONLY the video's ACTUAL RECORDED sidecar metadata watermark via
  /// [FulookWatermarkWidget].
  /// - If `metadata != null && metadata.burnedIn == true`: draws NOTHING.
  /// - If `metadata != null && metadata.burnedIn == false`: renders exact recorded
  ///   metadata using [FulookWatermarkWidget] (NEVER live GPS!).
  /// - If `metadata == null` (legacy video): renders ONLY file timestamp + brand name.
  Widget _buildRecordedWatermarkOverlay() {
    if (!_metadataLoaded) {
      return const SizedBox.shrink();
    }

    final meta = _metadata;
    if (meta != null && meta.burnedIn) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final frameWidth = constraints.maxWidth;
        final frameHeight = constraints.maxHeight;
        final minDim = frameWidth < frameHeight ? frameWidth : frameHeight;
        final scale = (minDim / 360.0).clamp(0.62, 1.05);
        final margin = (minDim * 0.04).clamp(10.0, 20.0);
        final availWidth = math.max(1.0, frameWidth - margin * 2);
        final double maxContentWidth = (frameWidth * 0.84)
            .clamp(math.min(160.0, availWidth), availWidth)
            .toDouble();

        final WatermarkPosition position =
            meta?.watermarkPosition ?? WatermarkPosition.bottomLeft;
        final bool isRight = position == WatermarkPosition.topRight ||
            position == WatermarkPosition.bottomRight;
        final bool isTop = position == WatermarkPosition.topLeft ||
            position == WatermarkPosition.topRight;

        DateTime recordedDate;
        if (meta != null) {
          recordedDate = meta.timestamp;
        } else {
          try {
            recordedDate = widget.videoFile.lastModifiedSync();
          } catch (_) {
            recordedDate = DateTime.now();
          }
        }

        final coordFmt = CoordinateFormat.values.firstWhere(
          (e) => e.name == meta?.coordinateFormat,
          orElse: () => CoordinateFormat.dec,
        );

        final hasLatLng = meta?.latitude != null && meta?.longitude != null;
        Position? recordedPos;
        if (hasLatLng) {
          final lat = meta!.latitude!;
          final lng = meta.longitude!;
          final needsGeoidOffset = kIsWeb ||
              (defaultTargetPlatform != TargetPlatform.iOS &&
                  defaultTargetPlatform != TargetPlatform.macOS);
          // Reconstruct WGS84 height from saved MSL altitude so LocationService.effectiveAltitude
          // yields the exact recorded MSL altitude without double-subtracting EGM96.
          final rawWgsAlt = meta.altitude != null
              ? meta.altitude! +
                  (needsGeoidOffset
                      ? LocationService.estimateGeoidUndulation(lat, lng)
                      : 0.0)
              : 0.0;
          recordedPos = Position(
            latitude: lat,
            longitude: lng,
            timestamp: recordedDate,
            accuracy: meta.accuracy ?? 0.0,
            altitude: rawWgsAlt,
            altitudeAccuracy: meta.altitude != null ? 5.0 : 0.0,
            heading: -1.0,
            headingAccuracy: 0.0,
            speed: 0.0,
            speedAccuracy: 0.0,
          );
        }

        final recordedSettings = SettingsModel(
          showAppName: meta == null ? true : meta.showAppName,
          appName: meta?.appName ?? 'FULOOK',
          showDateTime: true,
          showCoordinates: hasLatLng,
          showAltitude: meta?.altitude != null,
          showAccuracy: meta?.accuracy != null && meta!.accuracy! > 0,
          showHeading: meta?.heading != null && meta!.heading! >= 0,
          showAddress: meta?.address != null && meta!.address!.trim().isNotEmpty,
          showCustomNote: meta != null &&
              meta.showCustomNote &&
              meta.customNote.trim().isNotEmpty,
          customNote: meta?.customNote ?? '',
          showProject: meta != null && meta.projectName.trim().isNotEmpty,
          projectName: meta?.projectName ?? '',
          showInspector: meta != null && meta.inspectorName.trim().isNotEmpty,
          inspectorName: meta?.inspectorName ?? '',
          showHash: meta?.sha256Hash != null && meta!.sha256Hash!.isNotEmpty,
          showSensorData: false,
          watermarkPosition: position,
          watermarkStyle: meta?.watermarkStyle ?? 0,
          coordinateFormat: coordFmt,
        );

        final shortHash =
            (meta?.sha256Hash != null && meta!.sha256Hash!.isNotEmpty)
                ? StorageService.shortSha256(meta.sha256Hash!)
                : null;

        // Gently lift bottom-corner overlay above scrubber when controls are visible
        final maxSafeLift = math.max(0.0, (frameHeight / 2.0) - 160.0);
        final controlsOverlapLift = (!isTop && _controlsVisible)
            ? (widget.bottomInset + 80.0).clamp(0.0, maxSafeLift)
            : 0.0;

        return IgnorePointer(
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeInOut,
                left: isRight ? null : margin,
                right: isRight ? margin : null,
                top: isTop ? margin : null,
                bottom: isTop ? null : margin + controlsOverlapLift,
                child: FulookWatermarkWidget(
                  settings: recordedSettings,
                  timestamp: recordedDate,
                  position: recordedPos,
                  address: meta?.address,
                  compassHeading: (meta?.heading != null && meta!.heading! >= 0)
                      ? meta.heading
                      : null,
                  shortHash: shortHash,
                  previewScale: scale,
                  rightAligned: isRight,
                  maxWidth: maxContentWidth,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
