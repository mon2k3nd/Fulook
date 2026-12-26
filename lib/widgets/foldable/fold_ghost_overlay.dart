import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/foldable/session_review_store.dart';
import 'package:fulook/l10n/app_strings.dart';

/// Semi-transparent reference photo overlay for Fulook Fold V2 ("Căn lại").
///
/// Guarantees (Spec F.3):
/// - Wrapped in [IgnorePointer] so tap-to-focus & pinch-to-zoom pass straight through.
/// - Default opacity 32%, adjustable 10–60%.
/// - Never burned into the exported image file; never sent to outer dual display.
class FoldGhostImageLayer extends StatelessWidget {
  const FoldGhostImageLayer({
    super.key,
    required this.store,
    required this.suppressForCurrentMode,
  });

  final SessionReviewStore store;
  final bool suppressForCurrentMode;

  @override
  Widget build(BuildContext context) {
    if (suppressForCurrentMode || !store.shouldRenderGhostImage) {
      return const SizedBox.shrink();
    }
    final ref = store.ghostReferenceItem;
    if (ref == null) return const SizedBox.shrink();

    Widget imageWidget;
    if (ref.previewBytes != null && ref.previewBytes!.isNotEmpty) {
      imageWidget = Image.memory(
        ref.previewBytes!,
        fit: BoxFit.cover,
        cacheWidth: 1440,
        gaplessPlayback: true,
      );
    } else if (ref.filePath != null && ref.filePath!.isNotEmpty) {
      imageWidget = Image.file(
        File(ref.filePath!),
        fit: BoxFit.cover,
        cacheWidth: 1440,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else {
      return const SizedBox.shrink();
    }

    return Positioned.fill(
      child: IgnorePointer(
        child: Opacity(
          key: const ValueKey('fold_v2_ghost_image_layer'),
          opacity: store.ghostOpacity.clamp(
            SessionReviewStore.minGhostOpacity,
            SessionReviewStore.maxGhostOpacity,
          ),
          child: imageWidget,
        ),
      ),
    );
  }
}

/// Floating compact control pill on the top-left of the viewfinder when Ghost
/// re-alignment is active (`Căn lại • 32%` + expandable 10–60% opacity slider).
class FoldGhostControlPill extends StatefulWidget {
  const FoldGhostControlPill({
    super.key,
    required this.store,
  });

  final SessionReviewStore store;

  @override
  State<FoldGhostControlPill> createState() => _FoldGhostControlPillState();
}

class _FoldGhostControlPillState extends State<FoldGhostControlPill> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    if (!store.ghostEnabled) return const SizedBox.shrink();
    final pct = (store.ghostOpacity * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          key: const ValueKey('fold_v2_ghost_pill'),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _expanded = !_expanded);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xEB14533C),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppStrings.t('Căn lại • $pct%', 'Align • $pct%'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.tune_rounded,
                  size: 14,
                  color: Colors.white.withValues(alpha: 0.9),
                ),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          const SizedBox(height: 6),
          Container(
            key: const ValueKey('fold_v2_ghost_controls_card'),
            width: 242,
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            decoration: BoxDecoration(
              color: const Color(0xE8141C18),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: const Color(0xFF34D399),
                          inactiveTrackColor: Colors.white24,
                          thumbColor: Colors.white,
                          trackHeight: 3,
                        ),
                        child: Slider(
                          key: const ValueKey('fold_v2_ghost_opacity_slider'),
                          value: store.ghostOpacity,
                          min: SessionReviewStore.minGhostOpacity,
                          max: SessionReviewStore.maxGhostOpacity,
                          onChanged: store.setGhostOpacity,
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _miniGhostBtn(
                      key: const ValueKey('fold_v2_ghost_eye_btn'),
                      icon: store.ghostTemporarilyHidden
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      label: store.ghostTemporarilyHidden
                          ? AppStrings.t('Hiện', 'Show')
                          : AppStrings.t('Ẩn tạm', 'Hide'),
                      onTap: store.toggleGhostTemporaryVisibility,
                    ),
                    _miniGhostBtn(
                      key: const ValueKey('fold_v2_ghost_reset_btn'),
                      icon: Icons.restart_alt_rounded,
                      label: '32%',
                      onTap: store.resetGhostOpacity,
                    ),
                    _miniGhostBtn(
                      key: const ValueKey('fold_v2_ghost_exit_btn'),
                      icon: Icons.close_rounded,
                      label: AppStrings.t('Tắt', 'Exit'),
                      onTap: () {
                        setState(() => _expanded = false);
                        store.exitGhost();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _miniGhostBtn({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Top-left viewfinder status badge when Dual Screen Preview is active
/// (`Màn ngoài đang bật` — one tap turns off the outer preview cleanly).
class FoldDualPreviewActivePill extends StatelessWidget {
  const FoldDualPreviewActivePill({
    super.key,
    required this.onStop,
  });

  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: AppStrings.t('Tắt màn hình ngoài', 'Turn off outer preview'),
      child: GestureDetector(
        key: const ValueKey('fold_v2_dual_active_pill'),
        onTap: () {
          HapticFeedback.selectionClick();
          onStop();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xEB14533C),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            AppStrings.t('Màn ngoài đang bật', 'Outer preview active'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
