import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:fulook/widgets/stamp_studio/stamp_studio_shared.dart';

class StampDataTab extends StatelessWidget {
  final FulookColors c;
  final SettingsModel settings;
  final SettingsController controller;
  final LocationService locationService;
  final Position? currentPosition;
  final String? currentAddress;
  final double? liveHeading;
  final EnvironmentData currentEnv;
  final List<SavedPlace> savedPlaces;
  final TextEditingController projectController;
  final FocusNode projectFocus;
  final TextEditingController inspectorController;
  final FocusNode inspectorFocus;
  final TextEditingController noteController;
  final FocusNode noteFocus;
  final ValueChanged<String> onShowNotice;
  final VoidCallback onCycleCoordinateFormat;
  final VoidCallback onSwitchToAppearanceTab;
  final ValueChanged<bool> onToggleAnchorDistance;
  final VoidCallback onSetDistanceAnchorHere;
  final ValueChanged<SavedPlace> onDeleteSavedPlace;
  final void Function(SettingsModel settings, String liveAddress)
      onShowPinPlaceDialog;
  final VoidCallback onSyncEnvironment;

  const StampDataTab({
    super.key,
    required this.c,
    required this.settings,
    required this.controller,
    required this.locationService,
    required this.currentPosition,
    required this.currentAddress,
    required this.liveHeading,
    required this.currentEnv,
    required this.savedPlaces,
    required this.projectController,
    required this.projectFocus,
    required this.inspectorController,
    required this.inspectorFocus,
    required this.noteController,
    required this.noteFocus,
    required this.onShowNotice,
    required this.onCycleCoordinateFormat,
    required this.onSwitchToAppearanceTab,
    required this.onToggleAnchorDistance,
    required this.onSetDistanceAnchorHere,
    required this.onDeleteSavedPlace,
    required this.onShowPinPlaceDialog,
    required this.onSyncEnvironment,
  });

  @override
  Widget build(BuildContext context) {
    final isCustomAddressActive =
        settings.useCustomAddress && settings.customAddress.trim().isNotEmpty;
    final liveAddress = isCustomAddressActive
        ? settings.customAddress.trim()
        : ((currentAddress != null && currentAddress!.trim().isNotEmpty)
            ? currentAddress!.trim()
            : AppStrings.t('Chưa có địa chỉ GPS', 'No GPS address yet'));

    final altReading = (currentPosition == null ||
            identical(currentPosition, locationService.currentPosition))
        ? locationService.currentAltitudeReading
        : LocationService.evaluateAltitude(currentPosition);
    final altSubtitle = FulookWatermarkFormatter.formatAltitudeSummary(
      altReading,
    );

    final accSubtitle = (currentPosition != null &&
            currentPosition!.accuracy.isFinite &&
            currentPosition!.accuracy > 0)
        ? AppStrings.t('Hiện tại ±${currentPosition!.accuracy.round()}m', 'Current ±${currentPosition!.accuracy.round()}m')
        : AppStrings.t('Độ lệch bán kính GPS', 'GPS accuracy radius');

    final compassNotice = locationService.compassUnavailableReason;
    final headingSubtitle = (!locationService.hasCompassHardware ||
            locationService.isCompassUncalibrated)
        ? (compassNotice ?? AppStrings.t('Thiết bị không có cảm biến la bàn', 'Device has no compass sensor'))
        : (liveHeading != null
            ? LocationService.formatHeading(liveHeading)
            : (compassNotice ?? AppStrings.t('Hướng từ la bàn', 'Compass heading')));

    final effectiveEnv = currentEnv.hasData
        ? currentEnv
        : locationService.currentEnvironment;
    final envText = FulookWatermarkFormatter.formatEnvironmentSummary(
      effectiveEnv,
    );
    final sensorSubtitle = envText.isNotEmpty
        ? envText
        : (settings.showSensorData
            ? (effectiveEnv.unavailableSummary ??
                AppStrings.t('Đang kiểm tra cảm biến / thời tiết...', 'Checking sensors / weather...'))
            : AppStrings.t('Nhiệt độ & áp suất (cảm biến thực hoặc thời tiết)', 'Temperature & pressure (hardware sensor or weather)'));

    final anchorDist = locationService.distanceFromAnchor(currentPosition);
    final anchorSubtitle = anchorDist != null
        ? anchorDist.formatted
        : (locationService.hasDistanceAnchor
            ? AppStrings.t('Đang chờ tọa độ GPS', 'Waiting for GPS coordinates')
            : AppStrings.t('Chưa đặt mốc 0m', '0m anchor not set'));

    final hasCustomDateTimeOrLocation = !settings.showDateTime ||
        !settings.use24HourFormat ||
        settings.showSeconds ||
        !settings.showWeekday ||
        settings.hasCustomDateTime ||
        !settings.showAddress ||
        settings.useCustomAddress ||
        settings.activeSavedPlaceId != null ||
        settings.showCoordinates ||
        settings.coordinateFormat != CoordinateFormat.dec;

    final hasCustomTimeFormat = !settings.use24HourFormat ||
        settings.showSeconds ||
        !settings.showWeekday;

    final hasCustomLogoBrand = settings.customLogoBase64.trim().isNotEmpty ||
        (settings.logoSizePercent - 100.0).abs() > 0.5;

    final hasCustomMetrics = settings.showAltitude ||
        settings.showAccuracy ||
        settings.showHeading ||
        !settings.showAppName ||
        hasCustomLogoBrand ||
        !settings.showHash ||
        settings.showSensorData;

    final hasCustomAnchor = settings.showAnchorDistance ||
        settings.activeSavedPlaceId != null ||
        locationService.hasDistanceAnchor;

    final hasCustomNotes = settings.showProject ||
        settings.projectName.isNotEmpty ||
        settings.includeProjectInFilename ||
        settings.showInspector ||
        settings.inspectorName.isNotEmpty ||
        settings.showCustomNote ||
        settings.customNote.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildDataPresetRow(),
        const SizedBox(height: 14),
        StampSectionLabel(
          c: c,
          title: AppStrings.t('THỜI GIAN & VỊ TRÍ', 'TIME & LOCATION'),
          trailing: hasCustomDateTimeOrLocation
              ? StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_datetime_location_btn'),
                  label: AppStrings.t('Đặt lại', 'Reset'),
                  onTap: () {
                    controller.updateSettings(
                      showDateTime: true,
                      use24HourFormat: true,
                      showSeconds: false,
                      showWeekday: true,
                      clearCustomDateTime: true,
                      showAddress: true,
                      useCustomAddress: false,
                      customAddress: '',
                      clearActiveSavedPlaceId: true,
                      showCoordinates: false,
                      coordinateFormat: CoordinateFormat.dec,
                    );
                  },
                )
              : null,
        ),
        const SizedBox(height: 8),
        StampCardContainer(
          c: c,
          child: Column(
            children: [
              StampSwitchRow(
                c: c,
                title: AppStrings.t('Ngày & Giờ', 'Date & Time'),
                value: settings.showDateTime,
                onChanged: (v) {
                  controller.updateSettings(showDateTime: v);
                },
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 190),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: !settings.showDateTime
                    ? const SizedBox.shrink()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          stampInsetDivider(c),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 9, 4, 9),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        AppStrings.t('Định dạng giờ', 'Time format'),
                                        style: TextStyle(
                                          color: c.ink2,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      if (hasCustomTimeFormat)
                                        StampResetPill(
                                          c: c,
                                          key: const ValueKey(
                                            'studio_reset_time_format_btn',
                                          ),
                                          label: AppStrings.t('Mặc định', 'Default'),
                                          onTap: () => controller.updateSettings(
                                            use24HourFormat: true,
                                            showSeconds: false,
                                            showWeekday: true,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _buildMini24hToggle(settings.use24HourFormat),
                              ],
                            ),
                          ),
                          stampInsetDivider(c),
                          StampSwitchRow(
                            c: c,
                            title: AppStrings.t('Hiển thị giây (:ss)', 'Show seconds (:ss)'),
                            value: settings.showSeconds,
                            compact: true,
                            onChanged: (v) =>
                                controller.updateSettings(showSeconds: v),
                          ),
                          stampInsetDivider(c),
                          StampSwitchRow(
                            c: c,
                            title: AppStrings.t('Hiển thị Thứ', 'Show weekday'),
                            value: settings.showWeekday,
                            compact: true,
                            onChanged: (v) =>
                                controller.updateSettings(showWeekday: v),
                          ),
                          stampInsetDivider(c),
                          _buildCustomDateTimeRow(context),
                        ],
                      ),
              ),
              stampInsetDivider(c),
              _buildAddressBlock(context, liveAddress),
              stampInsetDivider(c),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    controller.updateSettings(
                      showCoordinates: !settings.showCoordinates,
                    );
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 50),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 11, 4, 11),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  AppStrings.t('Tọa độ GPS', 'GPS Coordinates'),
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: onCycleCoordinateFormat,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 34,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.skyTint,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            AppStrings.t('Định dạng: ${settings.coordinateFormat.tag} ▾', 'Format: ${settings.coordinateFormat.tag} ▾'),
                                            style: TextStyle(
                                              color: c.skyText,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (settings.coordinateFormat !=
                                        CoordinateFormat.dec)
                                      StampResetPill(
                                        c: c,
                                        key: const ValueKey(
                                          'studio_reset_coord_format_btn',
                                        ),
                                        label: AppStrings.t('Đặt lại DEC', 'Reset DEC'),
                                        onTap: () => controller.updateSettings(
                                          coordinateFormat:
                                              CoordinateFormat.dec,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          FulookIosSwitch(
                            value: settings.showCoordinates,
                            onChanged: (v) =>
                                controller.updateSettings(showCoordinates: v),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StampSectionLabel(
          c: c,
          title: AppStrings.t('THÔNG SỐ & NHÃN', 'TELEMETRY & LABELS'),
          trailing: hasCustomMetrics
              ? StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_metrics_btn'),
                  label: AppStrings.t('Đặt lại', 'Reset'),
                  onTap: () => controller.updateSettings(
                    showAltitude: false,
                    showAccuracy: false,
                    showHeading: false,
                    showAppName: true,
                    customLogoBase64: '',
                    logoSizePercent: 100.0,
                    showHash: true,
                    showSensorData: false,
                  ),
                )
              : null,
        ),
        const SizedBox(height: 8),
        StampCardContainer(
          c: c,
          child: Column(
            children: [
              StampSwitchRow(
                c: c,
                title: AppStrings.t('Cao độ', 'Altitude'),
                subtitle: altSubtitle,
                value: settings.showAltitude,
                onChanged: (v) {
                  controller.updateSettings(showAltitude: v);
                  if (v && !altReading.isValid) {
                    onShowNotice(
                      altReading.unavailableReason ??
                          AppStrings.t('Chưa có cao độ GPS chuẩn (ra nơi thoáng để khóa vệ tinh)', 'No valid GPS altitude yet (move to open sky for satellite lock)'),
                    );
                  }
                },
              ),
              stampInsetDivider(c),
              StampSwitchRow(
                c: c,
                title: AppStrings.t('Sai số GPS', 'GPS accuracy'),
                subtitle: accSubtitle,
                value: settings.showAccuracy,
                onChanged: (v) => controller.updateSettings(showAccuracy: v),
              ),
              stampInsetDivider(c),
              StampSwitchRow(
                c: c,
                title: AppStrings.t('Hướng la bàn', 'Compass heading'),
                subtitle: headingSubtitle,
                value: settings.showHeading,
                onChanged: (v) {
                  controller.updateSettings(showHeading: v);
                  if (v &&
                      (!locationService.hasCompassHardware ||
                          locationService.isCompassUncalibrated)) {
                    onShowNotice(
                      locationService.compassUnavailableReason ??
                          AppStrings.t('Thiết bị không có cảm biến la bàn', 'Device has no compass sensor'),
                    );
                  }
                },
              ),
              stampInsetDivider(c),
              StampSwitchRow(
                c: c,
                title: 'Logo',
                subtitle: settings.showAppName
                    ? '${settings.customLogoBase64.isNotEmpty ? AppStrings.t('Logo tùy chỉnh', 'Custom logo') : AppStrings.t('Logo mặc định', 'Default logo')} · ${AppStrings.t('Cỡ', 'Size')} ${settings.logoSizePercent.round()}%'
                    : null,
                value: settings.showAppName,
                onChanged: (v) {
                  controller.updateSettings(showAppName: v);
                },
              ),
              if (settings.showAppName)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onSwitchToAppearanceTab();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyTint,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              AppStrings.t('Đổi ảnh logo & kích thước →', 'Change logo & size →'),
                              style: TextStyle(
                                color: c.skyText,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        if (hasCustomLogoBrand)
                          StampResetPill(
                            c: c,
                            key: const ValueKey('studio_tab2_reset_logo_btn'),
                            label: AppStrings.t('Đặt lại logo', 'Reset logo'),
                            onTap: () => controller.updateSettings(
                              customLogoBase64: '',
                              logoSizePercent: 100.0,
                              showAppName: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              stampInsetDivider(c),
              StampSwitchRow(
                c: c,
                title: AppStrings.t('Mã SHA-256', 'SHA-256 Hash'),
                subtitle:
                    AppStrings.t('Dấu vân tay SHA-256 + niêm phong chống sửa ảnh & metadata', 'SHA-256 fingerprint + tamper-evident seal for photo & metadata'),
                value: settings.showHash,
                onChanged: (v) {
                  controller.updateSettings(showHash: v);
                },
              ),
              stampInsetDivider(c),
              ListenableBuilder(
                listenable: ProService.instance,
                builder: (context, _) {
                  final isPro = ProService.instance.isPro;
                  return StampSwitchRow(
                    c: c,
                    title: AppStrings.t('Áp suất / Nhiệt độ', 'Pressure / Temperature'),
                    subtitle: sensorSubtitle,
                    value: settings.showSensorData,
                    showProBadge: !isPro,
                    onChanged: (v) {
                      controller.updateSettings(showSensorData: v);
                      onSyncEnvironment();
                      if (v) {
                        unawaited(
                          locationService
                              .refreshEnvironmentNow(forceWeather: true)
                              .then((res) {
                            if (!context.mounted ||
                                !controller.settings.showSensorData) {
                              return;
                            }
                            if (!res.hasData) {
                              onShowNotice(
                                res.unavailableSummary ??
                                    AppStrings.t('Máy không có cảm biến áp kế/nhiệt độ — cần mạng để lấy thời tiết', 'No barometer/thermometer sensor — internet required for weather'),
                              );
                            }
                          }),
                        );
                      }
                    },
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StampSectionLabel(
          c: c,
          title: AppStrings.t('MỐC ĐO KHOẢNG CÁCH', 'DISTANCE ANCHOR'),
          trailing: hasCustomAnchor
              ? StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_anchor_btn'),
                  label: AppStrings.t('Đặt lại', 'Reset'),
                  onTap: () async {
                    await locationService.clearDistanceAnchor();
                    await controller.updateSettings(
                      showAnchorDistance: false,
                      clearActiveSavedPlaceId: true,
                    );
                  },
                )
              : null,
        ),
        const SizedBox(height: 8),
        StampCardContainer(
          c: c,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StampSwitchRow(
                c: c,
                title: AppStrings.t('Khoảng cách từ mốc 0m', 'Distance from 0m anchor'),
                subtitle: anchorSubtitle,
                value: settings.showAnchorDistance,
                onChanged: onToggleAnchorDistance,
              ),
              if (settings.showAnchorDistance ||
                  locationService.hasDistanceAnchor) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      GestureDetector(
                        key: const ValueKey('studio_set_anchor_here_btn'),
                        behavior: HitTestBehavior.opaque,
                        onTap: onSetDistanceAnchorHere,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 38),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyTint,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.my_location_rounded,
                                  size: 14,
                                  color: c.skyText,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  locationService.hasDistanceAnchor
                                      ? AppStrings.t('Cập nhật mốc 0m', 'Update 0m anchor')
                                      : AppStrings.t('Đặt mốc 0m', 'Set 0m anchor'),
                                  style: TextStyle(
                                    color: c.skyText,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (locationService.hasDistanceAnchor)
                        GestureDetector(
                          key: const ValueKey('studio_clear_anchor_btn'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () async {
                            HapticFeedback.selectionClick();
                            await locationService.clearDistanceAnchor();
                            await controller.updateSettings(
                              clearActiveSavedPlaceId: true,
                            );
                            onShowNotice(AppStrings.t('Đã xóa mốc đo khoảng cách 0m', '0m distance anchor cleared'));
                          },
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 38),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: c.bgControl,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                AppStrings.t('Xóa mốc', 'Clear anchor'),
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              stampInsetDivider(c),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
                child: _buildSavedPlacesRow(liveAddress),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StampSectionLabel(
          c: c,
          title: AppStrings.t('GHI CHÚ HIỆN TRƯỜNG', 'FIELD NOTES'),
          trailing: hasCustomNotes
              ? StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_notes_btn'),
                  label: AppStrings.t('Đặt lại', 'Reset'),
                  onTap: () {
                    projectFocus.unfocus();
                    inspectorFocus.unfocus();
                    noteFocus.unfocus();
                    projectController.clear();
                    inspectorController.clear();
                    noteController.clear();
                    controller.updateSettings(
                      showProject: false,
                      projectName: '',
                      includeProjectInFilename: false,
                      showInspector: false,
                      inspectorName: '',
                      showCustomNote: false,
                      customNote: '',
                    );
                  },
                )
              : null,
        ),
        const SizedBox(height: 8),
        StampCardContainer(
          c: c,
          child: Column(
            children: [
              _buildEditableFieldBlock(
                title: AppStrings.t('Dự án', 'Project'),
                enabled: settings.showProject,
                onToggle: (v) => controller.updateSettings(showProject: v),
                textController: projectController,
                focusNode: projectFocus,
                hintText: AppStrings.t('VD: Công trình A1', 'e.g. Site A1'),
                clearKey: const ValueKey('studio_clear_project_btn'),
                onChanged: (val) => controller.updateSettings(projectName: val),
                onClear: () => controller.updateSettings(projectName: ''),
              ),
              stampInsetDivider(c),
              StampSwitchRow(
                key: const ValueKey('studio_include_project_filename_switch'),
                c: c,
                title: AppStrings.t('Gắn mã dự án vào tên file', 'Include project code in filename'),
                subtitle:
                    AppStrings.t('Lưu ảnh dạng FUL_<MÃ_DỰ_ÁN>_YYYYMMDD_HHMMSS.jpg', 'Save photos as FUL_<PROJECT_CODE>_YYYYMMDD_HHMMSS.jpg'),
                value: settings.includeProjectInFilename,
                compact: true,
                onChanged: (v) =>
                    controller.updateSettings(includeProjectInFilename: v),
              ),
              stampInsetDivider(c),
              _buildEditableFieldBlock(
                title: AppStrings.t('Người chụp', 'Photographer'),
                enabled: settings.showInspector,
                onToggle: (v) => controller.updateSettings(showInspector: v),
                textController: inspectorController,
                focusNode: inspectorFocus,
                hintText: AppStrings.t('VD: Nguyễn Văn A', 'e.g. John Doe'),
                clearKey: const ValueKey('studio_clear_inspector_btn'),
                onChanged: (val) =>
                    controller.updateSettings(inspectorName: val),
                onClear: () => controller.updateSettings(inspectorName: ''),
              ),
              stampInsetDivider(c),
              _buildEditableFieldBlock(
                title: AppStrings.t('Ghi chú', 'Note'),
                enabled: settings.showCustomNote,
                onToggle: (v) => controller.updateSettings(showCustomNote: v),
                textController: noteController,
                focusNode: noteFocus,
                hintText: AppStrings.t('Nhập ghi chú...', 'Enter note...'),
                clearKey: const ValueKey('studio_clear_note_btn'),
                onChanged: (val) => controller.updateSettings(customNote: val),
                onClear: () => controller.updateSettings(customNote: ''),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAddressBlock(BuildContext context, String liveAddress) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              HapticFeedback.selectionClick();
              controller.updateSettings(showAddress: !settings.showAddress);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 11, 4, 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.t('Địa chỉ', 'Address'),
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            liveAddress,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.5,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    FulookIosSwitch(
                      value: settings.showAddress,
                      onChanged: (v) {
                        controller.updateSettings(showAddress: v);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !settings.showAddress
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Container(
                    key: const ValueKey('studio_auto_gps_address_notice'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          size: 15,
                          color: c.skyText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            settings.useCustomAddress &&
                                    settings.customAddress.trim().isNotEmpty
                                ? AppStrings.t(
                                    'Đang dùng địa chỉ tùy chỉnh (Pro) — bấm Đặt lại ở góc trên hoặc tắt trong Cài đặt → Tem GPS để quay về địa chỉ GPS tự động',
                                    'Using custom Pro address — tap Reset above or disable in Settings → GPS Stamp to return to automatic GPS address',
                                  )
                                : AppStrings.t(
                                    'Địa chỉ lấy tự động 100% từ GPS (gói Pro hỗ trợ nhập địa chỉ riêng trong Cài đặt → Tem GPS)',
                                    'Address is 100% auto-resolved from GPS (Pro supports custom address in Settings → GPS Stamp)',
                                  ),
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.5,
                              height: 1.35,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  String _formatCustomDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y · $hh:$mm';
  }

  Future<void> _pickCustomDateTime(BuildContext context) async {
    HapticFeedback.selectionClick();
    if (!context.mounted) return;
    final rawInitial = settings.effectiveDateTime(DateTime.now());
    final firstDate = DateTime(2000);
    final lastDate = DateTime(2100);
    final initial = rawInitial.isBefore(firstDate)
        ? firstDate
        : (rawInitial.isAfter(lastDate) ? lastDate : rawInitial);
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (pickedDate == null || !context.mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (pickedTime == null) return;
    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );
    await controller.updateSettings(
      customDateTimeMs: combined.millisecondsSinceEpoch,
    );
  }

  Widget _buildCustomDateTimeRow(BuildContext context) {
    final hasCustom = settings.hasCustomDateTime;
    final subtitle = hasCustom
        ? _formatCustomDateTime(settings.effectiveDateTime())
        : AppStrings.t('Tự động theo thời gian thực', 'Automatic real-time');
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: const ValueKey('studio_custom_datetime_btn'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => _pickCustomDateTime(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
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
                            AppStrings.t('Tùy chỉnh ngày giờ', 'Custom date & time'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        ListenableBuilder(
                          listenable: ProService.instance,
                          builder: (context, _) {
                            if (ProService.instance.isPro) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Container(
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
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasCustom
                            ? c.skyDeep
                            : c.ink2.withValues(alpha: 0.72),
                        fontSize: 11.5,
                        fontWeight:
                            hasCustom ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasCustom) ...[
                const SizedBox(width: 8),
                StampResetPill(
                  c: c,
                  key: const ValueKey('studio_reset_custom_datetime_btn'),
                  label: AppStrings.t('Mặc định', 'Default'),
                  onTap: () => controller.updateSettings(
                    clearCustomDateTime: true,
                  ),
                ),
              ] else ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.edit_calendar_outlined,
                  size: 18,
                  color: c.ink2.withValues(alpha: 0.72),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDataPresetRow() {
    final isMinimal = settings.showDateTime &&
        settings.showAddress &&
        !settings.showCoordinates &&
        !settings.showAltitude &&
        !settings.showAccuracy &&
        !settings.showHeading;
    final isFull = settings.showDateTime &&
        settings.showAddress &&
        settings.showCoordinates &&
        settings.showAltitude &&
        settings.showAccuracy &&
        settings.showHeading;

    Widget option({
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
            decoration: BoxDecoration(
              color: active ? c.bgCard : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: active ? c.ink : c.ink2,
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(
        children: [
          Text(
            AppStrings.t('Chế độ dữ liệu', 'Data mode'),
            style: TextStyle(
              color: c.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  option(
                    label: AppStrings.t('Tối giản', 'Minimal'),
                    active: isMinimal,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      controller.updateSettings(
                        showDateTime: true,
                        showAddress: true,
                        showCoordinates: false,
                        showAltitude: false,
                        showAccuracy: false,
                        showHeading: false,
                      );
                    },
                  ),
                  option(
                    label: AppStrings.t('Đầy đủ', 'Full'),
                    active: isFull,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      controller.updateSettings(
                        showDateTime: true,
                        showAddress: true,
                        showCoordinates: true,
                        showAltitude: true,
                        showAccuracy: true,
                        showHeading: true,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedPlacesRow(String liveAddress) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                AppStrings.t('Địa điểm đã lưu', 'Saved places'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.muted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onShowPinPlaceDialog(settings, liveAddress),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        AppStrings.t('+ Ghim vị trí này', '+ Pin this location'),
                        maxLines: 1,
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (savedPlaces.isNotEmpty) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (int i = 0; i < savedPlaces.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  _buildSavedPlacePill(savedPlaces[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSavedPlacePill(SavedPlace place) {
    final active = settings.activeSavedPlaceId == place.id;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        HapticFeedback.selectionClick();
        if (active) {
          await controller.updateSettings(clearActiveSavedPlaceId: true);
          await locationService.clearDistanceAnchor();
          onShowNotice(AppStrings.t('Đã bỏ chọn mốc tham chiếu ${place.name}', 'Cleared reference anchor ${place.name}'));
          return;
        }
        await locationService.setDistanceAnchor(
          label: place.name,
          latitude: place.latitude,
          longitude: place.longitude,
        );
        await controller.updateSettings(
          showAnchorDistance: true,
          activeSavedPlaceId: place.id,
        );
        onShowNotice(
          AppStrings.t('Đã đặt mốc đo khoảng cách: ${place.name} (địa chỉ vẫn lấy từ GPS)', 'Distance anchor set: ${place.name} (address still uses GPS)'),
        );
      },
      onLongPress: () => onDeleteSavedPlace(place),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
        decoration: BoxDecoration(
          color: active ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.place_rounded,
              size: 13,
              color: active ? c.onAccent : c.skyText,
            ),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                place.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? c.onAccent : c.ink,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 2),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onDeleteSavedPlace(place),
              child: SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: active
                        ? c.onAccent.withValues(alpha: 0.78)
                        : c.muted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMini24hToggle(bool use24h) {
    Widget option(String label, bool active, VoidCallback onTap) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active ? c.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? c.ink : c.ink2,
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          option('24h', use24h, () {
            if (!use24h) {
              HapticFeedback.selectionClick();
              controller.updateSettings(use24HourFormat: true);
            }
          }),
          option('12h', !use24h, () {
            if (use24h) {
              HapticFeedback.selectionClick();
              controller.updateSettings(use24HourFormat: false);
            }
          }),
        ],
      ),
    );
  }

  Widget _buildEditableFieldBlock({
    required String title,
    required bool enabled,
    required ValueChanged<bool> onToggle,
    required TextEditingController textController,
    required FocusNode focusNode,
    required String hintText,
    required ValueChanged<String> onChanged,
    Key? clearKey,
    VoidCallback? onClear,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                HapticFeedback.selectionClick();
                onToggle(!enabled);
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (!enabled) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: c.bgControl,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                AppStrings.t('Đang tắt', 'Off'),
                                style: TextStyle(
                                  color: c.muted,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    FulookIosSwitch(value: enabled, onChanged: onToggle),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: enabled ? 1.0 : 0.72,
            child: TextField(
              controller: textController,
              focusNode: focusNode,
              onTap: () {
                if (!enabled) onToggle(true);
              },
              onChanged: (val) {
                if (!enabled && val.trim().isNotEmpty) {
                  onToggle(true);
                }
                onChanged(val);
              },
              textInputAction: TextInputAction.done,
              style: TextStyle(
                color: enabled ? c.ink : c.ink2,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
              decoration: InputDecoration(
                hintText: enabled ? hintText : AppStrings.t('$hintText (chạm để bật)', '$hintText (tap to enable)'),
                hintStyle: TextStyle(color: c.muted, fontSize: 13),
                filled: true,
                fillColor: enabled
                    ? c.bgElevated
                    : c.bgControl.withValues(alpha: 0.65),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                suffixIcon: textController.text.isNotEmpty
                    ? IconButton(
                        key: clearKey,
                        tooltip: AppStrings.t('Xóa $title', 'Clear $title'),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: c.muted,
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          textController.clear();
                          onClear?.call();
                        },
                      )
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
