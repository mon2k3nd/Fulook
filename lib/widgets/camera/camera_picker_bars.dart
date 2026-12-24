import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Aspect ratio quick-picker bar shown above/below the viewfinder.
class CameraRatioPickerBar extends StatelessWidget {
  final CameraAspectRatio currentRatio;
  final FulookColors colors;
  final bool overVf;
  final ValueChanged<CameraAspectRatio> onSelectRatio;

  const CameraRatioPickerBar({
    super.key,
    required this.currentRatio,
    required this.colors,
    this.overVf = false,
    required this.onSelectRatio,
  });

  @override
  Widget build(BuildContext context) {
    final bgIdle = overVf
        ? Colors.black.withValues(alpha: 0.48)
        : colors.bgControl;
    final fgIdle = overVf ? Colors.white : colors.ink;
    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < CameraAspectRatio.values.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Builder(
                builder: (_) {
                  final r = CameraAspectRatio.values[i];
                  final selected = currentRatio == r;
                  return GestureDetector(
                    onTap: () => onSelectRatio(r),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: selected ? colors.skyDeep : bgIdle,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: selected
                              ? colors.skyDeep
                              : (overVf
                                  ? Colors.white.withValues(alpha: 0.28)
                                  : colors.hairline),
                        ),
                      ),
                      child: Text(
                        r.displayName,
                        style: TextStyle(
                          color: selected ? colors.onAccent : fgIdle,
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Flash / torch / selfie fill-light quick-picker bar.
class CameraFlashPickerBar extends StatelessWidget {
  final FulookColors colors;
  final bool overVf;
  final bool isFrontCameraActive;
  final bool hasFlash;
  final bool selfieFillLight;
  final bool isVideoMode;
  final bool isVideoTorchOn;
  final FlashMode currentFlashMode;
  final ValueChanged<bool> onSelectSelfieFillLight;
  final ValueChanged<FlashMode> onSelectFlashMode;

  const CameraFlashPickerBar({
    super.key,
    required this.colors,
    this.overVf = false,
    required this.isFrontCameraActive,
    required this.hasFlash,
    required this.selfieFillLight,
    required this.isVideoMode,
    required this.isVideoTorchOn,
    required this.currentFlashMode,
    required this.onSelectSelfieFillLight,
    required this.onSelectFlashMode,
  });

  @override
  Widget build(BuildContext context) {
    final bgIdle = overVf
        ? Colors.black.withValues(alpha: 0.48)
        : colors.bgControl;
    final fgIdle = overVf ? Colors.white : colors.ink;

    Widget chip({
      required Key key,
      required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return GestureDetector(
        key: key,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? colors.skyDeep : bgIdle,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? colors.skyDeep
                  : (overVf
                      ? Colors.white.withValues(alpha: 0.28)
                      : colors.hairline),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14.5,
                color: selected ? colors.onAccent : fgIdle,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: selected ? colors.onAccent : fgIdle,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final List<Widget> chips;
    if (isFrontCameraActive && !hasFlash) {
      chips = [
        chip(
          key: const ValueKey('flash_chip_off'),
          icon: Icons.flash_off_rounded,
          label: AppStrings.t('Tắt', 'Off'),
          selected: !selfieFillLight,
          onTap: () => onSelectSelfieFillLight(false),
        ),
        chip(
          key: const ValueKey('flash_chip_selfie'),
          icon: Icons.wb_incandescent_rounded,
          label: AppStrings.t('Đèn màn hình', 'Screen light'),
          selected: selfieFillLight,
          onTap: () => onSelectSelfieFillLight(true),
        ),
      ];
    } else if (isVideoMode) {
      final torchOn = isVideoTorchOn || currentFlashMode == FlashMode.torch;
      chips = [
        chip(
          key: const ValueKey('flash_chip_off'),
          icon: Icons.flashlight_off_rounded,
          label: AppStrings.t('Tắt', 'Off'),
          selected: !torchOn,
          onTap: () => onSelectFlashMode(FlashMode.off),
        ),
        chip(
          key: const ValueKey('flash_chip_torch'),
          icon: Icons.flashlight_on_rounded,
          label: AppStrings.t('Đèn pin', 'Torch'),
          selected: torchOn,
          onTap: () => onSelectFlashMode(FlashMode.torch),
        ),
      ];
    } else {
      chips = [
        chip(
          key: const ValueKey('flash_chip_off'),
          icon: Icons.flash_off_rounded,
          label: AppStrings.t('Tắt', 'Off'),
          selected: currentFlashMode == FlashMode.off,
          onTap: () => onSelectFlashMode(FlashMode.off),
        ),
        chip(
          key: const ValueKey('flash_chip_auto'),
          icon: Icons.flash_auto_rounded,
          label: AppStrings.t('Tự động', 'Auto'),
          selected: currentFlashMode == FlashMode.auto,
          onTap: () => onSelectFlashMode(FlashMode.auto),
        ),
        chip(
          key: const ValueKey('flash_chip_always'),
          icon: Icons.flash_on_rounded,
          label: AppStrings.t('Bật', 'On'),
          selected: currentFlashMode == FlashMode.always,
          onTap: () => onSelectFlashMode(FlashMode.always),
        ),
        chip(
          key: const ValueKey('flash_chip_torch'),
          icon: Icons.flashlight_on_rounded,
          label: AppStrings.t('Đèn pin', 'Torch'),
          selected: currentFlashMode == FlashMode.torch,
          onTap: () => onSelectFlashMode(FlashMode.torch),
        ),
      ];
    }

    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Color filter swatch picker bar.
class CameraFilterPickerBar extends StatelessWidget {
  final CameraFilterPreset currentFilter;
  final FulookColors colors;
  final bool labelsOverVf;
  final bool swatchesOverVf;
  final ValueChanged<CameraFilterPreset> onSelectFilter;

  static const Duration _snapDur = Duration(milliseconds: 140);
  static const Curve _snapCurve = Curves.easeOutCubic;
  static const List<Shadow> _hudShadows = [
    Shadow(
      color: Color(0xCC000000),
      blurRadius: 6,
      offset: Offset(0, 1),
    ),
  ];

  const CameraFilterPickerBar({
    super.key,
    required this.currentFilter,
    required this.colors,
    this.labelsOverVf = true,
    this.swatchesOverVf = true,
    required this.onSelectFilter,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < CameraFilterPreset.values.length; i++) ...[
                if (i > 0) const SizedBox(width: 15),
                _buildFilterSwatchItem(
                  preset: CameraFilterPreset.values[i],
                  selected: currentFilter == CameraFilterPreset.values[i],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterSwatchItem({
    required CameraFilterPreset preset,
    required bool selected,
  }) {
    final matrix = preset.colorMatrix;
    Widget preview = const CustomPaint(
      painter: _FilterSampleThumbPainter(),
    );
    if (matrix != null) {
      preview = ColorFiltered(
        colorFilter: ColorFilter.matrix(matrix),
        child: preview,
      );
    }

    final borderColor = swatchesOverVf
        ? (selected ? Colors.white : Colors.white.withValues(alpha: 0.48))
        : (selected
            ? colors.skyDeep
            : colors.ink2.withValues(alpha: 0.30));
    final labelColor = labelsOverVf
        ? (selected ? Colors.white : Colors.white.withValues(alpha: 0.84))
        : (selected ? colors.ink : colors.ink2);

    return Semantics(
      button: true,
      selected: selected,
      label: AppStrings.t(
        'Bộ lọc ${preset.displayName}',
        'Filter ${preset.displayName}',
      ),
      child: GestureDetector(
        key: ValueKey('filter_swatch_${preset.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onSelectFilter(preset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: _snapDur,
              curve: _snapCurve,
              width: selected ? 40 : 36,
              height: selected ? 40 : 36,
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: borderColor,
                  width: selected ? 2.0 : 1.0,
                ),
                boxShadow: swatchesOverVf
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: selected ? 0.50 : 0.34,
                          ),
                          blurRadius: selected ? 8 : 5,
                          offset: const Offset(0, 1.5),
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: selected ? 0.14 : 0.08,
                          ),
                          blurRadius: selected ? 6 : 3,
                          offset: const Offset(0, 1),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox.expand(child: preview),
              ),
            ),
            const SizedBox(height: 3.5),
            Text(
              preset.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: labelColor,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                shadows: labelsOverVf ? _hudShadows : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterSampleThumbPainter extends CustomPainter {
  const _FilterSampleThumbPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF1D4ED8),
            Color(0xFF38BDF8),
            Color(0xFFFBBF24),
          ],
          stops: [0.0, 0.55, 1.0],
        ).createShader(rect),
    );

    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.28),
      size.width * 0.16,
      Paint()..color = const Color(0xFFFDE047),
    );

    final ridge = Path()
      ..moveTo(0, size.height * 0.72)
      ..lineTo(size.width * 0.34, size.height * 0.44)
      ..lineTo(size.width * 0.68, size.height * 0.62)
      ..lineTo(size.width, size.height * 0.42)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(ridge, Paint()..color = const Color(0xFF15803D));

    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.76, size.width, size.height * 0.24),
      Paint()..color = const Color(0xFFB45309),
    );
  }

  @override
  bool shouldRepaint(covariant _FilterSampleThumbPainter old) => false;
}
