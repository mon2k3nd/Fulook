import 'dart:async';
import 'dart:convert';
import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/fulook_theme.dart';

/// Supported viewfinder composition grid overlay types.
enum GridOverlayType {
  none,
  thirds,
  crosshair;

  String get displayName {
    switch (this) {
      case GridOverlayType.none:
        return 'Tắt';
      case GridOverlayType.thirds:
        return '3×3';
      case GridOverlayType.crosshair:
        return 'Tâm điểm';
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
        return 'Góc trái dưới';
      case WatermarkPosition.bottomRight:
        return 'Góc phải dưới';
      case WatermarkPosition.topLeft:
        return 'Góc trái trên';
      case WatermarkPosition.topRight:
        return 'Góc phải trên';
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
        return 'Đầy màn';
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
        return 'Thập phân (DEC)';
      case CoordinateFormat.dms:
        return 'Độ Phút Giây (DMS)';
      case CoordinateFormat.utm:
        return 'Lưới chiếu (UTM)';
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
        return 'Mềm';
      case WatermarkShadowStyle.crisp:
        return 'Nét rõ';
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
        return 'Gốc';
      case CameraFilterPreset.vivid:
        return 'Rõ nét';
      case CameraFilterPreset.document:
        return 'Tài liệu';
      case CameraFilterPreset.night:
        return 'Sáng đêm';
      case CameraFilterPreset.warm:
        return 'Phim dịu';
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
  static const List<String> watermarkStyleNames = [
    'Hiện đại',
    'Tối giản',
    'Kỹ thuật',
    'Nghiệm thu',
    'Bản đồ mini',
  ];

  static const List<int> accentPaletteValues = [
    0xFFFFFFFF,
    0xFFFBBF24,
    0xFF38BDF8,
    0xFF10B981,
    0xFFF43F5E,
  ];

  final bool showWatermark;
  final bool showAppName;
  final String appName;
  final bool showDateTime;
  final bool showCoordinates;
  final bool showAltitude;
  final bool showAddress;
  final bool showHeading;
  final bool showAccuracy;
  final GridOverlayType gridType;
  final int timerSeconds;
  final bool touchToCapture;
  final bool burstMode;
  final int intervalSeconds;
  final bool showCompassHud;
  final String? activeSavedPlaceId;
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
  final int accentBarColorValue;
  final WatermarkShadowStyle shadowStyle;
  final bool showLevel;
  final bool saveOriginal;
  final bool shutterSound;
  final bool offlineMode;
  final bool volumeKeyShutter;
  final bool mirrorFrontCamera;
  final VideoQualityPreset videoQuality;
  final bool useCustomAddress;
  final String customAddress;
  final CameraFilterPreset colorFilter;
  final bool showCounter;
  final int photoCounter;
  final bool showAnchorDistance;
  final String customLogoBase64;
  final double logoSizePercent;
  final bool compassHudBackground;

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
    this.touchToCapture = false,
    this.burstMode = false,
    this.intervalSeconds = 0,
    this.showCompassHud = false,
    this.activeSavedPlaceId,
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
    this.showHash = false,
    this.showSensorData = false,
    this.showProject = false,
    this.projectName = '',
    this.showInspector = false,
    this.inspectorName = '',
    this.fontScalePercent = 100.0,
    this.stampBgOpacity = 0.0,
    this.accentBarColorValue = 0xFFFFFFFF,
    this.shadowStyle = WatermarkShadowStyle.soft,
    this.showLevel = false,
    this.saveOriginal = true,
    this.shutterSound = true,
    this.offlineMode = true,
    this.volumeKeyShutter = true,
    this.mirrorFrontCamera = true,
    this.videoQuality = VideoQualityPreset.fhd1080,
    bool useCustomAddress = false,
    String customAddress = '',
    this.colorFilter = CameraFilterPreset.none,
    this.showCounter = false,
    this.photoCounter = 1,
    this.showAnchorDistance = false,
    this.customLogoBase64 = '',
    this.logoSizePercent = 100.0,
    this.compassHudBackground = false,
  })  : useCustomAddress = false,
        customAddress = '';

  /// Backward-compatible boolean view of [gridType].
  bool get showGrid => gridType != GridOverlayType.none;

  String get watermarkStyleDisplayName =>
      watermarkStyleNames[watermarkStyle.clamp(0, watermarkStyleNames.length - 1)];

  /// Address is strictly automatic GPS-only (manual override is disabled).
  String effectiveAddress(String? gpsAddress) => gpsAddress ?? '';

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
  static const String _keyTouchToCapture = 'fulook_touch_to_capture';
  static const String _keyBurstMode = 'fulook_burst_mode';
  static const String _keyIntervalSeconds = 'fulook_interval_seconds';
  static const String _keyShowCompassHud = 'fulook_show_compass_hud';
  static const String _keyActiveSavedPlaceId = 'fulook_active_saved_place_id';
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
  static const String _keyAccentBarColorValue = 'fulook_accent_bar_color';
  static const String _keyShadowStyle = 'fulook_shadow_style';
  static const String _keyShowLevel = 'fulook_show_level';
  static const String _keySaveOriginal = 'fulook_save_original';
  static const String _keyShutterSound = 'fulook_shutter_sound';
  static const String _keyOfflineMode = 'fulook_offline_mode';
  static const String _keyVolumeKeyShutter = 'fulook_volume_key_shutter';
  static const String _keyMirrorFrontCamera = 'fulook_mirror_front_camera';
  static const String _keyVideoQuality = 'fulook_video_quality';
  static const String _keyUseCustomAddress = 'fulook_use_custom_address';
  static const String _keyCustomAddress = 'fulook_custom_address';
  static const String _keyColorFilter = 'fulook_color_filter';
  static const String _keyShowCounter = 'fulook_show_counter';
  static const String _keyPhotoCounter = 'fulook_photo_counter';
  static const String _keyShowAnchorDistance = 'fulook_show_anchor_distance';
  static const String _keyCustomLogoBase64 = 'fulook_custom_logo_b64';
  static const String _keyLogoSizePercent = 'fulook_logo_size_percent';
  static const String _keyCompassHudBackground = 'fulook_compass_hud_bg';

  static double _clampFiniteDouble(
    double? value,
    double fallback,
    double min,
    double max,
  ) {
    final v = (value != null && value.isFinite) ? value : fallback;
    return v.clamp(min, max).toDouble();
  }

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
    bool? touchToCapture,
    bool? burstMode,
    int? intervalSeconds,
    bool? showCompassHud,
    String? activeSavedPlaceId,
    bool clearActiveSavedPlaceId = false,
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
    int? accentBarColorValue,
    WatermarkShadowStyle? shadowStyle,
    bool? showLevel,
    bool? saveOriginal,
    bool? shutterSound,
    bool? offlineMode,
    bool? volumeKeyShutter,
    bool? mirrorFrontCamera,
    VideoQualityPreset? videoQuality,
    bool? useCustomAddress,
    String? customAddress,
    CameraFilterPreset? colorFilter,
    bool? showCounter,
    int? photoCounter,
    bool? showAnchorDistance,
    String? customLogoBase64,
    double? logoSizePercent,
    bool? compassHudBackground,
  }) {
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
      touchToCapture: touchToCapture ?? this.touchToCapture,
      burstMode: burstMode ?? this.burstMode,
      intervalSeconds: (intervalSeconds ?? this.intervalSeconds).clamp(0, 60),
      showCompassHud: showCompassHud ?? this.showCompassHud,
      activeSavedPlaceId: clearActiveSavedPlaceId
          ? null
          : (activeSavedPlaceId ?? this.activeSavedPlaceId),
      showCustomNote: showCustomNote ?? this.showCustomNote,
      customNote: customNote ?? this.customNote,
      watermarkPosition: watermarkPosition ?? this.watermarkPosition,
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
      accentBarColorValue: accentBarColorValue ?? this.accentBarColorValue,
      shadowStyle: shadowStyle ?? this.shadowStyle,
      showLevel: showLevel ?? this.showLevel,
      saveOriginal: saveOriginal ?? this.saveOriginal,
      shutterSound: shutterSound ?? this.shutterSound,
      offlineMode: offlineMode ?? this.offlineMode,
      volumeKeyShutter: volumeKeyShutter ?? this.volumeKeyShutter,
      mirrorFrontCamera: mirrorFrontCamera ?? this.mirrorFrontCamera,
      videoQuality: videoQuality ?? this.videoQuality,
      useCustomAddress: false,
      customAddress: '',
      colorFilter: colorFilter ?? this.colorFilter,
      showCounter: showCounter ?? this.showCounter,
      photoCounter: (photoCounter ?? this.photoCounter).clamp(1, 999999),
      showAnchorDistance: showAnchorDistance ?? this.showAnchorDistance,
      customLogoBase64: customLogoBase64 ?? this.customLogoBase64,
      logoSizePercent: _clampFiniteDouble(
        logoSizePercent,
        this.logoSizePercent,
        40.0,
        300.0,
      ),
      compassHudBackground: compassHudBackground ?? this.compassHudBackground,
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
      'touchToCapture': touchToCapture,
      'burstMode': burstMode,
      'intervalSeconds': intervalSeconds,
      'showCompassHud': showCompassHud,
      'activeSavedPlaceId': activeSavedPlaceId,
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
      'accentBarColorValue': accentBarColorValue,
      'shadowStyle': shadowStyle.name,
      'showLevel': showLevel,
      'saveOriginal': saveOriginal,
      'shutterSound': shutterSound,
      'offlineMode': offlineMode,
      'volumeKeyShutter': volumeKeyShutter,
      'mirrorFrontCamera': mirrorFrontCamera,
      'videoQuality': videoQuality.name,
      'useCustomAddress': false,
      'customAddress': '',
      'colorFilter': colorFilter.name,
      'showCounter': showCounter,
      'photoCounter': photoCounter,
      'showAnchorDistance': showAnchorDistance,
      'customLogoBase64': customLogoBase64,
      'logoSizePercent': logoSizePercent,
      'compassHudBackground': compassHudBackground,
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
      touchToCapture: readBool('touchToCapture', false),
      burstMode: readBool('burstMode', false),
      intervalSeconds: readInt('intervalSeconds', 0, min: 0, max: 60),
      showCompassHud: readBool('showCompassHud', false),
      activeSavedPlaceId: parsedSavedPlaceId,
      showCustomNote: readBool('showCustomNote', false),
      customNote: readString('customNote', ''),
      watermarkPosition: WatermarkPosition.values.firstWhere(
        (e) => e.name == map['watermarkPosition'],
        orElse: () => WatermarkPosition.bottomLeft,
      ),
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
      showHash: readBool('showHash', false),
      showSensorData: readBool('showSensorData', false),
      showProject: readBool('showProject', false),
      projectName: readString('projectName', ''),
      showInspector: readBool('showInspector', false),
      inspectorName: readString('inspectorName', ''),
      fontScalePercent:
          readDouble('fontScalePercent', 100.0, min: 60.0, max: 180.0),
      stampBgOpacity:
          readDouble('stampBgOpacity', 0.0, min: 0.0, max: 0.65),
      accentBarColorValue: readInt('accentBarColorValue', 0xFFFFFFFF),
      shadowStyle: WatermarkShadowStyle.values.firstWhere(
        (e) => e.name == map['shadowStyle'],
        orElse: () => WatermarkShadowStyle.soft,
      ),
      showLevel: readBool('showLevel', false),
      saveOriginal: readBool('saveOriginal', true),
      shutterSound: readBool('shutterSound', true),
      offlineMode: readBool('offlineMode', true),
      volumeKeyShutter: readBool('volumeKeyShutter', true),
      mirrorFrontCamera: readBool('mirrorFrontCamera', true),
      videoQuality: VideoQualityPreset.values.firstWhere(
        (e) => e.name == map['videoQuality'],
        orElse: () => VideoQualityPreset.fhd1080,
      ),
      useCustomAddress: false,
      customAddress: '',
      colorFilter: CameraFilterPreset.values.firstWhere(
        (e) => e.name == map['colorFilter'],
        orElse: () => CameraFilterPreset.none,
      ),
      showCounter: readBool('showCounter', false),
      photoCounter: readInt('photoCounter', 1, min: 1, max: 999999),
      showAnchorDistance: readBool('showAnchorDistance', false),
      customLogoBase64: readString('customLogoBase64', ''),
      logoSizePercent:
          readDouble('logoSizePercent', 100.0, min: 40.0, max: 300.0),
      compassHudBackground: readBool('compassHudBackground', false),
    );
  }

  String toJson() => jsonEncode(toMap());

  factory SettingsModel.fromJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is Map<String, dynamic>) {
      return SettingsModel.fromMap(decoded);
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

      final rawShowCoordinates = readBool(_keyShowCoordinates, false);
      final rawShowAltitude = readBool(_keyShowAltitude, false);
      final rawShowHeading = readBool(_keyShowHeading, false);
      final rawShowAccuracy = readBool(_keyShowAccuracy, false);
      final rawShowHash = readBool(_keyShowHash, false);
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
            prefs.setBool(_keyShowHash, false),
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

      if (prefs.containsKey(_keyUseCustomAddress) ||
          prefs.containsKey(_keyCustomAddress)) {
        try {
          await Future.wait([
            prefs.remove(_keyUseCustomAddress),
            prefs.remove(_keyCustomAddress),
          ]);
        } catch (_) {}
      }

      return SettingsModel(
        showWatermark: readBool(_keyShowWatermark, true),
        showAppName: readBool(_keyShowAppName, true),
        appName: readString(_keyAppName, 'FULOOK'),
        showDateTime: readBool(_keyShowDateTime, true),
        showCoordinates: migratedShowCoordinates,
        showAltitude: migratedShowAltitude,
        showAddress: readBool(_keyShowAddress, true),
        showHeading: migratedShowHeading,
        showAccuracy: migratedShowAccuracy,
        gridType: loadedGridType,
        timerSeconds: readInt(_keyTimerSeconds, 0, min: 0, max: 60),
        touchToCapture: readBool(_keyTouchToCapture, false),
        burstMode: readBool(_keyBurstMode, false),
        intervalSeconds: readInt(_keyIntervalSeconds, 0, min: 0, max: 60),
        showCompassHud: readBool(_keyShowCompassHud, false),
        activeSavedPlaceId: loadedSavedPlaceId,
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
        showHash: migratedShowHash,
        showSensorData: readBool(_keyShowSensorData, false),
        showProject: migratedShowProject,
        projectName: migratedProjectName,
        showInspector: readBool(_keyShowInspector, false),
        inspectorName: readString(_keyInspectorName, ''),
        fontScalePercent:
            readDouble(_keyFontScalePercent, 100.0, min: 60.0, max: 180.0),
        stampBgOpacity: finalStampBgOpacity,
        accentBarColorValue: migratedAccentBarColorValue,
        shadowStyle: readEnum(
          _keyShadowStyle,
          WatermarkShadowStyle.values,
          WatermarkShadowStyle.soft,
        ),
        showLevel: migratedShowLevel,
        saveOriginal: readBool(_keySaveOriginal, true),
        shutterSound: readBool(_keyShutterSound, true),
        offlineMode: true,
        volumeKeyShutter: readBool(_keyVolumeKeyShutter, true),
        mirrorFrontCamera: readBool(_keyMirrorFrontCamera, true),
        videoQuality: readEnum(
          _keyVideoQuality,
          VideoQualityPreset.values,
          VideoQualityPreset.fhd1080,
        ),
        useCustomAddress: false,
        customAddress: '',
        colorFilter: readEnum(
          _keyColorFilter,
          CameraFilterPreset.values,
          CameraFilterPreset.none,
        ),
        showCounter: readBool(_keyShowCounter, false),
        photoCounter: readInt(_keyPhotoCounter, 1, min: 1, max: 999999),
        showAnchorDistance: readBool(_keyShowAnchorDistance, false),
        customLogoBase64: readString(_keyCustomLogoBase64, ''),
        logoSizePercent:
            readDouble(_keyLogoSizePercent, 100.0, min: 40.0, max: 300.0),
        compassHudBackground: readBool(_keyCompassHudBackground, false),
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
        prefs.setString(_keyAppName, appName),
        prefs.setBool(_keyShowDateTime, showDateTime),
        prefs.setBool(_keyShowCoordinates, showCoordinates),
        prefs.setBool(_keyShowAltitude, showAltitude),
        prefs.setBool(_keyShowAddress, showAddress),
        prefs.setBool(_keyShowHeading, showHeading),
        prefs.setBool(_keyShowAccuracy, showAccuracy),
        prefs.setBool(_keyShowGrid, showGrid),
        prefs.setString(_keyGridType, gridType.name),
        prefs.setInt(_keyTimerSeconds, timerSeconds.clamp(0, 60)),
        prefs.setBool(_keyTouchToCapture, touchToCapture),
        prefs.setBool(_keyBurstMode, burstMode),
        prefs.setInt(_keyIntervalSeconds, intervalSeconds.clamp(0, 60)),
        prefs.setBool(_keyShowCompassHud, showCompassHud),
        if (activeSavedPlaceId != null && activeSavedPlaceId!.isNotEmpty)
          prefs.setString(_keyActiveSavedPlaceId, activeSavedPlaceId!)
        else
          prefs.remove(_keyActiveSavedPlaceId),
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
        prefs.setInt(_keyAccentBarColorValue, accentBarColorValue),
        prefs.setString(_keyShadowStyle, shadowStyle.name),
        prefs.setBool(_keyShowLevel, showLevel),
        prefs.setBool(_keySaveOriginal, saveOriginal),
        prefs.setBool(_keyShutterSound, shutterSound),
        prefs.setBool(_keyOfflineMode, offlineMode),
        prefs.setBool(_keyVolumeKeyShutter, volumeKeyShutter),
        prefs.setBool(_keyMirrorFrontCamera, mirrorFrontCamera),
        prefs.setString(_keyVideoQuality, videoQuality.name),
        prefs.remove(_keyUseCustomAddress),
        prefs.remove(_keyCustomAddress),
        prefs.setString(_keyColorFilter, colorFilter.name),
        prefs.setBool(_keyShowCounter, showCounter),
        prefs.setInt(_keyPhotoCounter, photoCounter.clamp(1, 999999)),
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
          touchToCapture == other.touchToCapture &&
          burstMode == other.burstMode &&
          intervalSeconds == other.intervalSeconds &&
          showCompassHud == other.showCompassHud &&
          activeSavedPlaceId == other.activeSavedPlaceId &&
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
          accentBarColorValue == other.accentBarColorValue &&
          shadowStyle == other.shadowStyle &&
          showLevel == other.showLevel &&
          saveOriginal == other.saveOriginal &&
          shutterSound == other.shutterSound &&
          offlineMode == other.offlineMode &&
          volumeKeyShutter == other.volumeKeyShutter &&
          mirrorFrontCamera == other.mirrorFrontCamera &&
          videoQuality == other.videoQuality &&
          useCustomAddress == other.useCustomAddress &&
          customAddress == other.customAddress &&
          colorFilter == other.colorFilter &&
          showCounter == other.showCounter &&
          photoCounter == other.photoCounter &&
          showAnchorDistance == other.showAnchorDistance &&
          customLogoBase64 == other.customLogoBase64 &&
          logoSizePercent == other.logoSizePercent &&
          compassHudBackground == other.compassHudBackground;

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
        touchToCapture,
        burstMode,
        intervalSeconds,
        showCompassHud,
        activeSavedPlaceId,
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
        accentBarColorValue,
        shadowStyle,
        showLevel,
        saveOriginal,
        shutterSound,
        offlineMode,
        volumeKeyShutter,
        mirrorFrontCamera,
        videoQuality,
        useCustomAddress,
        customAddress,
        colorFilter,
        showCounter,
        photoCounter,
        showAnchorDistance,
        customLogoBase64,
        logoSizePercent,
        compassHudBackground,
      ]);

  @override
  String toString() =>
      'SettingsModel(wm: $showWatermark, app: $appName, theme: ${themeMode.name}, style: $watermarkStyle, pos: ${watermarkPosition.name}, ratio: ${aspectRatio.name}, coord: ${coordinateFormat.tag})';
}

/// Global observable controller for settings state with serialized persistence.
class SettingsController extends ChangeNotifier {
  static final SettingsController instance = SettingsController._();
  SettingsController._();

  SettingsModel _settings = const SettingsModel();
  bool _isLoaded = false;
  Future<void> _saveQueue = Future<void>.value();
  Timer? _saveDebounceTimer;
  SettingsModel? _pendingSaveSnapshot;
  Future<void>? _probeInFlight;
  int _mutationEpoch = 0;
  static const MethodChannel _cameraLensChannel =
      MethodChannel('com.fulook.fulook/camera_lens');
  Map<String, Set<VideoQualityPreset>> _cameraVideoCapabilities = const {};
  String? _activeCameraId;
  bool _hasVideoCapabilityProbe = false;

  SettingsModel get settings => _settings;
  bool get isLoaded => _isLoaded;
  bool get hasVideoCapabilityProbe => _hasVideoCapabilityProbe;

  static bool get isVolumeShutterSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get isShutterSoundSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<Map<String, bool>> getHardwareFlashCapabilities() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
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
        kIsWeb ||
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

  Future<void> _runHardwareVideoCapabilityProbe() async {
    try {
      final raw = await _cameraLensChannel
          .invokeMapMethod<String, dynamic>('getVideoQualityCapabilities');
      if (raw == null || raw.isEmpty) return;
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
    } catch (_) {}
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
    await flushSave();
    final startEpoch = _mutationEpoch;
    final loaded = await SettingsModel.load();
    if (_mutationEpoch != startEpoch) {
      _isLoaded = true;
      return;
    }
    final changed = loaded != _settings || !_isLoaded;
    _settings = loaded;
    _isLoaded = true;
    if (changed) {
      notifyListeners();
    }
  }

  /// Flush any debounced settings write to [SharedPreferences] immediately.
  Future<void> flushSave() async {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    final snapshot = _pendingSaveSnapshot;
    _pendingSaveSnapshot = null;
    if (snapshot == null) {
      await _saveQueue;
      return;
    }

    final prevQueue = _saveQueue.timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    final future = prevQueue.then((_) async {
      if (!identical(snapshot, _settings)) return;
      await snapshot.save();
    });
    _saveQueue = future.catchError((_) {});
    await future;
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
    bool? touchToCapture,
    bool? burstMode,
    int? intervalSeconds,
    bool? showCompassHud,
    String? activeSavedPlaceId,
    bool clearActiveSavedPlaceId = false,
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
    int? accentBarColorValue,
    WatermarkShadowStyle? shadowStyle,
    bool? showLevel,
    bool? saveOriginal,
    bool? shutterSound,
    bool? offlineMode,
    bool? volumeKeyShutter,
    bool? mirrorFrontCamera,
    VideoQualityPreset? videoQuality,
    bool? useCustomAddress,
    String? customAddress,
    CameraFilterPreset? colorFilter,
    bool? showCounter,
    int? photoCounter,
    bool? showAnchorDistance,
    String? customLogoBase64,
    double? logoSizePercent,
    bool? compassHudBackground,
  }) async {
    final updated = _settings.copyWith(
      showWatermark: showWatermark,
      showAppName: showAppName,
      appName: appName,
      showDateTime: showDateTime,
      showCoordinates: showCoordinates,
      showAltitude: showAltitude,
      showAddress: showAddress,
      showHeading: showHeading,
      showAccuracy: showAccuracy,
      showGrid: showGrid,
      gridType: gridType,
      timerSeconds: timerSeconds,
      touchToCapture: touchToCapture,
      burstMode: burstMode,
      intervalSeconds: intervalSeconds,
      showCompassHud: showCompassHud,
      activeSavedPlaceId: activeSavedPlaceId,
      clearActiveSavedPlaceId: clearActiveSavedPlaceId,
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
      accentBarColorValue: accentBarColorValue,
      shadowStyle: shadowStyle,
      showLevel: showLevel,
      saveOriginal: saveOriginal,
      shutterSound: shutterSound,
      offlineMode: offlineMode,
      volumeKeyShutter: volumeKeyShutter,
      mirrorFrontCamera: mirrorFrontCamera,
      videoQuality: videoQuality,
      useCustomAddress: false,
      customAddress: '',
      colorFilter: colorFilter,
      showCounter: showCounter,
      photoCounter: photoCounter,
      showAnchorDistance: showAnchorDistance,
      customLogoBase64: customLogoBase64,
      logoSizePercent: logoSizePercent,
      compassHudBackground: compassHudBackground,
    );
    await update(updated);
  }

  /// Returns the current photo counter (`1, 2, ...`) and increments
  /// [photoCounter] by 1 (clamped `1..999999`), persisting immediately.
  Future<int> consumeNextPhotoNumber() async {
    final used = _settings.photoCounter.clamp(1, 999999);
    final next = (used + 1).clamp(1, 999999);
    await updateSettings(photoCounter: next);
    await flushSave();
    return used;
  }

  /// Reset all settings back to factory defaults and persist immediately.
  Future<void> resetToDefaults() =>
      update(const SettingsModel(), immediate: true);

  /// Synchronously reset in-memory state and queue for isolated unit/widget tests.
  @visibleForTesting
  void debugResetForTest() {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    _pendingSaveSnapshot = null;
    _mutationEpoch++;
    _settings = const SettingsModel();
    _isLoaded = false;
    _saveQueue = Future<void>.value();
    _probeInFlight = null;
    _cameraVideoCapabilities = const {};
    _activeCameraId = null;
    _hasVideoCapabilityProbe = false;
  }
}
