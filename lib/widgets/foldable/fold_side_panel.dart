import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/foldable/external_preview_coordinator.dart';
import 'package:fulook/foldable/fold_layout_policy.dart';
import 'package:fulook/foldable/session_review_store.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/camera/camera_hud_widgets.dart';

/// Callback bundle connecting [FoldSidePanel] to live camera controls.
class FoldQuickPanelCallbacks {
  const FoldQuickPanelCallbacks({
    required this.onCycleTimer,
    required this.onCycleGrid,
    required this.onToggleGpsStamp,
    required this.onAdjustExposure,
    required this.onToggleLevel,
    required this.onCycleFlash,
    required this.onToggleDualPreview,
    required this.onToggleRearSelfie,
    required this.onCycleFilter,
    required this.onOpenStampStudio,
    required this.onSwapPanelSide,
    required this.onCollapsePanel,
  });

  final VoidCallback onCycleTimer;
  final VoidCallback onCycleGrid;
  final VoidCallback onToggleGpsStamp;
  final ValueChanged<double> onAdjustExposure;
  final VoidCallback onToggleLevel;
  final VoidCallback onCycleFlash;
  final VoidCallback onToggleDualPreview;
  final VoidCallback onToggleRearSelfie;
  final VoidCallback onCycleFilter;
  final VoidCallback onOpenStampStudio;
  final VoidCallback onSwapPanelSide;
  final VoidCallback onCollapsePanel;
}

/// Fulook Fold V2 functional side panel (`Vừa chụp` + `Chỉnh nhanh`).
///
/// Honors all 3 Fulook themes (Soft Daylight, Crisp White, Soft Dark), handles
/// large font scales cleanly, isolates zoom/pan gestures inside the review pane,
/// and never duplicates quick settings simultaneously alongside the review tab.
class FoldSidePanel extends StatefulWidget {
  const FoldSidePanel({
    super.key,
    required this.decision,
    required this.store,
    required this.externalCoordinator,
    required this.settings,
    required this.flashMode,
    required this.hasFlash,
    required this.isFrontCamera,
    required this.currentEv,
    required this.minEv,
    required this.maxEv,
    required this.isRecordingVideo,
    required this.recordingSeconds,
    required this.isVideoAudioMuted,
    required this.pendingScanPagesCount,
    required this.callbacks,
    required this.onOpenFullScreenItem,
    required this.onOpenGallery,
    required this.onShareItem,
    required this.onDeleteItem,
    required this.onPickExternalReference,
    required this.onOpenPendingScanReview,
    this.videoThumbCache = const {},
  });

  final FoldLayoutDecision decision;
  final SessionReviewStore store;
  final ExternalPreviewCoordinator externalCoordinator;
  final SettingsModel settings;
  final FlashMode flashMode;
  final bool hasFlash;
  final bool isFrontCamera;
  final double currentEv;
  final double minEv;
  final double maxEv;
  final bool isRecordingVideo;
  final int recordingSeconds;
  final bool isVideoAudioMuted;
  final int pendingScanPagesCount;
  final FoldQuickPanelCallbacks callbacks;
  final ValueChanged<SessionMediaItem> onOpenFullScreenItem;
  final VoidCallback onOpenGallery;
  final ValueChanged<SessionMediaItem> onShareItem;
  final ValueChanged<SessionMediaItem> onDeleteItem;
  final VoidCallback onPickExternalReference;
  final VoidCallback onOpenPendingScanReview;
  final Map<String, Uint8List> videoThumbCache;

  @override
  State<FoldSidePanel> createState() => _FoldSidePanelState();
}

class _FoldSidePanelState extends State<FoldSidePanel> {
  final TransformationController _zoomController = TransformationController();
  bool _isZoomedIn = false;
  bool _showEvSubSlider = false;
  String? _lastZoomItemId;

  @override
  void dispose() {
    _zoomController.dispose();
    super.dispose();
  }

  void _resetZoomIfItemChanged(String? itemId) {
    if (_lastZoomItemId != itemId) {
      _lastZoomItemId = itemId;
      _zoomController.value = Matrix4.identity();
      _isZoomedIn = false;
    }
  }

  void _toggleDoubleTapZoom() {
    HapticFeedback.selectionClick();
    if (_isZoomedIn) {
      _zoomController.value = Matrix4.identity();
      setState(() => _isZoomedIn = false);
    } else {
      _zoomController.value = Matrix4.diagonal3Values(2.2, 2.2, 1.0);
      setState(() => _isZoomedIn = true);
    }
  }

  Color _panelBg(FulookColors c) {
    if (c.isDark) return c.bgElevated;
    return Color.lerp(c.bgChrome, c.bgControl, 0.28) ?? c.bgChrome;
  }

  Color _activeSageBg(FulookColors c) {
    return c.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
  }

  Color _activeSageInk(FulookColors c) {
    return c.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fulook;
    final store = widget.store;
    final activeTab = store.activeTab;

    return Container(
      key: const ValueKey('fold_v2_side_panel'),
      decoration: BoxDecoration(
        color: _panelBg(colors),
        border: Border(
          right: widget.decision.panelSide == FoldPanelSide.left
              ? BorderSide(color: colors.hairline)
              : BorderSide.none,
          left: widget.decision.panelSide == FoldPanelSide.right
              ? BorderSide(color: colors.hairline)
              : BorderSide.none,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSegmentedTabHeader(colors, activeTab),
            const SizedBox(height: 10),
            Expanded(
              child: activeTab == FoldSidePanelTab.recent
                  ? _buildRecentReviewTab(colors)
                  : _buildQuickSettingsTab(colors),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentedTabHeader(
    FulookColors colors,
    FoldSidePanelTab activeTab,
  ) {
    Widget tabBtn({
      required Key key,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          label: label,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(minHeight: 38),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: active ? colors.bgElevated : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                boxShadow: active && !colors.isDark
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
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
                    color: active ? colors.ink : colors.ink2,
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.bgControl,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          tabBtn(
            key: const ValueKey('fold_v2_tab_recent'),
            label: AppStrings.t('Vừa chụp', 'Recent'),
            active: activeTab == FoldSidePanelTab.recent,
            onTap: () => widget.store.setActiveTab(FoldSidePanelTab.recent),
          ),
          tabBtn(
            key: const ValueKey('fold_v2_tab_quick'),
            label: AppStrings.t('Chỉnh nhanh', 'Quick'),
            active: activeTab == FoldSidePanelTab.quickSettings,
            onTap: () =>
                widget.store.setActiveTab(FoldSidePanelTab.quickSettings),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentReviewTab(FulookColors colors) {
    final store = widget.store;
    final selected = store.selectedItem;
    _resetZoomIfItemChanged(selected?.id);

    if (widget.isRecordingVideo) {
      return _buildRecordingStatusPanel(colors);
    }

    if (selected == null) {
      return _buildEmptyReviewState(colors);
    }

    final isPinned = store.pinnedId == selected.id;
    final isGhostActive = store.ghostEnabled;
    final sageBg = _activeSageBg(colors);
    final sageInk = _activeSageInk(colors);
    final maxThumbs = widget.decision.maxVisibleThumbs.clamp(3, 5);
    final thumbItems = store.items.take(math.max(maxThumbs, 12)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pendingScanPagesCount > 0) ...[
          _buildPendingScanBanner(colors),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (store.inPanelCompareActive &&
                    store.compareBeforeItem != null &&
                    store.compareAfterItem != null)
                  _buildInPanelComparisonViewer(
                    colors,
                    store.compareBeforeItem!,
                    store.compareAfterItem!,
                    store.inPanelCompareSplit,
                  )
                else
                  GestureDetector(
                    key: const ValueKey('fold_v2_review_preview'),
                    onDoubleTap: selected.isVideo ? null : _toggleDoubleTapZoom,
                    child: InteractiveViewer(
                      transformationController: _zoomController,
                      panEnabled: !selected.isVideo && _isZoomedIn,
                      scaleEnabled: !selected.isVideo,
                      minScale: 1.0,
                      maxScale: 3.5,
                      onInteractionEnd: (_) {
                        final s = _zoomController.value.getMaxScaleOnAxis();
                        final nowZoomed = s > 1.05;
                        if (nowZoomed != _isZoomedIn) {
                          setState(() => _isZoomedIn = nowZoomed);
                        }
                      },
                      child: _buildMediaVisual(colors, selected, highRes: true),
                    ),
                  ),

                // Top-left status badge (Pending / Failed / Pinned / Saved)
                Positioned(
                  top: 10,
                  left: 10,
                  child: _buildStatusPill(colors, selected, isPinned),
                ),

                // Top-right expand fullscreen button (44x44 accessible hit target)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Semantics(
                    button: true,
                    label: AppStrings.t('Xem toàn màn hình', 'Open full screen'),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const ValueKey('fold_v2_expand_fullscreen_btn'),
                        onTap: () => widget.onOpenFullScreenItem(selected),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: colors.bgElevated.withValues(alpha: 0.90),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.fullscreen_rounded,
                            size: 20,
                            color: colors.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                // Bottom-right "+N ảnh mới" pill when pinned / viewing older shot
                if (store.unseenWhilePinnedCount > 0)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: GestureDetector(
                      key: const ValueKey('fold_v2_unseen_new_pill'),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        store.jumpToNewest();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xE614533C),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          AppStrings.t(
                            '+${store.unseenWhilePinnedCount} ảnh mới',
                            '+${store.unseenWhilePinnedCount} new',
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Bottom-left compare mode badge when active
                if (store.inPanelCompareActive)
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: GestureDetector(
                      onTap: store.toggleInPanelCompare,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          AppStrings.t('Trước / Sau • Tắt', 'Before / After • Off'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),

        // Horizontal 3-5 thumbnail strip (current session items)
        SizedBox(
          height: 58,
          child: ListView.separated(
            key: const ValueKey('fold_v2_thumb_strip'),
            scrollDirection: Axis.horizontal,
            itemCount: thumbItems.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final item = thumbItems[idx];
              final isSelected = item.id == selected.id;
              final itemPinned = item.id == store.pinnedId;
              return GestureDetector(
                key: ValueKey('fold_v2_session_thumb_$idx'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  store.selectItem(item.id);
                },
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected
                          ? colors.ink
                          : (itemPinned ? sageInk : colors.hairline),
                      width: isSelected ? 2.2 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildMediaVisual(colors, item, highRes: false),
                      if (itemPinned)
                        Positioned(
                          top: 3,
                          right: 3,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: const BoxDecoration(
                              color: Color(0xE614533C),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.push_pin_rounded,
                              size: 10,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      if (item.isPending)
                        Positioned.fill(
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.28),
                            child: const Center(
                              child: SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (item.isFailed)
                        Positioned.fill(
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.45),
                            child: const Center(
                              child: Icon(
                                Icons.error_outline_rounded,
                                size: 18,
                                color: Color(0xFFFCA5A5),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),

        // Selected item's OWN location & timestamp metadata + overflow actions
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    (selected.locationTitle ?? '').trim().isNotEmpty
                        ? selected.locationTitle!.trim()
                        : AppStrings.t('Chưa có vị trí', 'No location'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    (selected.locationSubtitle ?? '').trim().isNotEmpty
                        ? selected.locationSubtitle!.trim()
                        : _formatDateSubtitle(selected.capturedAt),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.ink2,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _formatTimeHm(selected.capturedAt),
              style: TextStyle(
                color: colors.ink2,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 2),
            SizedBox(
              width: 30,
              height: 30,
              child: PopupMenuButton<String>(
                key: const ValueKey('fold_v2_review_more_menu'),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(Icons.more_vert_rounded, color: colors.ink2),
                color: colors.bgCard,
                onSelected: (value) => _handleOverflowAction(value, selected),
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  if (!selected.isVideo)
                    PopupMenuItem(
                      value: 'zoom',
                      child: Text(
                        _isZoomedIn
                            ? AppStrings.t('Thu về vừa khung', 'Fit to frame')
                            : AppStrings.t('Phóng to 1:1', 'Zoom 1:1'),
                      ),
                    ),
                  if (store.canCompareInPanel)
                    PopupMenuItem(
                      value: 'compare',
                      child: Text(
                        store.inPanelCompareActive
                            ? AppStrings.t('Tắt so sánh Trước-Sau', 'Exit Before/After')
                            : AppStrings.t('So sánh Trước-Sau', 'Compare Before/After'),
                      ),
                    ),
                  PopupMenuItem(
                    value: 'pick_ref',
                    child: Text(
                      AppStrings.t('Chọn ảnh tham chiếu...', 'Pick reference photo...'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'gallery',
                    child: Text(AppStrings.t('Mở thư viện', 'Open gallery')),
                  ),
                  if (selected.isSaved && selected.filePath != null)
                    PopupMenuItem(
                      value: 'share',
                      child: Text(AppStrings.t('Chia sẻ', 'Share')),
                    ),
                  PopupMenuItem(
                    value: 'favorite',
                    child: Text(
                      selected.isFavorite
                          ? AppStrings.t('Bỏ yêu thích', 'Remove favorite')
                          : AppStrings.t('Yêu thích', 'Favorite'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'swap_side',
                    child: Text(AppStrings.t('Đổi cạnh bảng', 'Swap panel side')),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      AppStrings.t('Xóa khỏi phiên', 'Delete'),
                      style: TextStyle(color: colors.danger),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Bottom 2-pill actions: [Ghim / Bỏ ghim] & [Căn lại]
        Row(
          children: [
            Expanded(
              child: _buildActionPill(
                key: const ValueKey('fold_v2_pin_btn'),
                colors: colors,
                icon: isPinned
                    ? Icons.push_pin_rounded
                    : Icons.push_pin_outlined,
                label: isPinned
                    ? AppStrings.t('Bỏ ghim', 'Unpin')
                    : AppStrings.t('Ghim', 'Pin'),
                active: isPinned,
                activeBg: sageBg,
                activeInk: sageInk,
                enabled: selected.canPin,
                onTap: () {
                  HapticFeedback.selectionClick();
                  store.togglePin(selected.id);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildActionPill(
                key: const ValueKey('fold_v2_ghost_btn'),
                colors: colors,
                icon: Icons.layers_outlined,
                label: AppStrings.t('Căn lại', 'Align'),
                active: isGhostActive,
                activeBg: sageBg,
                activeInk: sageInk,
                enabled: selected.canPin || store.pinnedItem != null,
                onTap: () {
                  HapticFeedback.selectionClick();
                  store.toggleGhost(selected.id);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _handleOverflowAction(String action, SessionMediaItem selected) {
    switch (action) {
      case 'zoom':
        _toggleDoubleTapZoom();
        break;
      case 'compare':
        widget.store.toggleInPanelCompare();
        break;
      case 'pick_ref':
        widget.onPickExternalReference();
        break;
      case 'gallery':
        widget.onOpenGallery();
        break;
      case 'share':
        widget.onShareItem(selected);
        break;
      case 'favorite':
        widget.store.toggleFavorite(selected.id);
        break;
      case 'swap_side':
        widget.callbacks.onSwapPanelSide();
        break;
      case 'delete':
        widget.onDeleteItem(selected);
        break;
    }
  }

  Widget _buildStatusPill(
    FulookColors colors,
    SessionMediaItem item,
    bool isPinned,
  ) {
    if (item.isFailed) {
      return GestureDetector(
        key: const ValueKey('fold_v2_retry_save_pill'),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.store.retryFailedItem(item.id);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xEB991B1B),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.refresh_rounded, size: 13, color: Colors.white),
              const SizedBox(width: 5),
              Text(
                AppStrings.t('Chưa lưu • Thử lại', 'Save failed • Retry'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (item.isPending) {
      return Container(
        key: const ValueKey('fold_v2_pending_pill'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.68),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              AppStrings.t('Đang lưu...', 'Saving...'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: ValueKey(isPinned ? 'fold_v2_pinned_pill' : 'fold_v2_saved_pill'),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: isPinned
            ? const Color(0xEB14533C)
            : Colors.black.withValues(alpha: 0.64),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        isPinned
            ? AppStrings.t('Đã ghim', 'Pinned')
            : AppStrings.t('Đã lưu', 'Saved'),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildInPanelComparisonViewer(
    FulookColors colors,
    SessionMediaItem beforeItem,
    SessionMediaItem afterItem,
    double splitFraction,
  ) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = math.max(1.0, c.maxWidth);
        return GestureDetector(
          key: const ValueKey('fold_v2_inpanel_compare_viewer'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) {
            final next = (splitFraction * w + d.delta.dx) / w;
            widget.store.setInPanelCompareSplit(next);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildMediaVisual(colors, afterItem, highRes: true),
              ClipRect(
                clipper: SplitLeftClipper(splitFraction),
                child: _buildMediaVisual(colors, beforeItem, highRes: true),
              ),
              Positioned(
                left: (w * splitFraction) - 1.0,
                top: 0,
                bottom: 0,
                width: 2.0,
                child: const ColoredBox(color: Colors.white),
              ),
              Positioned(
                left: (w * splitFraction) - 15.0,
                top: (c.maxHeight * 0.5) - 15.0,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: const Icon(
                    Icons.compare_arrows_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMediaVisual(
    FulookColors colors,
    SessionMediaItem item, {
    required bool highRes,
  }) {
    final path = item.filePath;
    if (item.isVideo) {
      final bytes = item.previewBytes ??
          (path != null ? widget.videoThumbCache[path] : null);
      return Stack(
        fit: StackFit.expand,
        children: [
          if (bytes != null)
            Image.memory(
              bytes,
              fit: BoxFit.cover,
              cacheWidth: highRes ? 900 : 180,
              gaplessPlayback: true,
            )
          else
            ColoredBox(
              color: colors.isDark
                  ? const Color(0xFF1E293B)
                  : const Color(0xFF27323F),
              child: const Center(
                child: Icon(
                  Icons.videocam_rounded,
                  color: Colors.white70,
                  size: 32,
                ),
              ),
            ),
          Center(
            child: Container(
              padding: EdgeInsets.all(highRes ? 10 : 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.52),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: highRes ? 28 : 16,
              ),
            ),
          ),
        ],
      );
    }

    if (item.previewBytes != null && item.previewBytes!.isNotEmpty) {
      return Image.memory(
        item.previewBytes!,
        fit: BoxFit.cover,
        cacheWidth: highRes ? 1080 : 200,
        gaplessPlayback: true,
      );
    }
    if (path != null && path.isNotEmpty) {
      return Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: highRes ? 1080 : 200,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildFallbackPhotoGraphic(colors),
      );
    }
    return _buildFallbackPhotoGraphic(colors);
  }

  Widget _buildFallbackPhotoGraphic(FulookColors colors) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors.isDark
              ? const [Color(0xFF1E293B), Color(0xFF0F172A)]
              : const [Color(0xFFE7DFD0), Color(0xFFD6CCBA)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.photo_camera_outlined,
          size: 32,
          color: colors.ink2.withValues(alpha: 0.7),
        ),
      ),
    );
  }

  Widget _buildEmptyReviewState(FulookColors colors) {
    return Container(
      key: const ValueKey('fold_v2_empty_recent_state'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: colors.bgControl,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              Icons.photo_camera_back_outlined,
              size: 26,
              color: colors.ink2,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            AppStrings.t('Ảnh mới sẽ hiện ở đây', 'New photos appear here'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.ink,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            AppStrings.t(
              'Chụp xong xem ngay, ghim góc mẫu hoặc phủ mờ căn lại góc.',
              'Review right after capture, pin a reference, or overlay to re-align.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.ink2,
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('fold_v2_empty_open_quick_btn'),
              onPressed: () =>
                  widget.store.setActiveTab(FoldSidePanelTab.quickSettings),
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: Text(AppStrings.t('Mở Chỉnh nhanh', 'Open Quick Settings')),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.ink,
                side: BorderSide(color: colors.hairline),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('fold_v2_empty_pick_ref_btn'),
            onPressed: widget.onPickExternalReference,
            icon: Icon(Icons.add_photo_alternate_outlined,
                size: 16, color: colors.ink2),
            label: Text(
              AppStrings.t('Chọn ảnh tham chiếu', 'Pick reference photo'),
              style: TextStyle(color: colors.ink2, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordingStatusPanel(FulookColors colors) {
    final mins = (widget.recordingSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (widget.recordingSeconds % 60).toString().padLeft(2, '0');
    return Container(
      key: const ValueKey('fold_v2_recording_panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: colors.dangerTint,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colors.danger,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'REC $mins:$secs',
                  style: TextStyle(
                    color: colors.danger,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            AppStrings.t(
              'Đang quay video • Giữ máy ổn định',
              'Recording video • Keep steady',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.ink,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.isVideoAudioMuted
                ? AppStrings.t('Micro: Đang tắt', 'Microphone: Muted')
                : AppStrings.t('Micro: Đang thu âm', 'Microphone: Recording'),
            style: TextStyle(color: colors.ink2, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingScanBanner(FulookColors colors) {
    return GestureDetector(
      onTap: widget.onOpenPendingScanReview,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: _activeSageBg(colors),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.document_scanner_outlined,
                size: 16, color: _activeSageInk(colors)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                AppStrings.t(
                  'Đang quét: ${widget.pendingScanPagesCount} trang',
                  'Scanning: ${widget.pendingScanPagesCount} pages',
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _activeSageInk(colors),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: _activeSageInk(colors)),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickSettingsTab(FulookColors colors) {
    final s = widget.settings;
    final ext = widget.externalCoordinator;
    final canDual = ext.canShowDualPreviewControl;
    final canSelfie = ext.canShowRearSelfieControl;
    final cols = widget.decision.quickPanelColumns;

    final timerLabel = s.timerSeconds > 0
        ? AppStrings.t('${s.timerSeconds} giây', '${s.timerSeconds}s')
        : AppStrings.t('Tắt', 'Off');
    final gridLabel = switch (s.gridType) {
      GridOverlayType.none => AppStrings.t('Tắt', 'Off'),
      GridOverlayType.thirds => '3 × 3',
      GridOverlayType.crosshair => AppStrings.t('Chữ thập', 'Crosshair'),
    };
    final gpsLabel = s.showWatermark
        ? AppStrings.t('Bật', 'On')
        : AppStrings.t('Tắt', 'Off');
    final evVal = widget.currentEv;
    final evLabel = evVal.abs() < 0.05
        ? '0 EV'
        : '${evVal > 0 ? '+' : ''}${evVal.toStringAsFixed(1)} EV';
    final levelLabel = s.showLevel
        ? AppStrings.t('Bật', 'On')
        : AppStrings.t('Tắt', 'Off');
    final flashLabel = !widget.hasFlash && !widget.isFrontCamera
        ? AppStrings.t('Không có', 'None')
        : switch (widget.flashMode) {
            FlashMode.off => AppStrings.t('Tắt', 'Off'),
            FlashMode.auto => AppStrings.t('Tự động', 'Auto'),
            FlashMode.always => AppStrings.t('Bật', 'On'),
            FlashMode.torch => AppStrings.t('Đèn pin', 'Torch'),
          };

    final tiles = <_QuickSettingTileSpec>[
      _QuickSettingTileSpec(
        key: const ValueKey('fold_v2_quick_timer'),
        icon: s.timerSeconds > 0 ? Icons.timer_rounded : Icons.timer_outlined,
        title: AppStrings.t('Hẹn giờ', 'Timer'),
        subtitle: timerLabel,
        active: s.timerSeconds > 0,
        onTap: widget.callbacks.onCycleTimer,
      ),
      _QuickSettingTileSpec(
        key: const ValueKey('fold_v2_quick_grid'),
        icon: s.gridType == GridOverlayType.none
            ? Icons.grid_off_rounded
            : Icons.grid_on_rounded,
        title: AppStrings.t('Lưới', 'Grid'),
        subtitle: gridLabel,
        active: s.gridType != GridOverlayType.none,
        onTap: widget.callbacks.onCycleGrid,
      ),
      _QuickSettingTileSpec(
        key: const ValueKey('fold_v2_quick_gps'),
        icon: Icons.badge_outlined,
        title: AppStrings.t('Dấu GPS', 'GPS Stamp'),
        subtitle: gpsLabel,
        active: s.showWatermark,
        onTap: widget.callbacks.onToggleGpsStamp,
      ),
      _QuickSettingTileSpec(
        key: const ValueKey('fold_v2_quick_ev'),
        icon: Icons.exposure_rounded,
        title: AppStrings.t('Độ sáng', 'Exposure'),
        subtitle: evLabel,
        active: evVal.abs() >= 0.05 || _showEvSubSlider,
        onTap: () => setState(() => _showEvSubSlider = !_showEvSubSlider),
      ),
      _QuickSettingTileSpec(
        key: const ValueKey('fold_v2_quick_level'),
        icon: Icons.straighten_rounded,
        title: AppStrings.t('Cân bằng', 'Level'),
        subtitle: levelLabel,
        active: s.showLevel,
        onTap: widget.callbacks.onToggleLevel,
      ),
      _QuickSettingTileSpec(
        key: const ValueKey('fold_v2_quick_flash'),
        icon: widget.flashMode == FlashMode.off
            ? Icons.flash_off_rounded
            : Icons.flash_on_rounded,
        title: AppStrings.t('Đèn flash', 'Flash'),
        subtitle: flashLabel,
        active: widget.flashMode != FlashMode.off,
        enabled: widget.hasFlash || widget.isFrontCamera,
        onTap: widget.callbacks.onCycleFlash,
      ),
      if (canDual)
        _QuickSettingTileSpec(
          key: const ValueKey('fold_v2_quick_dual_preview'),
          icon: Icons.devices_fold_outlined,
          title: AppStrings.t('Màn ngoài', 'Outer screen'),
          subtitle: ext.isDualPreviewActive
              ? AppStrings.t('Đang bật', 'Active')
              : AppStrings.t('Xem trước', 'Preview'),
          active: ext.isDualPreviewActive,
          onTap: widget.callbacks.onToggleDualPreview,
        )
      else
        _QuickSettingTileSpec(
          key: const ValueKey('fold_v2_quick_filter'),
          icon: Icons.auto_awesome_outlined,
          title: AppStrings.t('Bộ lọc', 'Filter'),
          subtitle: s.colorFilter.displayName,
          active: s.colorFilter != CameraFilterPreset.none,
          onTap: widget.callbacks.onCycleFilter,
        ),
      if (canSelfie)
        _QuickSettingTileSpec(
          key: const ValueKey('fold_v2_quick_rear_selfie'),
          icon: Icons.portrait_rounded,
          title: AppStrings.t('Tự chụp', 'Rear selfie'),
          subtitle: ext.isRearSelfieActive
              ? AppStrings.t('Đang bật', 'Active')
              : AppStrings.t('Camera sau', 'Rear camera'),
          active: ext.isRearSelfieActive,
          enabled: !widget.isRecordingVideo,
          onTap: widget.callbacks.onToggleRearSelfie,
        )
      else
        _QuickSettingTileSpec(
          key: const ValueKey('fold_v2_quick_stamp_studio'),
          icon: Icons.style_outlined,
          title: AppStrings.t('Mẫu dấu', 'Stamp'),
          subtitle: AppStrings.t('Tùy chỉnh', 'Customize'),
          active: false,
          onTap: widget.callbacks.onOpenStampStudio,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_showEvSubSlider) ...[
          _buildInlineEvControl(colors),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: cols == 1
              ? ListView.separated(
                  key: const ValueKey('fold_v2_quick_list'),
                  itemCount: tiles.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _buildQuickTileCard(colors, tiles[i],
                      compactRow: true),
                )
              : LayoutBuilder(
                  builder: (_, gc) {
                    final tileH =
                        ((gc.maxHeight - 24.0) / 4.0).clamp(66.0, 96.0);
                    return GridView.builder(
                      key: const ValueKey('fold_v2_quick_grid_view'),
                      itemCount: tiles.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        mainAxisExtent: tileH,
                      ),
                      itemBuilder: (_, i) => _buildQuickTileCard(
                        colors,
                        tiles[i],
                        compactRow: false,
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildActionPill(
                key: const ValueKey('fold_v2_swap_side_btn'),
                colors: colors,
                icon: Icons.swap_horiz_rounded,
                label: AppStrings.t('Đổi cạnh', 'Swap side'),
                active: false,
                activeBg: _activeSageBg(colors),
                activeInk: _activeSageInk(colors),
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.callbacks.onSwapPanelSide();
                },
              ),
            ),
            if (!widget.decision.isBookMode) ...[
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionPill(
                  key: const ValueKey('fold_v2_collapse_panel_btn'),
                  colors: colors,
                  icon: Icons.fullscreen_rounded,
                  label: AppStrings.t('Thu gọn', 'Collapse'),
                  active: false,
                  activeBg: _activeSageBg(colors),
                  activeInk: _activeSageInk(colors),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.callbacks.onCollapsePanel();
                  },
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildInlineEvControl(FulookColors colors) {
    final minV = widget.minEv < widget.maxEv ? widget.minEv : -2.0;
    final maxV = widget.maxEv > widget.minEv ? widget.maxEv : 2.0;
    final clamped = widget.currentEv.clamp(minV, maxV);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
      decoration: BoxDecoration(
        color: colors.bgElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '${AppStrings.t('Độ sáng', 'EV')}: ${clamped >= 0 ? '+' : ''}${clamped.toStringAsFixed(1)}',
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => widget.callbacks.onAdjustExposure(0.0),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    AppStrings.t('Mặc định', 'Reset'),
                    style: TextStyle(
                      color: _activeSageInk(colors),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Slider(
            value: clamped,
            min: minV,
            max: maxV,
            divisions: 16,
            onChanged: widget.callbacks.onAdjustExposure,
          ),
        ],
      ),
    );
  }

  Widget _buildQuickTileCard(
    FulookColors colors,
    _QuickSettingTileSpec spec, {
    required bool compactRow,
  }) {
    final sageBg = _activeSageBg(colors);
    final sageInk = _activeSageInk(colors);
    final bg = spec.active ? sageBg : colors.bgElevated;
    final titleColor = spec.active ? colors.ink : colors.ink;
    final subColor = spec.active ? sageInk : colors.ink2;

    return Semantics(
      button: true,
      toggled: spec.active,
      enabled: spec.enabled,
      label: '${spec.title}, ${spec.subtitle}',
      child: Opacity(
        opacity: spec.enabled ? 1.0 : 0.45,
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: spec.key,
            onTap: spec.enabled
                ? () {
                    HapticFeedback.selectionClick();
                    spec.onTap();
                  }
                : null,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: compactRow
                  ? Row(
                      children: [
                        Icon(spec.icon, size: 20, color: colors.ink),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                spec.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: titleColor,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                spec.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: subColor,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (spec.active)
                          Icon(Icons.check_rounded, size: 17, color: sageInk),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Icon(spec.icon, size: 18, color: colors.ink),
                            if (spec.active)
                              Icon(Icons.check_rounded,
                                  size: 15, color: sageInk),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              spec.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: titleColor,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              spec.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: subColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActionPill({
    required Key key,
    required FulookColors colors,
    required IconData icon,
    required String label,
    required bool active,
    required Color activeBg,
    required Color activeInk,
    required VoidCallback onTap,
    bool enabled = true,
  }) {
    return Semantics(
      button: true,
      toggled: active,
      enabled: enabled,
      label: label,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Material(
          color: active ? activeBg : colors.bgElevated,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            key: key,
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              constraints: const BoxConstraints(minHeight: 42),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: active ? activeInk : colors.ink,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? activeInk : colors.ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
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

  String _formatTimeHm(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _formatDateSubtitle(DateTime dt) {
    if (AppStrings.isVietnamese) {
      return '${dt.day} tháng ${dt.month}';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[(dt.month - 1).clamp(0, 11)]} ${dt.day}';
  }
}

class _QuickSettingTileSpec {
  const _QuickSettingTileSpec({
    required this.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    this.enabled = true,
  });

  final Key key;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;
}
