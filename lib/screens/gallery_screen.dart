import 'dart:io';
import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:fulook/services/storage_service.dart';

/// Minimalist dark photo gallery for Fulook photos saved on device.
/// Displays a grid of photos grouped by date, and supports full-screen
/// inspection with pinch-to-zoom, metadata inspection, sharing, and deletion.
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
    final photos = await _storageService.getSavedPhotos();
    if (mounted) {
      setState(() {
        _photos = photos;
        _isLoading = false;
      });
    }
  }

  /// Groups photos by day for clean sectioned grid presentation.
  Map<String, List<File>> _groupPhotosByDate(List<File> photos) {
    final Map<String, List<File>> groups = {};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    for (final photo in photos) {
      DateTime date;
      try {
        date = photo.lastModifiedSync();
      } catch (_) {
        date = now;
      }

      final photoDay = DateTime(date.year, date.month, date.day);
      String label;
      if (photoDay == today) {
        label = 'TODAY - ${DateFormat('MMM d, yyyy').format(date).toUpperCase()}';
      } else if (photoDay == yesterday) {
        label = 'YESTERDAY - ${DateFormat('MMM d, yyyy').format(date).toUpperCase()}';
      } else {
        label = DateFormat('MMMM d, yyyy').format(date).toUpperCase();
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

    // Refresh if any photo was deleted in viewer
    if (result == true || mounted) {
      _loadPhotos();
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
              'Fulook Gallery',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
            if (!_isLoading && _photos.isNotEmpty)
              Text(
                '${_photos.length} ${_photos.length == 1 ? 'photo' : 'photos'}',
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

  Widget _buildGridThumbnail(File photo, int index) {
    return GestureDetector(
      onTap: () => _openViewer(index),
      child: Hero(
        tag: 'gallery_photo_${photo.path}',
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF141416),
            borderRadius: BorderRadius.circular(4),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.file(
            photo,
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
              'No Photos Captured Yet',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Photos taken with Fulook with physical timestamp and GPS watermark stamps will appear here.',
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
                'Open Viewfinder',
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

/// Full-screen photo viewer with pinch-to-zoom (InteractiveViewer),
/// swiping between photos, metadata inspection, sharing, and deletion.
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
    if (_transformController.value != Matrix4.identity()) {
      _transformController.value = Matrix4.identity();
    } else {
      final position = _doubleTapDetails?.localPosition ?? Offset.zero;
      _transformController.value = Matrix4.identity()
        ..translateByDouble(-position.dx * 1.5, -position.dy * 1.5, 0.0, 1.0)
        ..scaleByDouble(2.5, 2.5, 2.5, 1.0);
    }
  }

  Future<void> _shareCurrentPhoto() async {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
    final currentFile = _photos[_currentIndex];
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(currentFile.path)],
          text: 'Captured with Fulook',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error sharing photo: $e'),
            backgroundColor: const Color(0xFF2C2C30),
          ),
        );
      }
    }
  }

  Future<void> _confirmDelete() async {
    HapticFeedback.heavyImpact();
    if (_photos.isEmpty) return;
    final currentFile = _photos[_currentIndex];

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Delete Photo?',
            style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
          ),
          content: const Text(
            'This photo will be permanently removed from Fulook local storage.',
            style: TextStyle(color: Color(0xFF8E8E93), fontSize: 14),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFFF453A)),
              child: const Text(
                'Delete',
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

      setState(() {
        _photos.removeAt(_currentIndex);
        if (_photos.isEmpty) {
          Navigator.of(context).pop(_hasDeletedAny);
        } else if (_currentIndex >= _photos.length) {
          _currentIndex = _photos.length - 1;
        }
      });
    }
  }

  void _showMetadataSheet() {
    HapticFeedback.lightImpact();
    if (_photos.isEmpty) return;
    final currentFile = _photos[_currentIndex];

    DateTime? fileDate;
    int fileSizeBytes = 0;
    try {
      final stat = currentFile.statSync();
      fileDate = stat.modified;
      fileSizeBytes = stat.size;
    } catch (_) {}

    final sizeStr = fileSizeBytes > 1024 * 1024
        ? '${(fileSizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB'
        : '${(fileSizeBytes / 1024).toStringAsFixed(1)} KB';

    final dateStr = fileDate != null
        ? DateFormat('EEEE, MMMM d, yyyy • HH:mm:ss').format(fileDate)
        : 'Unknown';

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
                    const Text(
                      'Photo Information',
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
                        color: const Color(0xFF0D2816),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF1F3D27)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.shield_rounded, size: 12, color: Color(0xFF00E676)),
                          SizedBox(width: 4),
                          Text(
                            'OFFLINE STAMPED',
                            style: TextStyle(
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
                  icon: Icons.calendar_today_rounded,
                  label: 'Timestamp',
                  value: dateStr,
                ),
                _buildMetadataRow(
                  icon: Icons.insert_drive_file_outlined,
                  label: 'File Name',
                  value: currentFile.path.split(Platform.pathSeparator).last,
                ),
                _buildMetadataRow(
                  icon: Icons.data_usage_rounded,
                  label: 'File Size',
                  value: sizeStr,
                ),
                _buildMetadataRow(
                  icon: Icons.location_on_outlined,
                  label: 'GPS & Metadata',
                  value: 'Embedded directly onto photo pixels at capture',
                ),
                _buildMetadataRow(
                  icon: Icons.folder_outlined,
                  label: 'Path',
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
          child: Text('No photos', style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Photo Swiper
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
                final photo = _photos[index];
                return InteractiveViewer(
                  transformationController: _transformController,
                  minScale: 1.0,
                  maxScale: 4.5,
                  child: Center(
                    child: Hero(
                      tag: 'gallery_photo_${photo.path}',
                      child: Image.file(
                        photo,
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
                        '${_currentIndex + 1} of ${_photos.length}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const Spacer(),
                      // Quick offline icon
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
                        label: 'Info',
                        onTap: _showMetadataSheet,
                      ),
                      _buildActionButton(
                        icon: Icons.ios_share_rounded,
                        label: 'Share',
                        onTap: _shareCurrentPhoto,
                      ),
                      _buildActionButton(
                        icon: Icons.delete_outline_rounded,
                        label: 'Delete',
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
