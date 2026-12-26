import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/foldable/external_preview_coordinator.dart';
import 'package:fulook/foldable/fold_layout_policy.dart';
import 'package:fulook/foldable/session_review_store.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Tabletop / Desk Mode bottom-half surface below the horizontal hinge
/// (matching `Fold8-05` & `Ultra-05`).
///
/// - Left (35–42%): `Vừa chụp` header + quick pin + large recent preview
///   (compact thumbnail strip when bottom half is short) + 2–4 thumbnail strip.
/// - Right (58–65%): 4 quick toggles (`Hẹn giờ`, `Lưới`, `Dấu GPS`, `Màn ngoài`
///   or fallback `Bộ lọc`) + shutter row + mode switcher.
class FoldTabletopBottomDeck extends StatelessWidget {
  const FoldTabletopBottomDeck({
    super.key,
    required this.decision,
    required this.store,
    required this.externalCoordinator,
    required this.settings,
    required this.countdownRemaining,
    required this.onCancelCountdown,
    required this.onCycleTimer,
    required this.onCycleGrid,
    required this.onToggleGpsStamp,
    required this.onToggleDualPreview,
    required this.onCycleFilter,
    required this.onOpenFullScreenItem,
    required this.thumbButton,
    required this.shutterButton,
    required this.flipButton,
    required this.modeSwitcher,
    this.videoThumbCache = const {},
  });

  final FoldLayoutDecision decision;
  final SessionReviewStore store;
  final ExternalPreviewCoordinator externalCoordinator;
  final SettingsModel settings;
  final int countdownRemaining;
  final VoidCallback onCancelCountdown;
  final VoidCallback onCycleTimer;
  final VoidCallback onCycleGrid;
  final VoidCallback onToggleGpsStamp;
  final VoidCallback onToggleDualPreview;
  final VoidCallback onCycleFilter;
  final ValueChanged<SessionMediaItem> onOpenFullScreenItem;
  final Widget thumbButton;
  final Widget shutterButton;
  final Widget flipButton;
  final Widget modeSwitcher;
  final Map<String, Uint8List> videoThumbCache;

  @override
  Widget build(BuildContext context) {
    final colors = context.fulook;
    final bLeft = decision.bottomLeftRect;
    final bRight = decision.bottomRightRect;
    final bottomOrigin = decision.bottomHalfRect.topLeft;

    return Stack(
      key: const ValueKey('fold_v2_tabletop_bottom'),
      children: [
        // Recent preview column (35–42%)
        Positioned(
          left: bLeft.left - bottomOrigin.dx,
          top: bLeft.top - bottomOrigin.dy,
          width: bLeft.width,
          height: bLeft.height,
          child: _buildRecentZone(colors),
        ),
        // Quick toggles + shutter + modes column (58–65%)
        Positioned(
          left: bRight.left - bottomOrigin.dx,
          top: bRight.top - bottomOrigin.dy,
          width: bRight.width,
          height: bRight.height,
          child: _buildControlsZone(colors),
        ),
      ],
    );
  }

  Widget _buildRecentZone(FulookColors colors) {
    final selected = store.selectedItem;
    final isPinned = selected != null && store.pinnedId == selected.id;
    final panelBg = colors.isDark
        ? colors.bgElevated
        : (Color.lerp(colors.bgChrome, colors.bgControl, 0.28) ??
            colors.bgChrome);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);
    final thumbs = store.items.take(decision.maxVisibleThumbs.clamp(2, 4)).toList();

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: panelBg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t('Vừa chụp', 'Recent'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (selected != null && selected.canPin)
                Semantics(
                  button: true,
                  toggled: isPinned,
                  label: isPinned
                      ? AppStrings.t('Bỏ ghim', 'Unpin')
                      : AppStrings.t('Ghim ảnh', 'Pin photo'),
                  child: GestureDetector(
                    key: const ValueKey('fold_v2_tabletop_pin_btn'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      store.togglePin(selected.id);
                    },
                    child: SizedBox(
                      width: 34,
                      height: 34,
                      child: Icon(
                        isPinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 18,
                        color: isPinned ? sageInk : colors.ink2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (selected == null)
            Expanded(
              child: Center(
                child: Text(
                  AppStrings.t('Ảnh mới sẽ hiện ở đây', 'New photos appear here'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.ink2, fontSize: 12),
                ),
              ),
            )
          else ...[
            if (!decision.useCompactStrip) ...[
              Expanded(
                child: GestureDetector(
                  onTap: () => onOpenFullScreenItem(selected),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: _renderThumb(colors, selected, highRes: true),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              height: decision.useCompactStrip ? 64 : 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: thumbs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final item = thumbs[idx];
                  final active = item.id == selected.id;
                  return GestureDetector(
                    onTap: () => store.selectItem(item.id),
                    child: Container(
                      width: decision.useCompactStrip ? 64 : 46,
                      height: decision.useCompactStrip ? 64 : 46,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: active ? colors.ink : colors.hairline,
                          width: active ? 2 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _renderThumb(colors, item, highRes: false),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildControlsZone(FulookColors colors) {
    final s = settings;
    final ext = externalCoordinator;
    final canDual = ext.canShowDualPreviewControl;
    final sageBg =
        colors.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);

    Widget quickBtn({
      required Key key,
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: Semantics(
          button: true,
          toggled: active,
          label: label,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: active ? sageBg : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: active ? sageInk : colors.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? sageInk : colors.ink,
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              quickBtn(
                key: const ValueKey('fold_v2_desk_timer'),
                icon: s.timerSeconds > 0
                    ? Icons.timer_rounded
                    : Icons.timer_outlined,
                label: s.timerSeconds > 0
                    ? '${s.timerSeconds}s'
                    : AppStrings.t('Hẹn giờ', 'Timer'),
                active: s.timerSeconds > 0,
                onTap: onCycleTimer,
              ),
              quickBtn(
                key: const ValueKey('fold_v2_desk_grid'),
                icon: s.gridType == GridOverlayType.none
                    ? Icons.grid_off_rounded
                    : Icons.grid_on_rounded,
                label: AppStrings.t('Lưới', 'Grid'),
                active: s.gridType != GridOverlayType.none,
                onTap: onCycleGrid,
              ),
              quickBtn(
                key: const ValueKey('fold_v2_desk_gps'),
                icon: Icons.badge_outlined,
                label: AppStrings.t('Dấu GPS', 'GPS Stamp'),
                active: s.showWatermark,
                onTap: onToggleGpsStamp,
              ),
              if (canDual)
                quickBtn(
                  key: const ValueKey('fold_v2_desk_dual'),
                  icon: Icons.devices_fold_outlined,
                  label: AppStrings.t('Màn ngoài', 'Outer'),
                  active: ext.isDualPreviewActive,
                  onTap: onToggleDualPreview,
                )
              else
                quickBtn(
                  key: const ValueKey('fold_v2_desk_filter'),
                  icon: Icons.auto_awesome_outlined,
                  label: AppStrings.t('Bộ lọc', 'Filter'),
                  active: s.colorFilter != CameraFilterPreset.none,
                  onTap: onCycleFilter,
                ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              thumbButton,
              if (countdownRemaining > 0)
                GestureDetector(
                  key: const ValueKey('fold_v2_desk_cancel_countdown'),
                  onTap: onCancelCountdown,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: colors.danger,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(
                        AppStrings.t('Hủy', 'Stop'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                )
              else
                shutterButton,
              flipButton,
            ],
          ),
          modeSwitcher,
        ],
      ),
    );
  }

  Widget _renderThumb(
    FulookColors colors,
    SessionMediaItem item, {
    required bool highRes,
  }) {
    if (item.previewBytes != null && item.previewBytes!.isNotEmpty) {
      return Image.memory(
        item.previewBytes!,
        fit: BoxFit.cover,
        cacheWidth: highRes ? 720 : 180,
        gaplessPlayback: true,
      );
    }
    final path = item.filePath;
    if (item.isVideo && path != null && videoThumbCache.containsKey(path)) {
      return Image.memory(
        videoThumbCache[path]!,
        fit: BoxFit.cover,
        cacheWidth: highRes ? 720 : 180,
        gaplessPlayback: true,
      );
    }
    if (path != null && path.isNotEmpty && !item.isVideo) {
      return Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: highRes ? 720 : 180,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(color: colors.bgControl),
      );
    }
    return ColoredBox(
      color: colors.bgControl,
      child: Center(
        child: Icon(Icons.photo_outlined, color: colors.ink2, size: 22),
      ),
    );
  }
}
