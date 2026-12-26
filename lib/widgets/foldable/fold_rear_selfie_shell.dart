import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Simplified outer-screen UI when Rear Camera Selfie
/// (`OPERATION_TRANSFER_ACTIVITY_TO_AREA`) is active (matching `Fold8-07` & `Ultra-07`).
///
/// Controls: Close `×`, `"Camera sau"`, Flash, clean rear camera preview
/// (mirrored preview by default), real lens zoom stops, Timer (0/3/5/10s),
/// large Shutter (Cancel during countdown), and Mirror preview toggle.
class FoldRearSelfieShell extends StatelessWidget {
  const FoldRearSelfieShell({
    super.key,
    required this.safePadding,
    required this.flashMode,
    required this.hasFlash,
    required this.timerSeconds,
    required this.countdownRemaining,
    required this.mirroredPreview,
    required this.showWatermarkNotice,
    required this.viewfinderWidget,
    required this.zoomRowWidget,
    required this.shutterButton,
    required this.onClose,
    required this.onCycleFlash,
    required this.onCycleTimer,
    required this.onCancelCountdown,
    required this.onToggleMirror,
    this.viewfinderAspectRatio = 3.0 / 4.0,
    this.isCaptureLandscape = false,
    this.aspectLabel = '3:4',
    this.onToggleCaptureOrientation,
    this.onTapFocus,
    this.onLongPressFocus,
    this.onScaleStart,
    this.onScaleUpdate,
    this.onScaleEnd,
  });

  final EdgeInsets safePadding;
  final FlashMode flashMode;
  final bool hasFlash;
  final int timerSeconds;
  final int countdownRemaining;
  final bool mirroredPreview;
  final bool showWatermarkNotice;
  final Widget viewfinderWidget;
  final Widget zoomRowWidget;
  final Widget shutterButton;
  final VoidCallback onClose;
  final VoidCallback onCycleFlash;
  final VoidCallback onCycleTimer;
  final VoidCallback onCancelCountdown;
  final VoidCallback onToggleMirror;
  final double viewfinderAspectRatio;
  final bool isCaptureLandscape;
  final String aspectLabel;
  final VoidCallback? onToggleCaptureOrientation;
  final void Function(Offset localPosition, Size vfSize)? onTapFocus;
  final void Function(Offset localPosition, Size vfSize)? onLongPressFocus;
  final GestureScaleStartCallback? onScaleStart;
  final GestureScaleUpdateCallback? onScaleUpdate;
  final GestureScaleEndCallback? onScaleEnd;

  @override
  Widget build(BuildContext context) {
    final colors = context.fulook;
    final sageBg =
        colors.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);

    return ColoredBox(
      key: const ValueKey('fold_v2_rear_selfie_shell'),
      color: colors.bgChrome,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          safePadding.left + 12,
          safePadding.top + 8,
          safePadding.right + 12,
          safePadding.bottom + 14,
        ),
        child: Column(
          children: [
            // Top bar: Close X | "Camera sau" | Flash
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  Semantics(
                    button: true,
                    label: AppStrings.t('Đóng tự chụp camera sau', 'Exit rear selfie'),
                    child: IconButton(
                      key: const ValueKey('fold_v2_rear_selfie_close_btn'),
                      onPressed: onClose,
                      icon: Icon(Icons.close_rounded, color: colors.ink, size: 24),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      AppStrings.t('Camera sau', 'Rear camera'),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: AppStrings.t('Đèn flash', 'Flash'),
                    child: IconButton(
                      key: const ValueKey('fold_v2_rear_selfie_flash_btn'),
                      onPressed: hasFlash ? onCycleFlash : null,
                      icon: Icon(
                        flashMode == FlashMode.off
                            ? Icons.flash_off_rounded
                            : Icons.flash_on_rounded,
                        color: hasFlash ? colors.ink : colors.muted,
                        size: 22,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),

            // Clear 1-tap orientation badge so user knows exact Portrait vs Landscape frame
            if (onToggleCaptureOrientation != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GestureDetector(
                  key: const ValueKey('fold_v2_rear_selfie_orient_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onToggleCaptureOrientation!();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: sageBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isCaptureLandscape
                              ? Icons.crop_landscape_rounded
                              : Icons.crop_portrait_rounded,
                          size: 15,
                          color: sageInk,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isCaptureLandscape
                              ? AppStrings.t(
                                  'Ảnh ngang · $aspectLabel',
                                  'Landscape · $aspectLabel',
                                )
                              : AppStrings.t(
                                  'Ảnh dọc · $aspectLabel',
                                  'Portrait · $aspectLabel',
                                ),
                          style: TextStyle(
                            color: sageInk,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          Icons.screen_rotation_alt_rounded,
                          size: 13,
                          color: sageInk,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Clean centered rear viewfinder locked to exact capture AspectRatio (zero stretch!)
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: viewfinderAspectRatio.clamp(0.42, 2.2),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: LayoutBuilder(
                      builder: (context, vfC) {
                        final vfSize = Size(
                          vfC.maxWidth > 1 ? vfC.maxWidth : 1,
                          vfC.maxHeight > 1 ? vfC.maxHeight : 1,
                        );
                        Offset unmirror(Offset p) => mirroredPreview
                            ? Offset(vfSize.width - p.dx, p.dy)
                            : p;
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            Transform(
                              alignment: Alignment.center,
                              transform: mirroredPreview
                                  ? Matrix4.diagonal3Values(-1.0, 1.0, 1.0)
                                  : Matrix4.identity(),
                              child: viewfinderWidget,
                            ),
                            Positioned.fill(
                              child: GestureDetector(
                                key: const ValueKey(
                                  'fold_v2_rear_selfie_gesture_layer',
                                ),
                                behavior: HitTestBehavior.translucent,
                                onTapUp: onTapFocus == null
                                    ? null
                                    : (d) => onTapFocus!(
                                          unmirror(d.localPosition),
                                          vfSize,
                                        ),
                                onLongPressStart: onLongPressFocus == null
                                    ? null
                                    : (d) => onLongPressFocus!(
                                          unmirror(d.localPosition),
                                          vfSize,
                                        ),
                                onScaleStart: onScaleStart,
                                onScaleUpdate: onScaleUpdate,
                                onScaleEnd: onScaleEnd,
                              ),
                            ),
                            if (countdownRemaining > 0)
                              Center(
                                child: Text(
                                  '$countdownRemaining',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 78,
                                    fontWeight: FontWeight.w800,
                                    shadows: [
                                      Shadow(
                                        color: Color(0xAA000000),
                                        blurRadius: 16,
                                        offset: Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Zoom stops
            SizedBox(height: 38, child: zoomRowWidget),
            const SizedBox(height: 10),

            // Bottom primary row: [Timer | Shutter (or Cancel) | Mirror toggle]
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Semantics(
                  button: true,
                  toggled: timerSeconds > 0,
                  label: AppStrings.t('Hẹn giờ', 'Timer'),
                  child: GestureDetector(
                    key: const ValueKey('fold_v2_rear_selfie_timer_btn'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onCycleTimer();
                    },
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: timerSeconds > 0 ? sageBg : colors.bgControl,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        timerSeconds > 0
                            ? Icons.timer_rounded
                            : Icons.timer_outlined,
                        size: 22,
                        color: timerSeconds > 0 ? sageInk : colors.ink,
                      ),
                    ),
                  ),
                ),
                if (countdownRemaining > 0)
                  GestureDetector(
                    key: const ValueKey('fold_v2_rear_selfie_cancel_cd_btn'),
                    onTap: onCancelCountdown,
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: colors.danger,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          AppStrings.t('Hủy', 'Stop'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  shutterButton,
                Semantics(
                  button: true,
                  toggled: mirroredPreview,
                  label: AppStrings.t('Lật gương xem trước', 'Mirror preview'),
                  child: GestureDetector(
                    key: const ValueKey('fold_v2_rear_selfie_mirror_btn'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onToggleMirror();
                    },
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: mirroredPreview ? sageBg : colors.bgControl,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.flip_rounded,
                        size: 22,
                        color: mirroredPreview ? sageInk : colors.ink,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              timerSeconds > 0
                  ? AppStrings.t('Hẹn giờ $timerSeconds giây', 'Timer ${timerSeconds}s')
                  : (showWatermarkNotice
                      ? AppStrings.t(
                          'Dấu GPS sẽ tự ghi vào ảnh lưu',
                          'GPS stamp will be saved on photo',
                        )
                      : AppStrings.t('Chạm nút chụp để tự chụp', 'Tap shutter to capture')),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: timerSeconds > 0 ? sageInk : colors.ink2,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pure, distraction-free outer presentation canvas matching
/// `RearPreviewPresentationView.kt` (`Fold8-06`, `Fold8-10`, `Ultra-06`, `Ultra-10`).
///
/// Strictly contains ZERO GPS, ZERO address, ZERO gallery, ZERO buttons.
class FoldOuterPresentationCanvas extends StatelessWidget {
  const FoldOuterPresentationCanvas({
    super.key,
    required this.previewChild,
    this.aspectRatio = 4.0 / 3.0,
    this.countdownSeconds = 0,
    this.privacyBlanked = false,
    this.headerLabel = 'FULOOK • XEM TRƯỚC',
    this.promptLabel = 'Nhìn vào ống kính',
  });

  final Widget previewChild;
  final double aspectRatio;
  final int countdownSeconds;
  final bool privacyBlanked;
  final String headerLabel;
  final String promptLabel;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey('fold_v2_outer_presentation_canvas'),
      color: const Color(0xFF111312),
      child: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
              child: Column(
                children: [
                  Text(
                    headerLabel,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xE6F4F4F5),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: aspectRatio.clamp(0.35, 2.8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              previewChild,
                              if (countdownSeconds > 0 && !privacyBlanked)
                                Center(
                                  child: Text(
                                    '$countdownSeconds',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 76,
                                      fontWeight: FontWeight.w800,
                                      shadows: [
                                        Shadow(
                                          color: Color(0x99000000),
                                          blurRadius: 14,
                                          offset: Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    promptLabel,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFD4D4D8),
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (privacyBlanked)
            const ColoredBox(
              key: ValueKey('fold_v2_outer_privacy_curtain'),
              color: Color(0xFF111312),
            ),
        ],
      ),
    );
  }
}
