import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/stamp_studio/custom_map_pin_picker_sheet.dart';
import 'package:fulook/widgets/stamp_studio/stamp_studio_shared.dart';

class StampStyleTab extends StatelessWidget {
  final FulookColors c;
  final SettingsModel settings;
  final SettingsController controller;
  final VoidCallback onSaveCustomPreset;
  final ValueChanged<CustomStampPreset> onApplyCustomPreset;
  final ValueChanged<CustomStampPreset> onDeleteCustomPreset;

  const StampStyleTab({
    super.key,
    required this.c,
    required this.settings,
    required this.controller,
    required this.onSaveCustomPreset,
    required this.onApplyCustomPreset,
    required this.onDeleteCustomPreset,
  });

  @override
  Widget build(BuildContext context) {
    final presets = controller.customPresets;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (settings.watermarkStyle != 0 ||
            settings.hasMiniMapEnabled ||
            settings.hasCustomMapPin ||
            (settings.miniMapSizePercent - 100.0).abs() > 0.5 ||
            (settings.miniMapOpacity - 0.62).abs() > 0.01 ||
            settings.miniMapShape != MiniMapShape.mistyCorner ||
            settings.effectiveMiniMapPosition !=
                settings.watermarkPosition.oppositeHorizontal) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t('KIỂU HIỂN THỊ TEM', 'STAMP LAYOUT'),
                    style: TextStyle(
                      color: c.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                    ),
                  ),
                ),
                StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_style_btn'),
                  label: AppStrings.t('Đặt lại mặc định', 'Reset default'),
                  onTap: () => controller.updateSettings(
                    watermarkStyle: 0,
                    showMiniMap: false,
                    clearCustomMapPin: true,
                    miniMapSizePercent: 100.0,
                    miniMapOpacity: 0.62,
                    miniMapShape: MiniMapShape.mistyCorner,
                    miniMapPosition:
                        settings.watermarkPosition.oppositeHorizontal,
                  ),
                ),
              ],
            ),
          ),
        ],
        for (int i = 0; i < 4 && i < kStampStyles.length; i++) ...[
          _buildStyleCard(
            context,
            kStampStyles[i],
            (settings.watermarkStyle == 4 ? 0 : settings.watermarkStyle) == i,
          ),
          if (i < 3)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: stampInsetDivider(c, indent: 58),
            ),
        ],
        const SizedBox(height: 14),
        _buildMiniMapSection(context),
        const SizedBox(height: 16),
        StampSectionLabel(
          c: c,
          title: AppStrings.t('MẪU RIÊNG', 'CUSTOM PRESETS'),
          trailing: StampTactilePressScale(
            key: const ValueKey('studio_save_custom_preset_btn'),
            onTap: () {
              HapticFeedback.selectionClick();
              onSaveCustomPreset();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 34),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6.5,
                ),
                decoration: BoxDecoration(
                  color: c.skyTint,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bookmark_add_outlined,
                      size: 14,
                      color: c.skyText,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        AppStrings.t('Lưu thành mẫu riêng', 'Save as custom preset'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (presets.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text(
              AppStrings.t('Lưu cấu hình tem hiện tại thành mẫu riêng để áp dụng nhanh cho các lần chụp sau.', 'Save the current stamp configuration as a preset for quick reuse.'),
              style: TextStyle(
                color: c.ink2,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in presets)
                  _buildCustomPresetPill(preset),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCustomPresetPill(CustomStampPreset preset) {
    return GestureDetector(
      key: ValueKey('studio_custom_preset_${preset.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onApplyCustomPreset(preset);
      },
      onLongPress: () {
        HapticFeedback.selectionClick();
        onDeleteCustomPreset(preset);
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 38),
        child: Container(
          padding: const EdgeInsets.fromLTRB(11, 4, 4, 4),
          decoration: BoxDecoration(
            color: c.bgControl,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.hairline, width: 0.8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.bookmarks_outlined, size: 13.5, color: c.skyText),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  preset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              GestureDetector(
                key: ValueKey('studio_delete_custom_preset_${preset.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onDeleteCustomPreset(preset);
                },
                child: SizedBox(
                  width: 30,
                  height: 30,
                  child: Center(
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: c.muted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMiniMapSection(BuildContext context) {
    final enabled = settings.hasMiniMapEnabled;
    void setMiniMapEnabled(bool next) {
      HapticFeedback.selectionClick();
      if (!next && settings.watermarkStyle == 4) {
        controller.updateSettings(showMiniMap: false, watermarkStyle: 0);
      } else {
        controller.updateSettings(showMiniMap: next);
      }
    }

    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        final isPro = ProService.instance.isPro;
        return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: c.bgControl.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setMiniMapEnabled(!enabled),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              AppStrings.t('Bản đồ mini trên tem', 'Mini map on stamp'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (!isPro) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.skyDeep,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'PRO',
                                style: TextStyle(
                                  color: c.onAccent,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        AppStrings.t(
                          'Ghép khung bản đồ vị trí thực lên tem',
                          'Embed live location mini map on stamp',
                        ),
                        style: TextStyle(color: c.ink2, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FulookIosSwitch(
                  value: enabled,
                  onChanged: setMiniMapEnabled,
                ),
              ],
            ),
          ),
          if (enabled) ...[
            const SizedBox(height: 12),
            Text(
              AppStrings.t('Hình dạng bản đồ', 'Map shape'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (int idx = 0; idx < MiniMapShape.values.length; idx++) ...[
                  if (idx > 0) const SizedBox(width: 6),
                  Expanded(
                    child: _buildMiniMapShapeChip(
                      shape: MiniMapShape.values[idx],
                      selected: settings.miniMapShape == MiniMapShape.values[idx],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            if (settings.miniMapShape.allowsCustomPosition) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppStrings.t('Vị trí bản đồ', 'Map position'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    AppStrings.t('3 góc còn lại', '3 other corners'),
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Builder(
                builder: (_) {
                  final corners = settings.availableMiniMapPositions;
                  final activeCorner = settings.effectiveMiniMapPosition;
                  return Row(
                    children: [
                      for (int idx = 0; idx < corners.length; idx++) ...[
                        if (idx > 0) const SizedBox(width: 6),
                        Expanded(
                          child: _buildMiniMapCornerChip(
                            label: _miniMapCornerLabel(corners[idx]),
                            position: corners[idx],
                            selected: activeCorner == corners[idx],
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
            ] else ...[
              Text(
                AppStrings.t(
                  'Bản đồ mờ góc mặc định tự gắn đối xứng với tem',
                  'Built-in corner map stays opposite the stamp',
                ),
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 11.5,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 10),
            ],
            _buildCustomMapPinRow(context),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t('Kích thước bản đồ', 'Map size'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${settings.miniMapSizePercent.round()}%',
                  style: TextStyle(
                    color: c.skyText,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Slider(
              value: settings.miniMapSizePercent.clamp(60.0, 150.0),
              min: 60.0,
              max: 150.0,
              divisions: 18,
              activeColor: c.skyDeep,
              onChanged: (v) => controller.updateSettings(
                miniMapSizePercent: v.roundToDouble(),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t('Độ rõ bản đồ', 'Map opacity'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${(settings.miniMapOpacity * 100).round()}%',
                  style: TextStyle(
                    color: c.skyText,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Slider(
              value: settings.miniMapOpacity.clamp(0.25, 1.0),
              min: 0.25,
              max: 1.0,
              divisions: 15,
              activeColor: c.skyDeep,
              onChanged: (v) => controller.updateSettings(
                miniMapOpacity: double.parse(v.toStringAsFixed(2)),
              ),
            ),
          ],
        ],
      ),
    );
      },
    );
  }

  Future<void> _pickCustomMapPin(BuildContext context) async {
    HapticFeedback.selectionClick();
    if (!context.mounted) return;
    final result = await showCustomMapPinPickerSheet(
      context,
      initialLat: settings.customMapLatitude,
      initialLng: settings.customMapLongitude,
      livePosition: LocationService.instance.currentPosition,
      hasExistingCustomPin: settings.hasCustomMapPin,
    );
    if (result == null) return;
    if (result.resetToGps) {
      await controller.updateSettings(clearCustomMapPin: true);
    } else if (result.latitude != null && result.longitude != null) {
      await controller.updateSettings(
        useCustomMapPin: true,
        customMapLatitude: result.latitude,
        customMapLongitude: result.longitude,
      );
    }
  }

  Widget _buildCustomMapPinRow(BuildContext context) {
    final hasPin = settings.hasCustomMapPin;
    return Material(
      color: c.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(
          color: hasPin ? c.skyDeep.withValues(alpha: 0.45) : c.hairline,
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('studio_custom_map_pin_btn'),
        onTap: () => _pickCustomMapPin(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: hasPin ? c.skyTint : c.bgControl,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.add_location_alt_outlined,
                  size: 17,
                  color: hasPin ? c.skyDeep : c.ink2,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            AppStrings.t('Chỉnh ghim bản đồ tùy ý', 'Custom map pin'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (!ProService.instance.isPro) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyDeep,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'PRO',
                              style: TextStyle(
                                color: c.onAccent,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      hasPin
                          ? '${settings.customMapLatitude!.toStringAsFixed(5)}, ${settings.customMapLongitude!.toStringAsFixed(5)}'
                          : AppStrings.t(
                              'Tự động theo GPS thực tế',
                              'Automatic from live GPS',
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasPin ? c.skyDeep : c.ink2,
                        fontSize: 11,
                        fontWeight: hasPin ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (hasPin)
                StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_custom_map_pin_btn'),
                  label: AppStrings.t('Mặc định', 'Default'),
                  onTap: () => controller.updateSettings(clearCustomMapPin: true),
                )
              else
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: c.ink2,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMiniMapShapeChip({
    required MiniMapShape shape,
    required bool selected,
  }) {
    final Widget iconWidget = switch (shape) {
      MiniMapShape.mistyCorner => Icon(
          Icons.gradient_rounded,
          size: 16,
          color: selected ? c.onAccent : c.ink2,
        ),
      MiniMapShape.circle => Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? c.onAccent : c.ink2,
              width: 1.8,
            ),
          ),
        ),
      MiniMapShape.roundedSquare => Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: selected ? c.onAccent : c.ink2,
              width: 1.8,
            ),
          ),
        ),
      MiniMapShape.square => Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(1),
            border: Border.all(
              color: selected ? c.onAccent : c.ink2,
              width: 1.8,
            ),
          ),
        ),
    };

    return StampTactilePressScale(
      key: ValueKey('studio_minimap_shape_${shape.name}'),
      onTap: () {
        HapticFeedback.selectionClick();
        final switchingFromMisty =
            settings.miniMapShape == MiniMapShape.mistyCorner &&
                shape != MiniMapShape.mistyCorner;
        final nextPos = (switchingFromMisty &&
                settings.miniMapPosition == settings.watermarkPosition)
            ? settings.watermarkPosition.oppositeHorizontal
            : null;
        controller.updateSettings(
          miniMapShape: shape,
          miniMapPosition: nextPos,
        );
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? c.skyDeep : c.bgCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? c.skyDeep : c.hairline,
            width: 0.9,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 16, child: Center(child: iconWidget)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                shape.displayName,
                maxLines: 1,
                style: TextStyle(
                  color: selected ? c.onAccent : c.ink,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _miniMapCornerLabel(WatermarkPosition pos) => switch (pos) {
        WatermarkPosition.bottomLeft =>
          AppStrings.t('Trái dưới', 'Bottom left'),
        WatermarkPosition.bottomRight =>
          AppStrings.t('Phải dưới', 'Bottom right'),
        WatermarkPosition.topLeft => AppStrings.t('Trái trên', 'Top left'),
        WatermarkPosition.topRight => AppStrings.t('Phải trên', 'Top right'),
      };

  Widget _buildMiniMapCornerChip({
    required String label,
    required WatermarkPosition position,
    required bool selected,
  }) {
    return StampTactilePressScale(
      key: ValueKey('studio_minimap_pos_${position.name}'),
      onTap: () {
        HapticFeedback.selectionClick();
        controller.updateSettings(miniMapPosition: position);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? c.skyDeep : c.bgCard,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? c.skyDeep : c.hairline,
            width: 0.9,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? c.onAccent : c.ink,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildStyleCard(
    BuildContext context,
    StampStyleMeta meta,
    bool isSelected,
  ) {
    return RepaintBoundary(
      child: StampTactilePressScale(
        onTap: () {
          HapticFeedback.selectionClick();
          final preserveLegacyMiniMap =
              settings.watermarkStyle == 4 && !settings.showMiniMap;
          controller.updateSettings(
            watermarkStyle: meta.index,
            showMiniMap: preserveLegacyMiniMap ? true : null,
          );
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          decoration: BoxDecoration(
            color: isSelected ? c.skyTint : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              _StyleThumbnailIcon(
                styleIndex: meta.index,
                selected: isSelected,
                colors: c,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            meta.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 12, height: 1.3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 22,
                height: 22,
                child: isSelected
                    ? Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: c.skyDeep,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StyleThumbnailIcon extends StatelessWidget {
  final int styleIndex;
  final bool selected;
  final FulookColors colors;

  const _StyleThumbnailIcon({
    required this.styleIndex,
    required this.selected,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final accent = selected ? colors.skyDeep : colors.ink2;
    final subtle = selected
        ? colors.skyDeep.withValues(alpha: 0.35)
        : colors.muted.withValues(alpha: 0.45);

    return Container(
      width: 40,
      height: 32,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: selected ? colors.skyTint : colors.bgControl,
        borderRadius: BorderRadius.circular(8),
      ),
      child: _buildGlyph(accent, subtle),
    );
  }

  Widget _buildGlyph(Color accent, Color subtle) {
    switch (styleIndex) {
      case 0:
        return Row(
          children: [
            Container(
              width: 2.5,
              height: 16,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 4.5, width: 15, color: accent),
                  const SizedBox(height: 3),
                  Container(height: 2, width: 20, color: subtle),
                  const SizedBox(height: 2),
                  Container(height: 2, width: 13, color: subtle),
                ],
              ),
            ),
          ],
        );
      case 1:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(height: 4, width: 14, color: accent),
            const SizedBox(height: 3),
            Container(height: 2, width: 24, color: subtle),
            const SizedBox(height: 2),
            Container(height: 2, width: 18, color: subtle),
          ],
        );
      case 2:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(height: 3, width: 11, color: accent),
                const SizedBox(width: 3),
                Container(height: 3, width: 9, color: subtle),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(child: Container(height: 2, color: subtle)),
                const SizedBox(width: 2),
                Expanded(child: Container(height: 2, color: accent)),
              ],
            ),
            const SizedBox(height: 2),
            Container(height: 2, width: 20, color: subtle),
          ],
        );
      case 3:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 4.5,
              width: 17,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 3),
            Container(height: 2, width: 24, color: subtle),
            const SizedBox(height: 2),
            Container(height: 2, width: 18, color: subtle),
          ],
        );
      default:
        return Row(
          children: [
            Container(
              width: 13,
              height: 16,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Center(
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 3, width: 10, color: accent),
                  const SizedBox(height: 3),
                  Container(height: 2, width: 11, color: subtle),
                ],
              ),
            ),
          ],
        );
    }
  }
}
