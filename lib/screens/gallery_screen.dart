import 'dart:io';
import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:fulook/services/storage_service.dart';

/// Minimalist dark media gallery for Fulook photos and videos saved on device.
/// Displays a grid of media grouped by date, and supports full-screen
/// inspection with pinch-to-zoom, metadata inspection, video preview, sharing, and deletion.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  final StorageService _storageService = StorageService.instance;
  List<File> _photos = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPhotos();
  }

  Future<void> _loadPhotos() async {
    setState(() => _isLoading = true);
    try {
      final photos = await _storageService.getSavedPhotos();
      if (mounted) {
        setState(() {
          _photos = photos;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('GalleryScreen _loadPhotos error: $e');
      if (mounted) {
        setState(() {
          _photos = [];
          _isLoading = false;
        });
      }
    }
  }

  /// Groups media files by day for clean sectioned grid presentation.
  Map<String, List<File>> _groupPhotosByDate(List<File> photos) {
    final Map<String, List<File>> groups = {};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    for (final photo in photos) {
      DateTime date;
      try {
        if (photo.existsSync()) {
          date = photo.lastModifiedSync();
        } else {
          date = now;
        }
      } catch (_) {
        date = now;
      }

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
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => FullScreenPhotoViewer(
          photos: List.from(_photos),
          initialIndex: initialIndex,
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
    final dateGroups = _groupPhotosByDate(_photos);

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
          onPressed: () {
            HapticFeedback.lightImpact();
            Navigator.of(context).pop();
          },
        ),
        title: Column(
          children: [
            const Text(
              'Bộ sưu tập Fulook',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
            if (!_isLoading && _photos.isNotEmpty)
              Text(
                _getMediaCountSubtitle(),
                style: const TextStyle(
                  color: Color(0xFF8E8E93),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            color: const Color(0xFF1F1F23),
            height: 1,
          ),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white70,
              ),
            )
          : _photos.isEmpty
              ? _buildEmptyState()
              : RefreshIndicator(
                  color: Colors.white,
                  backgroundColor: const Color(0xFF1C1C1E),
                  onRefresh: _loadPhotos,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      const SliverToBoxAdapter(child: SizedBox(height: 12)),
                      for (final entry in dateGroups.entries) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                            child: Row(
                              children: [
                                Container(
                                  width: 4,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF00E676),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  entry.key,
                                  style: const TextStyle(
                                    color: Color(0xFF8E8E93),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.1,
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
                              crossAxisSpacing: 3,
                              mainAxisSpacing: 3,
                              childAspectRatio: 1.0,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (context, index) {
                                final photo = entry.value[index];
                                final globalIndex = _photos.indexOf(photo);
                                return _buildGridThumbnail(photo, globalIndex);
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
            color: const Color(0xFF141416),
            borderRadius: BorderRadius.circular(4),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (isVideo)
                Container(
                  color: const Color(0xFF1C1C1E),
                  child: const Center(
                    child: Icon(
                      Icons.movie_creation_outlined,
                      color: Color(0xFF48484A),
                      size: 28,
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
                      color: const Color(0xFF1C1C1E),
                      child: const Icon(
                        Icons.broken_image_outlined,
                        color: Color(0xFF636366),
                        size: 24,
                      ),
                    );
                  },
                ),
              if (isVideo)
                Positioned(
                  bottom: 5,
                  right: 5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.15),
                        width: 0.5,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.play_circle_fill_rounded,
                          color: Colors.white,
                          size: 13,
                        ),
                        SizedBox(width: 3),
                        Text(
                          'VIDEO',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF161618),
                border: Border.all(color: const Color(0xFF2C2C30), width: 1.5),
              ),
              child: const Icon(
                Icons.photo_camera_outlined,
                color: Color(0xFF8E8E93),
                size: 32,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Chưa có phương tiện nào',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Các bức ảnh và video quay định vị Fulook có đóng dấu tọa độ GPS và ngày giờ sẽ xuất hiện tại đây.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF8E8E93),
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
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

/// Full-screen photo and video viewer with pinch-to-zoom (InteractiveViewer),
/// swiping between media, video playback options, metadata inspection, sharing, and deletion.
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
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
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
            backgroundColor: const Color(0xFF2C2C30),
          ),
        );
      }
    }
  }

  Future<void> _handlePlayVideo(File videoFile) async {
    HapticFeedback.mediumImpact();
    final fileName = videoFile.path.split(Platform.pathSeparator).last;
    final ext = videoFile.path.split('.').last.toUpperCase();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            decoration: const BoxDecoration(
              color: Color(0xEE161618),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              border: Border(
                top: BorderSide(color: Color(0xFF2C2C30), width: 1),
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
                      color: const Color(0xFF48484A),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text(
                      'Tùy chọn phát video',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F1F24),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF2C2C30)),
                      ),
                      child: Text(
                        ext,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 20),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFF242428),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF333338)),
                    ),
                    child: const Icon(Icons.photo_library_outlined, color: Colors.white, size: 20),
                  ),
                  title: const Text(
                    'Mở trong Thư viện hệ thống',
                    style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  subtitle: const Text(
                    'Phát video bằng trình phát đa phương tiện hệ thống',
                    style: TextStyle(color: Color(0xFF8E8E93), fontSize: 12),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    try {
                      await Gal.open();
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Không thể mở thư viện hệ thống: $e'),
                          backgroundColor: const Color(0xFF2C2C30),
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFF242428),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF333338)),
                    ),
                    child: const Icon(Icons.ios_share_rounded, color: Colors.white, size: 20),
                  ),
                  title: const Text(
                    'Mở bằng ứng dụng khác / Chia sẻ',
                    style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  subtitle: const Text(
                    'Chia sẻ tệp video hoặc mở bằng ứng dụng tương thích',
                    style: TextStyle(color: Color(0xFF8E8E93), fontSize: 12),
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    await _shareCurrentMedia();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmDelete() async {
    HapticFeedback.heavyImpact();
    if (_photos.isEmpty) return;
    final currentFile = _photos[_currentIndex];
    final isVideo = StorageService.isVideoFile(currentFile);

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            isVideo ? 'Xóa video này?' : 'Xóa ảnh này?',
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
          ),
          content: Text(
            isVideo
                ? 'Video này sẽ bị xóa vĩnh viễn khỏi bộ nhớ máy.'
                : 'Ảnh này sẽ bị xóa vĩnh viễn khỏi bộ nhớ máy.',
            style: const TextStyle(color: Color(0xFF8E8E93), fontSize: 14),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Hủy', style: TextStyle(color: Colors.white70)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFFF453A)),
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
              color: Color(0xEE161618),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              border: Border(
                top: BorderSide(color: Color(0xFF2C2C30), width: 1),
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
                      color: const Color(0xFF48484A),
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
                        color: const Color(0xFF0D2816),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF1F3D27)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isVideo ? Icons.videocam_rounded : Icons.shield_rounded,
                            size: 12,
                            color: const Color(0xFF00E676),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isVideo ? 'VIDEO ĐÃ LƯU NGOẠI TUYẾN' : 'ĐÃ ĐÓNG DẤU NGOẠI TUYẾN',
                            style: const TextStyle(
                              color: Color(0xFF00E676),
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
          Icon(icon, color: const Color(0xFF8E8E93), size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF8E8E93),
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
        backgroundColor: Colors.black,
        body: Center(
          child: Text('Không có phương tiện', style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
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
                  return Center(
                    child: Hero(
                      tag: 'gallery_photo_${mediaFile.path}',
                      child: Container(
                        width: double.infinity,
                        height: double.infinity,
                        color: Colors.black,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // Ambient preview graphic
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 80,
                                  height: 80,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0xFF161618),
                                    border: Border.all(
                                      color: const Color(0xFF2C2C30),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.videocam_rounded,
                                    color: Color(0xFF8E8E93),
                                    size: 38,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 24),
                                  child: Text(
                                    mediaFile.path.split(Platform.pathSeparator).last,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFF8E8E93),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            // Prominent video play icon button overlay
                            GestureDetector(
                              onTap: () => _handlePlayVideo(mediaFile),
                              behavior: HitTestBehavior.opaque,
                              child: Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black.withValues(alpha: 0.72),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.35),
                                    width: 1.5,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.5),
                                      blurRadius: 16,
                                      spreadRadius: 2,
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 42,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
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
                              color: Color(0xFF636366),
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

          // Top Overlay Bar (App Bar & Counter)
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
                  color: Colors.black.withValues(alpha: 0.55),
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 6,
                    bottom: 12,
                    left: 12,
                    right: 16,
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
                      // Quick offline indicator icon
                      const Icon(
                        Icons.offline_pin_outlined,
                        color: Color(0xFF00E676),
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Bottom Action Bar (Metadata, Share, Delete)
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
                  color: Colors.black.withValues(alpha: 0.55),
                  padding: EdgeInsets.only(
                    top: 14,
                    bottom: MediaQuery.of(context).padding.bottom + 14,
                    left: 24,
                    right: 24,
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
                        color: const Color(0xFFFF453A),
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
