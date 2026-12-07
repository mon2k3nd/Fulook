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

enum GalleryViewMode { photos, map }

enum GalleryFilter { all, project, today, noted, videos }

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
  final webBytes = StorageService.instance.peekWebPhotoBytes(file.path);
  if (webBytes != null) {
    return Image.memory(
      webBytes,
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
  if (kIsWeb || file.path.startsWith('web://')) return;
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
  if (trimmed.isEmpty) return 'Dự án';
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

/// Serialized single-concurrency video metadata & duration prober.
class _VideoGridInfoCache {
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
        final current = _cache[path] ?? const _VideoGridInfo();
        _cache[path] = current.copyWith(metadata: meta, metadataLoaded: true);
        _notify(path);
      } catch (_) {
        if ((_pathGenerations[path] ?? 0) != gen) return;
        final current = _cache[path] ?? const _VideoGridInfo();
        _cache[path] = current.copyWith(metadataLoaded: true);
        _notify(path);
      }
    }

    final afterMeta = _cache[path];
    if (kIsWeb || (afterMeta != null && afterMeta.durationProbed)) return;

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
        } finally {
          try {
            await controller?.dispose();
          } catch (_) {}
        }

        if ((_pathGenerations[path] ?? 0) != gen) continue;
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

/// Screen 3: Gallery & Offline Coordinate Map.
/// Returns a photo [String] path when user triggers `"Đối chiếu"` Ghost handoff.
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
  bool _isSearchOpen = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  int _gridImageRevision = 0;
  int _loadGeneration = 0;

  GalleryViewMode _viewMode = GalleryViewMode.photos;
  GalleryFilter _activeFilter = GalleryFilter.all;
  bool _sortNewestFirst = true;
  bool _isSelectionMode = false;
  final Set<String> _selectedPaths = {};
  final List<String> _selectionOrder = [];
  bool _isStitching = false;
  String? _selectedMapPinPath;
  int _selectedClusterIndex = 0;
  bool _isRefreshingMap = false;
  final TransformationController _mapTransformController =
      TransformationController();

  @override
  void initState() {
    super.initState();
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
  }

  @override
  void dispose() {
    _VideoGridInfoCache.cancelPending();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _mapTransformController.dispose();
    super.dispose();
  }

  Future<void> _loadPhotos({bool showSpinner = false}) async {
    final gen = ++_loadGeneration;
    if (showSpinner && mounted) setState(() => _isLoading = true);
    try {
      final photos = await _storageService.getSavedPhotos();
      if (!mounted || gen != _loadGeneration) return;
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
              if (!kIsWeb && !p.path.startsWith('web://') && await p.exists()) {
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
        if (_selectedMapPinPath != null &&
            !existingPaths.contains(_selectedMapPinPath)) {
          _selectedMapPinPath = null;
          _selectedClusterIndex = 0;
        }
        _isLoading = false;
      });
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
          _selectedMapPinPath = null;
          _selectedClusterIndex = 0;
          _isLoading = false;
        });
      }
    }
  }

  List<File> _computeFilteredPhotos(SettingsModel settings) {
    final now = DateTime.now();
    final List<File> byChip;
    switch (_activeFilter) {
      case GalleryFilter.all:
        byChip = _photos;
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
          final d = _photoDateCache[f.path];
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

        final dt = meta?.timestamp ?? _photoDateCache[f.path];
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
          dt: _metadataCache[matched[i].path]?.timestamp ??
              _photoDateCache[matched[i].path],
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

    await showOfflineReportModal(
      context,
      projectName: settings.projectName,
      items: items,
      inspectorName: settings.inspectorName,
    );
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã chép ${lines.length} tọa độ GPS'),
        duration: const Duration(seconds: 2),
      ),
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã chép CSV (${selectedFiles.length} mục) vào bộ nhớ tạm'),
        duration: const Duration(seconds: 2),
      ),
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không thể ghép 2 ảnh'),
            duration: Duration(seconds: 2),
          ),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã ghép 2 ảnh đối chiếu'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isStitching = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể ghép 2 ảnh: $e')),
      );
    }
  }

  XFile _xFileForMedia(File file) {
    if (kIsWeb || file.path.startsWith('web://')) {
      final webBytes = _storageService.peekWebPhotoBytes(file.path);
      if (webBytes != null) {
        final lower = file.path.toLowerCase();
        final mime = StorageService.isVideoFile(file)
            ? 'video/mp4'
            : (lower.endsWith('.png') ? 'image/png' : 'image/jpeg');
        return XFile.fromData(
          webBytes,
          mimeType: mime,
          name: _extractFileName(file.path),
        );
      }
    }
    return XFile(file.path);
  }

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
        ShareParams(files: files, text: '${files.length} tệp từ FULOOK'),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text('Lỗi chia sẻ: $e')));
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
          ),
          title: Text(
            'Xóa $count mục?',
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            'Các tệp đã chọn sẽ bị xóa vĩnh viễn khỏi thiết bị.',
            style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
          ),
          actionsPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Hủy', style: TextStyle(color: c.ink2)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: c.danger),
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

    final targets = _photos
        .where((f) => _selectedPaths.contains(f.path))
        .toList();
    for (final file in targets) {
      await _storageService.deletePhoto(file);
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
    if (result is String && result.isNotEmpty) {
      Navigator.of(context).pop(result);
      return;
    }
    if (result == true) {
      for (final f in _photos) {
        if (!StorageService.isVideoFile(f)) {
          await _evictGalleryPhotoFileCache(f);
        }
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
                        filtered.isNotEmpty,
                        compact: isCompactBar,
                      ),
                      _buildSearchDrawer(c, padding),
                      _buildSegmentedControl(c, padding),
                      _buildFilterChips(c, padding, settings),
                    ],
                  ),
                ),
                Expanded(
                  child: SizedBox(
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
                              child: _buildOfflineVectorMap(
                                c: c,
                                filtered: filtered,
                                settings: settings,
                                padding: padding,
                              ),
                            ),
                    ),
                  ),
                ),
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
    bool hasVisibleMedia, {
    bool compact = false,
  }) {
    final canSelect = !_isLoading && hasVisibleMedia;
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
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
            if (!_isSelectionMode)
              SizedBox(
                width: 38,
                height: 38,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: _toggleSearch,
                  tooltip: _isSearchOpen ? 'Đóng tìm kiếm' : 'Tìm kiếm',
                  icon: Icon(
                    _isSearchOpen ? Icons.close_rounded : Icons.search_rounded,
                    color: _isSearchOpen || _searchQuery.isNotEmpty
                        ? c.skyDeep
                        : c.ink,
                    size: 20,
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
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(44, 40),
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
                        _selectedMapPinPath = null;
                        _selectedClusterIndex = 0;
                      });
                    },
                    textInputAction: TextInputAction.search,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Tìm địa chỉ, ghi chú, dự án, ngày...',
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

  Widget _buildSegmentedControl(FulookColors c, EdgeInsets padding) {
    final isPhotos = _viewMode == GalleryViewMode.photos;
    return Padding(
      padding: EdgeInsets.fromLTRB(padding.left + 16, 2, padding.right + 16, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Container(
            height: 36,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.bgControl,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Stack(
              children: [
                AnimatedAlign(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  alignment: isPhotos
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 1.0,
                    child: Container(
                      decoration: BoxDecoration(
                        color: c.bgCard,
                        borderRadius: BorderRadius.circular(7.5),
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
                                      fontWeight: isPhotos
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
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (isPhotos) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _isSelectionMode = false;
                              _selectedPaths.clear();
                              _selectionOrder.clear();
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
              _sortNewestFirst ? 'Mới nhất' : 'Cũ nhất',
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
    final selected = _activeFilter == filter;
    return GestureDetector(
      onTap: () {
        if (_activeFilter != filter) {
          HapticFeedback.selectionClick();
          setState(() {
            _activeFilter = filter;
            _selectedMapPinPath = null;
            _selectedClusterIndex = 0;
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
          child: GridView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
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
            itemBuilder: (context, index) =>
                _buildGridTile(c, filtered, filtered[index], index),
          ),
        );
      },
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
                              'Xuất PDF',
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
                                    _isStitching ? 'Đang ghép...' : 'Ghép 2 ảnh',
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
                              message: 'Chỉ ghép được 2 ảnh tĩnh (không gồm video)',
                              child: TextButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  ScaffoldMessenger.of(context)
                                    ..clearSnackBars()
                                    ..showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Chỉ ghép được 2 ảnh tĩnh (không gồm video)',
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
                                  'Ghép 2 ảnh',
                                  style: TextStyle(
                                    color: c.muted,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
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
                              'Xuất CSV',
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
                                'Chép GPS',
                                style: TextStyle(
                                  color: c.skyText,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          TextButton(
                            onPressed: hasSelection ? _shareSelected : null,
                            style: TextButton.styleFrom(
                              foregroundColor: c.ink,
                              disabledForegroundColor: c.muted,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: const Size(36, 38),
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
                            onPressed: hasSelection
                                ? _confirmBatchDelete
                                : null,
                            style: TextButton.styleFrom(
                              foregroundColor: c.danger,
                              disabledForegroundColor: c.muted,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: const Size(36, 38),
                            ),
                            child: Text(
                              'Xóa',
                              style: TextStyle(
                                color: hasSelection ? c.danger : c.muted,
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

    final clusters = _clusterGeotaggedItems(geotagged);
    _MapCluster? selectedCluster;
    if (_selectedMapPinPath != null) {
      for (final cluster in clusters) {
        if (cluster.items.any((it) => it.file.path == _selectedMapPinPath)) {
          selectedCluster = cluster;
          break;
        }
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final mapWidth = math.max(1.0, constraints.maxWidth);
        final mapHeight = math.max(1.0, constraints.maxHeight);
        final bounds = _MapGeoBounds.fromItems(geotagged);
        final projected = _projectClusters(
          clusters,
          bounds,
          Size(mapWidth, mapHeight),
        );

        final sortedPins = List<_ProjectedClusterPin>.from(projected);
        if (selectedCluster != null) {
          final selId = selectedCluster.id;
          sortedPins.sort((a, b) {
            final aSel = a.cluster.id == selId ? 1 : 0;
            final bSel = b.cluster.id == selId ? 1 : 0;
            return aSel.compareTo(bSel);
          });
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTap: () {
                if (_selectedMapPinPath != null) {
                  setState(() {
                    _selectedMapPinPath = null;
                    _selectedClusterIndex = 0;
                  });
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
                      final zoomScale = matrix.getMaxScaleOnAxis().clamp(
                        1.0,
                        4.5,
                      );
                      final pinInvScale = 1.0 / zoomScale;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _CoordinateGridMapPainter(
                                isDark: c.isDark,
                                bounds: bounds,
                                zoomScale: zoomScale,
                              ),
                            ),
                          ),
                          for (final p in sortedPins)
                            _buildMapPin(
                              c: c,
                              projected: p,
                              invScale: pinInvScale,
                              isSelected: selectedCluster?.id == p.cluster.id,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),

            // Top-left point count pill
            Positioned(
              top: 12,
              left: padding.left + 12,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: c.bgCard.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  '${geotagged.length} điểm GPS',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),

            // Top-right Fit-all & GPS refresh controls
            Positioned(
              top: 12,
              right: padding.right + 12,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.bgCard.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _mapActionIconBtn(
                      c: c,
                      icon: Icons.fit_screen_rounded,
                      tooltip: 'Thu gọn toàn bộ điểm',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _mapTransformController.value = Matrix4.identity();
                      },
                    ),
                    Container(width: 1, height: 16, color: c.hairline),
                    _mapActionIconBtn(
                      c: c,
                      icon: Icons.my_location_rounded,
                      tooltip: 'Làm mới GPS',
                      isLoading: _isRefreshingMap,
                      onTap: _refreshMapGps,
                    ),
                  ],
                ),
              ),
            ),

            if (geotagged.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: c.bgCard.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            color: c.skyDeep,
                            size: 28,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Chưa có điểm GPS trên bản đồ',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Ảnh và video có tọa độ sẽ hiển thị tại đây.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.ink2, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            if (selectedCluster != null)
              Positioned(
                left: padding.left + 12,
                right: padding.right + 12,
                bottom: padding.bottom + 12,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: _buildMapCalloutCard(
                      c: c,
                      cluster: selectedCluster,
                      filtered: filtered,
                      coordFormat: settings.coordinateFormat,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _mapActionIconBtn({
    required FulookColors c,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool isLoading = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isLoading ? null : onTap,
        child: SizedBox(
          width: 30,
          height: 28,
          child: Center(
            child: isLoading
                ? SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: c.skyDeep,
                    ),
                  )
                : Icon(icon, size: 16, color: c.ink),
          ),
        ),
      ),
    );
  }

  Future<void> _refreshMapGps() async {
    if (_isRefreshingMap) return;
    HapticFeedback.selectionClick();
    setState(() => _isRefreshingMap = true);
    try {
      await Future.wait([
        LocationService.instance.refreshLocationNow(),
        _loadPhotos(showSpinner: false),
      ]);
      if (mounted) {
        _mapTransformController.value = Matrix4.identity();
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isRefreshingMap = false);
    }
  }

  List<_MapCluster> _clusterGeotaggedItems(List<_GeotaggedMediaItem> items) {
    if (items.isEmpty) return const [];
    final clusters = <List<_GeotaggedMediaItem>>[];
    const double clusterThresholdMeters = 25.0;

    for (final item in items) {
      final lat = item.metadata.latitude!;
      final lng = item.metadata.longitude!;
      bool merged = false;
      for (final group in clusters) {
        final anchor = group.first.metadata;
        final dist = Geolocator.distanceBetween(
          anchor.latitude!,
          anchor.longitude!,
          lat,
          lng,
        );
        if (dist <= clusterThresholdMeters) {
          group.add(item);
          merged = true;
          break;
        }
      }
      if (!merged) {
        clusters.add([item]);
      }
    }

    return [
      for (final group in clusters)
        _MapCluster(
          id: group.first.file.path,
          latitude: group.first.metadata.latitude!,
          longitude: group.first.metadata.longitude!,
          items: List<_GeotaggedMediaItem>.unmodifiable(group),
        ),
    ];
  }

  List<_ProjectedClusterPin> _projectClusters(
    List<_MapCluster> clusters,
    _MapGeoBounds bounds,
    Size canvasSize,
  ) {
    if (clusters.isEmpty) return const [];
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

    final result = <_ProjectedClusterPin>[];
    for (final cluster in clusters) {
      final lat = cluster.latitude;
      final lng = cluster.longitude;

      final normX = ((lng - bounds.minLng) / bounds.lngSpan).clamp(0.0, 1.0);
      final normY = (1.0 - ((lat - bounds.minLat) / bounds.latSpan)).clamp(
        0.0,
        1.0,
      );

      final basePx = padLeft + normX * usableW;
      final basePy = padTop + normY * usableH;
      double px = basePx;
      double py = basePy;

      bool collides(double cx, double cy) {
        for (final existing in result) {
          final dx = existing.position.dx - cx;
          final dy = existing.position.dy - cy;
          if (dx * dx + dy * dy < minPinDistSq) return true;
        }
        return false;
      }

      if (collides(px, py)) {
        for (int step = 1; step <= 24; step++) {
          final angle = step * 2.399963229728653;
          final radius = 28.0 + 10.0 * math.sqrt(step.toDouble());
          px = (basePx + math.cos(angle) * radius).clamp(minClampX, maxClampX);
          py = (basePy + math.sin(angle) * radius).clamp(minClampY, maxClampY);
          if (!collides(px, py)) break;
        }
      }

      result.add(
        _ProjectedClusterPin(cluster: cluster, position: Offset(px, py)),
      );
    }
    return result;
  }

  Widget _buildMapPin({
    required FulookColors c,
    required _ProjectedClusterPin projected,
    required double invScale,
    required bool isSelected,
  }) {
    final cluster = projected.cluster;
    final item = cluster.items.first;
    final count = cluster.items.length;
    final baseLabel = _shortLocationLabel(
      item.metadata,
      item.metadata.timestamp,
    );
    final label = count > 1 ? '$baseLabel ($count)' : baseLabel;
    final pinHalo = isSelected ? 34.0 : 28.0;
    const double anchorW = 122.0;
    const double anchorH = 62.0;
    const double dotCenterY = 44.0;

    return Positioned(
      left: projected.position.dx - (anchorW / 2),
      top: projected.position.dy - dotCenterY,
      width: anchorW,
      height: anchorH,
      child: Transform.scale(
        scale: invScale,
        alignment: const Alignment(
          0.0,
          (dotCenterY - anchorH / 2) / (anchorH / 2),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedMapPinPath = item.file.path;
                  _selectedClusterIndex = 0;
                });
              },
              child: Container(
                constraints: const BoxConstraints(maxWidth: 120),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isSelected ? c.skyDeep : c.bgCard,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.10),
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
                    color: isSelected ? c.onAccent : c.ink,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 3),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedMapPinPath = item.file.path;
                  _selectedClusterIndex = 0;
                });
              },
              child: SizedBox(
                width: 36,
                height: 34,
                child: Center(
                  child: Container(
                    width: pinHalo,
                    height: pinHalo,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.sky.withValues(alpha: isSelected ? 0.32 : 0.22),
                    ),
                    child: Center(
                      child: count > 1
                          ? Container(
                              constraints: const BoxConstraints(
                                minWidth: 20,
                                minHeight: 20,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: c.skyDeep,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                              ),
                              child: Center(
                                widthFactor: 1,
                                heightFactor: 1,
                                child: Text(
                                  '$count',
                                  style: TextStyle(
                                    color: c.onAccent,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            )
                          : Container(
                              width: isSelected ? 16 : 13,
                              height: isSelected ? 16 : 13,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c.skyDeep,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.2,
                                ),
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
    required _MapCluster cluster,
    required List<File> filtered,
    required CoordinateFormat coordFormat,
  }) {
    final safeIdx = _selectedClusterIndex.clamp(0, cluster.items.length - 1);
    final item = cluster.items[safeIdx];
    final meta = item.metadata;
    final addr = (meta.address != null && meta.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : _extractFileName(item.file.path);
    final tsStr = DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp);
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
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cluster.items.length > 1) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Nhóm ${cluster.items.length} mục',
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedClusterIndex =
                            (safeIdx - 1 + cluster.items.length) %
                            cluster.items.length;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.chevron_left_rounded,
                        size: 18,
                        color: c.ink,
                      ),
                    ),
                  ),
                  Text(
                    '${safeIdx + 1}/${cluster.items.length}',
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedClusterIndex =
                            (safeIdx + 1) % cluster.items.length;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: c.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: item.isVideo
                      ? Container(
                          color: const Color(0xFF0F172A),
                          child: const Icon(
                            Icons.play_circle_filled_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        )
                      : _buildGalleryPhotoImage(
                          item.file,
                          width: 52,
                          height: 52,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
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
                      tsStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 11.5),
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
                  foregroundColor: c.onAccent,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  minimumSize: const Size(50, 36),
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
        ],
      ),
    );
  }

  Widget _buildEmptyState(FulookColors c, bool isLandscape) {
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final String emptyTitle;
    final bool isFilteredEmpty =
        _photos.isNotEmpty && (_activeFilter != GalleryFilter.all || hasSearch);

    if (hasSearch) {
      emptyTitle = 'Không tìm thấy kết quả phù hợp';
    } else {
      switch (_activeFilter) {
        case GalleryFilter.all:
          emptyTitle = 'Chưa có ảnh hay video nào';
          break;
        case GalleryFilter.project:
          emptyTitle = 'Chưa có ảnh thuộc dự án này';
          break;
        case GalleryFilter.today:
          emptyTitle = 'Chưa có ảnh chụp hôm nay';
          break;
        case GalleryFilter.noted:
          emptyTitle = 'Chưa có ảnh kèm ghi chú';
          break;
        case GalleryFilter.videos:
          emptyTitle = 'Chưa có video nào';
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
                          hasSearch ? 'Xóa tìm kiếm' : 'Xem tất cả',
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

class _MapCluster {
  final String id;
  final double latitude;
  final double longitude;
  final List<_GeotaggedMediaItem> items;

  const _MapCluster({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.items,
  });
}

class _ProjectedClusterPin {
  final _MapCluster cluster;
  final Offset position;

  const _ProjectedClusterPin({required this.cluster, required this.position});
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
      return const _MapGeoBounds(
        minLat: 10.0,
        maxLat: 22.0,
        minLng: 102.0,
        maxLng: 110.0,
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

/// Neutral topographic coordinate grid with real lat/lng graticule lines,
/// compass North badge, and dynamic distance scale bar.
class _CoordinateGridMapPainter extends CustomPainter {
  final bool isDark;
  final _MapGeoBounds bounds;
  final double zoomScale;

  const _CoordinateGridMapPainter({
    required this.isDark,
    required this.bounds,
    required this.zoomScale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final bgPaint = Paint()
      ..color = isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // Subtle sub-grid
    final subGridPaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(
        alpha: 0.04,
      )
      ..strokeWidth = 0.6;
    const subDivs = 12;
    for (int i = 1; i < subDivs; i++) {
      final x = w * i / subDivs;
      final y = h * i / subDivs;
      canvas.drawLine(Offset(x, 0), Offset(x, h), subGridPaint);
      canvas.drawLine(Offset(0, y), Offset(w, y), subGridPaint);
    }

    // Primary Lat/Lng graticule + coordinate labels
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF0F172A))
          .withValues(alpha: 0.14)
      ..strokeWidth = 0.85;

    final labelStyle = TextStyle(
      color: (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569))
          .withValues(alpha: 0.85),
      fontSize: 9.0,
      fontFamily: 'monospace',
      fontWeight: FontWeight.w500,
    );

    const latLines = 4;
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
      tp.dispose();
    }

    const lngLines = 3;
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
      tp.dispose();
    }

    // Dynamic scale bar (top-right)
    final midLatRad = ((bounds.minLat + bounds.maxLat) * 0.5) * math.pi / 180.0;
    final metersAcrossWidth =
        bounds.lngSpan * 111320.0 * math.cos(midLatRad).abs().clamp(0.1, 1.0);
    final barPx = math.min(72.0, w * 0.22);
    final rawMeters =
        (metersAcrossWidth / zoomScale) * (barPx / math.max(1.0, w));
    final scaleText = rawMeters >= 1000
        ? '${(rawMeters / 1000).toStringAsFixed(1)} km'
        : '${math.max(1, rawMeters.round())} m';

    final barRight = w - 12.0;
    final barLeft = barRight - barPx;
    final barY = 58.0;
    final scalePaint = Paint()
      ..color = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)
      ..strokeWidth = 1.4;
    canvas.drawLine(Offset(barLeft, barY), Offset(barRight, barY), scalePaint);
    canvas.drawLine(
      Offset(barLeft, barY - 4),
      Offset(barLeft, barY),
      scalePaint,
    );
    canvas.drawLine(
      Offset(barRight, barY - 4),
      Offset(barRight, barY),
      scalePaint,
    );

    final scaleTp = TextPainter(
      text: TextSpan(text: 'N ↑  •  $scaleText', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    scaleTp.paint(canvas, Offset(barRight - scaleTp.width, barY + 3));
    scaleTp.dispose();
  }

  @override
  bool shouldRepaint(covariant _CoordinateGridMapPainter oldDelegate) {
    return oldDelegate.isDark != isDark ||
        oldDelegate.zoomScale != zoomScale ||
        oldDelegate.bounds.minLat != bounds.minLat ||
        oldDelegate.bounds.maxLat != bounds.maxLat ||
        oldDelegate.bounds.minLng != bounds.minLng ||
        oldDelegate.bounds.maxLng != bounds.maxLng;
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

    return Container(
      color: const Color(0xFF0F172A),
      child: Stack(
        fit: StackFit.expand,
        children: [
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
  }

  @override
  void dispose() {
    _pageController.dispose();
    _pauseSignal.dispose();
    _noteController.dispose();
    _noteFocusNode.dispose();
    super.dispose();
  }

  void _pauseActiveVideo() => _pauseSignal.value++;

  Future<void> _loadPageDetails(File file) async {
    final path = file.path;

    if ((!_fileDateMap.containsKey(path) || !_fileSizeMap.containsKey(path)) &&
        !kIsWeb &&
        !path.startsWith('web://')) {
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
        _hasMutated = true;
        _isSavingNote = false;
        _showNoteDrawer = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã lưu ghi chú'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingNote = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Không thể lưu ghi chú: $e')));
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
      _hasMutated = true;
    });
    await _loadPageDetails(targetFile);
    if (mounted && snackMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(snackMessage),
          duration: const Duration(seconds: 2),
        ),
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể xoay ảnh')),
        );
        return;
      }
      await _applyPhotoTransformResult(currentFile, rotated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không thể xoay ảnh: $e')));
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể lật ngang ảnh')),
        );
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        flipped,
        snackMessage: 'Đã lật ngang ảnh',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không thể lật ngang ảnh: $e')));
      }
    } finally {
      if (mounted) setState(() => _isFlipping = false);
    }
  }

  Future<void> _retroStampCurrentPhoto() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;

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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể đóng tem lên ảnh')),
        );
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        stamped,
        snackMessage: 'Đã đóng tem lên ảnh',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không thể đóng tem: $e')));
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
                  'Cắt tỉ lệ khung hình',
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể cắt ảnh')),
        );
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        cropped,
        snackMessage: 'Đã cắt ảnh ${ratio.displayName}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không thể cắt ảnh: $e')));
      }
    } finally {
      if (mounted) setState(() => _isCropping = false);
    }
  }

  Future<void> _enhanceCurrentPhoto() async {
    if (_photos.isEmpty || _isPhotoActionBusy) return;
    final currentFile = _photos[_currentIndex];
    if (StorageService.isVideoFile(currentFile)) return;

    HapticFeedback.mediumImpact();
    setState(() => _isEnhancing = true);
    try {
      final enhanced = await StorageService.instance.enhancePhotoClarity(
        currentFile,
      );
      if (!mounted) return;
      if (enhanced == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể làm nét ảnh')),
        );
        return;
      }
      await _applyPhotoTransformResult(
        currentFile,
        enhanced,
        snackMessage: 'Đã tăng độ nét & tương phản ảnh',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không thể làm nét ảnh: $e')));
      }
    } finally {
      if (mounted) setState(() => _isEnhancing = false);
    }
  }

  Future<void> _shareCurrentMedia() async {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
    _pauseActiveVideo();
    final currentFile = _photos[_currentIndex];
    final XFile xfile;
    if (kIsWeb || currentFile.path.startsWith('web://')) {
      final webBytes = StorageService.instance.peekWebPhotoBytes(
        currentFile.path,
      );
      if (webBytes != null) {
        final lower = currentFile.path.toLowerCase();
        final mime = StorageService.isVideoFile(currentFile)
            ? 'video/mp4'
            : (lower.endsWith('.png') ? 'image/png' : 'image/jpeg');
        xfile = XFile.fromData(
          webBytes,
          mimeType: mime,
          name: _extractFileName(currentFile.path),
        );
      } else {
        xfile = XFile(currentFile.path);
      }
    } else {
      xfile = XFile(currentFile.path);
    }
    try {
      await SharePlus.instance.share(ShareParams(files: [xfile]));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text('Lỗi chia sẻ: $e')));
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
          ),
          title: Text(
            isVideo ? 'Xóa video?' : 'Xóa ảnh?',
            style: TextStyle(
              color: c.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: Text(
            'Tệp sẽ bị xóa vĩnh viễn khỏi bộ nhớ ứng dụng.',
            style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
          ),
          actionsPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Hủy', style: TextStyle(color: c.ink2)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: c.danger),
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
    if (!isVideo) {
      await _evictGalleryPhotoFileCache(currentFile);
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
      canPop: false,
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
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            'Video',
                            style: TextStyle(
                              color: c.skyDeep,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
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
                                    ? 'Đang đóng tem...'
                                    : 'Đang xử lý ảnh...',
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
        : 'Chưa có tọa độ';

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
        'Cao độ ${LocationService.formatAltitudeFromNum(meta!.altitude!)}',
      if (meta?.accuracy != null && meta!.accuracy! > 0)
        'Sai số ${LocationService.formatAccuracy(meta.accuracy)}',
      if (meta?.heading != null && meta!.heading! >= 0)
        'La bàn ${LocationService.formatHeading(meta.heading)}',
      if (meta != null && meta.projectName.trim().isNotEmpty)
        'Dự án: ${meta.projectName.trim()}',
      if (meta != null && meta.inspectorName.trim().isNotEmpty)
        'Người chụp: ${meta.inspectorName.trim()}',
      if (videoInfo != null && videoInfo.duration.inMilliseconds > 0)
        'Thời lượng ${_formatVideoDuration(videoInfo.duration)}',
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
                          if (timestampText != null) ...[
                            const SizedBox(height: 3),
                            Text(
                              timestampText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink2,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (hasCoords) ...[
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Clipboard.setData(
                            ClipboardData(text: formattedCoords),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Đã sao chép: $formattedCoords'),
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _infoBox(
                        c,
                        title: 'TỌA ĐỘ (${settings.coordinateFormat.tag})',
                        value: formattedCoords,
                        valueColor: hasCoords ? c.skyText : c.ink2,
                        mono: true,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _infoBox(
                        c,
                        title: 'ỐNG KÍNH',
                        value: lensSummary,
                        valueColor: c.ink,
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
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: c.bgControl,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            color: c.ink2,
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
                  Text(
                    'Ghi chú: ${meta.customNote.trim()}',
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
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

  Widget _infoBox(
    FulookColors c, {
    required String title,
    required String value,
    required Color valueColor,
    bool mono = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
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
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: valueColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFamily: mono ? 'monospace' : null,
              height: 1.25,
            ),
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
                  onSubmitted: (_) => _saveFieldNote(),
                  style: TextStyle(color: c.ink, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Nhập ghi chú...',
                    hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
                    filled: true,
                    fillColor: c.bgControl,
                    isDense: true,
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
        ),
      ),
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
        icon: Icons.description_outlined,
        label: 'Báo cáo',
        tooltip: 'Xuất PDF',
        color: c.ink,
        compact: isLandscape,
        onTap: _openSingleItemReport,
      ),
      _buildBottomAction(
        icon: Icons.info_outline_rounded,
        label: 'Thông số',
        tooltip: 'Thông số',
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
      if (!isVideo) ...[
        _buildBottomAction(
          icon: Icons.rotate_90_degrees_cw_rounded,
          label: 'Xoay 90°',
          tooltip: 'Xoay ảnh 90°',
          color: _isRotating ? c.muted : c.ink,
          compact: isLandscape,
          onTap: _rotateCurrentPhoto,
        ),
        _buildBottomAction(
          icon: Icons.flip_rounded,
          label: 'Lật ngang',
          tooltip: 'Lật ngang',
          color: _isFlipping ? c.muted : c.ink,
          compact: isLandscape,
          onTap: _flipCurrentPhoto,
        ),
        _buildBottomAction(
          icon: Icons.branding_watermark_outlined,
          label: 'Đóng tem',
          tooltip: 'Đóng tem lên ảnh',
          color: _isStamping ? c.muted : c.ink,
          compact: isLandscape,
          onTap: _retroStampCurrentPhoto,
        ),
        _buildBottomAction(
          icon: Icons.crop_rounded,
          label: 'Cắt 1:1',
          tooltip: 'Cắt khung ảnh',
          color: _isCropping ? c.muted : c.ink,
          compact: isLandscape,
          onTap: _showCropAspectSheet,
        ),
        _buildBottomAction(
          icon: Icons.deblur_rounded,
          label: 'Làm nét',
          tooltip: 'Làm nét ảnh',
          color: _isEnhancing ? c.muted : c.ink,
          compact: isLandscape,
          onTap: _enhanceCurrentPhoto,
        ),
      ],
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
            child: LayoutBuilder(
              builder: (context, constraints) {
                final canSpread =
                    constraints.maxWidth >= actions.length * minItemWidth;
                if (canSpread) {
                  return Row(
                    children: [
                      for (final action in actions) Expanded(child: action),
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
                          'Không thể hiển thị ảnh',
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
  double _playbackSpeed = 1.0;
  bool _isScrubbing = false;
  double _scrubMs = 0.0;
  bool _wasEnded = false;
  Timer? _hideControlsTimer;
  Timer? _skipFeedbackTimer;
  String? _skipFeedbackLabel;
  TapDownDetails? _videoDoubleTapDetails;
  int _loadGeneration = 0;
  DateTime? _fallbackLastModified;

  static const List<double> _speedOptions = [0.5, 1.0, 1.5, 2.0];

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
    if (oldController != null) unawaited(oldController.dispose());

    if (mounted) {
      setState(() {
        _metadata = null;
        _metadataLoaded = false;
        _fallbackLastModified = null;
        _isInitialized = false;
        _hasError = false;
        _errorMessage = '';
        _isScrubbing = false;
        _scrubMs = 0.0;
        _wasEnded = false;
        _playbackSpeed = 1.0;
        _skipFeedbackLabel = null;
      });
    }

    unawaited(_loadMetadata(gen));
    await _initPlayer(gen);
  }

  Future<void> _loadMetadata(int gen) async {
    MediaMetadata? loaded;
    DateTime? fallbackModified;
    try {
      loaded = await StorageService.instance.loadMediaMetadata(
        widget.videoFile,
      );
    } catch (_) {}

    if (loaded == null &&
        !kIsWeb &&
        !widget.videoFile.path.startsWith('web://')) {
      try {
        fallbackModified = await widget.videoFile.lastModified();
      } catch (_) {}
    }

    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _metadata = loaded;
      _fallbackLastModified = fallbackModified;
      _metadataLoaded = true;
    });
    _reportVideoInfo();
  }

  Future<void> _initPlayer(int gen) async {
    VideoPlayerController? controller;
    try {
      if (kIsWeb) {
        final path = widget.videoFile.path;
        if (path.startsWith('http://') ||
            path.startsWith('https://') ||
            path.startsWith('blob:')) {
          controller = VideoPlayerController.networkUrl(Uri.parse(path));
        } else {
          if (!mounted || gen != _loadGeneration) return;
          setState(() {
            _hasError = true;
            _errorMessage =
                'Không hỗ trợ phát video cục bộ trên trình duyệt Web.';
          });
          return;
        }
      } else {
        if (!await widget.videoFile.exists()) {
          if (!mounted || gen != _loadGeneration) return;
          setState(() {
            _hasError = true;
            _errorMessage = 'Tệp video không tồn tại.';
          });
          return;
        }
        controller = VideoPlayerController.file(widget.videoFile);
      }
      await controller.initialize();

      if (!mounted || gen != _loadGeneration) {
        await controller.dispose();
        return;
      }

      if (_isMuted) await controller.setVolume(0.0);
      if (_playbackSpeed != 1.0) {
        await controller.setPlaybackSpeed(_playbackSpeed);
      }

      if (!mounted || gen != _loadGeneration) {
        await controller.dispose();
        return;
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
        if (mounted && gen == _loadGeneration) _startHideControlsTimer();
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
        _errorMessage = value.errorDescription ?? 'Lỗi phát video.';
      });
      return;
    }

    final duration = value.duration;
    final position = value.position;
    final isEnded =
        duration.inMilliseconds > 0 &&
        position.inMilliseconds >= duration.inMilliseconds - 80 &&
        !value.isPlaying;

    if (isEnded && !_wasEnded) {
      _wasEnded = true;
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    } else if (!isEnded && _wasEnded) {
      _wasEnded = false;
    }

    if (mounted) setState(() {});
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
      if (_controller?.value.isPlaying ?? false) _setControlsVisible(false);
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
    final isEnded =
        duration.inMilliseconds > 0 &&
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
    setState(() => _isMuted = nextMuted);
    if (c.value.isPlaying) _startHideControlsTimer();
  }

  Future<void> _cyclePlaybackSpeed() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final idx = _speedOptions.indexOf(_playbackSpeed);
    final next = _speedOptions[(idx + 1) % _speedOptions.length];
    try {
      await c.setPlaybackSpeed(next);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _playbackSpeed = next);
    if (c.value.isPlaying) _startHideControlsTimer();
  }

  String _formatSpeedLabel(double speed) {
    if (speed == 0.5) return '0.5×';
    if (speed == 1.5) return '1.5×';
    if (speed == 2.0) return '2×';
    return '1×';
  }

  Future<void> _skipBy(Duration delta) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final total = c.value.duration;
    final current = c.value.position;
    final rawMs = current.inMilliseconds + delta.inMilliseconds;
    final clampedMs = total.inMilliseconds > 0
        ? rawMs.clamp(0, total.inMilliseconds)
        : math.max(0, rawMs);
    await c.seekTo(Duration(milliseconds: clampedMs));
    _wasEnded = false;
    _skipFeedbackTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _skipFeedbackLabel = delta.isNegative ? '-5s' : '+5s';
    });
    _skipFeedbackTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) setState(() => _skipFeedbackLabel = null);
    });
    if (c.value.isPlaying) _startHideControlsTimer();
  }

  Future<void> _openInSystemGallery() async {
    try {
      await Gal.open();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không thể mở trình phát khác: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    widget.pauseSignal?.removeListener(_handleExternalPause);
    _hideControlsTimer?.cancel();
    _skipFeedbackTimer?.cancel();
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
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, color: c.danger, size: 38),
                const SizedBox(height: 10),
                Text(
                  'Không thể phát video',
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
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: _loadMedia,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Thử lại'),
                      style: TextButton.styleFrom(
                        backgroundColor: c.bgControl,
                        foregroundColor: c.ink,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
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
          strokeWidth: 2.2,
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
    final isEnded =
        duration.inMilliseconds > 0 &&
        value.position.inMilliseconds >= duration.inMilliseconds - 80 &&
        !isPlaying;

    final aspectRatio = (value.aspectRatio.isFinite && value.aspectRatio > 0)
        ? value.aspectRatio
        : 16 / 9;

    final padding = MediaQuery.paddingOf(context);
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    final showCenterButton = _controlsVisible || !isPlaying;

    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          onTap: _toggleControls,
          onDoubleTapDown: (details) => _videoDoubleTapDetails = details,
          onDoubleTap: () {
            final localX = _videoDoubleTapDetails?.localPosition.dx;
            if (localX == null || constraints.maxWidth <= 0) return;
            final isLeft = localX < constraints.maxWidth * 0.5;
            _skipBy(Duration(seconds: isLeft ? -5 : 5));
          },
          behavior: HitTestBehavior.opaque,
          child: Stack(
            fit: StackFit.expand,
            children: [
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
              if (_skipFeedbackLabel != null)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _skipFeedbackLabel!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ),
                ),
              AnimatedOpacity(
                opacity: showCenterButton ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 140),
                child: IgnorePointer(
                  ignoring: !showCenterButton,
                  child: Center(
                    child: GestureDetector(
                      onTap: _togglePlayPause,
                      child: Container(
                        width: isLandscape ? 52 : 60,
                        height: isLandscape ? 52 : 60,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.68),
                        ),
                        child: Icon(
                          isEnded
                              ? Icons.replay_rounded
                              : (isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded),
                          color: Colors.white,
                          size: isLandscape ? 28 : 34,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                bottom: _controlsVisible ? widget.bottomInset : -130,
                left: padding.left + 12,
                right: padding.right + 12,
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: isLandscape ? 5 : 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(14),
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
                                      size: 21,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  onTap: () =>
                                      _skipBy(const Duration(seconds: -5)),
                                  behavior: HitTestBehavior.opaque,
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 3,
                                      vertical: 2,
                                    ),
                                    child: Icon(
                                      Icons.replay_5_rounded,
                                      color: Colors.white70,
                                      size: 19,
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () =>
                                      _skipBy(const Duration(seconds: 5)),
                                  behavior: HitTestBehavior.opaque,
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 3,
                                      vertical: 2,
                                    ),
                                    child: Icon(
                                      Icons.forward_5_rounded,
                                      color: Colors.white70,
                                      size: 19,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${_formatVideoDuration(position)} / ${_formatVideoDuration(duration)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: _cyclePlaybackSpeed,
                                  behavior: HitTestBehavior.opaque,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _playbackSpeed != 1.0
                                          ? c.skyDeep.withValues(alpha: 0.35)
                                          : Colors.white.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      _formatSpeedLabel(_playbackSpeed),
                                      style: TextStyle(
                                        color: _playbackSpeed != 1.0
                                            ? c.sky
                                            : Colors.white,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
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
                                  overlayRadius: 12.0,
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
                                    ? (val) => setState(() => _scrubMs = val)
                                    : null,
                                onChangeEnd: durationMs > 0
                                    ? (val) async {
                                        try {
                                          await controller.seekTo(
                                            Duration(milliseconds: val.round()),
                                          );
                                        } finally {
                                          if (mounted) {
                                            setState(
                                              () => _isScrubbing = false,
                                            );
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
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRecordedWatermarkOverlay() {
    if (!_metadataLoaded) return const SizedBox.shrink();

    final meta = _metadata;
    if (meta != null && meta.burnedIn) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final frameWidth = constraints.maxWidth;
        final frameHeight = constraints.maxHeight;
        final minDim = math.min(frameWidth, frameHeight);
        final scale = (minDim / 360.0).clamp(0.62, 1.05);
        final margin = (minDim * 0.04).clamp(10.0, 20.0);
        final availWidth = math.max(1.0, frameWidth - margin * 2);
        final maxContentWidth = (frameWidth * 0.84)
            .clamp(math.min(160.0, availWidth), availWidth)
            .toDouble();

        final position =
            meta?.watermarkPosition ?? WatermarkPosition.bottomLeft;
        final isRight =
            position == WatermarkPosition.topRight ||
            position == WatermarkPosition.bottomRight;
        final isTop =
            position == WatermarkPosition.topLeft ||
            position == WatermarkPosition.topRight;

        DateTime recordedDate;
        if (meta != null) {
          recordedDate = meta.timestamp;
        } else {
          recordedDate = _fallbackLastModified ?? DateTime.now();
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
          final needsGeoidOffset =
              kIsWeb ||
              (defaultTargetPlatform != TargetPlatform.iOS &&
                  defaultTargetPlatform != TargetPlatform.macOS);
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
          showAddress:
              meta?.address != null && meta!.address!.trim().isNotEmpty,
          showCustomNote:
              meta != null &&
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

        final maxSafeLift = math.max(0.0, (frameHeight / 2.0) - 160.0);
        final controlsOverlapLift = (!isTop && _controlsVisible)
            ? (widget.bottomInset + 80.0).clamp(0.0, maxSafeLift)
            : 0.0;

        return IgnorePointer(
          child: Stack(
            children: [
              Positioned(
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
