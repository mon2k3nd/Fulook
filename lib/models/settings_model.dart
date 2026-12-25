import 'dart:async';
import 'dart:convert';
import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_strings.dart';
import '../services/daily_reminder_service.dart';
import '../theme/fulook_theme.dart';

/// Supported viewfinder composition grid overlay types.
enum GridOverlayType {
  none,
  thirds,
  crosshair;

  String get displayName {
    switch (this) {
      case GridOverlayType.none:
        return AppStrings.t('Tắt', 'Off');
      case GridOverlayType.thirds:
        return '3×3';
      case GridOverlayType.crosshair:
        return AppStrings.t('Tâm điểm', 'Crosshair');
    }
  }
}

/// Supported positions for the on-photo watermark overlay.
enum WatermarkPosition {
  bottomLeft,
  bottomRight,
  topLeft,
  topRight;

  String get displayName {
    switch (this) {
      case WatermarkPosition.bottomLeft:
        return AppStrings.t('Góc trái dưới', 'Bottom left');
      case WatermarkPosition.bottomRight:
        return AppStrings.t('Góc phải dưới', 'Bottom right');
      case WatermarkPosition.topLeft:
        return AppStrings.t('Góc trái trên', 'Top left');
      case WatermarkPosition.topRight:
        return AppStrings.t('Góc phải trên', 'Top right');
    }
  }

  /// Opposite horizontal corner on the same vertical edge.
  WatermarkPosition get oppositeHorizontal {
    switch (this) {
      case WatermarkPosition.bottomLeft:
        return WatermarkPosition.bottomRight;
      case WatermarkPosition.bottomRight:
        return WatermarkPosition.bottomLeft;
      case WatermarkPosition.topLeft:
        return WatermarkPosition.topRight;
      case WatermarkPosition.topRight:
        return WatermarkPosition.topLeft;
    }
  }
}

/// Supported visual shapes for the live/burned GPS Mini-Map.
enum MiniMapShape {
  mistyCorner,
  circle,
  roundedSquare,
  square;

  /// Only non-built-in framed shapes (`circle`, `roundedSquare`, `square`)
  /// allow selecting an independent corner position. The built-in corner
  /// dissolve map (`mistyCorner`) always anchors opposite the watermark.
  bool get allowsCustomPosition => this != MiniMapShape.mistyCorner;

  String get displayName {
    switch (this) {
      case MiniMapShape.mistyCorner:
        return AppStrings.t('Mờ góc', 'Misty corner');
      case MiniMapShape.circle:
        return AppStrings.t('Tròn', 'Circle');
      case MiniMapShape.roundedSquare:
        return AppStrings.t('Bo góc', 'Rounded');
      case MiniMapShape.square:
        return AppStrings.t('Vuông', 'Square');
    }
  }
}

/// Supported aspect ratios for photography & survey framing.
enum CameraAspectRatio {
  ratio4_3,
  ratio16_9,
  ratio1_1,
  ratioFull;

  String get displayName {
    switch (this) {
      case CameraAspectRatio.ratio4_3:
        return '4:3';
      case CameraAspectRatio.ratio16_9:
        return '16:9';
      case CameraAspectRatio.ratio1_1:
        return '1:1';
      case CameraAspectRatio.ratioFull:
        return 'Full';
    }
  }

  /// Aspect ratio as width / height in portrait (e.g. 3/4 = 0.75).
  double? get portraitRatio {
    switch (this) {
      case CameraAspectRatio.ratio4_3:
        return 3 / 4;
      case CameraAspectRatio.ratio16_9:
        return 9 / 16;
      case CameraAspectRatio.ratio1_1:
        return 1.0;
      case CameraAspectRatio.ratioFull:
        return null;
    }
  }
}

/// Supported GPS coordinate display formats.
enum CoordinateFormat {
  dec,
  dms,
  utm;

  String get tag {
    switch (this) {
      case CoordinateFormat.dec:
        return 'DEC';
      case CoordinateFormat.dms:
        return 'DMS';
      case CoordinateFormat.utm:
        return 'UTM';
    }
  }

  String get displayName {
    switch (this) {
      case CoordinateFormat.dec:
        return AppStrings.t('Thập phân (DEC)', 'Decimal (DEC)');
      case CoordinateFormat.dms:
        return AppStrings.t('Độ Phút Giây (DMS)', 'Deg Min Sec (DMS)');
      case CoordinateFormat.utm:
        return AppStrings.t('Lưới chiếu (UTM)', 'UTM Grid (UTM)');
    }
  }

  CoordinateFormat get next {
    switch (this) {
      case CoordinateFormat.dec:
        return CoordinateFormat.dms;
      case CoordinateFormat.dms:
        return CoordinateFormat.utm;
      case CoordinateFormat.utm:
        return CoordinateFormat.dec;
    }
  }
}

/// Text shadow contrast style for watermark rendering.
enum WatermarkShadowStyle {
  soft,
  crisp;

  String get displayName {
    switch (this) {
      case WatermarkShadowStyle.soft:
        return AppStrings.t('Mềm', 'Soft');
      case WatermarkShadowStyle.crisp:
        return AppStrings.t('Nét rõ', 'Crisp');
    }
  }
}

/// Supported photo capture quality presets.
enum PhotoQualityPreset {
  fast,
  balanced,
  high;

  String get displayName {
    switch (this) {
      case PhotoQualityPreset.fast:
        return AppStrings.t('Nhanh', 'Fast');
      case PhotoQualityPreset.balanced:
        return AppStrings.t('Cân bằng', 'Balanced');
      case PhotoQualityPreset.high:
        return AppStrings.t('Tối đa', 'Maximum');
    }
  }
}

/// Supported video recording resolution presets.
enum VideoQualityPreset {
  hd720,
  fhd1080,
  uhd4k;

  String get displayName {
    switch (this) {
      case VideoQualityPreset.hd720:
        return '720p';
      case VideoQualityPreset.fhd1080:
        return '1080p';
      case VideoQualityPreset.uhd4k:
        return '4K';
    }
  }

  int get heightPx {
    switch (this) {
      case VideoQualityPreset.hd720:
        return 720;
      case VideoQualityPreset.fhd1080:
        return 1080;
      case VideoQualityPreset.uhd4k:
        return 2160;
    }
  }

  ResolutionPreset get resolutionPreset {
    switch (this) {
      case VideoQualityPreset.hd720:
        return ResolutionPreset.high;
      case VideoQualityPreset.fhd1080:
        return ResolutionPreset.veryHigh;
      case VideoQualityPreset.uhd4k:
        return ResolutionPreset.ultraHigh;
    }
  }
}

/// Supported live GPU & baked photo color filter presets.
enum CameraFilterPreset {
  none,
  vivid,
  document,
  night,
  warm;

  String get displayName {
    switch (this) {
      case CameraFilterPreset.none:
        return AppStrings.t('Gốc', 'Original');
      case CameraFilterPreset.vivid:
        return AppStrings.t('Rõ nét', 'Vivid');
      case CameraFilterPreset.document:
        return AppStrings.t('Tài liệu', 'Document');
      case CameraFilterPreset.night:
        return AppStrings.t('Sáng đêm', 'Night');
      case CameraFilterPreset.warm:
        return AppStrings.t('Phim dịu', 'Warm film');
    }
  }

  /// Standard 4×5 RGBA color matrix for Skia `ColorFilter.matrix(...)`,
  /// or `null` when no filter is active (`none`).
  List<double>? get colorMatrix {
    switch (this) {
      case CameraFilterPreset.none:
        return null;
      case CameraFilterPreset.vivid:
        return const <double>[
          1.3016, -0.1468, -0.0148, 0.0, -17.92,
          -0.0436, 1.1984, -0.0148, 0.0, -17.92,
          -0.0436, -0.1468, 1.3304, 0.0, -17.92,
          0.0, 0.0, 0.0, 1.0, 0.0,
        ];
      case CameraFilterPreset.document:
        return const <double>[
          0.404, 0.792, 0.154, 0.0, -34.0,
          0.404, 0.792, 0.154, 0.0, -34.0,
          0.404, 0.792, 0.154, 0.0, -34.0,
          0.0, 0.0, 0.0, 1.0, 0.0,
        ];
      case CameraFilterPreset.night:
        return const <double>[
          1.20, 0.0, 0.0, 0.0, 18.0,
          0.0, 1.24, 0.0, 0.0, 18.0,
          0.0, 0.0, 1.30, 0.0, 22.0,
          0.0, 0.0, 0.0, 1.0, 0.0,
        ];
      case CameraFilterPreset.warm:
        return const <double>[
          1.06, 0.03, 0.0, 0.0, 8.0,
          0.01, 1.02, 0.0, 0.0, 4.0,
          0.0, 0.0, 0.90, 0.0, -4.0,
          0.0, 0.0, 0.0, 1.0, 0.0,
        ];
    }
  }
}

/// Persisted user theme, watermark, and camera preferences.
@immutable
class SettingsModel {
  static List<String> get watermarkStyleNames => [
        AppStrings.t('Hiện đại', 'Modern'),
        AppStrings.t('Tối giản', 'Minimal'),
        AppStrings.t('Kỹ thuật', 'Technical'),
        AppStrings.t('Nghiệm thu', 'Inspection'),
        AppStrings.t('Bản đồ mini', 'Mini map'),
      ];

  static const List<int> accentPaletteValues = [
    0xFFFFFFFF,
    0xFFFBBF24,
    0xFF38BDF8,
    0xFF10B981,
    0xFFF43F5E,
  ];

  final bool showWatermark;
  /// Whether the Fulook/custom brand logo is rendered on the watermark.
  final bool showAppName;
  /// Legacy brand text field retained for serialized metadata compatibility
  /// (watermark renders logo only; brand text customization is disabled).
  final String appName;
  final bool showDateTime;
  final bool showCoordinates;
  final bool showAltitude;
  final bool showAddress;
  final bool showHeading;
  final bool showAccuracy;
  final GridOverlayType gridType;
  final int timerSeconds;
  final bool burstMode;
  final int intervalSeconds;
  final bool showCompassHud;
  final String? activeSavedPlaceId;
  final int? customDateTimeMs;
  final bool showCustomNote;
  final String customNote;
  final WatermarkPosition watermarkPosition;
  final CameraAspectRatio aspectRatio;

  final FulookThemeMode themeMode;
  final int watermarkStyle;
  final bool use24HourFormat;
  final bool showSeconds;
  final bool showWeekday;
  final CoordinateFormat coordinateFormat;
  final bool showHash;
  final bool showSensorData;
  final bool showProject;
  final String projectName;
  final bool showInspector;
  final String inspectorName;
  final double fontScalePercent;
  final double stampBgOpacity;
  final bool showMiniMap;
  final double miniMapOpacity;
  final double miniMapSizePercent;
  final MiniMapShape miniMapShape;
  final WatermarkPosition miniMapPosition;
  final int accentBarColorValue;
  final WatermarkShadowStyle shadowStyle;
  final bool showLevel;
  final bool saveOriginal;
  final bool shutterSound;
  final bool offlineMode;
  final bool volumeKeyShutter;
  final bool mirrorFrontCamera;
  final VideoQualityPreset videoQuality;
  final PhotoQualityPreset photoQuality;
  final int videoFps;
  final bool videoStabilization;
  final bool fieldGloveMode;
  final bool useCustomAddress;
  final String customAddress;
  final bool useCustomMapPin;
  final double? customMapLatitude;
  final double? customMapLongitude;
  final CameraFilterPreset colorFilter;
  final bool showAnchorDistance;
  final String customLogoBase64;
  final double logoSizePercent;
  final bool compassHudBackground;
  final bool includeProjectInFilename;
  final bool hasSeenOnboarding;
  final bool dailyReminderEnabled;
  final AppLanguage language;

  const SettingsModel({
    this.showWatermark = true,
    this.showAppName = true,
    this.appName = 'FULOOK',
    this.showDateTime = true,
    this.showCoordinates = false,
    this.showAltitude = false,
    this.showAddress = true,
    this.showHeading = false,
    this.showAccuracy = false,
    this.gridType = GridOverlayType.none,
    this.timerSeconds = 0,
    this.burstMode = false,
    this.intervalSeconds = 0,
    this.showCompassHud = false,
    this.activeSavedPlaceId,
    this.customDateTimeMs,
    this.showCustomNote = false,
    this.customNote = '',
    this.watermarkPosition = WatermarkPosition.bottomLeft,
    this.aspectRatio = CameraAspectRatio.ratio4_3,
    this.themeMode = FulookThemeMode.soft,
    this.watermarkStyle = 0,
    this.use24HourFormat = true,
    this.showSeconds = false,
    this.showWeekday = true,
    this.coordinateFormat = CoordinateFormat.dec,
    this.showHash = true,
    this.showSensorData = false,
    this.showProject = false,
    this.projectName = '',
    this.showInspector = false,
    this.inspectorName = '',
    this.fontScalePercent = 100.0,
    this.stampBgOpacity = 0.0,
    this.showMiniMap = false,
    this.miniMapOpacity = 0.62,
    this.miniMapSizePercent = 100.0,
    this.miniMapShape = MiniMapShape.mistyCorner,
    this.miniMapPosition = WatermarkPosition.bottomRight,
    this.accentBarColorValue = 0xFFFFFFFF,
    this.shadowStyle = WatermarkShadowStyle.soft,
    this.showLevel = false,
    this.saveOriginal = false,
    this.shutterSound = false,
    this.offlineMode = true,
    this.volumeKeyShutter = true,
    this.mirrorFrontCamera = false,
    this.videoQuality = VideoQualityPreset.fhd1080,
    this.photoQuality = PhotoQualityPreset.balanced,
    this.videoFps = 30,
    this.videoStabilization = true,
    this.fieldGloveMode = false,
    this.useCustomAddress = false,
    this.customAddress = '',
    this.useCustomMapPin = false,
    this.customMapLatitude,
    this.customMapLongitude,
    this.colorFilter = CameraFilterPreset.none,
    this.showAnchorDistance = false,
    this.customLogoBase64 = '',
    this.logoSizePercent = 100.0,
    this.compassHudBackground = false,
    this.includeProjectInFilename = false,
    this.hasSeenOnboarding = true,
    this.dailyReminderEnabled = true,
    this.language = AppLanguage.system,
  });

  /// Backward-compatible boolean view of [gridType].
  bool get showGrid => gridType != GridOverlayType.none;

  bool get hasMiniMapEnabled => showMiniMap || watermarkStyle == 4;

  /// True when Mini-Map is active using the built-in corner-fade dissolve style.
  bool get isAttachedMistyMiniMap =>
      hasMiniMapEnabled && miniMapShape == MiniMapShape.mistyCorner;

  /// True when Mini-Map is active with an independently framed shape
  /// (`circle`, `roundedSquare`, or `square`) that supports custom corner position.
  bool get isStandaloneMiniMap =>
      hasMiniMapEnabled && miniMapShape != MiniMapShape.mistyCorner;

  /// The 3 corners available for a standalone Mini-Map (always excludes the
  /// corner currently occupied by [watermarkPosition]).
  List<WatermarkPosition> get availableMiniMapPositions =>
      WatermarkPosition.values
          .where((p) => p != watermarkPosition)
          .toList(growable: false);

  /// Guaranteed collision-free corner for a standalone Mini-Map: never shares
  /// the same corner as [watermarkPosition].
  WatermarkPosition get effectiveMiniMapPosition =>
      miniMapPosition == watermarkPosition
          ? watermarkPosition.oppositeHorizontal
          : miniMapPosition;

  String get watermarkStyleDisplayName =>
      watermarkStyleNames[watermarkStyle.clamp(0, watermarkStyleNames.length - 1)];

  bool get hasCustomAddress =>
      useCustomAddress && customAddress.trim().isNotEmpty;

  String effectiveAddress(String? gpsAddress) =>
      hasCustomAddress ? customAddress.trim() : (gpsAddress ?? '');

  /// True when a Pro custom map pin coordinate is active and valid.
  bool get hasCustomMapPin =>
      useCustomMapPin &&
      customMapLatitude != null &&
      customMapLongitude != null &&
      customMapLatitude!.isFinite &&
      customMapLongitude!.isFinite &&
      customMapLatitude! >= -85.0511 &&
      customMapLatitude! <= 85.0511 &&
      customMapLongitude! >= -180.0 &&
      customMapLongitude! <= 180.0;

  /// Effective `(latitude, longitude)` rendered on the Mini-Map:
  /// returns the Pro custom map pin when active, otherwise falls back to live GPS.
  ({double latitude, double longitude})? effectiveMiniMapCoords({
    double? gpsLat,
    double? gpsLng,
  }) {
    if (hasCustomMapPin) {
      return (latitude: customMapLatitude!, longitude: customMapLongitude!);
    }
    if (gpsLat != null &&
        gpsLng != null &&
        gpsLat.isFinite &&
        gpsLng.isFinite &&
        (gpsLat != 0.0 || gpsLng != 0.0)) {
      return (latitude: gpsLat, longitude: gpsLng);
    }
    return null;
  }

  /// Compact snapshot of the stamp, Mini-Map, and aspect-ratio framing
  /// configuration stored alongside captured photos so Before–After Compare
  /// mode can offer 1-tap restoration of the exact Before-photo setup.
  Map<String, dynamic> toStampAndMapSnapshot() {
    return {
      'showWatermark': showWatermark,
      'watermarkStyle': watermarkStyle,
      'watermarkPosition': watermarkPosition.name,
      'aspectRatio': aspectRatio.name,
      'showAppName': showAppName,
      'showDateTime': showDateTime,
      'use24HourFormat': use24HourFormat,
      'showSeconds': showSeconds,
      'showWeekday': showWeekday,
      'showAddress': showAddress,
      'showCoordinates': showCoordinates,
      'coordinateFormat': coordinateFormat.name,
      'showAltitude': showAltitude,
      'showAccuracy': showAccuracy,
      'showHeading': showHeading,
      'showHash': showHash,
      'showSensorData': showSensorData,
      'showAnchorDistance': showAnchorDistance,
      'showProject': showProject,
      'projectName': projectName,
      'showInspector': showInspector,
      'inspectorName': inspectorName,
      'showCustomNote': showCustomNote,
      'customNote': customNote,
      'fontScalePercent': fontScalePercent,
      'stampBgOpacity': stampBgOpacity,
      'accentBarColorValue': accentBarColorValue,
      'shadowStyle': shadowStyle.name,
      'showMiniMap': hasMiniMapEnabled,
      'miniMapShape': miniMapShape.name,
      'miniMapPosition': effectiveMiniMapPosition.name,
      'miniMapSizePercent': miniMapSizePercent,
      'miniMapOpacity': miniMapOpacity,
      'useCustomMapPin': hasCustomMapPin,
      if (hasCustomMapPin) 'customMapLatitude': customMapLatitude,
      if (hasCustomMapPin) 'customMapLongitude': customMapLongitude,
      'useCustomAddress': hasCustomAddress,
      if (hasCustomAddress) 'customAddress': customAddress.trim(),
    };
  }

  /// Applies a [toStampAndMapSnapshot] map onto this [SettingsModel] while
  /// keeping device/app preferences (theme, language, audio, storage) intact.
  SettingsModel applyStampAndMapSnapshot(Map<String, dynamic> snap) {
    bool? optBool(String k) => snap[k] is bool ? snap[k] as bool : null;
    int? optInt(String k) => snap[k] is num ? (snap[k] as num).toInt() : null;
    double? optDouble(String k) {
      final v = snap[k];
      if (v is num) {
        final d = v.toDouble();
        return d.isFinite ? d : null;
      }
      return null;
    }

    String? optStr(String k) => snap[k] is String ? snap[k] as String : null;
    T? optEnum<T extends Enum>(String k, List<T> values) {
      final raw = snap[k];
      if (raw is! String) return null;
      for (final v in values) {
        if (v.name == raw) return v;
      }
      return null;
    }

    final parsedRatio = optEnum('aspectRatio', CameraAspectRatio.values) ??
        switch (optStr('aspectRatio')) {
          '4:3' => CameraAspectRatio.ratio4_3,
          '16:9' => CameraAspectRatio.ratio16_9,
          '1:1' => CameraAspectRatio.ratio1_1,
          'Full' => CameraAspectRatio.ratioFull,
          _ => null,
        };
    final hasPinField = snap.containsKey('useCustomMapPin');
    final wantPin = optBool('useCustomMapPin') == true &&
        optDouble('customMapLatitude') != null &&
        optDouble('customMapLongitude') != null;
    final hasCustomAddrField = snap.containsKey('useCustomAddress');
    final wantCustomAddr = optBool('useCustomAddress') == true &&
        (optStr('customAddress')?.trim().isNotEmpty ?? false);

    return copyWith(
      showWatermark: optBool('showWatermark'),
      watermarkStyle: optInt('watermarkStyle'),
      watermarkPosition: optEnum('watermarkPosition', WatermarkPosition.values),
      aspectRatio: parsedRatio,
      showAppName: optBool('showAppName'),
      showDateTime: optBool('showDateTime'),
      use24HourFormat: optBool('use24HourFormat'),
      showSeconds: optBool('showSeconds'),
      showWeekday: optBool('showWeekday'),
      showAddress: optBool('showAddress'),
      showCoordinates: optBool('showCoordinates'),
      coordinateFormat: optEnum('coordinateFormat', CoordinateFormat.values),
      showAltitude: optBool('showAltitude'),
      showAccuracy: optBool('showAccuracy'),
      showHeading: optBool('showHeading'),
      showHash: optBool('showHash'),
      showSensorData: optBool('showSensorData'),
      showAnchorDistance: optBool('showAnchorDistance'),
      showProject: optBool('showProject'),
      projectName: optStr('projectName'),
      showInspector: optBool('showInspector'),
      inspectorName: optStr('inspectorName'),
      showCustomNote: optBool('showCustomNote'),
      customNote: optStr('customNote'),
      fontScalePercent: optDouble('fontScalePercent'),
      stampBgOpacity: optDouble('stampBgOpacity'),
      accentBarColorValue: optInt('accentBarColorValue'),
      shadowStyle: optEnum('shadowStyle', WatermarkShadowStyle.values),
      showMiniMap: optBool('showMiniMap'),
      miniMapShape: optEnum('miniMapShape', MiniMapShape.values),
      miniMapPosition: optEnum('miniMapPosition', WatermarkPosition.values),
      miniMapSizePercent: optDouble('miniMapSizePercent'),
      miniMapOpacity: optDouble('miniMapOpacity'),
      useCustomMapPin: hasPinField ? wantPin : null,
      customMapLatitude: wantPin ? optDouble('customMapLatitude') : null,
      customMapLongitude: wantPin ? optDouble('customMapLongitude') : null,
      clearCustomMapPin: hasPinField && !wantPin,
      useCustomAddress: hasCustomAddrField ? wantCustomAddr : null,
      customAddress:
          hasCustomAddrField ? (wantCustomAddr ? optStr('customAddress')!.trim() : '') : null,
    );
  }

  /// Returns true when applying [snap] would visibly change this configuration.
  bool differsFromStampAndMapSnapshot(Map<String, dynamic> snap) {
    return applyStampAndMapSnapshot(snap) != this;
  }

  static const String _legacyDemoProjectTag = 'NT-CG26 • Nghiệm thu Cầu Giấy';
  static const String _keyCleanStampV2Migrated = 'fulook_clean_stamp_v2_migrated';
  static const String _keyWhiteAccentV3Migrated = 'fulook_white_accent_v3_migrated';
  static const String _keyCleanLevelV4Migrated = 'fulook_clean_level_v4_migrated';
  static const String _keyCleanNoBgV5Migrated = 'fulook_clean_nobg_v5_migrated';

  static const String _keyShowWatermark = 'fulook_show_watermark';
  static const String _keyShowAppName = 'fulook_show_app_name';
  static const String _keyAppName = 'fulook_app_name';
  static const String _keyShowDateTime = 'fulook_show_date_time';
  static const String _keyShowCoordinates = 'fulook_show_coordinates';
  static const String _keyShowAltitude = 'fulook_show_altitude';
  static const String _keyShowAddress = 'fulook_show_address';
  static const String _keyShowHeading = 'fulook_show_heading';
  static const String _keyShowAccuracy = 'fulook_show_accuracy';
  static const String _keyShowGrid = 'fulook_show_grid';
  static const String _keyGridType = 'fulook_grid_type';
  static const String _keyTimerSeconds = 'fulook_timer_seconds';
  static const String _keyBurstMode = 'fulook_burst_mode';
  static const String _keyIntervalSeconds = 'fulook_interval_seconds';
  static const String _keyShowCompassHud = 'fulook_show_compass_hud';
  static const String _keyActiveSavedPlaceId = 'fulook_active_saved_place_id';
  static const String _keyCustomDateTimeMs = 'fulook_custom_datetime_ms';
  static const String _keyShowCustomNote = 'fulook_show_custom_note';
  static const String _keyCustomNote = 'fulook_custom_note';
  static const String _keyWatermarkPosition = 'fulook_watermark_position';
  static const String _keyAspectRatio = 'fulook_aspect_ratio';
  static const String _keyThemeMode = 'fulook_theme_mode';
  static const String _keyWatermarkStyle = 'fulook_watermark_style';
  static const String _keyUse24HourFormat = 'fulook_use_24h_format';
  static const String _keyShowSeconds = 'fulook_show_seconds';
  static const String _keyShowWeekday = 'fulook_show_weekday';
  static const String _keyCoordinateFormat = 'fulook_coordinate_format';
  static const String _keyShowHash = 'fulook_show_hash';
  static const String _keyShowSensorData = 'fulook_show_sensor_data';
  static const String _keyShowProject = 'fulook_show_project';
  static const String _keyProjectName = 'fulook_project_name';
  static const String _keyShowInspector = 'fulook_show_inspector';
  static const String _keyInspectorName = 'fulook_inspector_name';
  static const String _keyFontScalePercent = 'fulook_font_scale_percent';
  static const String _keyStampBgOpacity = 'fulook_stamp_bg_opacity';
  static const String _keyShowMiniMap = 'fulook_show_mini_map';
  static const String _keyMiniMapOpacity = 'fulook_mini_map_opacity';
  static const String _keyMiniMapSizePercent = 'fulook_mini_map_size_percent';
  static const String _keyMiniMapShape = 'fulook_mini_map_shape';
  static const String _keyMiniMapPosition = 'fulook_mini_map_position';
  static const String _keyAccentBarColorValue = 'fulook_accent_bar_color';
  static const String _keyShadowStyle = 'fulook_shadow_style';
  static const String _keyShowLevel = 'fulook_show_level';
  static const String _keySaveOriginal = 'fulook_save_original';
  static const String _keyShutterSound = 'fulook_shutter_sound';
  static const String _keyDefaultsV3Migrated = 'fulook_defaults_v3_migrated';
  static const String _keyDefaultsV6Migrated = 'fulook_defaults_v6_migrated';
  static const String _keyDefaultsV7SaveOrigOffMigrated =
      'fulook_defaults_v7_save_orig_off';
  static const String _keyOfflineMode = 'fulook_offline_mode';
  static const String _keyVolumeKeyShutter = 'fulook_volume_key_shutter';
  static const String _keyMirrorFrontCamera = 'fulook_mirror_front_camera';
  static const String _keyVideoQuality = 'fulook_video_quality';
  static const String _keyPhotoQuality = 'fulook_photo_quality';
  static const String _keyVideoFps = 'fulook_video_fps';
  static const String _keyVideoStabilization = 'fulook_video_stabilization';
  static const String _keyFieldGloveMode = 'fulook_field_glove_mode';
  static const String _keyUseCustomAddress = 'fulook_use_custom_address';
  static const String _keyCustomAddress = 'fulook_custom_address';
  static const String _keyUseCustomMapPin = 'fulook_use_custom_map_pin';
  static const String _keyCustomMapLat = 'fulook_custom_map_lat';
  static const String _keyCustomMapLng = 'fulook_custom_map_lng';
  static const String _keyColorFilter = 'fulook_color_filter';
  static const String _keyShowAnchorDistance = 'fulook_show_anchor_distance';
  static const String _keyCustomLogoBase64 = 'fulook_custom_logo_b64';
  static const String _keyLogoSizePercent = 'fulook_logo_size_percent';
  static const String _keyCompassHudBackground = 'fulook_compass_hud_bg';
  static const String _keyIncludeProjectInFilename =
      'fulook_include_project_in_filename';
  static const String _keyHasSeenOnboarding = 'fulook_has_seen_onboarding_v1';
  static const String _keyDailyReminderEnabled =
      'fulook_daily_reminder_enabled_v1';
  static const String _keyAppLanguage = 'fulook_app_language_v1';

  static double _clampFiniteDouble(
    double? value,
    double fallback,
    double min,
    double max,
  ) {
    final v = (value != null && value.isFinite) ? value : fallback;
    return v.clamp(min, max).toDouble();
  }

  bool get hasCustomDateTime => customDateTimeMs != null;

  DateTime effectiveDateTime([DateTime? fallback]) => customDateTimeMs != null
      ? DateTime.fromMillisecondsSinceEpoch(customDateTimeMs!)
      : (fallback ?? DateTime.now());

  SettingsModel copyWith({
    bool? showWatermark,
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    bool? showHeading,
    bool? showAccuracy,
    bool? showGrid,
    GridOverlayType? gridType,
    int? timerSeconds,
    bool? burstMode,
    int? intervalSeconds,
    bool? showCompassHud,
    String? activeSavedPlaceId,
    bool clearActiveSavedPlaceId = false,
    int? customDateTimeMs,
    bool clearCustomDateTime = false,
    bool? showCustomNote,
    String? customNote,
    WatermarkPosition? watermarkPosition,
    CameraAspectRatio? aspectRatio,
    FulookThemeMode? themeMode,
    int? watermarkStyle,
    bool? use24HourFormat,
    bool? showSeconds,
    bool? showWeekday,
    CoordinateFormat? coordinateFormat,
    bool? showHash,
    bool? showSensorData,
    bool? showProject,
    String? projectName,
    bool? showInspector,
    String? inspectorName,
    double? fontScalePercent,
    double? stampBgOpacity,
    bool? showMiniMap,
    double? miniMapOpacity,
    double? miniMapSizePercent,
    MiniMapShape? miniMapShape,
    WatermarkPosition? miniMapPosition,
    int? accentBarColorValue,
    WatermarkShadowStyle? shadowStyle,
    bool? showLevel,
    bool? saveOriginal,
    bool? shutterSound,
    bool? offlineMode,
    bool? volumeKeyShutter,
    bool? mirrorFrontCamera,
    VideoQualityPreset? videoQuality,
    PhotoQualityPreset? photoQuality,
    int? videoFps,
    bool? videoStabilization,
    bool? fieldGloveMode,
    bool? useCustomAddress,
    String? customAddress,
    bool? useCustomMapPin,
    double? customMapLatitude,
    double? customMapLongitude,
    bool clearCustomMapPin = false,
    CameraFilterPreset? colorFilter,
    bool? showAnchorDistance,
    String? customLogoBase64,
    double? logoSizePercent,
    bool? compassHudBackground,
    bool? includeProjectInFilename,
    bool? hasSeenOnboarding,
    bool? dailyReminderEnabled,
    AppLanguage? language,
  }) {
    final nextWatermarkPos = watermarkPosition ?? this.watermarkPosition;
    final rawMiniMapPos = miniMapPosition ?? this.miniMapPosition;
    final WatermarkPosition resolvedMiniMapPos;
    if (rawMiniMapPos == nextWatermarkPos) {
      if (watermarkPosition != null &&
          miniMapPosition == null &&
          this.watermarkPosition != nextWatermarkPos) {
        resolvedMiniMapPos = this.watermarkPosition;
      } else {
        resolvedMiniMapPos = nextWatermarkPos.oppositeHorizontal;
      }
    } else {
      resolvedMiniMapPos = rawMiniMapPos;
    }
    return SettingsModel(
      showWatermark: showWatermark ?? this.showWatermark,
      showAppName: showAppName ?? this.showAppName,
      appName: appName ?? this.appName,
      showDateTime: showDateTime ?? this.showDateTime,
      showCoordinates: showCoordinates ?? this.showCoordinates,
      showAltitude: showAltitude ?? this.showAltitude,
      showAddress: showAddress ?? this.showAddress,
      showHeading: showHeading ?? this.showHeading,
      showAccuracy: showAccuracy ?? this.showAccuracy,
      gridType: gridType ??
          (showGrid != null
              ? (showGrid ? GridOverlayType.thirds : GridOverlayType.none)
              : this.gridType),
      timerSeconds: (timerSeconds ?? this.timerSeconds).clamp(0, 60),
      burstMode: burstMode ?? this.burstMode,
      intervalSeconds: (intervalSeconds ?? this.intervalSeconds).clamp(0, 60),
      showCompassHud: showCompassHud ?? this.showCompassHud,
      activeSavedPlaceId: clearActiveSavedPlaceId
          ? null
          : (activeSavedPlaceId ?? this.activeSavedPlaceId),
      customDateTimeMs: clearCustomDateTime
          ? null
          : (customDateTimeMs ?? this.customDateTimeMs),
      showCustomNote: showCustomNote ?? this.showCustomNote,
      customNote: customNote ?? this.customNote,
      watermarkPosition: nextWatermarkPos,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      themeMode: themeMode ?? this.themeMode,
      watermarkStyle: (watermarkStyle ?? this.watermarkStyle).clamp(0, 4),
      use24HourFormat: use24HourFormat ?? this.use24HourFormat,
      showSeconds: showSeconds ?? this.showSeconds,
      showWeekday: showWeekday ?? this.showWeekday,
      coordinateFormat: coordinateFormat ?? this.coordinateFormat,
      showHash: showHash ?? this.showHash,
      showSensorData: showSensorData ?? this.showSensorData,
      showProject: showProject ?? this.showProject,
      projectName: projectName ?? this.projectName,
      showInspector: showInspector ?? this.showInspector,
      inspectorName: inspectorName ?? this.inspectorName,
      fontScalePercent: _clampFiniteDouble(
        fontScalePercent,
        this.fontScalePercent,
        60.0,
        180.0,
      ),
      stampBgOpacity: _clampFiniteDouble(
        stampBgOpacity,
        this.stampBgOpacity,
        0.0,
        0.65,
      ),
      showMiniMap: showMiniMap ?? this.showMiniMap,
      miniMapOpacity: _clampFiniteDouble(
        miniMapOpacity,
        this.miniMapOpacity,
        0.25,
        1.0,
      ),
      miniMapSizePercent: _clampFiniteDouble(
        miniMapSizePercent,
        this.miniMapSizePercent,
        60.0,
        150.0,
      ),
      miniMapShape: miniMapShape ?? this.miniMapShape,
      miniMapPosition: resolvedMiniMapPos,
      accentBarColorValue: accentBarColorValue ?? this.accentBarColorValue,
      shadowStyle: shadowStyle ?? this.shadowStyle,
      showLevel: showLevel ?? this.showLevel,
      saveOriginal: saveOriginal ?? this.saveOriginal,
      shutterSound: shutterSound ?? this.shutterSound,
      offlineMode: offlineMode ?? this.offlineMode,
      volumeKeyShutter: volumeKeyShutter ?? this.volumeKeyShutter,
      mirrorFrontCamera: mirrorFrontCamera ?? this.mirrorFrontCamera,
      videoQuality: videoQuality ?? this.videoQuality,
      photoQuality: photoQuality ?? this.photoQuality,
      videoFps: (videoFps == 60) ? 60 : ((videoFps == 30) ? 30 : this.videoFps),
      videoStabilization: videoStabilization ?? this.videoStabilization,
      fieldGloveMode: fieldGloveMode ?? this.fieldGloveMode,
      useCustomAddress: useCustomAddress ?? this.useCustomAddress,
      customAddress: customAddress ?? this.customAddress,
      useCustomMapPin:
          clearCustomMapPin ? false : (useCustomMapPin ?? this.useCustomMapPin),
      customMapLatitude: clearCustomMapPin
          ? null
          : (customMapLatitude != null && customMapLatitude.isFinite
              ? customMapLatitude.clamp(-85.0511, 85.0511).toDouble()
              : this.customMapLatitude),
      customMapLongitude: clearCustomMapPin
          ? null
          : (customMapLongitude != null && customMapLongitude.isFinite
              ? customMapLongitude.clamp(-180.0, 180.0).toDouble()
              : this.customMapLongitude),
      colorFilter: colorFilter ?? this.colorFilter,
      showAnchorDistance: showAnchorDistance ?? this.showAnchorDistance,
      customLogoBase64: customLogoBase64 ?? this.customLogoBase64,
      logoSizePercent: _clampFiniteDouble(
        logoSizePercent,
        this.logoSizePercent,
        40.0,
        300.0,
      ),
      compassHudBackground: compassHudBackground ?? this.compassHudBackground,
      includeProjectInFilename:
          includeProjectInFilename ?? this.includeProjectInFilename,
      hasSeenOnboarding: hasSeenOnboarding ?? this.hasSeenOnboarding,
      dailyReminderEnabled: dailyReminderEnabled ?? this.dailyReminderEnabled,
      language: language ?? this.language,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'showWatermark': showWatermark,
      'showAppName': showAppName,
      'appName': appName,
      'showDateTime': showDateTime,
      'showCoordinates': showCoordinates,
      'showAltitude': showAltitude,
      'showAddress': showAddress,
      'showHeading': showHeading,
      'showAccuracy': showAccuracy,
      'gridType': gridType.name,
      'showGrid': showGrid,
      'timerSeconds': timerSeconds,
      'burstMode': burstMode,
      'intervalSeconds': intervalSeconds,
      'showCompassHud': showCompassHud,
      'activeSavedPlaceId': activeSavedPlaceId,
      'customDateTimeMs': customDateTimeMs,
      'showCustomNote': showCustomNote,
      'customNote': customNote,
      'watermarkPosition': watermarkPosition.name,
      'aspectRatio': aspectRatio.name,
      'themeMode': themeMode.name,
      'watermarkStyle': watermarkStyle,
      'use24HourFormat': use24HourFormat,
      'showSeconds': showSeconds,
      'showWeekday': showWeekday,
      'coordinateFormat': coordinateFormat.name,
      'showHash': showHash,
      'showSensorData': showSensorData,
      'showProject': showProject,
      'projectName': projectName,
      'showInspector': showInspector,
      'inspectorName': inspectorName,
      'fontScalePercent': fontScalePercent,
      'stampBgOpacity': stampBgOpacity,
      'showMiniMap': showMiniMap,
      'miniMapOpacity': miniMapOpacity,
      'miniMapSizePercent': miniMapSizePercent,
      'miniMapShape': miniMapShape.name,
      'miniMapPosition': miniMapPosition.name,
      'accentBarColorValue': accentBarColorValue,
      'shadowStyle': shadowStyle.name,
      'showLevel': showLevel,
      'saveOriginal': saveOriginal,
      'shutterSound': shutterSound,
      'offlineMode': offlineMode,
      'volumeKeyShutter': volumeKeyShutter,
      'mirrorFrontCamera': mirrorFrontCamera,
      'videoQuality': videoQuality.name,
      'photoQuality': photoQuality.name,
      'videoFps': videoFps,
      'videoStabilization': videoStabilization,
      'fieldGloveMode': fieldGloveMode,
      'useCustomAddress': useCustomAddress,
      'customAddress': customAddress,
      'useCustomMapPin': useCustomMapPin,
      'customMapLatitude': customMapLatitude,
      'customMapLongitude': customMapLongitude,
      'colorFilter': colorFilter.name,
      'showAnchorDistance': showAnchorDistance,
      'customLogoBase64': customLogoBase64,
      'logoSizePercent': logoSizePercent,
      'compassHudBackground': compassHudBackground,
      'includeProjectInFilename': includeProjectInFilename,
      'hasSeenOnboarding': hasSeenOnboarding,
      'dailyReminderEnabled': dailyReminderEnabled,
      'language': language.name,
    };
  }

  factory SettingsModel.fromMap(Map<String, dynamic> map) {
    bool readBool(String key, bool fallback) {
      final v = map[key];
      return v is bool ? v : fallback;
    }

    String readString(String key, String fallback) {
      final v = map[key];
      return v is String ? v : fallback;
    }

    int readInt(String key, int fallback, {int? min, int? max}) {
      final v = map[key];
      int result = v is num ? v.toInt() : fallback;
      if (min != null && result < min) result = min;
      if (max != null && result > max) result = max;
      return result;
    }

    double readDouble(String key, double fallback, {double? min, double? max}) {
      final v = map[key];
      double result =
          (v is num && v.toDouble().isFinite) ? v.toDouble() : fallback;
      if (min != null && result < min) result = min;
      if (max != null && result > max) result = max;
      return result;
    }

    final rawGridTypeName = map['gridType'];
    GridOverlayType parsedGridType;
    if (rawGridTypeName is String &&
        GridOverlayType.values.any((e) => e.name == rawGridTypeName)) {
      parsedGridType = GridOverlayType.values.firstWhere(
        (e) => e.name == rawGridTypeName,
      );
    } else {
      parsedGridType = readBool('showGrid', false)
          ? GridOverlayType.thirds
          : GridOverlayType.none;
    }

    final rawSavedPlaceId = map['activeSavedPlaceId'];
    final parsedSavedPlaceId =
        (rawSavedPlaceId is String && rawSavedPlaceId.isNotEmpty)
            ? rawSavedPlaceId
            : null;
    final rawCustomDateTimeMs = map['customDateTimeMs'];
    final parsedCustomDateTimeMs =
        rawCustomDateTimeMs is int && rawCustomDateTimeMs > 0
            ? rawCustomDateTimeMs
            : (rawCustomDateTimeMs is num && rawCustomDateTimeMs > 0
                ? rawCustomDateTimeMs.toInt()
                : null);

    return SettingsModel(
      showWatermark: readBool('showWatermark', true),
      showAppName: readBool('showAppName', true),
      appName: readString('appName', 'FULOOK'),
      showDateTime: readBool('showDateTime', true),
      showCoordinates: readBool('showCoordinates', false),
      showAltitude: readBool('showAltitude', false),
      showAddress: readBool('showAddress', true),
      showHeading: readBool('showHeading', false),
      showAccuracy: readBool('showAccuracy', false),
      gridType: parsedGridType,
      timerSeconds: readInt('timerSeconds', 0, min: 0, max: 60),
      burstMode: readBool('burstMode', false),
      intervalSeconds: readInt('intervalSeconds', 0, min: 0, max: 60),
      showCompassHud: readBool('showCompassHud', false),
      activeSavedPlaceId: parsedSavedPlaceId,
      customDateTimeMs: parsedCustomDateTimeMs,
      showCustomNote: readBool('showCustomNote', false),
      customNote: readString('customNote', ''),
      watermarkPosition: () {
        return WatermarkPosition.values.firstWhere(
          (e) => e.name == map['watermarkPosition'],
          orElse: () => WatermarkPosition.bottomLeft,
        );
      }(),
      aspectRatio: CameraAspectRatio.values.firstWhere(
        (e) => e.name == map['aspectRatio'],
        orElse: () => CameraAspectRatio.ratio4_3,
      ),
      themeMode: FulookThemeMode.values.firstWhere(
        (e) => e.name == map['themeMode'],
        orElse: () => FulookThemeMode.soft,
      ),
      watermarkStyle: readInt('watermarkStyle', 0, min: 0, max: 4),
      use24HourFormat: readBool('use24HourFormat', true),
      showSeconds: readBool('showSeconds', false),
      showWeekday: readBool('showWeekday', true),
      coordinateFormat: CoordinateFormat.values.firstWhere(
        (e) => e.name == map['coordinateFormat'],
        orElse: () => CoordinateFormat.dec,
      ),
      showHash: readBool('showHash', true),
      showSensorData: readBool('showSensorData', false),
      showProject: readBool('showProject', false),
      projectName: readString('projectName', ''),
      showInspector: readBool('showInspector', false),
      inspectorName: readString('inspectorName', ''),
      fontScalePercent:
          readDouble('fontScalePercent', 100.0, min: 60.0, max: 180.0),
      stampBgOpacity:
          readDouble('stampBgOpacity', 0.0, min: 0.0, max: 0.65),
      showMiniMap: readBool('showMiniMap', false),
      miniMapOpacity:
          readDouble('miniMapOpacity', 0.62, min: 0.25, max: 1.0),
      miniMapSizePercent:
          readDouble('miniMapSizePercent', 100.0, min: 60.0, max: 150.0),
      miniMapShape: MiniMapShape.values.firstWhere(
        (e) => e.name == map['miniMapShape'],
        orElse: () => MiniMapShape.mistyCorner,
      ),
      miniMapPosition: () {
        final wmPos = WatermarkPosition.values.firstWhere(
          (e) => e.name == map['watermarkPosition'],
          orElse: () => WatermarkPosition.bottomLeft,
        );
        final parsed = WatermarkPosition.values.firstWhere(
          (e) => e.name == map['miniMapPosition'],
          orElse: () => wmPos.oppositeHorizontal,
        );
        return parsed == wmPos ? wmPos.oppositeHorizontal : parsed;
      }(),
      accentBarColorValue: readInt('accentBarColorValue', 0xFFFFFFFF),
      shadowStyle: WatermarkShadowStyle.values.firstWhere(
        (e) => e.name == map['shadowStyle'],
        orElse: () => WatermarkShadowStyle.soft,
      ),
      showLevel: readBool('showLevel', false),
      saveOriginal: readBool('saveOriginal', false),
      shutterSound: readBool('shutterSound', false),
      offlineMode: readBool('offlineMode', true),
      volumeKeyShutter: readBool('volumeKeyShutter', true),
      mirrorFrontCamera: readBool('mirrorFrontCamera', false),
      videoQuality: VideoQualityPreset.values.firstWhere(
        (e) => e.name == map['videoQuality'],
        orElse: () => VideoQualityPreset.fhd1080,
      ),
      photoQuality: PhotoQualityPreset.values.firstWhere(
        (e) => e.name == map['photoQuality'],
        orElse: () => PhotoQualityPreset.balanced,
      ),
      videoFps: (map['videoFps'] == 60) ? 60 : 30,
      videoStabilization: readBool('videoStabilization', true),
      fieldGloveMode: readBool('fieldGloveMode', false),
      useCustomAddress: readBool('useCustomAddress', false),
      customAddress: readString('customAddress', ''),
      useCustomMapPin: readBool('useCustomMapPin', false),
      customMapLatitude: (map['customMapLatitude'] is num &&
              (map['customMapLatitude'] as num).toDouble().isFinite)
          ? (map['customMapLatitude'] as num)
              .toDouble()
              .clamp(-85.0511, 85.0511)
              .toDouble()
          : null,
      customMapLongitude: (map['customMapLongitude'] is num &&
              (map['customMapLongitude'] as num).toDouble().isFinite)
          ? (map['customMapLongitude'] as num)
              .toDouble()
              .clamp(-180.0, 180.0)
              .toDouble()
          : null,
      colorFilter: CameraFilterPreset.values.firstWhere(
        (e) => e.name == map['colorFilter'],
        orElse: () => CameraFilterPreset.none,
      ),
      showAnchorDistance: readBool('showAnchorDistance', false),
      customLogoBase64: readString('customLogoBase64', ''),
      logoSizePercent:
          readDouble('logoSizePercent', 100.0, min: 40.0, max: 300.0),
      compassHudBackground: readBool('compassHudBackground', false),
      includeProjectInFilename: readBool('includeProjectInFilename', false),
      hasSeenOnboarding: readBool('hasSeenOnboarding', true),
      dailyReminderEnabled: readBool('dailyReminderEnabled', true),
      language: AppLanguage.values.firstWhere(
        (e) => e.name == map['language'],
        orElse: () => AppLanguage.system,
      ),
    );
  }

  String toJson() => jsonEncode(toMap());

  factory SettingsModel.fromJson(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is Map<String, dynamic>) {
        return SettingsModel.fromMap(decoded);
      }
    } catch (e) {
      debugPrint('SettingsModel.fromJson error: $e');
    }
    return const SettingsModel();
  }

  /// Load persisted settings from SharedPreferences.
  static Future<SettingsModel> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      bool readBool(String key, bool fallback) {
        final raw = prefs.get(key);
        return raw is bool ? raw : fallback;
      }

      String readString(String key, String fallback) {
        final raw = prefs.get(key);
        return raw is String ? raw : fallback;
      }

      int readInt(String key, int fallback, {int? min, int? max}) {
        final raw = prefs.get(key);
        int result = raw is num ? raw.toInt() : fallback;
        if (min != null && result < min) result = min;
        if (max != null && result > max) result = max;
        return result;
      }

      double readDouble(
        String key,
        double fallback, {
        required double min,
        required double max,
      }) {
        final raw = prefs.get(key);
        return _clampFiniteDouble(
          raw is num ? raw.toDouble() : null,
          fallback,
          min,
          max,
        );
      }

      T readEnum<T extends Enum>(String key, List<T> values, T fallback) {
        final name = readString(key, '');
        return values.firstWhere((e) => e.name == name, orElse: () => fallback);
      }

      final isCleanV2Migrated = readBool(_keyCleanStampV2Migrated, false);
      final isDefaultsV3Migrated = readBool(_keyDefaultsV3Migrated, false);
      final isDefaultsV6Migrated = readBool(_keyDefaultsV6Migrated, false);
      final isDefaultsV7SaveOrigOffMigrated =
          readBool(_keyDefaultsV7SaveOrigOffMigrated, false);
      final willRunDefaultsMigration =
          !isDefaultsV3Migrated || !isDefaultsV6Migrated;

      final rawShowCoordinates = readBool(_keyShowCoordinates, false);
      final rawShowAltitude = readBool(_keyShowAltitude, false);
      final rawShowHeading = readBool(_keyShowHeading, false);
      final rawShowAccuracy = readBool(_keyShowAccuracy, false);
      final rawShowHash = readBool(_keyShowHash, true);
      final rawProjectName = readString(_keyProjectName, '');
      final rawShowProject = readBool(_keyShowProject, false);
      final rawStampBgOpacity =
          readDouble(_keyStampBgOpacity, 0.0, min: 0.0, max: 0.65);

      final isLegacyDemoProject =
          rawProjectName.trim() == _legacyDemoProjectTag;

      final bool migratedShowCoordinates;
      final bool migratedShowAltitude;
      final bool migratedShowHeading;
      final bool migratedShowAccuracy;
      final bool migratedShowHash;
      final bool migratedShowProject;
      final String migratedProjectName;
      final double migratedStampBgOpacity;

      if (!isCleanV2Migrated) {
        migratedShowCoordinates = false;
        migratedShowAltitude = false;
        migratedShowHeading = false;
        migratedShowAccuracy = false;
        migratedShowHash = false;
        migratedShowProject = false;
        migratedProjectName = '';
        migratedStampBgOpacity = rawStampBgOpacity;
        try {
          await Future.wait([
            prefs.setBool(_keyShowCoordinates, false),
            prefs.setBool(_keyShowAltitude, false),
            prefs.setBool(_keyShowHeading, false),
            prefs.setBool(_keyShowAccuracy, false),
            if (!willRunDefaultsMigration) prefs.setBool(_keyShowHash, false),
            prefs.setBool(_keyShowProject, false),
            prefs.setString(_keyProjectName, ''),
            prefs.setBool(_keyCleanStampV2Migrated, true),
          ]);
        } catch (e) {
          debugPrint('SettingsModel.load clean-v2 migration error: $e');
        }
      } else {
        migratedShowCoordinates = rawShowCoordinates;
        migratedShowAltitude = rawShowAltitude;
        migratedShowHeading = rawShowHeading;
        migratedShowAccuracy = rawShowAccuracy;
        migratedShowHash = rawShowHash;
        migratedProjectName = isLegacyDemoProject ? '' : rawProjectName;
        migratedShowProject = isLegacyDemoProject ? false : rawShowProject;
        migratedStampBgOpacity = rawStampBgOpacity;

        if (isLegacyDemoProject) {
          try {
            await Future.wait([
              prefs.setString(_keyProjectName, ''),
              prefs.setBool(_keyShowProject, false),
            ]);
          } catch (e) {
            debugPrint('SettingsModel.load legacy project cleanup error: $e');
          }
        }
      }

      // One-time defaults migration: shutter sound OFF, SHA-256 seal ON.
      final bool finalShutterSound;
      final bool finalShowHash;
      if (willRunDefaultsMigration) {
        finalShutterSound = false;
        finalShowHash = true;
        try {
          await Future.wait([
            prefs.setBool(_keyShutterSound, false),
            prefs.setBool(_keyShowHash, true),
            prefs.setInt(_keyIntervalSeconds, 0),
            prefs.setBool(_keyDefaultsV3Migrated, true),
            prefs.setBool(_keyDefaultsV6Migrated, true),
          ]);
        } catch (e) {
          debugPrint('SettingsModel.load defaults-v6 migration error: $e');
        }
      } else {
        finalShutterSound = readBool(_keyShutterSound, false);
        finalShowHash = migratedShowHash;
      }

      // One-time v7 migration: default saveOriginal OFF so upgrading devices
      // don't keep duplicating unwatermarked originals unless user opts in.
      final bool finalSaveOriginal;
      if (!isDefaultsV7SaveOrigOffMigrated) {
        finalSaveOriginal = false;
        try {
          await Future.wait([
            prefs.setBool(_keySaveOriginal, false),
            prefs.setBool(_keyDefaultsV7SaveOrigOffMigrated, true),
          ]);
        } catch (e) {
          debugPrint('SettingsModel.load defaults-v7 migration error: $e');
        }
      } else {
        finalSaveOriginal = readBool(_keySaveOriginal, false);
      }

      final isWhiteAccentV3Migrated = readBool(_keyWhiteAccentV3Migrated, false);
      final rawAccentBarColorValue = readInt(_keyAccentBarColorValue, 0xFFFFFFFF);
      final int migratedAccentBarColorValue;
      if (!isWhiteAccentV3Migrated) {
        migratedAccentBarColorValue = rawAccentBarColorValue == 0xFF38BDF8
            ? 0xFFFFFFFF
            : rawAccentBarColorValue;
        try {
          await Future.wait([
            prefs.setInt(_keyAccentBarColorValue, migratedAccentBarColorValue),
            prefs.setBool(_keyWhiteAccentV3Migrated, true),
          ]);
        } catch (e) {
          debugPrint('SettingsModel.load white-accent-v3 migration error: $e');
        }
      } else {
        migratedAccentBarColorValue = rawAccentBarColorValue;
      }

      final isCleanLevelV4Migrated = readBool(_keyCleanLevelV4Migrated, false);
      final bool migratedShowLevel;
      if (!isCleanLevelV4Migrated) {
        migratedShowLevel = false;
        try {
          await Future.wait([
            prefs.setBool(_keyShowLevel, false),
            prefs.setBool(_keyCleanLevelV4Migrated, true),
          ]);
        } catch (e) {
          debugPrint('SettingsModel.load clean-level-v4 migration error: $e');
        }
      } else {
        migratedShowLevel = readBool(_keyShowLevel, false);
      }

      final isCleanNoBgV5Migrated = readBool(_keyCleanNoBgV5Migrated, false);
      final double finalStampBgOpacity;
      if (!isCleanNoBgV5Migrated) {
        finalStampBgOpacity = 0.0;
        try {
          await Future.wait([
            prefs.setDouble(_keyStampBgOpacity, 0.0),
            prefs.setBool(_keyCleanNoBgV5Migrated, true),
          ]);
        } catch (e) {
          debugPrint('SettingsModel.load clean-nobg-v5 migration error: $e');
        }
      } else {
        finalStampBgOpacity = migratedStampBgOpacity;
      }

      final rawGridTypeName = readString(_keyGridType, '');
      final GridOverlayType loadedGridType;
      if (rawGridTypeName.isNotEmpty &&
          GridOverlayType.values.any((e) => e.name == rawGridTypeName)) {
        loadedGridType = GridOverlayType.values.firstWhere(
          (e) => e.name == rawGridTypeName,
        );
      } else {
        loadedGridType = readBool(_keyShowGrid, false)
            ? GridOverlayType.thirds
            : GridOverlayType.none;
      }

      final rawSavedPlaceId = readString(_keyActiveSavedPlaceId, '');
      final loadedSavedPlaceId =
          rawSavedPlaceId.isNotEmpty ? rawSavedPlaceId : null;
      final rawCustomDateTimeMs = prefs.get(_keyCustomDateTimeMs);
      final loadedCustomDateTimeMs =
          rawCustomDateTimeMs is int && rawCustomDateTimeMs > 0
              ? rawCustomDateTimeMs
              : null;

      if (prefs.containsKey(_keyAppName)) {
        try {
          await prefs.remove(_keyAppName);
        } catch (_) {}
      }

      return SettingsModel(
        showWatermark: readBool(_keyShowWatermark, true),
        showAppName: readBool(_keyShowAppName, true),
        appName: 'FULOOK',
        showDateTime: readBool(_keyShowDateTime, true),
        showCoordinates: migratedShowCoordinates,
        showAltitude: migratedShowAltitude,
        showAddress: readBool(_keyShowAddress, true),
        showHeading: migratedShowHeading,
        showAccuracy: migratedShowAccuracy,
        gridType: loadedGridType,
        timerSeconds: readInt(_keyTimerSeconds, 0, min: 0, max: 60),
        burstMode: readBool(_keyBurstMode, false),
        intervalSeconds: readInt(_keyIntervalSeconds, 0, min: 0, max: 60),
        showCompassHud: readBool(_keyShowCompassHud, false),
        activeSavedPlaceId: loadedSavedPlaceId,
        customDateTimeMs: loadedCustomDateTimeMs,
        showCustomNote: readBool(_keyShowCustomNote, false),
        customNote: readString(_keyCustomNote, ''),
        watermarkPosition: readEnum(
          _keyWatermarkPosition,
          WatermarkPosition.values,
          WatermarkPosition.bottomLeft,
        ),
        aspectRatio: readEnum(
          _keyAspectRatio,
          CameraAspectRatio.values,
          CameraAspectRatio.ratio4_3,
        ),
        themeMode: readEnum(
          _keyThemeMode,
          FulookThemeMode.values,
          FulookThemeMode.soft,
        ),
        watermarkStyle: readInt(_keyWatermarkStyle, 0, min: 0, max: 4),
        use24HourFormat: readBool(_keyUse24HourFormat, true),
        showSeconds: readBool(_keyShowSeconds, false),
        showWeekday: readBool(_keyShowWeekday, true),
        coordinateFormat: readEnum(
          _keyCoordinateFormat,
          CoordinateFormat.values,
          CoordinateFormat.dec,
        ),
        showHash: finalShowHash,
        showSensorData: readBool(_keyShowSensorData, false),
        showProject: migratedShowProject,
        projectName: migratedProjectName,
        showInspector: readBool(_keyShowInspector, false),
        inspectorName: readString(_keyInspectorName, ''),
        fontScalePercent:
            readDouble(_keyFontScalePercent, 100.0, min: 60.0, max: 180.0),
        stampBgOpacity: finalStampBgOpacity,
        showMiniMap: readBool(_keyShowMiniMap, false),
        miniMapOpacity:
            readDouble(_keyMiniMapOpacity, 0.62, min: 0.25, max: 1.0),
        miniMapSizePercent:
            readDouble(_keyMiniMapSizePercent, 100.0, min: 60.0, max: 150.0),
        miniMapShape: readEnum(
          _keyMiniMapShape,
          MiniMapShape.values,
          MiniMapShape.mistyCorner,
        ),
        miniMapPosition: () {
          final wmPos = readEnum(
            _keyWatermarkPosition,
            WatermarkPosition.values,
            WatermarkPosition.bottomLeft,
          );
          final parsed = readEnum(
            _keyMiniMapPosition,
            WatermarkPosition.values,
            wmPos.oppositeHorizontal,
          );
          return parsed == wmPos ? wmPos.oppositeHorizontal : parsed;
        }(),
        accentBarColorValue: migratedAccentBarColorValue,
        shadowStyle: readEnum(
          _keyShadowStyle,
          WatermarkShadowStyle.values,
          WatermarkShadowStyle.soft,
        ),
        showLevel: migratedShowLevel,
        saveOriginal: finalSaveOriginal,
        shutterSound: finalShutterSound,
        offlineMode: readBool(_keyOfflineMode, true),
        volumeKeyShutter: readBool(_keyVolumeKeyShutter, true),
        mirrorFrontCamera: readBool(_keyMirrorFrontCamera, false),
        videoQuality: readEnum(
          _keyVideoQuality,
          VideoQualityPreset.values,
          VideoQualityPreset.fhd1080,
        ),
        photoQuality: readEnum(
          _keyPhotoQuality,
          PhotoQualityPreset.values,
          PhotoQualityPreset.balanced,
        ),
        videoFps:
            (readInt(_keyVideoFps, 30, min: 24, max: 60) == 60) ? 60 : 30,
        videoStabilization: readBool(_keyVideoStabilization, true),
        fieldGloveMode: readBool(_keyFieldGloveMode, false),
        useCustomAddress: readBool(_keyUseCustomAddress, false),
        customAddress: readString(_keyCustomAddress, ''),
        useCustomMapPin: readBool(_keyUseCustomMapPin, false),
        customMapLatitude: (prefs.get(_keyCustomMapLat) is num &&
                (prefs.get(_keyCustomMapLat) as num).toDouble().isFinite)
            ? (prefs.get(_keyCustomMapLat) as num)
                .toDouble()
                .clamp(-85.0511, 85.0511)
                .toDouble()
            : null,
        customMapLongitude: (prefs.get(_keyCustomMapLng) is num &&
                (prefs.get(_keyCustomMapLng) as num).toDouble().isFinite)
            ? (prefs.get(_keyCustomMapLng) as num)
                .toDouble()
                .clamp(-180.0, 180.0)
                .toDouble()
            : null,
        colorFilter: readEnum(
          _keyColorFilter,
          CameraFilterPreset.values,
          CameraFilterPreset.none,
        ),
        showAnchorDistance: readBool(_keyShowAnchorDistance, false),
        customLogoBase64: readString(_keyCustomLogoBase64, ''),
        logoSizePercent:
            readDouble(_keyLogoSizePercent, 100.0, min: 40.0, max: 300.0),
        compassHudBackground: readBool(_keyCompassHudBackground, false),
        includeProjectInFilename:
            readBool(_keyIncludeProjectInFilename, false),
        hasSeenOnboarding: readBool(_keyHasSeenOnboarding, false),
        dailyReminderEnabled: readBool(_keyDailyReminderEnabled, true),
        language: AppLanguage.values.firstWhere(
          (e) => e.name == readString(_keyAppLanguage, ''),
          orElse: () => AppLanguage.system,
        ),
      );
    } catch (e) {
      debugPrint('SettingsModel.load error (using defaults): $e');
      return const SettingsModel();
    }
  }

  /// Persist current settings to SharedPreferences.
  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        prefs.setBool(_keyShowWatermark, showWatermark),
        prefs.setBool(_keyShowAppName, showAppName),
        prefs.remove(_keyAppName),
        prefs.setBool(_keyShowDateTime, showDateTime),
        prefs.setBool(_keyShowCoordinates, showCoordinates),
        prefs.setBool(_keyShowAltitude, showAltitude),
        prefs.setBool(_keyShowAddress, showAddress),
        prefs.setBool(_keyShowHeading, showHeading),
        prefs.setBool(_keyShowAccuracy, showAccuracy),
        prefs.setBool(_keyShowGrid, showGrid),
        prefs.setString(_keyGridType, gridType.name),
        prefs.setInt(_keyTimerSeconds, timerSeconds.clamp(0, 60)),
        prefs.setBool(_keyBurstMode, burstMode),
        prefs.setInt(_keyIntervalSeconds, intervalSeconds.clamp(0, 60)),
        prefs.setBool(_keyShowCompassHud, showCompassHud),
        if (activeSavedPlaceId != null && activeSavedPlaceId!.isNotEmpty)
          prefs.setString(_keyActiveSavedPlaceId, activeSavedPlaceId!)
        else
          prefs.remove(_keyActiveSavedPlaceId),
        if (customDateTimeMs != null && customDateTimeMs! > 0)
          prefs.setInt(_keyCustomDateTimeMs, customDateTimeMs!)
        else
          prefs.remove(_keyCustomDateTimeMs),
        prefs.setBool(_keyShowCustomNote, showCustomNote),
        prefs.setString(_keyCustomNote, customNote),
        prefs.setString(_keyWatermarkPosition, watermarkPosition.name),
        prefs.setString(_keyAspectRatio, aspectRatio.name),
        prefs.setString(_keyThemeMode, themeMode.name),
        prefs.setInt(_keyWatermarkStyle, watermarkStyle.clamp(0, 4)),
        prefs.setBool(_keyUse24HourFormat, use24HourFormat),
        prefs.setBool(_keyShowSeconds, showSeconds),
        prefs.setBool(_keyShowWeekday, showWeekday),
        prefs.setString(_keyCoordinateFormat, coordinateFormat.name),
        prefs.setBool(_keyShowHash, showHash),
        prefs.setBool(_keyShowSensorData, showSensorData),
        prefs.setBool(_keyShowProject, showProject),
        prefs.setString(_keyProjectName, projectName),
        prefs.setBool(_keyShowInspector, showInspector),
        prefs.setString(_keyInspectorName, inspectorName),
        prefs.setDouble(
          _keyFontScalePercent,
          fontScalePercent.clamp(60.0, 180.0).toDouble(),
        ),
        prefs.setDouble(
          _keyStampBgOpacity,
          stampBgOpacity.clamp(0.0, 0.65).toDouble(),
        ),
        prefs.setBool(_keyShowMiniMap, showMiniMap),
        prefs.setDouble(
          _keyMiniMapOpacity,
          miniMapOpacity.clamp(0.25, 1.0).toDouble(),
        ),
        prefs.setDouble(
          _keyMiniMapSizePercent,
          miniMapSizePercent.clamp(60.0, 150.0).toDouble(),
        ),
        prefs.setString(_keyMiniMapShape, miniMapShape.name),
        prefs.setString(_keyMiniMapPosition, miniMapPosition.name),
        prefs.setInt(_keyAccentBarColorValue, accentBarColorValue),
        prefs.setString(_keyShadowStyle, shadowStyle.name),
        prefs.setBool(_keyShowLevel, showLevel),
        prefs.setBool(_keySaveOriginal, saveOriginal),
        prefs.setBool(_keyShutterSound, shutterSound),
        prefs.setBool(_keyOfflineMode, offlineMode),
        prefs.setBool(_keyVolumeKeyShutter, volumeKeyShutter),
        prefs.setBool(_keyMirrorFrontCamera, mirrorFrontCamera),
        prefs.setString(_keyVideoQuality, videoQuality.name),
        prefs.setString(_keyPhotoQuality, photoQuality.name),
        prefs.setInt(_keyVideoFps, videoFps),
        prefs.setBool(_keyVideoStabilization, videoStabilization),
        prefs.setBool(_keyFieldGloveMode, fieldGloveMode),
        prefs.setBool(_keyUseCustomAddress, useCustomAddress),
        if (customAddress.isNotEmpty)
          prefs.setString(_keyCustomAddress, customAddress)
        else
          prefs.remove(_keyCustomAddress),
        prefs.setBool(_keyUseCustomMapPin, useCustomMapPin),
        if (customMapLatitude != null && customMapLatitude!.isFinite)
          prefs.setDouble(
            _keyCustomMapLat,
            customMapLatitude!.clamp(-85.0511, 85.0511).toDouble(),
          )
        else
          prefs.remove(_keyCustomMapLat),
        if (customMapLongitude != null && customMapLongitude!.isFinite)
          prefs.setDouble(
            _keyCustomMapLng,
            customMapLongitude!.clamp(-180.0, 180.0).toDouble(),
          )
        else
          prefs.remove(_keyCustomMapLng),
        prefs.setString(_keyColorFilter, colorFilter.name),
        prefs.setBool(_keyShowAnchorDistance, showAnchorDistance),
        if (customLogoBase64.isNotEmpty)
          prefs.setString(_keyCustomLogoBase64, customLogoBase64)
        else
          prefs.remove(_keyCustomLogoBase64),
        prefs.setDouble(
          _keyLogoSizePercent,
          logoSizePercent.clamp(40.0, 300.0).toDouble(),
        ),
        prefs.setBool(_keyCompassHudBackground, compassHudBackground),
        prefs.setBool(
          _keyIncludeProjectInFilename,
          includeProjectInFilename,
        ),
        prefs.setBool(_keyHasSeenOnboarding, hasSeenOnboarding),
        prefs.setBool(_keyDailyReminderEnabled, dailyReminderEnabled),
        prefs.setString(_keyAppLanguage, language.name),
        prefs.setBool(_keyCleanStampV2Migrated, true),
        prefs.setBool(_keyWhiteAccentV3Migrated, true),
        prefs.setBool(_keyCleanLevelV4Migrated, true),
        prefs.setBool(_keyCleanNoBgV5Migrated, true),
        prefs.setBool(_keyDefaultsV3Migrated, true),
        prefs.setBool(_keyDefaultsV6Migrated, true),
        prefs.setBool(_keyDefaultsV7SaveOrigOffMigrated, true),
      ]);
    } catch (e) {
      debugPrint('SettingsModel.save error: $e');
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettingsModel &&
          runtimeType == other.runtimeType &&
          showWatermark == other.showWatermark &&
          showAppName == other.showAppName &&
          appName == other.appName &&
          showDateTime == other.showDateTime &&
          showCoordinates == other.showCoordinates &&
          showAltitude == other.showAltitude &&
          showAddress == other.showAddress &&
          showHeading == other.showHeading &&
          showAccuracy == other.showAccuracy &&
          gridType == other.gridType &&
          timerSeconds == other.timerSeconds &&
          burstMode == other.burstMode &&
          intervalSeconds == other.intervalSeconds &&
          showCompassHud == other.showCompassHud &&
          activeSavedPlaceId == other.activeSavedPlaceId &&
          customDateTimeMs == other.customDateTimeMs &&
          showCustomNote == other.showCustomNote &&
          customNote == other.customNote &&
          watermarkPosition == other.watermarkPosition &&
          aspectRatio == other.aspectRatio &&
          themeMode == other.themeMode &&
          watermarkStyle == other.watermarkStyle &&
          use24HourFormat == other.use24HourFormat &&
          showSeconds == other.showSeconds &&
          showWeekday == other.showWeekday &&
          coordinateFormat == other.coordinateFormat &&
          showHash == other.showHash &&
          showSensorData == other.showSensorData &&
          showProject == other.showProject &&
          projectName == other.projectName &&
          showInspector == other.showInspector &&
          inspectorName == other.inspectorName &&
          fontScalePercent == other.fontScalePercent &&
          stampBgOpacity == other.stampBgOpacity &&
          showMiniMap == other.showMiniMap &&
          miniMapOpacity == other.miniMapOpacity &&
          miniMapSizePercent == other.miniMapSizePercent &&
          miniMapShape == other.miniMapShape &&
          miniMapPosition == other.miniMapPosition &&
          accentBarColorValue == other.accentBarColorValue &&
          shadowStyle == other.shadowStyle &&
          showLevel == other.showLevel &&
          saveOriginal == other.saveOriginal &&
          shutterSound == other.shutterSound &&
          offlineMode == other.offlineMode &&
          volumeKeyShutter == other.volumeKeyShutter &&
          mirrorFrontCamera == other.mirrorFrontCamera &&
          videoQuality == other.videoQuality &&
          photoQuality == other.photoQuality &&
          videoFps == other.videoFps &&
          videoStabilization == other.videoStabilization &&
          fieldGloveMode == other.fieldGloveMode &&
          useCustomAddress == other.useCustomAddress &&
          customAddress == other.customAddress &&
          useCustomMapPin == other.useCustomMapPin &&
          customMapLatitude == other.customMapLatitude &&
          customMapLongitude == other.customMapLongitude &&
          colorFilter == other.colorFilter &&
          showAnchorDistance == other.showAnchorDistance &&
          customLogoBase64 == other.customLogoBase64 &&
          logoSizePercent == other.logoSizePercent &&
          compassHudBackground == other.compassHudBackground &&
          includeProjectInFilename == other.includeProjectInFilename &&
          hasSeenOnboarding == other.hasSeenOnboarding &&
          dailyReminderEnabled == other.dailyReminderEnabled &&
          language == other.language;

  @override
  int get hashCode => Object.hashAll([
        showWatermark,
        showAppName,
        appName,
        showDateTime,
        showCoordinates,
        showAltitude,
        showAddress,
        showHeading,
        showAccuracy,
        gridType,
        timerSeconds,
        burstMode,
        intervalSeconds,
        showCompassHud,
        activeSavedPlaceId,
        customDateTimeMs,
        showCustomNote,
        customNote,
        watermarkPosition,
        aspectRatio,
        themeMode,
        watermarkStyle,
        use24HourFormat,
        showSeconds,
        showWeekday,
        coordinateFormat,
        showHash,
        showSensorData,
        showProject,
        projectName,
        showInspector,
        inspectorName,
        fontScalePercent,
        stampBgOpacity,
        showMiniMap,
        miniMapOpacity,
        miniMapSizePercent,
        miniMapShape,
        miniMapPosition,
        accentBarColorValue,
        shadowStyle,
        showLevel,
        saveOriginal,
        shutterSound,
        offlineMode,
        volumeKeyShutter,
        mirrorFrontCamera,
        videoQuality,
        photoQuality,
        videoFps,
        videoStabilization,
        fieldGloveMode,
        useCustomAddress,
        customAddress,
        useCustomMapPin,
        customMapLatitude,
        customMapLongitude,
        colorFilter,
        showAnchorDistance,
        customLogoBase64,
        logoSizePercent,
        compassHudBackground,
        includeProjectInFilename,
        hasSeenOnboarding,
        dailyReminderEnabled,
        language,
      ]);

  @override
  String toString() =>
      'SettingsModel(wm: $showWatermark, app: $appName, theme: ${themeMode.name}, style: $watermarkStyle, pos: ${watermarkPosition.name}, ratio: ${aspectRatio.name}, coord: ${coordinateFormat.tag})';
}

/// User-saved custom stamp preset containing style, layout, and toggle fields.
class CustomStampPreset {
  final String id;
  final String name;
  final Map<String, dynamic> stampSettings;

  const CustomStampPreset({
    required this.id,
    required this.name,
    required this.stampSettings,
  });

  /// Extracts the stamp-related fields from [s] into a serializable map.
  static Map<String, dynamic> extractStampMap(SettingsModel s) {
    return {
      'watermarkStyle': s.watermarkStyle,
      'watermarkPosition': s.watermarkPosition.name,
      'fontScalePercent': s.fontScalePercent,
      'stampBgOpacity': s.stampBgOpacity,
      'showMiniMap': s.showMiniMap,
      'miniMapOpacity': s.miniMapOpacity,
      'miniMapSizePercent': s.miniMapSizePercent,
      'miniMapShape': s.miniMapShape.name,
      'miniMapPosition': s.miniMapPosition.name,
      'accentBarColorValue': s.accentBarColorValue,
      'shadowStyle': s.shadowStyle.name,
      'showWatermark': s.showWatermark,
      'showAppName': s.showAppName,
      'showDateTime': s.showDateTime,
      'use24HourFormat': s.use24HourFormat,
      'showSeconds': s.showSeconds,
      'showWeekday': s.showWeekday,
      'showAddress': s.showAddress,
      'showCoordinates': s.showCoordinates,
      'coordinateFormat': s.coordinateFormat.name,
      'showAltitude': s.showAltitude,
      'showAccuracy': s.showAccuracy,
      'showHeading': s.showHeading,
      'showHash': s.showHash,
      'showSensorData': s.showSensorData,
      'showAnchorDistance': s.showAnchorDistance,
      'showProject': s.showProject,
      'showInspector': s.showInspector,
      'showCustomNote': s.showCustomNote,
      'logoSizePercent': s.logoSizePercent,
    };
  }

  /// Applies this preset's stamp fields onto [current] without overwriting
  /// unrelated camera/app preferences or project/inspector text.
  SettingsModel applyTo(SettingsModel current) {
    final merged = Map<String, dynamic>.from(current.toMap())
      ..addAll(stampSettings);
    return SettingsModel.fromMap(merged);
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'stampSettings': stampSettings,
      };

  factory CustomStampPreset.fromMap(Map<String, dynamic> map) {
    final rawId = map['id'];
    final rawName = map['name'];
    final rawSettings = map['stampSettings'];
    return CustomStampPreset(
      id: rawId is String && rawId.isNotEmpty
          ? rawId
          : DateTime.now().microsecondsSinceEpoch.toString(),
      name: rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : AppStrings.t('Mẫu tùy chỉnh', 'Custom preset'),
      stampSettings: rawSettings is Map
          ? Map<String, dynamic>.from(rawSettings)
          : const {},
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomStampPreset &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          mapEquals(stampSettings, other.stampSettings);

  @override
  int get hashCode => Object.hash(
        id,
        name,
        Object.hashAllUnordered(
          stampSettings.entries.map((e) => Object.hash(e.key, e.value)),
        ),
      );
}

/// Global observable controller for settings state with serialized persistence.
class SettingsController extends ChangeNotifier {
  static const String _keyCustomStampPresets = 'fulook_custom_stamp_presets';
  static final SettingsController instance = SettingsController._();
  SettingsController._();

  SettingsModel _settings = const SettingsModel();
  bool _isLoaded = false;
  Future<void> _saveQueue = Future<void>.value();
  bool _saveInFlight = false;
  Timer? _saveQueueTimeoutTimer;
  Timer? _saveDebounceTimer;
  SettingsModel? _pendingSaveSnapshot;
  Future<void>? _probeInFlight;
  Timer? _probeTimeoutTimer;
  Completer<Map<String, dynamic>?>? _probeCompleter;
  int _mutationEpoch = 0;
  static const MethodChannel _cameraLensChannel =
      MethodChannel('com.fulook.fulook/camera_lens');
  Map<String, Set<VideoQualityPreset>> _cameraVideoCapabilities = const {};
  String? _activeCameraId;
  bool _hasVideoCapabilityProbe = false;
  List<CustomStampPreset> _customPresets = const [];

  SettingsModel get settings => _settings;
  bool get isLoaded => _isLoaded;
  bool get hasVideoCapabilityProbe => _hasVideoCapabilityProbe;
  List<CustomStampPreset> get customPresets => List.unmodifiable(_customPresets);

  static bool get isVolumeShutterSupportedPlatform =>
      defaultTargetPlatform == TargetPlatform.android;
  static bool get isShutterSoundSupportedPlatform =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  Future<Map<String, bool>> getHardwareFlashCapabilities() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const {};
    }
    try {
      final raw = await _cameraLensChannel
          .invokeMapMethod<String, dynamic>('getFlashCapabilities')
          .timeout(const Duration(milliseconds: 500));
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          entry.key: entry.value == true,
      };
    } catch (_) {
      return const {};
    }
  }

  Set<VideoQualityPreset> get supportedVideoQualities {
    if (!_hasVideoCapabilityProbe) {
      return VideoQualityPreset.values.toSet();
    }
    if (_activeCameraId != null) {
      final exact = _cameraVideoCapabilities[_activeCameraId!];
      if (exact != null && exact.isNotEmpty) return exact;
    }
    if (_cameraVideoCapabilities.isEmpty) {
      return VideoQualityPreset.values.toSet();
    }
    final union = <VideoQualityPreset>{};
    for (final s in _cameraVideoCapabilities.values) {
      union.addAll(s);
    }
    return union.isEmpty ? {VideoQualityPreset.hd720} : union;
  }

  VideoQualityPreset get maxSupportedVideoQuality {
    final supported = supportedVideoQualities;
    if (supported.contains(VideoQualityPreset.uhd4k)) {
      return VideoQualityPreset.uhd4k;
    }
    if (supported.contains(VideoQualityPreset.fhd1080)) {
      return VideoQualityPreset.fhd1080;
    }
    return VideoQualityPreset.hd720;
  }

  bool isVideoQualitySupported(VideoQualityPreset preset) =>
      supportedVideoQualities.contains(preset);

  VideoQualityPreset clampVideoQuality(VideoQualityPreset desired) {
    final supported = supportedVideoQualities;
    if (supported.contains(desired)) return desired;
    final candidates = switch (desired) {
      VideoQualityPreset.uhd4k => const [
          VideoQualityPreset.uhd4k,
          VideoQualityPreset.fhd1080,
          VideoQualityPreset.hd720,
        ],
      VideoQualityPreset.fhd1080 => const [
          VideoQualityPreset.fhd1080,
          VideoQualityPreset.hd720,
        ],
      VideoQualityPreset.hd720 => const [
          VideoQualityPreset.hd720,
          VideoQualityPreset.fhd1080,
        ],
    };
    for (final c in candidates) {
      if (supported.contains(c)) return c;
    }
    return maxSupportedVideoQuality;
  }

  Future<void> setCameraVideoCapabilities(
    Map<String, Set<VideoQualityPreset>> map, {
    String? activeCameraId,
  }) async {
    _cameraVideoCapabilities = {
      for (final e in map.entries)
        e.key: Set<VideoQualityPreset>.unmodifiable(
          e.value.isEmpty ? {VideoQualityPreset.hd720} : e.value,
        ),
    };
    if (activeCameraId != null) {
      _activeCameraId = activeCameraId;
    }
    _hasVideoCapabilityProbe = _cameraVideoCapabilities.isNotEmpty;
    final clamped = clampVideoQuality(_settings.videoQuality);
    if (clamped != _settings.videoQuality) {
      await updateSettings(videoQuality: clamped);
    } else {
      notifyListeners();
    }
  }

  Future<void> setActiveCameraId(String? cameraId) async {
    if (_activeCameraId == cameraId) return;
    _activeCameraId = cameraId;
    if (_hasVideoCapabilityProbe) {
      final clamped = clampVideoQuality(_settings.videoQuality);
      if (clamped != _settings.videoQuality) {
        await updateSettings(videoQuality: clamped);
        return;
      }
    }
    notifyListeners();
  }

  /// Learns the hardware resolution ceiling dynamically from the initialized
  /// stream size (used on Web or fallback platforms without CameraManager).
  Future<VideoQualityPreset?> recordObservedVideoCeiling({
    required String cameraId,
    required VideoQualityPreset attemptedQuality,
    required int actualShortPx,
  }) async {
    Set<VideoQualityPreset>? inferred;
    if (attemptedQuality == VideoQualityPreset.uhd4k && actualShortPx < 2000) {
      inferred = actualShortPx >= 1000
          ? const {VideoQualityPreset.hd720, VideoQualityPreset.fhd1080}
          : const {VideoQualityPreset.hd720};
    } else if (attemptedQuality == VideoQualityPreset.fhd1080 &&
        actualShortPx < 1000) {
      inferred = const {VideoQualityPreset.hd720};
    }
    if (inferred == null) return null;

    final updatedMap =
        Map<String, Set<VideoQualityPreset>>.from(_cameraVideoCapabilities);
    updatedMap[cameraId] = inferred;
    await setCameraVideoCapabilities(updatedMap, activeCameraId: cameraId);
    return clampVideoQuality(attemptedQuality);
  }

  Future<void> probeHardwareVideoCapabilitiesIfNeeded() async {
    if (_hasVideoCapabilityProbe ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final inFlight = _probeInFlight;
    if (inFlight != null) {
      return inFlight;
    }
    final future = _runHardwareVideoCapabilityProbe();
    _probeInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_probeInFlight, future)) {
        _probeInFlight = null;
      }
    }
  }

  /// Cancel any in-flight hardware video capability probe timer/completer.
  void cancelHardwareVideoCapabilityProbe() {
    _probeTimeoutTimer?.cancel();
    _probeTimeoutTimer = null;
    final completer = _probeCompleter;
    _probeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(const <String, dynamic>{});
    }
    _probeInFlight = null;
  }

  Future<void> _runHardwareVideoCapabilityProbe() async {
    final completer = Completer<Map<String, dynamic>?>();
    _probeCompleter = completer;
    _probeTimeoutTimer?.cancel();
    late final Timer timeoutTimer;
    timeoutTimer = Timer(const Duration(milliseconds: 1200), () {
      if (identical(_probeTimeoutTimer, timeoutTimer)) {
        _probeTimeoutTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(const <String, dynamic>{});
      }
    });
    _probeTimeoutTimer = timeoutTimer;
    _cameraLensChannel
        .invokeMapMethod<String, dynamic>('getVideoQualityCapabilities')
        .then((raw) {
      if (identical(_probeTimeoutTimer, timeoutTimer)) {
        timeoutTimer.cancel();
        _probeTimeoutTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(raw);
      }
    }).catchError((Object _) {
      if (identical(_probeTimeoutTimer, timeoutTimer)) {
        timeoutTimer.cancel();
        _probeTimeoutTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(const <String, dynamic>{});
      }
    });

    try {
      final raw = await completer.future;
      if (!identical(_probeCompleter, completer) || raw == null || raw.isEmpty) {
        return;
      }
      final parsed = <String, Set<VideoQualityPreset>>{};
      for (final entry in raw.entries) {
        final rawList = entry.value;
        if (rawList is! List) continue;
        final set = <VideoQualityPreset>{};
        for (final item in rawList) {
          for (final preset in VideoQualityPreset.values) {
            if (preset.name == item?.toString()) {
              set.add(preset);
              break;
            }
          }
        }
        if (set.isNotEmpty) {
          parsed[entry.key] = set;
        }
      }
      if (parsed.isNotEmpty) {
        await setCameraVideoCapabilities(parsed, activeCameraId: _activeCameraId);
      }
    } catch (_) {
    } finally {
      if (identical(_probeTimeoutTimer, timeoutTimer)) {
        timeoutTimer.cancel();
        _probeTimeoutTimer = null;
      }
      if (identical(_probeCompleter, completer)) {
        _probeCompleter = null;
      }
    }
  }

  @visibleForTesting
  void debugSetVideoQualityCapabilities(
    Map<String, Set<VideoQualityPreset>> map, {
    String? activeCameraId,
  }) {
    _cameraVideoCapabilities = {
      for (final e in map.entries)
        e.key: Set<VideoQualityPreset>.unmodifiable(
          e.value.isEmpty ? {VideoQualityPreset.hd720} : e.value,
        ),
    };
    _activeCameraId = activeCameraId;
    _hasVideoCapabilityProbe = map.isNotEmpty;
    if (_hasVideoCapabilityProbe) {
      final clamped = clampVideoQuality(_settings.videoQuality);
      if (clamped != _settings.videoQuality) {
        _mutationEpoch++;
        _settings = _settings.copyWith(videoQuality: clamped);
      }
    }
    notifyListeners();
  }

  /// Load persisted settings after waiting for any pending/in-flight save to flush.
  Future<void> load() async {
    final startEpoch = _mutationEpoch;
    await flushSave();
    if (_mutationEpoch != startEpoch || _pendingSaveSnapshot != null) {
      _isLoaded = true;
      return;
    }
    final results = await Future.wait<Object>([
      SettingsModel.load(),
      _loadCustomPresets(),
    ]);
    final loaded = results[0] as SettingsModel;
    final loadedPresets = results[1] as List<CustomStampPreset>;
    if (_mutationEpoch != startEpoch || _pendingSaveSnapshot != null) {
      _isLoaded = true;
      return;
    }
    final changed = loaded != _settings ||
        !listEquals(loadedPresets, _customPresets) ||
        !_isLoaded;
    _settings = loaded;
    _customPresets = loadedPresets;
    _isLoaded = true;
    AppStrings.updateFromLanguage(_settings.language);
    if (changed) {
      notifyListeners();
    }
  }

  /// Alias for [load] for callers that initialize the controller.
  Future<void> init() => load();

  Future<List<CustomStampPreset>> _loadCustomPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyCustomStampPresets);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => CustomStampPreset.fromMap(Map<String, dynamic>.from(m)))
          .toList();
    } catch (e) {
      debugPrint('SettingsController._loadCustomPresets error: $e');
      return const [];
    }
  }

  Future<void> _persistCustomPresets() async {
    final snapshot = _customPresets;
    await _enqueueSaveTask(() async {
      if (!identical(snapshot, _customPresets)) return;
      try {
        final prefs = await SharedPreferences.getInstance();
        final encoded = jsonEncode(snapshot.map((p) => p.toMap()).toList());
        await prefs.setString(_keyCustomStampPresets, encoded);
      } catch (e) {
        debugPrint('SettingsController._persistCustomPresets error: $e');
      }
    });
  }

  /// Save current stamp settings as a named custom preset and persist to disk.
  Future<CustomStampPreset> saveCustomPreset(String name) async {
    final cleanName = name.trim().isNotEmpty
        ? name.trim()
        : AppStrings.t('Mẫu tùy chỉnh', 'Custom preset');
    final preset = CustomStampPreset(
      id: 'preset_${DateTime.now().microsecondsSinceEpoch}',
      name: cleanName,
      stampSettings: CustomStampPreset.extractStampMap(_settings),
    );
    _mutationEpoch++;
    _customPresets = [..._customPresets, preset];
    notifyListeners();
    await _persistCustomPresets();
    return preset;
  }

  /// Apply a saved custom preset by [id] to the current settings.
  Future<bool> applyCustomPreset(String id) async {
    final idx = _customPresets.indexWhere((p) => p.id == id);
    if (idx < 0) return false;
    await update(_customPresets[idx].applyTo(_settings));
    return true;
  }

  /// Delete a saved custom preset by [id] and persist to disk.
  Future<bool> deleteCustomPreset(String id) async {
    final before = _customPresets.length;
    final next = _customPresets.where((p) => p.id != id).toList();
    if (next.length == before) return false;
    _mutationEpoch++;
    _customPresets = next;
    notifyListeners();
    await _persistCustomPresets();
    return true;
  }

  Future<void> _enqueueSaveTask(Future<void> Function() task) async {
    Future<void> prevQueue = _saveQueue;
    if (_saveInFlight) {
      final gate = Completer<void>();
      _saveQueueTimeoutTimer?.cancel();
      late final Timer timeoutTimer;
      timeoutTimer = Timer(const Duration(seconds: 2), () {
        if (identical(_saveQueueTimeoutTimer, timeoutTimer)) {
          _saveQueueTimeoutTimer = null;
        }
        if (!gate.isCompleted) {
          gate.complete();
        }
      });
      _saveQueueTimeoutTimer = timeoutTimer;
      unawaited(_saveQueue.whenComplete(() {
        timeoutTimer.cancel();
        if (identical(_saveQueueTimeoutTimer, timeoutTimer)) {
          _saveQueueTimeoutTimer = null;
        }
        if (!gate.isCompleted) {
          gate.complete();
        }
      }));
      prevQueue = gate.future;
    }

    final future = prevQueue.then((_) => task());
    final trackedQueue = future.catchError((_) {});
    _saveQueue = trackedQueue;
    _saveInFlight = true;
    unawaited(trackedQueue.whenComplete(() {
      if (identical(_saveQueue, trackedQueue)) {
        _saveInFlight = false;
      }
    }));
    await future;
  }

  /// Flush any debounced settings write to [SharedPreferences] immediately.
  Future<void> flushSave() async {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    final snapshot = _pendingSaveSnapshot;
    _pendingSaveSnapshot = null;
    if (snapshot == null) {
      if (!_saveInFlight) return;
      final queued = _saveQueue;
      bool timedOut = false;
      await queued.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          timedOut = true;
        },
      );
      if (timedOut && identical(_saveQueue, queued)) {
        _saveInFlight = false;
        _saveQueue = Future<void>.value();
      }
      return;
    }

    await _enqueueSaveTask(() async {
      if (!identical(snapshot, _settings)) return;
      await snapshot.save();
    });
  }

  /// Replace settings, notify listeners immediately, and debounce disk persistence
  /// (180ms) unless [immediate] is true so slider drags never stall on async I/O.
  Future<void> update(SettingsModel newSettings, {bool immediate = false}) async {
    if (newSettings == _settings) return;
    _mutationEpoch++;
    _settings = newSettings;
    notifyListeners();

    _pendingSaveSnapshot = _settings;
    if (immediate) {
      await flushSave();
      return;
    }

    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(const Duration(milliseconds: 180), () {
      _saveDebounceTimer = null;
      unawaited(flushSave());
    });
  }

  /// Partially update settings and persist.
  Future<void> updateSettings({
    bool? showWatermark,
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    bool? showHeading,
    bool? showAccuracy,
    bool? showGrid,
    GridOverlayType? gridType,
    int? timerSeconds,
    bool? burstMode,
    int? intervalSeconds,
    bool? showCompassHud,
    String? activeSavedPlaceId,
    bool clearActiveSavedPlaceId = false,
    int? customDateTimeMs,
    bool clearCustomDateTime = false,
    bool? showCustomNote,
    String? customNote,
    WatermarkPosition? watermarkPosition,
    CameraAspectRatio? aspectRatio,
    FulookThemeMode? themeMode,
    int? watermarkStyle,
    bool? use24HourFormat,
    bool? showSeconds,
    bool? showWeekday,
    CoordinateFormat? coordinateFormat,
    bool? showHash,
    bool? showSensorData,
    bool? showProject,
    String? projectName,
    bool? showInspector,
    String? inspectorName,
    double? fontScalePercent,
    double? stampBgOpacity,
    bool? showMiniMap,
    double? miniMapOpacity,
    double? miniMapSizePercent,
    MiniMapShape? miniMapShape,
    WatermarkPosition? miniMapPosition,
    int? accentBarColorValue,
    WatermarkShadowStyle? shadowStyle,
    bool? showLevel,
    bool? saveOriginal,
    bool? shutterSound,
    bool? offlineMode,
    bool? volumeKeyShutter,
    bool? mirrorFrontCamera,
    VideoQualityPreset? videoQuality,
    PhotoQualityPreset? photoQuality,
    int? videoFps,
    bool? videoStabilization,
    bool? fieldGloveMode,
    bool? useCustomAddress,
    String? customAddress,
    bool? useCustomMapPin,
    double? customMapLatitude,
    double? customMapLongitude,
    bool clearCustomMapPin = false,
    CameraFilterPreset? colorFilter,
    bool? showAnchorDistance,
    String? customLogoBase64,
    double? logoSizePercent,
    bool? compassHudBackground,
    bool? includeProjectInFilename,
    bool? hasSeenOnboarding,
    bool? dailyReminderEnabled,
    AppLanguage? language,
  }) async {
    final updated = _settings.copyWith(
      showWatermark: showWatermark,
      showAppName: showAppName,
      appName: 'FULOOK',
      showDateTime: showDateTime,
      showCoordinates: showCoordinates,
      showAltitude: showAltitude,
      showAddress: showAddress,
      showHeading: showHeading,
      showAccuracy: showAccuracy,
      showGrid: showGrid,
      gridType: gridType,
      timerSeconds: timerSeconds,
      burstMode: burstMode,
      intervalSeconds: intervalSeconds,
      showCompassHud: showCompassHud,
      activeSavedPlaceId: activeSavedPlaceId,
      clearActiveSavedPlaceId: clearActiveSavedPlaceId,
      customDateTimeMs: customDateTimeMs,
      clearCustomDateTime: clearCustomDateTime,
      showCustomNote: showCustomNote,
      customNote: customNote,
      watermarkPosition: watermarkPosition,
      aspectRatio: aspectRatio,
      themeMode: themeMode,
      watermarkStyle: watermarkStyle,
      use24HourFormat: use24HourFormat,
      showSeconds: showSeconds,
      showWeekday: showWeekday,
      coordinateFormat: coordinateFormat,
      showHash: showHash,
      showSensorData: showSensorData,
      showProject: showProject,
      projectName: projectName,
      showInspector: showInspector,
      inspectorName: inspectorName,
      fontScalePercent: fontScalePercent,
      stampBgOpacity: stampBgOpacity,
      showMiniMap: showMiniMap,
      miniMapOpacity: miniMapOpacity,
      miniMapSizePercent: miniMapSizePercent,
      miniMapShape: miniMapShape,
      miniMapPosition: miniMapPosition,
      accentBarColorValue: accentBarColorValue,
      shadowStyle: shadowStyle,
      showLevel: showLevel,
      saveOriginal: saveOriginal,
      shutterSound: shutterSound,
      offlineMode: offlineMode,
      volumeKeyShutter: volumeKeyShutter,
      mirrorFrontCamera: mirrorFrontCamera,
      videoQuality: videoQuality,
      photoQuality: photoQuality,
      videoFps: videoFps,
      videoStabilization: videoStabilization,
      fieldGloveMode: fieldGloveMode,
      useCustomAddress: useCustomAddress,
      customAddress: customAddress,
      useCustomMapPin: useCustomMapPin,
      customMapLatitude: customMapLatitude,
      customMapLongitude: customMapLongitude,
      clearCustomMapPin: clearCustomMapPin,
      colorFilter: colorFilter,
      showAnchorDistance: showAnchorDistance,
      customLogoBase64: customLogoBase64,
      logoSizePercent: logoSizePercent,
      compassHudBackground: compassHudBackground,
      includeProjectInFilename: includeProjectInFilename,
      hasSeenOnboarding: hasSeenOnboarding,
      dailyReminderEnabled: dailyReminderEnabled,
      language: language,
    );
    await update(updated);
    if (shutterSound != null &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      // Flush shutter sound preference non-blockingly so native iOS
      // camera_avfoundation reads the updated UserDefaults immediately.
      unawaited(flushSave());
    }
  }

  /// Mark whether the user has completed or skipped the onboarding guide.
  Future<void> setHasSeenOnboarding(bool value) =>
      update(_settings.copyWith(hasSeenOnboarding: value), immediate: true);

  /// Toggle the daily 21:00 reminder setting immediately.
  Future<void> setDailyReminderEnabled(bool value) async {
    await update(
      _settings.copyWith(dailyReminderEnabled: value),
      immediate: true,
    );
    await DailyReminderService.instance
        .setEnabled(value)
        .timeout(const Duration(seconds: 2), onTimeout: () {})
        .catchError((Object _) {});
  }

  /// Change the active app language, sync resolved locale to native prefs, and
  /// reschedule the 21:00 reminder in the new language.
  Future<void> setLanguage(AppLanguage language) async {
    AppStrings.updateFromLanguage(language);
    await update(_settings.copyWith(language: language), immediate: true);
    await AppStrings.syncResolvedLanguageToPrefs();
    unawaited(
      DailyReminderService.instance
          .refreshAndReschedule()
          .catchError((Object _) {}),
    );
  }

  /// Reset all settings back to factory defaults and persist immediately.
  Future<void> resetToDefaults() async {
    final languageChanged = _settings.language != AppLanguage.system;
    await update(const SettingsModel(), immediate: true);
    if (languageChanged) {
      AppStrings.updateFromLanguage(AppLanguage.system);
      await AppStrings.syncResolvedLanguageToPrefs();
      unawaited(
        DailyReminderService.instance
            .refreshAndReschedule()
            .catchError((Object _) {}),
      );
    }
    unawaited(
      DailyReminderService.instance
          .setEnabled(const SettingsModel().dailyReminderEnabled)
          .catchError((Object _) {}),
    );
  }

  /// Synchronously reset in-memory state and queue for isolated unit/widget tests.
  @visibleForTesting
  void debugResetForTest() {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    _saveQueueTimeoutTimer?.cancel();
    _saveQueueTimeoutTimer = null;
    _saveInFlight = false;
    _pendingSaveSnapshot = null;
    _mutationEpoch++;
    _settings = const SettingsModel();
    _isLoaded = false;
    _saveQueue = Future<void>.value();
    cancelHardwareVideoCapabilityProbe();
    _probeInFlight = null;
    _cameraVideoCapabilities = const {};
    _activeCameraId = null;
    _hasVideoCapabilityProbe = false;
    _customPresets = const [];
  }
}
