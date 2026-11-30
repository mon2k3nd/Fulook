import 'dart:async';
import 'dart:io';
import 'dart:ui';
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

/// Figma Screen 17 & 19 redesigned dark media gallery for Fulook photos and videos.
/// Features Deep Slate Navy theme (#0A0F18 / #141C28), Electric Dodger Blue (#2563EB) accents,
/// interactive filter tabs (Tất cả / Ảnh / Video), date-grouped masonry-style grid,
/// and full-screen viewer with pinch-to-zoom, video playback, metadata sheet, and sharing.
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

  final Map<String, DateTime> _photoDateCache = {};

  @override
  void initState() {
    super.initState();
    _loadPhotos();
  }

  Future<void> _loadPhotos() async {
    setState(() => _isLoading = true);
    try {
      final photos = await _storageService.getSavedPhotos();
      final cache = <String, DateTime>{};
      for (final p in photos) {
        try {
          if (p.existsSync()) {
            cache[p.path] = p.lastModifiedSync();
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _photos = photos;
          _photoDateCache.clear();
          _photoDateCache.addAll(cache);
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('GalleryScreen _loadPhotos error: $e');
      if (mounted) {
        setState(() {
          _photos = [];
          _photoDateCache.clear();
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

  void _openViewer(int initialIndex) async {
    HapticFeedback.selectionClick();
    final filtered = _filteredPhotos;
    if (filtered.isEmpty) return;
    final safeIndex = initialIndex.clamp(0, filtered.length - 1);
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => FullScreenPhotoViewer(
          photos: List.from(filtered),
          initialIndex: safeIndex,
        ),
      ),
    );

    // Refresh if any item was deleted in viewer
    if (result == true || mounted) {
      _loadPhotos();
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
    final dateGroups = _groupPhotosByDate(filtered);

    final photoCount = _photos.where((f) => !StorageService.isVideoFile(f)).length;
    final videoCount = _photos.where(StorageService.isVideoFile).length;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F18),
      appBar: AppBar(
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
            ),
            const SizedBox(width: 8),
            Column(
              children: [
                const Text(
                  'Thư viện Fulook',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
                ),
                if (!_isLoading && _photos.isNotEmpty)
                  Text(
                    _getMediaCountSubtitle(),
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            color: const Color(0xFF1E293B),
            height: 1,
          ),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF2563EB),
              ),
            )
          : Column(
              children: [
                // Filter Tabs (Figma Screen 17)
                _buildFilterTabs(photoCount, videoCount),

                // Main Content
                Expanded(
                  child: filtered.isEmpty
                      ? _buildEmptyState()
                      : RefreshIndicator(
                          color: const Color(0xFF2563EB),
                          backgroundColor: const Color(0xFF141C28),
                          onRefresh: _loadPhotos,
                          child: CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            slivers: [
                              const SliverToBoxAdapter(child: SizedBox(height: 8)),
                              for (final entry in dateGroups.entries) ...[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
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
                                        Text(
                                          entry.key,
                                          style: const TextStyle(
                                            color: Color(0xFF94A3B8),
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.8,
                                          ),
                                        ),
                                        const Spacer(),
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
                                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 5,
                                      mainAxisSpacing: 5,
                                      childAspectRatio: 1.0,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) {
                                        final file = entry.value[index];
                                        final globalIndex = filtered.indexOf(file);
                                        return _buildGridThumbnail(file, globalIndex);
                                      },
                                      childCount: entry.value.length,
                                    ),
                                  ),
                                ),
                              ],
                              const SliverToBoxAdapter(child: SizedBox(height: 32)),
                            ],
                          ),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildFilterTabs(int photoCount, int videoCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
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
            });
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(vertical: 8),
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

    return GestureDetector(
      onTap: () => _openViewer(index),
      child: Hero(
        tag: 'gallery_photo_${file.path}',
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF141C28),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF1E293B), width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (isVideo)
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFF1E293B),
                        Color(0xFF0F172A),
                      ],
                    ),
                  ),
                  child: Center(
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF2563EB).withValues(alpha: 0.25),
                        border: Border.all(
                          color: const Color(0xFF3B82F6).withValues(alpha: 0.6),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF2563EB).withValues(alpha: 0.35),
                            blurRadius: 14,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                )
              else
                Image.file(
                  file,
                  fit: BoxFit.cover,
                  cacheWidth: 350,
                  errorBuilder: (context, error, stackTrace) {
                    return Container(
                      color: const Color(0xFF141C28),
                      child: const Icon(
                        Icons.broken_image_outlined,
                        color: Color(0xFF64748B),
                        size: 24,
                      ),
                    );
                  },
                ),
              if (isVideo)
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.2),
                        width: 0.8,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.videocam_rounded,
                          color: Color(0xFF60A5FA),
                          size: 13,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'VIDEO',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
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

  Widget _buildEmptyState() {
    String emptyTitle;
    String emptyDesc;
    switch (_selectedFilter) {
      case MediaFilter.all:
        emptyTitle = 'Chưa có phương tiện nào';
        emptyDesc = 'Các bức ảnh và video quay định vị Fulook có đóng dấu tọa độ GPS và ngày giờ sẽ xuất hiện tại đây.';
        break;
      case MediaFilter.photos:
        emptyTitle = 'Chưa có ảnh nào';
        emptyDesc = 'Chưa có bức ảnh nào được chụp. Hãy dùng máy ảnh Fulook để chụp ảnh đóng dấu GPS.';
        break;
      case MediaFilter.videos:
        emptyTitle = 'Chưa có video nào';
        emptyDesc = 'Chưa có video nào được quay. Chuyển sang chế độ Video trên máy ảnh để bắt đầu ghi hình.';
        break;
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              padding: const EdgeInsets.all(16),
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
              ),
            ),
            const SizedBox(height: 20),
            Text(
              emptyTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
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
            const SizedBox(height: 24),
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
    );
  }
}

/// Figma Screen 19: Full-screen media viewer with pinch-to-zoom (InteractiveViewer),
/// swiping between media, video playback options, metadata inspection sheet, sharing, and deletion.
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

class _FullScreenPhotoViewerState extends State<FullScreenPhotoViewer>
    with SingleTickerProviderStateMixin {
  late PageController _pageController;
  late int _currentIndex;
  late List<File> _photos;
  bool _showOverlays = true;
  bool _hasDeletedAny = false;

  final TransformationController _transformController = TransformationController();
  TapDownDetails? _doubleTapDetails;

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
    _transformController.dispose();
    super.dispose();
  }

  void _toggleOverlays() {
    setState(() {
      _showOverlays = !_showOverlays;
    });
  }

  void _handleDoubleTap() {
    if (_photos.isEmpty) return;
    if (StorageService.isVideoFile(_photos[_currentIndex])) return;

    if (_transformController.value != Matrix4.identity()) {
      _transformController.value = Matrix4.identity();
    } else {
      final position = _doubleTapDetails?.localPosition ?? Offset.zero;
      _transformController.value = Matrix4.identity()
        ..translateByDouble(-position.dx * 1.5, -position.dy * 1.5, 0.0, 1.0)
        ..scaleByDouble(2.5, 2.5, 2.5, 1.0);
    }
  }

  Future<void> _shareCurrentMedia() async {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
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
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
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

    if (shouldDelete == true && mounted) {
      await StorageService.instance.deletePhoto(currentFile);
      _hasDeletedAny = true;

      if (!mounted) return;
      setState(() {
        _photos.removeAt(_currentIndex);
        if (_photos.isEmpty) {
          Navigator.of(context).pop(_hasDeletedAny);
        } else if (_currentIndex >= _photos.length) {
          _currentIndex = _photos.length - 1;
          if (_pageController.hasClients) {
            _pageController.jumpToPage(_currentIndex);
          }
        }
      });
    }
  }

  void _showMetadataSheet() {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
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

    final sizeStr = fileSizeBytes > 1024 * 1024
        ? '${(fileSizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB'
        : '${(fileSizeBytes / 1024).toStringAsFixed(1)} KB';

    final dateStr = fileDate != null
        ? DateFormat('dd/MM/yyyy • HH:mm:ss').format(fileDate)
        : 'Không xác định';

    final ext = currentFile.path.split('.').last.toUpperCase();
    final fileTypeStr = isVideo
        ? (ext == 'MOV' ? 'Video (MOV)' : 'Video (MP4)')
        : ((ext == 'JPG' || ext == 'JPEG') ? 'Ảnh (JPEG)' : 'Ảnh ($ext)');

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            decoration: const BoxDecoration(
              color: Color(0xF00F172A),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(
                top: BorderSide(color: Color(0xFF334155), width: 1),
              ),
            ),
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
                    Text(
                      isVideo ? 'Thông tin video' : 'Thông tin ảnh',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: isVideo
                            ? const Color(0xFF1E3A8A).withValues(alpha: 0.5)
                            : const Color(0xFF064E3B).withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isVideo ? const Color(0xFF2563EB) : const Color(0xFF059669),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isVideo ? Icons.videocam_rounded : Icons.shield_rounded,
                            size: 12,
                            color: isVideo ? const Color(0xFF60A5FA) : const Color(0xFF10B981),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isVideo ? 'VIDEO FULOOK' : 'ĐÃ ĐÓNG DẤU NGOẠI TUYẾN',
                            style: TextStyle(
                              color: isVideo ? const Color(0xFF60A5FA) : const Color(0xFF10B981),
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _buildMetadataRow(
                  icon: Icons.category_outlined,
                  label: 'Loại tệp',
                  value: fileTypeStr,
                ),
                _buildMetadataRow(
                  icon: Icons.calendar_today_rounded,
                  label: isVideo ? 'Thời gian quay' : 'Thời gian chụp',
                  value: dateStr,
                ),
                _buildMetadataRow(
                  icon: Icons.insert_drive_file_outlined,
                  label: 'Tên tệp',
                  value: currentFile.path.split(Platform.pathSeparator).last,
                ),
                _buildMetadataRow(
                  icon: Icons.data_usage_rounded,
                  label: 'Dung lượng',
                  value: sizeStr,
                ),
                _buildMetadataRow(
                  icon: Icons.location_on_outlined,
                  label: 'Tọa độ GPS & Siêu dữ liệu',
                  value: isVideo
                      ? 'Ghi nhận tọa độ GPS tại thời điểm quay'
                      : 'Đóng dấu trực tiếp vào điểm ảnh lúc chụp',
                ),
                _buildMetadataRow(
                  icon: Icons.folder_outlined,
                  label: 'Đường dẫn lưu trữ',
                  value: currentFile.path,
                ),
              ],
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
      padding: const EdgeInsets.symmetric(vertical: 8.0),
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
      return const Scaffold(
        backgroundColor: Color(0xFF0A0F18),
        body: Center(
          child: Text('Không có phương tiện', style: TextStyle(color: Color(0xFF94A3B8))),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F18),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Media Swiper
          GestureDetector(
            onTap: _toggleOverlays,
            onDoubleTapDown: (details) => _doubleTapDetails = details,
            onDoubleTap: _handleDoubleTap,
            child: PageView.builder(
              controller: _pageController,
              itemCount: _photos.length,
              onPageChanged: (index) {
                setState(() {
                  _currentIndex = index;
                  _transformController.value = Matrix4.identity();
                });
              },
              itemBuilder: (context, index) {
                final mediaFile = _photos[index];
                final isVideo = StorageService.isVideoFile(mediaFile);

                if (isVideo) {
                  return FulookInAppVideoPlayer(
                    key: ValueKey(mediaFile.path),
                    videoFile: mediaFile,
                  );
                }

                return InteractiveViewer(
                  transformationController: _transformController,
                  minScale: 1.0,
                  maxScale: 4.5,
                  child: Center(
                    child: Hero(
                      tag: 'gallery_photo_${mediaFile.path}',
                      child: Image.file(
                        mediaFile,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return const Center(
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: Color(0xFF64748B),
                              size: 48,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          // Top Overlay Bar (App Bar & Counter - Figma Screen 19)
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            top: _showOverlays ? 0 : -100,
            left: 0,
            right: 0,
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Container(
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 6,
                    bottom: 12,
                    left: 12,
                    right: 16,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A0F18).withValues(alpha: 0.8),
                    border: const Border(
                      bottom: BorderSide(color: Color(0xFF1E293B), width: 1),
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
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
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const Spacer(),
                      // Offline indicator badge (Figma Emerald #10B981)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF064E3B).withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF059669)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shield_rounded, size: 12, color: Color(0xFF10B981)),
                            SizedBox(width: 4),
                            Text(
                              'NGOẠI TUYẾN',
                              style: TextStyle(
                                color: Color(0xFF10B981),
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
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

          // Bottom Action Bar (Chi tiết, Chia sẻ, Xóa - Figma Screen 19)
          AnimatedPositioned(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            bottom: _showOverlays ? 0 : -120,
            left: 0,
            right: 0,
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Container(
                  padding: EdgeInsets.only(
                    top: 14,
                    bottom: MediaQuery.of(context).padding.bottom + 14,
                    left: 24,
                    right: 24,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A0F18).withValues(alpha: 0.85),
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
                        onTap: _showMetadataSheet,
                      ),
                      _buildActionButton(
                        icon: Icons.ios_share_rounded,
                        label: 'Chia sẻ',
                        onTap: _shareCurrentMedia,
                      ),
                      _buildActionButton(
                        icon: Icons.delete_outline_rounded,
                        label: 'Xóa',
                        color: const Color(0xFFEF4444),
                        onTap: _confirmDelete,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = Colors.white,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 4),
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
    );
  }
}

/// Seamless high-performance in-app video player with scrubber, audio, and embedded GPS Watermark
class FulookInAppVideoPlayer extends StatefulWidget {
  final File videoFile;
  const FulookInAppVideoPlayer({super.key, required this.videoFile});

  @override
  State<FulookInAppVideoPlayer> createState() => _FulookInAppVideoPlayerState();
}

class _FulookInAppVideoPlayerState extends State<FulookInAppVideoPlayer> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _hasError = false;
  String _errorMessage = '';
  bool _showControls = true;
  Timer? _hideControlsTimer;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      _controller = VideoPlayerController.file(widget.videoFile);
      await _controller.initialize();
      _controller.addListener(() {
        if (mounted) setState(() {});
      });
      if (mounted) {
        setState(() {
          _isInitialized = true;
        });
        _controller.play();
        _startHideControlsTimer();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = e.toString();
        });
      }
    }
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _controller.value.isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _togglePlayPause() {
    setState(() {
      if (_controller.value.isPlaying) {
        _controller.pause();
        _showControls = true;
        _hideControlsTimer?.cancel();
      } else {
        _controller.play();
        _startHideControlsTimer();
      }
    });
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: Color(0xFFEF4444), size: 48),
              const SizedBox(height: 12),
              const Text(
                'Không thể phát video này trong app',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                _errorMessage,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () => Gal.open(),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Mở trong thư viện hệ thống'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
              ),
            ],
          ),
        ),
      );
    }

    if (!_isInitialized) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF2563EB)),
        ),
      );
    }

    final isPlaying = _controller.value.isPlaying;
    final position = _controller.value.position;
    final duration = _controller.value.duration;
    final isEnded = position >= duration && duration.inMilliseconds > 0;

    return GestureDetector(
      onTap: () {
        setState(() {
          _showControls = !_showControls;
          if (_showControls && isPlaying) {
            _startHideControlsTimer();
          }
        });
      },
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Centered Video with proper aspect ratio scaling
          Center(
            child: _controller.value.aspectRatio > 0
                ? AspectRatio(
                    aspectRatio: _controller.value.aspectRatio,
                    child: VideoPlayer(_controller),
                  )
                : const SizedBox.shrink(),
          ),

          // Permanent Overlaid GPS Watermark Stamp on Video (Bottom-Left)
          _buildVideoGpsWatermarkOverlay(),

          // Centered Big Play / Pause / Replay Button
          AnimatedOpacity(
            opacity: _showControls || !isPlaying ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            child: Center(
              child: GestureDetector(
                onTap: isEnded
                    ? () {
                        _controller.seekTo(Duration.zero);
                        _controller.play();
                        _startHideControlsTimer();
                      }
                    : _togglePlayPause,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withValues(alpha: 0.55),
                    border: Border.all(color: Colors.white24, width: 1.5),
                  ),
                  child: Icon(
                    isEnded
                        ? Icons.replay_rounded
                        : (isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                    color: Colors.white,
                    size: 38,
                  ),
                ),
              ),
            ),
          ),

          // Bottom Video Scrub Controller Bar
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            bottom: _showControls ? 85 : -80,
            left: 16,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.70),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12, width: 0.8),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: isEnded
                            ? () {
                                _controller.seekTo(Duration.zero);
                                _controller.play();
                              }
                            : _togglePlayPause,
                        child: Icon(
                          isEnded
                              ? Icons.replay_rounded
                              : (isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${_formatDuration(position)} / ${_formatDuration(duration)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const Spacer(),
                      // Volume Mute/Unmute Toggle
                      GestureDetector(
                        onTap: () {
                          final currentVol = _controller.value.volume;
                          _controller.setVolume(currentVol > 0 ? 0.0 : 1.0);
                          setState(() {});
                        },
                        child: Icon(
                          _controller.value.volume > 0
                              ? Icons.volume_up_rounded
                              : Icons.volume_off_rounded,
                          color: Colors.white70,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  VideoProgressIndicator(
                    _controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    colors: const VideoProgressColors(
                      playedColor: Color(0xFF2563EB),
                      bufferedColor: Colors.white24,
                      backgroundColor: Colors.white10,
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

  Widget _buildVideoGpsWatermarkOverlay() {
    final settings = SettingsController.instance.settings;
    final isLandscape = MediaQuery.of(context).size.width > MediaQuery.of(context).size.height;
    final bottomOffset = _showControls ? (isLandscape ? 78.0 : 150.0) : (isLandscape ? 20.0 : 90.0);

    DateTime fileDate;
    try {
      fileDate = widget.videoFile.lastModifiedSync();
    } catch (_) {
      fileDate = DateTime.now();
    }
    final timeStr = DateFormat('HH:mm:ss').format(fileDate);
    final dateStr = DateFormat('dd/MM/yyyy').format(fileDate);
    final pos = LocationService.instance.currentPosition;
    final coordStr = LocationService.formatCoordinates(pos);
    final altStr = LocationService.formatAltitude(pos);
    final accStr = LocationService.formatAccuracy(pos?.accuracy);
    final headingStr = LocationService.formatHeading(pos?.heading);
    final addr = LocationService.instance.currentAddress;

    const shadows = [
      Shadow(color: Colors.black, offset: Offset(1.5, 1.5), blurRadius: 4.0),
      Shadow(color: Colors.black, offset: Offset(-1.0, -1.0), blurRadius: 3.0),
      Shadow(color: Colors.black87, offset: Offset(1.0, -1.0), blurRadius: 3.0),
      Shadow(color: Colors.black87, offset: Offset(-1.0, 1.0), blurRadius: 3.0),
    ];

    return Positioned(
      left: 16,
      bottom: bottomOffset,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/images/fulook_icon.png',
                    width: 14,
                    height: 14,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    settings.appName.trim().toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF60A5FA),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      shadows: shadows,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    timeStr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                      shadows: shadows,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    dateStr,
                    style: const TextStyle(
                      color: Color(0xFFE2E8F0),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      shadows: shadows,
                    ),
                  ),
                ],
              ),
              if (settings.showCoordinates && coordStr.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  coordStr,
                  style: const TextStyle(
                    color: Color(0xFFF8FAFC),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    shadows: shadows,
                  ),
                ),
              ],
              if ((settings.showAltitude && pos != null) || (settings.showAccuracy && accStr.isNotEmpty)) ...[
                const SizedBox(height: 2),
                Text(
                  [
                    if (settings.showAltitude && pos != null) 'Cao độ: $altStr',
                    if (settings.showAccuracy && accStr.isNotEmpty) 'Sai số: $accStr',
                  ].join(' • '),
                  style: const TextStyle(
                    color: Color(0xFFE2E8F0),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    shadows: shadows,
                  ),
                ),
              ],
              if (settings.showHeading && headingStr.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  'Hướng: $headingStr',
                  style: const TextStyle(
                    color: Color(0xFFE2E8F0),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    shadows: shadows,
                  ),
                ),
              ],
              if (settings.showAddress && addr != null && addr.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  addr,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFF1F5F9),
                    fontSize: 11,
                    shadows: shadows,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
