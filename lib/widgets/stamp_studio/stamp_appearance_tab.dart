import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/stamp_studio/stamp_studio_shared.dart';

class StampAppearanceTab extends StatelessWidget {
  final FulookColors c;
  final SettingsModel settings;
  final SettingsController controller;
  final bool isPickingLogo;
  final Uint8List? Function(String base64) decodedCustomLogo;
  final VoidCallback onPickCustomLogo;

  const StampAppearanceTab({
    super.key,
    required this.c,
    required this.settings,
    required this.controller,
    required this.isPickingLogo,
    required this.decodedCustomLogo,
    required this.onPickCustomLogo,
  });

  @override
  Widget build(BuildContext context) {
    final fontPct = settings.fontScalePercent.round().clamp(60, 180);
    final fontSizeLabel = fontPct < 90
        ? AppStrings.t('Nhỏ ($fontPct%)', 'Small ($fontPct%)')
        : (fontPct <= 115
            ? AppStrings.t('Chuẩn ($fontPct%)', 'Normal ($fontPct%)')
            : (fontPct < 150 ? AppStrings.t('Lớn ($fontPct%)', 'Large ($fontPct%)') : AppStrings.t('Rất lớn ($fontPct%)', 'Extra large ($fontPct%)')));

    final glassPct = (settings.stampBgOpacity * 100).round().clamp(0, 65);
    final glassLabel = glassPct == 0 ? AppStrings.t('0% (Không nền)', '0% (No backdrop)') : '$glassPct%';
    final logoPct = settings.logoSizePercent.round().clamp(40, 300);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        StampCardContainer(
          c: c,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t('Vị trí tem (4 góc)', 'Stamp position (4 corners)'),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (settings.watermarkPosition !=
                        WatermarkPosition.bottomLeft)
                      StampResetPill(
                        c: c,
                        key: const ValueKey('studio_reset_position_btn'),
                        label: AppStrings.t('Đặt lại', 'Reset'),
                        onTap: () => controller.updateSettings(
                          watermarkPosition: WatermarkPosition.bottomLeft,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildCornerPill(
                        label: AppStrings.t('Trái dưới', 'Bottom left'),
                        position: WatermarkPosition.bottomLeft,
                        active: settings.watermarkPosition ==
                            WatermarkPosition.bottomLeft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildCornerPill(
                        label: AppStrings.t('Phải dưới', 'Bottom right'),
                        position: WatermarkPosition.bottomRight,
                        active: settings.watermarkPosition ==
                            WatermarkPosition.bottomRight,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _buildCornerPill(
                        label: AppStrings.t('Trái trên', 'Top left'),
                        position: WatermarkPosition.topLeft,
                        active: settings.watermarkPosition ==
                            WatermarkPosition.topLeft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildCornerPill(
                        label: AppStrings.t('Phải trên', 'Top right'),
                        position: WatermarkPosition.topRight,
                        active: settings.watermarkPosition ==
                            WatermarkPosition.topRight,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        stampInsetDivider(c),
        StampCardContainer(
          c: c,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                AppStrings.t('Tỉ lệ cả cụm tem', 'Overall stamp scale'),
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if ((settings.fontScalePercent - 100.0).abs() >
                                  0.5)
                                StampResetPill(
                                  c: c,
                                  key: const ValueKey(
                                    'studio_reset_font_scale_btn',
                                  ),
                                  label: AppStrings.t('Đặt lại', 'Reset'),
                                  onTap: () => controller.updateSettings(
                                    fontScalePercent: 100.0,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          fontSizeLabel,
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: stampSliderTheme(c),
                      child: Slider(
                        min: 60,
                        max: 180,
                        divisions: 24,
                        value: settings.fontScalePercent.clamp(60.0, 180.0),
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          controller.updateSettings(fontScalePercent: v);
                        },
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final preset in const [75, 100, 130, 160])
                          _buildScalePresetPill(
                            percent: preset,
                            active: (fontPct - preset).abs() <= 2,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              stampInsetDivider(c),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                AppStrings.t('Nền kính', 'Frosted backdrop'),
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (settings.stampBgOpacity > 0.005)
                                StampResetPill(
                                  c: c,
                                  key: const ValueKey(
                                    'studio_reset_bg_opacity_btn',
                                  ),
                                  label: AppStrings.t('Đặt lại', 'Reset'),
                                  onTap: () => controller.updateSettings(
                                    stampBgOpacity: 0.0,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          glassLabel,
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    SliderTheme(
                      data: stampSliderTheme(c),
                      child: Slider(
                        min: 0,
                        max: 65,
                        divisions: 13,
                        value: glassPct.toDouble(),
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          controller.updateSettings(
                            stampBgOpacity: v / 100.0,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        stampInsetDivider(c),
        StampCardContainer(
          c: c,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
            child: _buildLogoSection(logoPct),
          ),
        ),
        stampInsetDivider(c),
        StampCardContainer(
          c: c,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t('Màu thanh nhấn', 'Accent color'),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (settings.accentBarColorValue != 0xFFFFFFFF)
                      StampResetPill(
                        c: c,
                        key: const ValueKey('studio_reset_accent_btn'),
                        label: AppStrings.t('Đặt lại', 'Reset'),
                        onTap: () => controller.updateSettings(
                          accentBarColorValue: 0xFFFFFFFF,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 10,
                  children: kAccentSwatches.map((hex) {
                    final selected = settings.accentBarColorValue == hex;
                    final swatchColor = Color(hex);
                    final isWhite = hex == 0xFFFFFFFF;
                    return StampTactilePressScale(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        controller.updateSettings(accentBarColorValue: hex);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        width: 44,
                        height: 44,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? c.skyDeep : Colors.transparent,
                            width: 2.0,
                          ),
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: swatchColor,
                            border: isWhite
                                ? Border.all(color: c.hairline, width: 1.2)
                                : null,
                          ),
                          child: selected
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 15,
                                  color: isWhite
                                      ? const Color(0xFF0F172A)
                                      : Colors.white,
                                )
                              : null,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
        stampInsetDivider(c),
        StampCardContainer(
          c: c,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t('Đổ bóng chữ', 'Text shadow'),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (settings.shadowStyle != WatermarkShadowStyle.soft)
                      StampResetPill(
                        c: c,
                        key: const ValueKey('studio_reset_shadow_btn'),
                        label: AppStrings.t('Đặt lại', 'Reset'),
                        onTap: () => controller.updateSettings(
                          shadowStyle: WatermarkShadowStyle.soft,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: c.bgControl,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildShadowOption(
                          label: AppStrings.t('Mềm', 'Soft'),
                          selected: settings.shadowStyle ==
                              WatermarkShadowStyle.soft,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            controller.updateSettings(
                              shadowStyle: WatermarkShadowStyle.soft,
                            );
                          },
                        ),
                      ),
                      Expanded(
                        child: _buildShadowOption(
                          label: AppStrings.t('Nét rõ', 'Crisp'),
                          selected: settings.shadowStyle ==
                              WatermarkShadowStyle.crisp,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            controller.updateSettings(
                              shadowStyle: WatermarkShadowStyle.crisp,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLogoSection(int logoPct) {
    final Uint8List? customBytes = decodedCustomLogo(settings.customLogoBase64);
    final double clampedLogo = settings.logoSizePercent.clamp(40.0, 300.0);

    Widget stepBtn(IconData icon, bool enabled, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: c.bgControl,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: enabled ? c.ink : c.muted),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Logo',
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if ((settings.logoSizePercent - 100.0).abs() > 0.5)
                    StampResetPill(
                      c: c,
                      key: const ValueKey('studio_reset_logo_size_btn'),
                      label: AppStrings.t('Đặt lại cỡ', 'Reset size'),
                      onTap: () =>
                          controller.updateSettings(logoSizePercent: 100.0),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              AppStrings.t('Cỡ $logoPct%', 'Size $logoPct%'),
              style: TextStyle(
                color: c.skyText,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            RepaintBoundary(
              child: Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: c.bgControl,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: c.hairline, width: 1.0),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: customBytes != null
                      ? Image.memory(
                          customBytes,
                          fit: BoxFit.contain,
                          cacheWidth: 160,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Image.asset(
                            'assets/images/fulook_icon.png',
                            fit: BoxFit.contain,
                            cacheWidth: 160,
                            gaplessPlayback: true,
                          ),
                        )
                      : Image.asset(
                          'assets/images/fulook_icon.png',
                          fit: BoxFit.contain,
                          cacheWidth: 160,
                          gaplessPlayback: true,
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ListenableBuilder(
                    listenable: ProService.instance,
                    builder: (context, _) {
                      final showProBadge = !ProService.instance.isPro;
                      return StampTactilePressScale(
                        key: const ValueKey('studio_pick_logo_btn'),
                        onTap: onPickCustomLogo,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 40),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyDeep,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  isPickingLogo
                                      ? AppStrings.t('Đang xử lý...', 'Processing...')
                                      : AppStrings.t('Đổi ảnh logo', 'Change logo image'),
                                  style: TextStyle(
                                    color: c.onAccent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (showProBadge) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.onAccent,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      'PRO',
                                      style: TextStyle(
                                        color: c.skyDeep,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  if (settings.customLogoBase64.trim().isNotEmpty)
                    StampResetPill(
                      c: c,
                      key: const ValueKey('studio_reset_logo_btn'),
                      label: AppStrings.t('Đặt lại logo', 'Reset logo'),
                      onTap: () =>
                          controller.updateSettings(customLogoBase64: ''),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            stepBtn(
              Icons.remove_rounded,
              clampedLogo > 40.0,
              () {
                HapticFeedback.selectionClick();
                controller.updateSettings(
                  logoSizePercent: (clampedLogo - 10.0).clamp(40.0, 300.0),
                );
              },
            ),
            Expanded(
              child: SliderTheme(
                data: stampSliderTheme(c),
                child: Slider(
                  key: const ValueKey('studio_logo_size_slider'),
                  min: 40,
                  max: 300,
                  divisions: 26,
                  value: clampedLogo,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    controller.updateSettings(
                      logoSizePercent: v.roundToDouble(),
                    );
                  },
                ),
              ),
            ),
            stepBtn(
              Icons.add_rounded,
              clampedLogo < 300.0,
              () {
                HapticFeedback.selectionClick();
                controller.updateSettings(
                  logoSizePercent: (clampedLogo + 10.0).clamp(40.0, 300.0),
                );
              },
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final pct in const [60, 100, 160, 240])
              StampTactilePressScale(
                onTap: () {
                  HapticFeedback.selectionClick();
                  controller.updateSettings(logoSizePercent: pct.toDouble());
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: (logoPct - pct).abs() <= 3 ? c.skyDeep : c.bgControl,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$pct%',
                    style: TextStyle(
                      color: (logoPct - pct).abs() <= 3 ? c.onAccent : c.ink,
                      fontSize: 12,
                      fontWeight: (logoPct - pct).abs() <= 3
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCornerPill({
    required String label,
    required WatermarkPosition position,
    required bool active,
  }) {
    return StampTactilePressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        controller.updateSettings(watermarkPosition: position);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: active ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _CornerIndicatorGlyph(
              position: position,
              color: active ? c.onAccent : c.ink2,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? c.onAccent : c.ink,
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalePresetPill({
    required int percent,
    required bool active,
  }) {
    return StampTactilePressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        controller.updateSettings(fontScalePercent: percent.toDouble());
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
        decoration: BoxDecoration(
          color: active ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '$percent%',
          style: TextStyle(
            color: active ? c.onAccent : c.ink,
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildShadowOption({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? c.bgCard : Colors.transparent,
          borderRadius: BorderRadius.circular(8.5),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: selected ? c.ink : c.ink2,
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _CornerIndicatorGlyph extends StatelessWidget {
  final WatermarkPosition position;
  final Color color;

  const _CornerIndicatorGlyph({required this.position, required this.color});

  @override
  Widget build(BuildContext context) {
    final Alignment dotAlign;
    switch (position) {
      case WatermarkPosition.topLeft:
        dotAlign = Alignment.topLeft;
        break;
      case WatermarkPosition.topRight:
        dotAlign = Alignment.topRight;
        break;
      case WatermarkPosition.bottomLeft:
        dotAlign = Alignment.bottomLeft;
        break;
      case WatermarkPosition.bottomRight:
        dotAlign = Alignment.bottomRight;
        break;
    }

    return Container(
      width: 15,
      height: 12,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: color.withValues(alpha: 0.7), width: 1.2),
      ),
      child: Align(
        alignment: dotAlign,
        child: Container(
          width: 4.5,
          height: 3.5,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ),
    );
  }
}
