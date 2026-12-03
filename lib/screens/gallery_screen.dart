import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';

/// Filter options for Fulook media gallery.
enum MediaFilter { all, photos, videos }

const List<Shadow> _kVideoWatermarkShadows = [
  Shadow(color: Colors.black, offset: Offset(1.5, 1.5), blurRadius: 4.0),
  Shadow(color: Colors.black, offset: Offset(-1.0, -1.0), blurRadius: 3.0),
  Shadow(color: Colors.black87, offset: Offset(1.0, -1.0), blurRadius: 3.0),
  Shadow(color: Colors.black87, offset: Offset(-1.0, 1.0), blurRadius: 3.0),
];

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

/// Cached lightweight metadata & duration info for videos displayed in the gallery grid.
class _VideoGridInfo {
  final Duration? duration;
  final Size? resolution;
  final VideoMetadata? metadata;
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
    VideoMetadata? metadata,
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
/// Guarantees at most 1 temporary VideoPlayerController exists at a time and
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
    VideoMetadata? metadata,
    bool? metadataLoaded,
    bool? durationProbed,
  }) {
    final prev = _cache[path] ?? const _VideoGridInfo();
    _cache[path] = prev.copyWith(
      duration: duration,
      resolution: resolution,
      metadata: metadata,
      metadataLoaded: metadataLoaded ?? (metadata != null ? true : prev.metadataLoaded),
      durationProbed: durationProbed ?? (duration != null ? true : prev.durationProbed),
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
        final meta = await StorageService.instance.loadVideoMetadata(file);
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

/// Dark media gallery for Fulook photos and videos.
/// Features Deep Slate Navy theme (#0A0F18 / #141C28), Electric Dodger Blue (#2563EB) accents,
/// interactive filter tabs (Tất cả / Ảnh / Video), responsive grid (3 portrait / 5 landscape),
/// multi-select batch delete/share, modern video cards, and full-screen viewer.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  final StorageService _storageService = StorageService.instance;
  List<File> _photos = [];
  bool _isLoading = true;
  MediaFilter _selectedFilter = MediaFilter.all;
  bool _isSelectionMode = false;
  final Set<String> _selectedPaths = {};

  final Map<String, DateTime> _photoDateCache = {};

  @override
  void initState() {
    super.initState();
    _loadPhotos(showSpinner: true);
  }

  @override
  void dispose() {
    _VideoGridInfoCache.cancelPending();
    super.dispose();
  }

  Future<void> _loadPhotos({bool showSpinner = false}) async {
    if (showSpinner && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final photos = await _storageService.getSavedPhotos();
      final cache = <String, DateTime>{};
      await Future.wait(
        photos.map((p) async {
          try {
            if (await p.exists()) {
              cache[p.path] = await p.lastModified();
            }
          } catch (_) {}
        }),
      );
      if (mounted) {
        final existingPaths = photos.map((e) => e.path).toSet();
        setState(() {
          _photos = photos;
          _photoDateCache
            ..clear()
            ..addAll(cache);
          _selectedPaths.retainAll(existingPaths);
          if (_selectedPaths.isEmpty) {
            _isSelectionMode = false;
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('GalleryScreen _loadPhotos error: $e');
      if (mounted) {
        setState(() {
          _photos = [];
          _photoDateCache.clear();
          _selectedPaths.clear();
          _isSelectionMode = false;
          _isLoading = false;
        });
      }
    }
  }

  /// Returns filtered media list based on active tab.
  List<File> get _filteredPhotos {
    switch (_selectedFilter) {
      case MediaFilter.all:
        return _photos;
      case MediaFilter.photos:
        return _photos.where((f) => !StorageService.isVideoFile(f)).toList();
      case MediaFilter.videos:
        return _photos.where(StorageService.isVideoFile).toList();
    }
  }

  /// Groups media files by day for clean sectioned grid presentation.
  Map<String, List<File>> _groupPhotosByDate(List<File> photos) {
    final Map<String, List<File>> groups = {};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    for (final photo in photos) {
      final date = _photoDateCache[photo.path] ?? now;
      final photoDay = DateTime(date.year, date.month, date.day);
      String label;
      if (photoDay == today) {
        label = 'HÔM NAY - ${DateFormat('dd/MM/yyyy').format(date)}';
      } else if (photoDay == yesterday) {
        label = 'HÔM QUA - ${DateFormat('dd/MM/yyyy').format(date)}';
      } else {
        label = DateFormat('dd/MM/yyyy').format(date);
      }

      groups.putIfAbsent(label, () => []).add(photo);
    }

    return groups;
  }

  void _enterSelectionMode(String initialPath) {
    HapticFeedback.mediumImpact();
    setState(() {
      _isSelectionMode = true;
      _selectedPaths.add(initialPath);
    });
  }

  void _toggleSelection(String path) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
        if (_selectedPaths.isEmpty) {
          _isSelectionMode = false;
        }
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

  void _toggleSelectAll() {
    HapticFeedback.selectionClick();
    final filtered = _filteredPhotos;
    setState(() {
      final allSelected =
          filtered.isNotEmpty && filtered.every((f) => _selectedPaths.contains(f.path));
      if (allSelected) {
        _selectedPaths.clear();
      } else {
        _selectedPaths
          ..clear()
          ..addAll(filtered.map((f) => f.path));
      }
    });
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
          text: 'Phương tiện từ Fulook GPS Camera (${files.length} mục)',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi chia sẻ: $e'),
            backgroundColor: const Color(0xFF141C28),
          ),
        );
      }
    }
  }

  Future<void> _confirmBatchDelete() async {
    if (_selectedPaths.isEmpty) return;
    HapticFeedback.heavyImpact();
    final count = _selectedPaths.length;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF141C28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF1E293B), width: 1),
          ),
          title: Text(
            'Xóa $count mục đã chọn?',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: const Text(
            'Các tệp đã chọn sẽ bị xóa vĩnh viễn khỏi bộ nhớ ứng dụng.',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Hủy', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFEF4444)),
              child: const Text('Xóa', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    final targets = _photos.where((f) => _selectedPaths.contains(f.path)).toList();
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
          backgroundColor: const Color(0xFF1E293B),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openViewer(int initialIndex) async {
    HapticFeedback.selectionClick();
    final filtered = _filteredPhotos;
    if (filtered.isEmpty) return;
    final safeIndex = initialIndex.clamp(0, filtered.length - 1);

    _VideoGridInfoCache.setPaused(true);
    bool? result;
    try {
      result = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (context) => FullScreenPhotoViewer(
            photos: List.from(filtered),
            initialIndex: safeIndex,
          ),
        ),
      );
    } finally {
      _VideoGridInfoCache.setPaused(false);
    }

    // Refresh silently only if an item was deleted inside the viewer
    if (result == true && mounted) {
      _loadPhotos(showSpinner: false);
    }
  }

  String _getMediaCountSubtitle() {
    final videoCount = _photos.where(StorageService.isVideoFile).length;
    final photoCount = _photos.length - videoCount;
    if (videoCount == 0) {
      return '${_photos.length} ảnh';
    } else if (photoCount == 0) {
      return '${_photos.length} video';
    } else {
      return '$photoCount ảnh • $videoCount video';
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredPhotos;
    final filteredIndexByPath = <String, int>{
      for (int i = 0; i < filtered.length; i++) filtered[i].path: i,
    };
    final dateGroups = _groupPhotosByDate(filtered);
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final crossAxisCount = isLandscape ? 5 : 3;

    final photoCount = _photos.where((f) => !StorageService.isVideoFile(f)).length;
    final videoCount = _photos.where(StorageService.isVideoFile).length;

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelectionMode) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0F18),
        appBar: _buildAppBar(filtered),
        body: SafeArea(
          top: false,
          bottom: false,
          child: _isLoading
              ? const Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF2563EB),
                  ),
                )
              : Column(
                  children: [
                    // Filter Tabs
                    _buildFilterTabs(photoCount, videoCount),

                    // Main Content
                    Expanded(
                      child: filtered.isEmpty
                          ? RefreshIndicator(
                              color: const Color(0xFF2563EB),
                              backgroundColor: const Color(0xFF141C28),
                              onRefresh: () => _loadPhotos(showSpinner: false),
                              child: _buildEmptyState(isLandscape),
                            )
                          : RefreshIndicator(
                              color: const Color(0xFF2563EB),
                              backgroundColor: const Color(0xFF141C28),
                              onRefresh: () => _loadPhotos(showSpinner: false),
                              child: CustomScrollView(
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                slivers: [
                                  const SliverToBoxAdapter(child: SizedBox(height: 6)),
                                  for (final entry in dateGroups.entries) ...[
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 3.5,
                                              height: 13,
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF2563EB),
                                                borderRadius: BorderRadius.circular(2),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                entry.key,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Color(0xFF94A3B8),
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 0.8,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '${entry.value.length} mục',
                                              style: const TextStyle(
                                                color: Color(0xFF64748B),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SliverPadding(
                                      padding: const EdgeInsets.symmetric(horizontal: 14),
                                      sliver: SliverGrid(
                                        gridDelegate:
                                            SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: crossAxisCount,
                                          crossAxisSpacing: 6,
                                          mainAxisSpacing: 6,
                                          childAspectRatio: 1.0,
                                        ),
                                        delegate: SliverChildBuilderDelegate(
                                          (context, index) {
                                            final file = entry.value[index];
                                            final globalIndex =
                                                filteredIndexByPath[file.path] ?? 0;
                                            return _buildGridThumbnail(file, globalIndex);
                                          },
                                          childCount: entry.value.length,
                                        ),
                                      ),
                                    ),
                                  ],
                                  SliverToBoxAdapter(
                                    child: SizedBox(
                                      height: MediaQuery.paddingOf(context).bottom + 28,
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
    );
  }

  PreferredSizeWidget _buildAppBar(List<File> filtered) {
    if (_isSelectionMode) {
      final hasSelection = _selectedPaths.isNotEmpty;
      return AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        centerTitle: false,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
          tooltip: 'Hủy chọn',
          onPressed: _exitSelectionMode,
        ),
        title: Text(
          'Đã chọn ${_selectedPaths.length}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.select_all_rounded, color: Colors.white, size: 22),
            tooltip: 'Chọn tất cả',
            onPressed: filtered.isEmpty ? null : _toggleSelectAll,
          ),
          IconButton(
            icon: Icon(
              Icons.ios_share_rounded,
              color: hasSelection ? Colors.white : const Color(0xFF475569),
              size: 21,
            ),
            tooltip: 'Chia sẻ',
            onPressed: hasSelection ? _shareSelected : null,
          ),
          IconButton(
            icon: Icon(
              Icons.delete_outline_rounded,
              color: hasSelection ? const Color(0xFFEF4444) : const Color(0xFF475569),
              size: 22,
            ),
            tooltip: 'Xóa',
            onPressed: hasSelection ? _confirmBatchDelete : null,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: const Color(0xFF1E293B), height: 1),
        ),
      );
    }

    return AppBar(
      backgroundColor: const Color(0xFF0A0F18),
      elevation: 0,
      centerTitle: true,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
        onPressed: () {
          HapticFeedback.lightImpact();
          Navigator.of(context).pop();
        },
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/images/fulook_icon.png',
            width: 22,
            height: 22,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Thư viện Fulook',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
                ),
                if (!_isLoading && _photos.isNotEmpty)
                  Text(
                    _getMediaCountSubtitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        if (!_isLoading && filtered.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.checklist_rounded, color: Color(0xFF94A3B8), size: 22),
            tooltip: 'Chọn nhiều mục',
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() {
                _isSelectionMode = true;
              });
            },
          ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(
          color: const Color(0xFF1E293B),
          height: 1,
        ),
      ),
    );
  }

  Widget _buildFilterTabs(int photoCount, int videoCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFF141C28),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF1E293B)),
        ),
        child: Row(
          children: [
            _buildTabItem(MediaFilter.all, 'Tất cả (${_photos.length})'),
            _buildTabItem(MediaFilter.photos, 'Ảnh ($photoCount)'),
            _buildTabItem(MediaFilter.videos, 'Video ($videoCount)'),
          ],
        ),
      ),
    );
  }

  Widget _buildTabItem(MediaFilter filter, String label) {
    final isSelected = _selectedFilter == filter;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          if (_selectedFilter != filter) {
            HapticFeedback.selectionClick();
            setState(() {
              _selectedFilter = filter;
              if (_isSelectionMode) {
                final validPaths = _filteredPhotos.map((f) => f.path).toSet();
                _selectedPaths.retainAll(validPaths);
              }
            });
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF2563EB) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: const Color(0xFF2563EB).withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGridThumbnail(File file, int index) {
    final isVideo = StorageService.isVideoFile(file);
    final isSelected = _selectedPaths.contains(file.path);
    final fileDate = _photoDateCache[file.path];

    Widget tileContent = Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF1E293B),
          width: isSelected ? 2.2 : 1.0,
        ),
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
              hideTopRightBadge: _isSelectionMode,
            )
          else
            Image.file(
              file,
              fit: BoxFit.cover,
              cacheWidth: 350,
              errorBuilder: (context, error, stackTrace) {
                return Container(
                  color: const Color(0xFF141C28),
                  child: const Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: Color(0xFF64748B),
                      size: 24,
                    ),
                  ),
                );
              },
            ),

          if (_isSelectionMode)
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              color: isSelected
                  ? const Color(0xFF2563EB).withValues(alpha: 0.22)
                  : Colors.black.withValues(alpha: 0.18),
            ),

          if (_isSelectionMode)
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? const Color(0xFF2563EB)
                      : Colors.black.withValues(alpha: 0.55),
                  border: Border.all(
                    color: isSelected ? Colors.white : Colors.white70,
                    width: 1.5,
                  ),
                ),
                child: isSelected
                    ? const Icon(Icons.check_rounded, color: Colors.white, size: 14)
                    : null,
              ),
            ),
        ],
      ),
    );

    if (!isVideo && !_isSelectionMode) {
      tileContent = Hero(
        tag: 'gallery_photo_${file.path}',
        child: tileContent,
      );
    }

    return GestureDetector(
      onTap: () {
        if (_isSelectionMode) {
          _toggleSelection(file.path);
        } else {
          _openViewer(index);
        }
      },
      onLongPress: () {
        if (!_isSelectionMode) {
          _enterSelectionMode(file.path);
        } else {
          _toggleSelection(file.path);
        }
      },
      child: tileContent,
    );
  }

  Widget _buildEmptyState(bool isLandscape) {
    String emptyTitle;
    String emptyDesc;
    switch (_selectedFilter) {
      case MediaFilter.all:
        emptyTitle = 'Chưa có phương tiện nào';
        emptyDesc =
            'Các bức ảnh và video quay định vị Fulook có đóng dấu tọa độ GPS và ngày giờ sẽ xuất hiện tại đây.';
        break;
      case MediaFilter.photos:
        emptyTitle = 'Chưa có ảnh nào';
        emptyDesc =
            'Chưa có bức ảnh nào được chụp. Hãy dùng máy ảnh Fulook để chụp ảnh đóng dấu GPS.';
        break;
      case MediaFilter.videos:
        emptyTitle = 'Chưa có video nào';
        emptyDesc =
            'Chưa có video nào được quay. Chuyển sang chế độ Video trên máy ảnh để bắt đầu ghi hình.';
        break;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: isLandscape ? 16 : 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: isLandscape ? 60 : 80,
                        height: isLandscape ? 60 : 80,
                        padding: EdgeInsets.all(isLandscape ? 12 : 16),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF141C28),
                          border: Border.all(color: const Color(0xFF243248), width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: Image.asset(
                          'assets/images/fulook_icon.png',
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                      SizedBox(height: isLandscape ? 12 : 20),
                      Text(
                        emptyTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isLandscape ? 16 : 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        emptyDesc,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                      SizedBox(height: isLandscape ? 14 : 24),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.camera_alt_rounded, size: 18),
                        label: const Text(
                          'Mở máy ảnh',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                        },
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

/// Clean modern video grid card displaying recorded time, GPS status pill,
/// centered play button, and probed duration badge without leaking controllers.
class _VideoGridCard extends StatefulWidget {
  final File videoFile;
  final DateTime? fileDate;
  final bool hideTopRightBadge;

  const _VideoGridCard({
    super.key,
    required this.videoFile,
    this.fileDate,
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
      _VideoGridInfoCache.removeListener(oldWidget.videoFile.path, _onCacheUpdated);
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
    final meta = _info?.metadata;
    final duration = _info?.duration;
    final recordedTime = meta?.timestamp ?? widget.fileDate;
    final timeBadge =
        recordedTime != null ? DateFormat('HH:mm').format(recordedTime) : null;
    final hasGps = meta != null && (meta.burnedIn || meta.latitude != null);
    final durationLabel =
        (duration != null && duration.inMilliseconds > 0)
            ? _formatVideoDuration(duration)
            : 'VIDEO';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1A2740),
            Color(0xFF0F172A),
            Color(0xFF0B111E),
          ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle diagonal highlight sheen
          Positioned(
            top: -18,
            right: -18,
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF2563EB).withValues(alpha: 0.14),
              ),
            ),
          ),

          // Top-left recorded time chip
          if (timeBadge != null)
            Positioned(
              top: 6,
              left: 6,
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

          // Top-right GPS tag when video carries recorded GPS metadata
          if (!widget.hideTopRightBadge && hasGps)
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF064E3B).withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.6),
                    width: 0.7,
                  ),
                ),
                child: const Text(
                  'GPS',
                  style: TextStyle(
                    color: Color(0xFF34D399),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),

          // Centered frosted Play button
          Center(
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF2563EB).withValues(alpha: 0.28),
                border: Border.all(
                  color: const Color(0xFF60A5FA).withValues(alpha: 0.7),
                  width: 1.4,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF2563EB).withValues(alpha: 0.3),
                    blurRadius: 12,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: const Center(
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ),
          ),

          // Bottom gradient scrim with duration badge
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 12, 6, 5),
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
                  const Icon(
                    Icons.videocam_rounded,
                    color: Color(0xFF60A5FA),
                    size: 13,
                  ),
                  const Spacer(),
                  Text(
                    durationLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                      letterSpacing: 0.3,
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

/// Full-screen media viewer with isolated per-photo pinch/double-tap zoom,
/// seamless swipe-to-next, synchronized in-app video playback, real recorded
/// metadata inspection sheet, sharing, and safe deletion.
class FullScreenPhotoViewer extends StatefulWidget {
  final List<File> photos;
  final int initialIndex;

  const FullScreenPhotoViewer({
    super.key,
    required this.photos,
    required this.initialIndex,
  });

  @override
  State<FullScreenPhotoViewer> createState() => _FullScreenPhotoViewerState();
}

class _FullScreenPhotoViewerState extends State<FullScreenPhotoViewer> {
  late PageController _pageController;
  late int _currentIndex;
  late List<File> _photos;
  bool _showOverlays = true;
  bool _hasDeletedAny = false;
  bool _isPhotoZoomed = false;

  final ValueNotifier<int> _pauseSignal = ValueNotifier<int>(0);
  final Map<String, ({Duration duration, Size size, VideoMetadata? metadata})> _videoInfoMap = {};

  @override
  void initState() {
    super.initState();
    _photos = List.from(widget.photos);
    _currentIndex = _photos.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, _photos.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _pauseSignal.dispose();
    super.dispose();
  }

  void _pauseActiveVideo() {
    _pauseSignal.value++;
  }

  void _toggleOverlays() {
    setState(() {
      _showOverlays = !_showOverlays;
    });
  }

  void _setOverlaysVisible(bool visible) {
    if (_showOverlays != visible && mounted) {
      setState(() {
        _showOverlays = visible;
      });
    }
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
              ? 'Video quay từ Fulook GPS Camera'
              : 'Ảnh chụp từ Fulook GPS Camera',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi chia sẻ: $e'),
            backgroundColor: const Color(0xFF141C28),
          ),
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

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF141C28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF1E293B), width: 1),
          ),
          title: Text(
            isVideo ? 'Xóa video này?' : 'Xóa ảnh này?',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: Text(
            isVideo
                ? 'Video này sẽ bị xóa vĩnh viễn khỏi bộ nhớ máy.'
                : 'Ảnh này sẽ bị xóa vĩnh viễn khỏi bộ nhớ máy.',
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Hủy', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFEF4444)),
              child: const Text(
                'Xóa',
                style: TextStyle(fontWeight: FontWeight.w600),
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
    if (!isVideo) {
      try {
        await FileImage(currentFile).evict();
      } catch (_) {}
    }

    _hasDeletedAny = true;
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
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pageController.hasClients) {
        _pageController.jumpToPage(nextIndex);
      }
    });
  }

  Future<({Size? resolution, Duration? duration, VideoMetadata? metadata})>
      _loadDetailedMediaInfo(File file, bool isVideo) async {
    if (isVideo) {
      final known = _videoInfoMap[file.path];
      final cachedGrid = _VideoGridInfoCache.get(file.path);
      final meta = known?.metadata ??
          cachedGrid?.metadata ??
          await StorageService.instance.loadVideoMetadata(file);
      return (
        resolution: known?.size ?? cachedGrid?.resolution,
        duration: known?.duration ?? cachedGrid?.duration,
        metadata: meta,
      );
    }

    // Photo: decode actual pixel resolution safely and dispose codec/image
    ui.Codec? codec;
    ui.Image? image;
    try {
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        image = frame.image;
        return (
          resolution: Size(image.width.toDouble(), image.height.toDouble()),
          duration: null,
          metadata: null,
        );
      }
    } catch (_) {
      // Graceful fallback
    } finally {
      image?.dispose();
      codec?.dispose();
    }

    return (resolution: null, duration: null, metadata: null);
  }

  void _showMetadataSheet() {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
    _pauseActiveVideo();
    final currentFile = _photos[_currentIndex];
    final isVideo = StorageService.isVideoFile(currentFile);

    DateTime? fileDate;
    int fileSizeBytes = 0;
    try {
      if (currentFile.existsSync()) {
        final stat = currentFile.statSync();
        fileDate = stat.modified;
        fileSizeBytes = stat.size;
      }
    } catch (_) {}

    final sizeStr = _formatFileSize(fileSizeBytes);
    final ext = _extractFileName(currentFile.path).contains('.')
        ? _extractFileName(currentFile.path).split('.').last.toUpperCase()
        : '';
    final fileTypeStr = isVideo
        ? (ext == 'MOV' ? 'Video (MOV)' : 'Video (MP4)')
        : ((ext == 'JPG' || ext == 'JPEG') ? 'Ảnh (JPEG)' : 'Ảnh ($ext)');

    final detailsFuture = _loadDetailedMediaInfo(currentFile, isVideo);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.85;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                decoration: const BoxDecoration(
                  color: Color(0xF20F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  border: Border(
                    top: BorderSide(color: Color(0xFF334155), width: 1),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: FutureBuilder<
                      ({Size? resolution, Duration? duration, VideoMetadata? metadata})>(
                    future: detailsFuture,
                    builder: (context, snapshot) {
                      final info = snapshot.data;
                      final meta = info?.metadata;
                      final effectiveDate = meta?.timestamp ?? fileDate;
                      final dateStr = effectiveDate != null
                          ? DateFormat('dd/MM/yyyy • HH:mm:ss').format(effectiveDate)
                          : 'Không xác định';

                      final res = info?.resolution;
                      final resolutionStr = (res != null && res.width > 0 && res.height > 0)
                          ? '${res.width.round()} × ${res.height.round()} px'
                          : null;

                      final dur = info?.duration;
                      final durationStr =
                          (dur != null && dur.inMilliseconds > 0)
                              ? _formatVideoDuration(dur)
                              : null;

                      final hasCoords =
                          meta?.latitude != null && meta?.longitude != null;
                      final coordsStr = hasCoords
                          ? LocationService.formatCoordinatesFromLatLng(
                              meta!.latitude!,
                              meta.longitude!,
                            )
                          : null;

                      final extraGpsParts = <String>[
                        if (meta?.altitude != null)
                          'Cao độ: ${LocationService.formatAltitudeFromNum(meta!.altitude!)}',
                        if (meta?.accuracy != null && meta!.accuracy! > 0)
                          'Sai số: ${LocationService.formatAccuracy(meta.accuracy)}',
                        if (meta?.heading != null && meta!.heading! >= 0)
                          'Hướng: ${LocationService.formatHeading(meta.heading)}',
                      ];

                      final badgeText = !isVideo
                          ? 'ĐÃ ĐÓNG DẤU NGOẠI TUYẾN'
                          : (meta?.burnedIn == true
                              ? 'ĐÃ ĐÓNG DẤU GPS'
                              : (meta != null ? 'SIÊU DỮ LIỆU GPS' : 'VIDEO FULOOK'));
                      final isEmeraldBadge = !isVideo || meta?.burnedIn == true;

                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF334155),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    isVideo ? 'Thông tin video' : 'Thông tin ảnh',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isEmeraldBadge
                                        ? const Color(0xFF064E3B).withValues(alpha: 0.55)
                                        : const Color(0xFF1E3A8A).withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: isEmeraldBadge
                                          ? const Color(0xFF059669)
                                          : const Color(0xFF2563EB),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        isEmeraldBadge
                                            ? Icons.verified_rounded
                                            : Icons.videocam_rounded,
                                        size: 12,
                                        color: isEmeraldBadge
                                            ? const Color(0xFF10B981)
                                            : const Color(0xFF60A5FA),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        badgeText,
                                        style: TextStyle(
                                          color: isEmeraldBadge
                                              ? const Color(0xFF10B981)
                                              : const Color(0xFF60A5FA),
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            _buildMetadataRow(
                              icon: Icons.calendar_today_rounded,
                              label: isVideo ? 'Thời gian quay' : 'Thời gian chụp',
                              value: dateStr,
                            ),
                            if (coordsStr != null)
                              _buildMetadataRow(
                                icon: Icons.location_on_rounded,
                                label: 'Tọa độ GPS đã ghi',
                                value: coordsStr,
                              ),
                            if (meta?.address != null && meta!.address!.trim().isNotEmpty)
                              _buildMetadataRow(
                                icon: Icons.place_outlined,
                                label: 'Địa chỉ lúc quay',
                                value: meta.address!.trim(),
                              ),
                            if (extraGpsParts.isNotEmpty)
                              _buildMetadataRow(
                                icon: Icons.explore_outlined,
                                label: 'Thông số định vị',
                                value: extraGpsParts.join(' • '),
                              ),
                            if (meta != null && meta.customNote.trim().isNotEmpty)
                              _buildMetadataRow(
                                icon: Icons.edit_note_rounded,
                                label: 'Ghi chú',
                                value: meta.customNote.trim(),
                              ),
                            if (durationStr != null)
                              _buildMetadataRow(
                                icon: Icons.timer_outlined,
                                label: 'Thời lượng',
                                value: durationStr,
                              ),
                            if (resolutionStr != null)
                              _buildMetadataRow(
                                icon: Icons.aspect_ratio_rounded,
                                label: 'Độ phân giải',
                                value: resolutionStr,
                              ),
                            _buildMetadataRow(
                              icon: Icons.category_outlined,
                              label: 'Loại tệp',
                              value: fileTypeStr,
                            ),
                            _buildMetadataRow(
                              icon: Icons.data_usage_rounded,
                              label: 'Dung lượng',
                              value: sizeStr,
                            ),
                            _buildMetadataRow(
                              icon: Icons.shield_outlined,
                              label: 'Trạng thái đóng dấu GPS',
                              value: !isVideo
                                  ? 'Đóng dấu trực tiếp vào điểm ảnh lúc chụp'
                                  : (meta?.burnedIn == true
                                      ? 'Tem GPS đã được đóng dấu trực tiếp vào khung hình video'
                                      : (meta != null
                                          ? 'Lưu siêu dữ liệu GPS tại thời điểm quay (.meta.json)'
                                          : 'Video cũ chưa có siêu dữ liệu GPS đi kèm')),
                            ),
                            _buildMetadataRow(
                              icon: Icons.insert_drive_file_outlined,
                              label: 'Tên tệp',
                              value: _extractFileName(currentFile.path),
                            ),
                            _buildMetadataRow(
                              icon: Icons.folder_outlined,
                              label: 'Đường dẫn lưu trữ',
                              value: currentFile.path,
                            ),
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
      },
    );
  }

  Widget _buildMetadataRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF3B82F6), size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_photos.isEmpty) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_hasDeletedAny);
        },
        child: const Scaffold(
          backgroundColor: Color(0xFF0A0F18),
          body: Center(
            child: Text(
              'Không có phương tiện',
              style: TextStyle(color: Color(0xFF94A3B8)),
            ),
          ),
        ),
      );
    }

    final mediaQuery = MediaQuery.of(context);
    final isLandscape = mediaQuery.size.width > mediaQuery.size.height;
    final padding = mediaQuery.padding;

    final currentFile = _photos[_currentIndex];
    final currentIsVideo = StorageService.isVideoFile(currentFile);
    final currentVideoBurnedIn =
        currentIsVideo && (_videoInfoMap[currentFile.path]?.metadata?.burnedIn == true);

    final bottomActionBarHeight =
        (isLandscape ? 54.0 : 68.0) + padding.bottom;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_hasDeletedAny);
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0F18),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Media Swiper
            PageView.builder(
              controller: _pageController,
              physics: _isPhotoZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const BouncingScrollPhysics(),
              itemCount: _photos.length,
              onPageChanged: (index) {
                setState(() {
                  _currentIndex = index;
                  _isPhotoZoomed = false;
                });
              },
              itemBuilder: (context, index) {
                final mediaFile = _photos[index];
                final isVideo = StorageService.isVideoFile(mediaFile);

                if (isVideo) {
                  return FulookInAppVideoPlayer(
                    key: ValueKey(mediaFile.path),
                    videoFile: mediaFile,
                    isActive: index == _currentIndex,
                    showControls: _showOverlays,
                    pauseSignal: _pauseSignal,
                    bottomInset: bottomActionBarHeight + 10,
                    onControlsVisibilityChanged: _setOverlaysVisible,
                    onVideoInfoReady: (duration, size, metadata) {
                      _videoInfoMap[mediaFile.path] = (
                        duration: duration,
                        size: size,
                        metadata: metadata,
                      );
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
                  onTap: _toggleOverlays,
                  onZoomChanged: (zoomed) {
                    if (index == _currentIndex && _isPhotoZoomed != zoomed && mounted) {
                      setState(() {
                        _isPhotoZoomed = zoomed;
                      });
                    }
                  },
                );
              },
            ),

            // Top Overlay Bar (respects safe area notches in portrait & landscape)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              top: _showOverlays ? 0 : -(110 + padding.top),
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showOverlays,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: Container(
                      padding: EdgeInsets.only(
                        top: padding.top + (isLandscape ? 4 : 6),
                        bottom: isLandscape ? 6 : 10,
                        left: padding.left + 8,
                        right: padding.right + 16,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A0F18).withValues(alpha: 0.82),
                        border: const Border(
                          bottom: BorderSide(color: Color(0xFF1E293B), width: 1),
                        ),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            visualDensity: isLandscape
                                ? VisualDensity.compact
                                : VisualDensity.standard,
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              Navigator.of(context).pop(_hasDeletedAny);
                            },
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${_currentIndex + 1} / ${_photos.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF064E3B).withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: const Color(0xFF059669)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  currentVideoBurnedIn
                                      ? Icons.verified_rounded
                                      : Icons.shield_rounded,
                                  size: 12,
                                  color: const Color(0xFF10B981),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  currentVideoBurnedIn
                                      ? 'ĐÃ ĐÓNG DẤU GPS'
                                      : 'NGOẠI TUYẾN',
                                  style: const TextStyle(
                                    color: Color(0xFF10B981),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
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
              ),
            ),

            // Bottom Action Bar (Chi tiết, Chia sẻ, Xóa)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeInOut,
              bottom: _showOverlays ? 0 : -(bottomActionBarHeight + 30),
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showOverlays,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: Container(
                      padding: EdgeInsets.only(
                        top: isLandscape ? 8 : 12,
                        bottom: padding.bottom + (isLandscape ? 8 : 12),
                        left: padding.left + 24,
                        right: padding.right + 24,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A0F18).withValues(alpha: 0.86),
                        border: const Border(
                          top: BorderSide(color: Color(0xFF1E293B), width: 1),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildActionButton(
                            icon: Icons.info_outline_rounded,
                            label: 'Chi tiết',
                            compact: isLandscape,
                            onTap: _showMetadataSheet,
                          ),
                          _buildActionButton(
                            icon: Icons.ios_share_rounded,
                            label: 'Chia sẻ',
                            compact: isLandscape,
                            onTap: _shareCurrentMedia,
                          ),
                          _buildActionButton(
                            icon: Icons.delete_outline_rounded,
                            label: 'Xóa',
                            color: const Color(0xFFEF4444),
                            compact: isLandscape,
                            onTap: _confirmDelete,
                          ),
                        ],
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

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = Colors.white,
    bool compact = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: compact
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 23),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Isolated zoomable photo page with smooth animated double-tap zoom and
/// clean gesture handoff to PageView when unzoomed.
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
  final TransformationController _transformController = TransformationController();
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
      final maxDx = 0.0;
      final minDx = -viewportSize.width * (scale - 1.0);
      final maxDy = 0.0;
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
                    return const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            color: Color(0xFF64748B),
                            size: 48,
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Không thể hiển thị ảnh này',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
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
/// watermark rendering (zero fake live GPS, zero duplicate overlay if burned-in).
class FulookInAppVideoPlayer extends StatefulWidget {
  final File videoFile;
  final bool isActive;
  final bool? showControls;
  final ValueChanged<bool>? onControlsVisibilityChanged;
  final ValueListenable<int>? pauseSignal;
  final double bottomInset;
  final void Function(Duration duration, Size size, VideoMetadata? metadata)?
      onVideoInfoReady;

  const FulookInAppVideoPlayer({
    super.key,
    required this.videoFile,
    this.isActive = true,
    this.showControls,
    this.onControlsVisibilityChanged,
    this.pauseSignal,
    this.bottomInset = 84.0,
    this.onVideoInfoReady,
  });

  @override
  State<FulookInAppVideoPlayer> createState() => _FulookInAppVideoPlayerState();
}

class _FulookInAppVideoPlayerState extends State<FulookInAppVideoPlayer> {
  VideoPlayerController? _controller;
  VideoMetadata? _metadata;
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
      if (c != null && c.value.isInitialized && !c.value.isPlaying && !_wasEnded) {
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
    VideoMetadata? loaded;
    try {
      loaded = await StorageService.instance.loadVideoMetadata(widget.videoFile);
    } catch (e) {
      debugPrint('FulookInAppVideoPlayer loadVideoMetadata error: $e');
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
          SnackBar(
            content: Text('Không thể mở thư viện hệ thống: $e'),
            backgroundColor: const Color(0xFF141C28),
          ),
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
                  width: 60,
                  height: 60,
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
                    size: 32,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Không thể phát video này',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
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
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                ],
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loadMedia,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Thử lại'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF334155)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _openInSystemGallery,
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('Mở bằng trình phát khác'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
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
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF2563EB)),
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

    final aspectRatio =
        (value.aspectRatio.isFinite && value.aspectRatio > 0) ? value.aspectRatio : 16 / 9;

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

          // Centered Big Play / Pause / Replay Button
          AnimatedOpacity(
            opacity: showCenterButton ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: !showCenterButton,
              child: Center(
                child: GestureDetector(
                  onTap: _togglePlayPause,
                  child: Container(
                    width: isLandscape ? 58 : 68,
                    height: isLandscape ? 58 : 68,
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
                      size: isLandscape ? 32 : 38,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom Video Scrub Controller Bar (respects safe areas in landscape)
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            bottom: _controlsVisible ? widget.bottomInset : -130,
            left: padding.left + 16,
            right: padding.right + 16,
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: isLandscape ? 6 : 8,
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
                              size: 24,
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
                                color: const Color(0xFF064E3B).withValues(alpha: 0.75),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.6),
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
                              color: _isMuted ? const Color(0xFF94A3B8) : Colors.white,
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
                          overlayRadius: 14.0,
                        ),
                        activeTrackColor: const Color(0xFF2563EB),
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                        overlayColor: const Color(0xFF2563EB).withValues(alpha: 0.28),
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
                                await controller.seekTo(
                                  Duration(milliseconds: val.round()),
                                );
                                if (!mounted) return;
                                setState(() {
                                  _isScrubbing = false;
                                });
                                if (controller.value.isPlaying) {
                                  _startHideControlsTimer();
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

  /// Renders ONLY the video's ACTUAL RECORDED sidecar metadata watermark.
  /// - If `metadata != null && metadata.burnedIn == true`: draws NOTHING (watermark is already burned into MP4).
  /// - If `metadata != null && metadata.burnedIn == false`: renders exact recorded GPS/time/address/note/position.
  /// - If `metadata == null` (legacy video): renders ONLY actual file timestamp + brand name (NEVER live GPS!).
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
        final scale = (minDim / 360.0).clamp(0.68, 1.15);
        final margin = (minDim * 0.04).clamp(10.0, 22.0);
        final availWidth = math.max(1.0, frameWidth - margin * 2);
        final double maxContentWidth = (frameWidth * 0.80)
            .clamp(math.min(160.0, availWidth), availWidth)
            .toDouble();

        final WatermarkPosition position =
            meta?.watermarkPosition ?? WatermarkPosition.bottomLeft;
        final bool isRight = position == WatermarkPosition.topRight ||
            position == WatermarkPosition.bottomRight;
        final bool isTop = position == WatermarkPosition.topLeft ||
            position == WatermarkPosition.topRight;
        final CrossAxisAlignment crossAlign =
            isRight ? CrossAxisAlignment.end : CrossAxisAlignment.start;
        final TextAlign textAlign = isRight ? TextAlign.right : TextAlign.left;

        // Build lines strictly from recorded metadata (or file date + brand for legacy videos)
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

        final timeStr = DateFormat('HH:mm:ss').format(recordedDate);
        final dateStr = DateFormat('dd/MM/yyyy').format(recordedDate);

        final bool showBrand = meta == null
            ? true
            : (meta.showAppName && meta.appName.trim().isNotEmpty);
        final String brandText =
            (meta == null ? 'FULOOK' : meta.appName.trim()).toUpperCase();

        final String coordStr = (meta?.latitude != null && meta?.longitude != null)
            ? LocationService.formatCoordinatesFromLatLng(
                meta!.latitude!,
                meta.longitude!,
              )
            : '';

        final altAccParts = <String>[
          if (meta?.altitude != null)
            'Cao độ: ${LocationService.formatAltitudeFromNum(meta!.altitude!)}',
          if (meta?.accuracy != null && meta!.accuracy! > 0)
            'Sai số: ${LocationService.formatAccuracy(meta.accuracy)}',
        ];

        final String headingStr = (meta?.heading != null && meta!.heading! >= 0)
            ? LocationService.formatHeading(meta.heading)
            : '';

        final String addressStr = meta?.address?.trim() ?? '';
        final String noteStr = (meta != null &&
                meta.showCustomNote &&
                meta.customNote.trim().isNotEmpty)
            ? meta.customNote.trim()
            : '';

        // Lift bottom-corner overlay gently above the scrubber when controls are visible
        // on tall portrait frames, without colliding with the center play button.
        final screenHeight = MediaQuery.sizeOf(context).height;
        final frameBottomInScreen = (screenHeight - frameHeight) / 2.0;
        final scrubberTopFromBottom = widget.bottomInset + 88.0;
        final maxSafeLift = math.max(0.0, (frameHeight / 2.0) - 180.0);
        final controlsOverlapLift = (!isTop && _controlsVisible)
            ? (scrubberTopFromBottom - frameBottomInScreen + 8.0)
                .clamp(0.0, maxSafeLift)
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
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxContentWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: crossAlign,
                    children: [
                      if (showBrand) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Image.asset(
                              'assets/images/fulook_icon.png',
                              width: 18 * scale,
                              height: 18 * scale,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.high,
                            ),
                            SizedBox(width: 6 * scale),
                            Flexible(
                              child: Text(
                                brandText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: const Color(0xFF60A5FA),
                                  fontSize: 12 * scale,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                  shadows: _kVideoWatermarkShadows,
                                ),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 3 * scale),
                      ],
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment:
                            isRight ? Alignment.centerRight : Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              timeStr,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17 * scale,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'monospace',
                                letterSpacing: 0.5,
                                shadows: _kVideoWatermarkShadows,
                              ),
                            ),
                            SizedBox(width: 8 * scale),
                            Text(
                              dateStr,
                              style: TextStyle(
                                color: const Color(0xFFE2E8F0),
                                fontSize: 12 * scale,
                                fontWeight: FontWeight.w500,
                                shadows: _kVideoWatermarkShadows,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (coordStr.isNotEmpty) ...[
                        SizedBox(height: 2 * scale),
                        Text(
                          coordStr,
                          textAlign: textAlign,
                          style: TextStyle(
                            color: const Color(0xFFF8FAFC),
                            fontSize: 11.5 * scale,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'monospace',
                            height: 1.25,
                            shadows: _kVideoWatermarkShadows,
                          ),
                        ),
                      ],
                      if (altAccParts.isNotEmpty) ...[
                        SizedBox(height: 2 * scale),
                        Text(
                          altAccParts.join(' • '),
                          textAlign: textAlign,
                          style: TextStyle(
                            color: const Color(0xFFE2E8F0),
                            fontSize: 11 * scale,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            shadows: _kVideoWatermarkShadows,
                          ),
                        ),
                      ],
                      if (headingStr.isNotEmpty) ...[
                        SizedBox(height: 2 * scale),
                        Text(
                          'Hướng: $headingStr',
                          textAlign: textAlign,
                          style: TextStyle(
                            color: const Color(0xFFE2E8F0),
                            fontSize: 11 * scale,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            shadows: _kVideoWatermarkShadows,
                          ),
                        ),
                      ],
                      if (addressStr.isNotEmpty) ...[
                        SizedBox(height: 2 * scale),
                        Text(
                          addressStr,
                          textAlign: textAlign,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: const Color(0xFFF1F5F9),
                            fontSize: 11 * scale,
                            fontWeight: FontWeight.w400,
                            height: 1.3,
                            shadows: _kVideoWatermarkShadows,
                          ),
                        ),
                      ],
                      if (noteStr.isNotEmpty) ...[
                        SizedBox(height: 2 * scale),
                        Text(
                          'Ghi chú: $noteStr',
                          textAlign: textAlign,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: const Color(0xFF7DD3FC),
                            fontSize: 11 * scale,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                            shadows: _kVideoWatermarkShadows,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
