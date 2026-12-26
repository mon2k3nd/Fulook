import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/foldable/session_review_store.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/widgets/gallery/gallery_video_player.dart';

/// Ultra-fast direct full-screen lightbox for a single [SessionMediaItem]
/// launched from the Fold V2 `Vừa chụp` side panel.
///
/// Guarantees 1-tap immediate return to the live camera while offering zoom,
/// video playback, Pin/Unpin, Re-align (`Căn lại`), Share, and full Gallery jump.
class FoldFullScreenMediaViewer extends StatefulWidget {
  const FoldFullScreenMediaViewer({
    super.key,
    required this.item,
    required this.store,
    required this.onShare,
    required this.onOpenGallery,
  });

  final SessionMediaItem item;
  final SessionReviewStore store;
  final VoidCallback onShare;
  final VoidCallback onOpenGallery;

  @override
  State<FoldFullScreenMediaViewer> createState() =>
      _FoldFullScreenMediaViewerState();
}

class _FoldFullScreenMediaViewerState extends State<FoldFullScreenMediaViewer> {
  final TransformationController _zoomCtrl = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _zoomCtrl.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    HapticFeedback.selectionClick();
    if (_zoomed) {
      _zoomCtrl.value = Matrix4.identity();
      setState(() => _zoomed = false);
    } else {
      _zoomCtrl.value = Matrix4.diagonal3Values(2.4, 2.4, 1.0);
      setState(() => _zoomed = true);
    }
  }

  String _formatTime(DateTime dt) =>
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final item = widget.store.itemById(widget.item.id) ?? widget.item;
        final isPinned = widget.store.pinnedId == item.id;
        final hasPath = item.filePath != null && item.filePath!.isNotEmpty;

        return Scaffold(
          key: const ValueKey('fold_v2_fullscreen_viewer'),
          backgroundColor: const Color(0xFF0A0D12),
          body: SafeArea(
            child: Column(
              children: [
                // Top bar: immediate 1-tap return to camera + item metadata + gallery
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('fold_v2_fullscreen_close_btn'),
                        tooltip: AppStrings.t('Quay lại camera', 'Back to camera'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              (item.locationTitle ?? '').trim().isNotEmpty
                                  ? item.locationTitle!.trim()
                                  : AppStrings.t('Ảnh vừa chụp', 'Recent capture'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${_formatTime(item.capturedAt)}${(item.locationSubtitle ?? '').trim().isNotEmpty ? ' • ${item.locationSubtitle!.trim()}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        key: const ValueKey('fold_v2_fullscreen_gallery_btn'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onOpenGallery();
                        },
                        icon: const Icon(
                          Icons.photo_library_outlined,
                          size: 18,
                          color: Colors.white,
                        ),
                        label: Text(
                          AppStrings.t('Thư viện', 'Gallery'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Main full-screen media stage
                Expanded(
                  child: item.isVideo && hasPath
                      ? FulookInAppVideoPlayer(
                          videoFile: File(item.filePath!),
                          isActive: true,
                        )
                      : GestureDetector(
                          onDoubleTap: _toggleZoom,
                          child: InteractiveViewer(
                            transformationController: _zoomCtrl,
                            minScale: 1.0,
                            maxScale: 4.0,
                            onInteractionEnd: (_) {
                              final next =
                                  _zoomCtrl.value.getMaxScaleOnAxis() > 1.05;
                              if (next != _zoomed) {
                                setState(() => _zoomed = next);
                              }
                            },
                            child: Center(
                              child: item.previewBytes != null &&
                                      item.previewBytes!.isNotEmpty
                                  ? Image.memory(
                                      item.previewBytes!,
                                      fit: BoxFit.contain,
                                    )
                                  : (hasPath
                                      ? Image.file(
                                          File(item.filePath!),
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, _, _) => const Icon(
                                            Icons.broken_image_outlined,
                                            color: Colors.white54,
                                            size: 48,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.photo_outlined,
                                          color: Colors.white54,
                                          size: 48,
                                        )),
                            ),
                          ),
                        ),
                ),

                // Bottom quick actions: Pin / Align / Share
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      if (item.canPin)
                        _actionButton(
                          key: const ValueKey('fold_v2_fullscreen_pin_btn'),
                          icon: isPinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          label: isPinned
                              ? AppStrings.t('Bỏ ghim', 'Unpin')
                              : AppStrings.t('Ghim', 'Pin'),
                          active: isPinned,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            widget.store.togglePin(item.id);
                          },
                        ),
                      if (item.canPin)
                        _actionButton(
                          key: const ValueKey('fold_v2_fullscreen_align_btn'),
                          icon: Icons.layers_outlined,
                          label: AppStrings.t('Căn lại', 'Align'),
                          active: widget.store.ghostEnabled && isPinned,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            if (!widget.store.ghostEnabled || !isPinned) {
                              widget.store.toggleGhost(item.id);
                            }
                            Navigator.of(context).pop();
                          },
                        ),
                      if (item.isSaved && hasPath)
                        _actionButton(
                          key: const ValueKey('fold_v2_fullscreen_share_btn'),
                          icon: Icons.share_outlined,
                          label: AppStrings.t('Chia sẻ', 'Share'),
                          active: false,
                          onTap: widget.onShare,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _actionButton({
    required Key key,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFF14533C)
              : Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
