import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/fulook_theme.dart';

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

/// Offline settings model storing user theme, watermark, and camera preferences.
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
    0xFF38BDF8,
    0xFFFBBF24,
    0xFFFFFFFF,
    0xFF10B981,
    0xFFF43F5E,
  ];

  // Core watermark & camera fields
  final bool showAppName;
  final String appName;
  final bool showDateTime;
  final bool showCoordinates;
  final bool showAltitude;
  final bool showAddress;
  final bool showHeading;
  final bool showAccuracy;
  final bool showGrid;
  final int timerSeconds;
  final bool showCustomNote;
  final String customNote;
  final WatermarkPosition watermarkPosition;
  final CameraAspectRatio aspectRatio;

  // FULOOK Offline Pro theme, stamp studio & hardware fields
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

  const SettingsModel({
    this.showAppName = true,
    this.appName = 'FULOOK',
    this.showDateTime = true,
    this.showCoordinates = true,
    this.showAltitude = true,
    this.showAddress = true,
    this.showHeading = true,
    this.showAccuracy = true,
    this.showGrid = false,
    this.timerSeconds = 0,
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
    this.showProject = true,
    this.projectName = 'NT-CG26 • Nghiệm thu Cầu Giấy',
    this.showInspector = false,
    this.inspectorName = '',
    this.fontScalePercent = 100.0,
    this.stampBgOpacity = 0.0,
    this.accentBarColorValue = 0xFF38BDF8,
    this.shadowStyle = WatermarkShadowStyle.soft,
    this.showLevel = true,
    this.saveOriginal = true,
    this.shutterSound = true,
    this.offlineMode = true,
  });

  String get watermarkStyleDisplayName =>
      watermarkStyleNames[watermarkStyle.clamp(0, watermarkStyleNames.length - 1)];

  static const String _keyShowAppName = 'fulook_show_app_name';
  static const String _keyAppName = 'fulook_app_name';
  static const String _keyShowDateTime = 'fulook_show_date_time';
  static const String _keyShowCoordinates = 'fulook_show_coordinates';
  static const String _keyShowAltitude = 'fulook_show_altitude';
  static const String _keyShowAddress = 'fulook_show_address';
  static const String _keyShowHeading = 'fulook_show_heading';
  static const String _keyShowAccuracy = 'fulook_show_accuracy';
  static const String _keyShowGrid = 'fulook_show_grid';
  static const String _keyTimerSeconds = 'fulook_timer_seconds';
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
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    bool? showHeading,
    bool? showAccuracy,
    bool? showGrid,
    int? timerSeconds,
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
  }) {
    return SettingsModel(
      showAppName: showAppName ?? this.showAppName,
      appName: appName ?? this.appName,
      showDateTime: showDateTime ?? this.showDateTime,
      showCoordinates: showCoordinates ?? this.showCoordinates,
      showAltitude: showAltitude ?? this.showAltitude,
      showAddress: showAddress ?? this.showAddress,
      showHeading: showHeading ?? this.showHeading,
      showAccuracy: showAccuracy ?? this.showAccuracy,
      showGrid: showGrid ?? this.showGrid,
      timerSeconds: (timerSeconds ?? this.timerSeconds).clamp(0, 60),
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
        85.0,
        115.0,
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
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'showAppName': showAppName,
      'appName': appName,
      'showDateTime': showDateTime,
      'showCoordinates': showCoordinates,
      'showAltitude': showAltitude,
      'showAddress': showAddress,
      'showHeading': showHeading,
      'showAccuracy': showAccuracy,
      'showGrid': showGrid,
      'timerSeconds': timerSeconds,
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

    return SettingsModel(
      showAppName: readBool('showAppName', true),
      appName: readString('appName', 'FULOOK'),
      showDateTime: readBool('showDateTime', true),
      showCoordinates: readBool('showCoordinates', true),
      showAltitude: readBool('showAltitude', true),
      showAddress: readBool('showAddress', true),
      showHeading: readBool('showHeading', true),
      showAccuracy: readBool('showAccuracy', true),
      showGrid: readBool('showGrid', false),
      timerSeconds: readInt('timerSeconds', 0, min: 0, max: 60),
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
      showHash: readBool('showHash', true),
      showSensorData: readBool('showSensorData', false),
      showProject: readBool('showProject', true),
      projectName: readString('projectName', 'NT-CG26 • Nghiệm thu Cầu Giấy'),
      showInspector: readBool('showInspector', false),
      inspectorName: readString('inspectorName', ''),
      fontScalePercent:
          readDouble('fontScalePercent', 100.0, min: 85.0, max: 115.0),
      stampBgOpacity:
          readDouble('stampBgOpacity', 0.0, min: 0.0, max: 0.65),
      accentBarColorValue: readInt('accentBarColorValue', 0xFF38BDF8),
      shadowStyle: WatermarkShadowStyle.values.firstWhere(
        (e) => e.name == map['shadowStyle'],
        orElse: () => WatermarkShadowStyle.soft,
      ),
      showLevel: readBool('showLevel', true),
      saveOriginal: readBool('saveOriginal', true),
      shutterSound: readBool('shutterSound', true),
      offlineMode: readBool('offlineMode', true),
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

  /// Load persisted settings from SharedPreferences (with graceful defaults).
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

      final posString = readString(_keyWatermarkPosition, '');
      final position = WatermarkPosition.values.firstWhere(
        (e) => e.name == posString,
        orElse: () => WatermarkPosition.bottomLeft,
      );
      final ratioString = readString(_keyAspectRatio, '');
      final ratio = CameraAspectRatio.values.firstWhere(
        (e) => e.name == ratioString,
        orElse: () => CameraAspectRatio.ratio4_3,
      );
      final themeString = readString(_keyThemeMode, '');
      final theme = FulookThemeMode.values.firstWhere(
        (e) => e.name == themeString,
        orElse: () => FulookThemeMode.soft,
      );
      final coordFormatString = readString(_keyCoordinateFormat, '');
      final coordFormat = CoordinateFormat.values.firstWhere(
        (e) => e.name == coordFormatString,
        orElse: () => CoordinateFormat.dec,
      );
      final shadowString = readString(_keyShadowStyle, '');
      final shadow = WatermarkShadowStyle.values.firstWhere(
        (e) => e.name == shadowString,
        orElse: () => WatermarkShadowStyle.soft,
      );

      return SettingsModel(
        showAppName: readBool(_keyShowAppName, true),
        appName: readString(_keyAppName, 'FULOOK'),
        showDateTime: readBool(_keyShowDateTime, true),
        showCoordinates: readBool(_keyShowCoordinates, true),
        showAltitude: readBool(_keyShowAltitude, true),
        showAddress: readBool(_keyShowAddress, true),
        showHeading: readBool(_keyShowHeading, true),
        showAccuracy: readBool(_keyShowAccuracy, true),
        showGrid: readBool(_keyShowGrid, false),
        timerSeconds: readInt(_keyTimerSeconds, 0, min: 0, max: 60),
        showCustomNote: readBool(_keyShowCustomNote, false),
        customNote: readString(_keyCustomNote, ''),
        watermarkPosition: position,
        aspectRatio: ratio,
        themeMode: theme,
        watermarkStyle: readInt(_keyWatermarkStyle, 0, min: 0, max: 4),
        use24HourFormat: readBool(_keyUse24HourFormat, true),
        showSeconds: readBool(_keyShowSeconds, false),
        showWeekday: readBool(_keyShowWeekday, true),
        coordinateFormat: coordFormat,
        showHash: readBool(_keyShowHash, true),
        showSensorData: readBool(_keyShowSensorData, false),
        showProject: readBool(_keyShowProject, true),
        projectName:
            readString(_keyProjectName, 'NT-CG26 • Nghiệm thu Cầu Giấy'),
        showInspector: readBool(_keyShowInspector, false),
        inspectorName: readString(_keyInspectorName, ''),
        fontScalePercent:
            readDouble(_keyFontScalePercent, 100.0, min: 85.0, max: 115.0),
        stampBgOpacity:
            readDouble(_keyStampBgOpacity, 0.0, min: 0.0, max: 0.65),
        accentBarColorValue: readInt(_keyAccentBarColorValue, 0xFF38BDF8),
        shadowStyle: shadow,
        showLevel: readBool(_keyShowLevel, true),
        saveOriginal: readBool(_keySaveOriginal, true),
        shutterSound: readBool(_keyShutterSound, true),
        offlineMode: readBool(_keyOfflineMode, true),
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
        prefs.setBool(_keyShowAppName, showAppName),
        prefs.setString(_keyAppName, appName),
        prefs.setBool(_keyShowDateTime, showDateTime),
        prefs.setBool(_keyShowCoordinates, showCoordinates),
        prefs.setBool(_keyShowAltitude, showAltitude),
        prefs.setBool(_keyShowAddress, showAddress),
        prefs.setBool(_keyShowHeading, showHeading),
        prefs.setBool(_keyShowAccuracy, showAccuracy),
        prefs.setBool(_keyShowGrid, showGrid),
        prefs.setInt(_keyTimerSeconds, timerSeconds.clamp(0, 60)),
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
          fontScalePercent.clamp(85.0, 115.0).toDouble(),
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
          showAppName == other.showAppName &&
          appName == other.appName &&
          showDateTime == other.showDateTime &&
          showCoordinates == other.showCoordinates &&
          showAltitude == other.showAltitude &&
          showAddress == other.showAddress &&
          showHeading == other.showHeading &&
          showAccuracy == other.showAccuracy &&
          showGrid == other.showGrid &&
          timerSeconds == other.timerSeconds &&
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
          offlineMode == other.offlineMode;

  @override
  int get hashCode => Object.hashAll([
        showAppName,
        appName,
        showDateTime,
        showCoordinates,
        showAltitude,
        showAddress,
        showHeading,
        showAccuracy,
        showGrid,
        timerSeconds,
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
      ]);

  @override
  String toString() =>
      'SettingsModel(appName: $appName, theme: ${themeMode.name}, style: $watermarkStyle, pos: ${watermarkPosition.name}, ratio: ${aspectRatio.name}, coord: ${coordinateFormat.tag})';
}

/// Global observable controller for settings state with serialized persistence
/// so rapid consecutive edits never race or overwrite newer values on disk.
class SettingsController extends ChangeNotifier {
  static final SettingsController instance = SettingsController._();
  SettingsController._();

  SettingsModel _settings = const SettingsModel();
  bool _isLoaded = false;
  Future<void> _saveQueue = Future<void>.value();

  SettingsModel get settings => _settings;
  bool get isLoaded => _isLoaded;

  /// Load persisted settings after waiting for any in-flight save to flush.
  Future<void> load() async {
    await _saveQueue;
    final loaded = await SettingsModel.load();
    final changed = loaded != _settings || !_isLoaded;
    _settings = loaded;
    _isLoaded = true;
    if (changed) {
      notifyListeners();
    }
  }

  /// Replace settings, notify listeners immediately, and persist in order.
  Future<void> update(SettingsModel newSettings) async {
    if (newSettings == _settings) return;
    _settings = newSettings;
    notifyListeners();

    final snapshot = _settings;
    final future = _saveQueue.then((_) async {
      // If a newer update already replaced this snapshot, let the newer queued write persist it.
      if (!identical(snapshot, _settings)) return;
      await snapshot.save();
    });
    _saveQueue = future.catchError((_) {});
    await future;
  }

  /// Partially update settings and persist.
  Future<void> updateSettings({
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    bool? showHeading,
    bool? showAccuracy,
    bool? showGrid,
    int? timerSeconds,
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
  }) async {
    final updated = _settings.copyWith(
      showAppName: showAppName,
      appName: appName,
      showDateTime: showDateTime,
      showCoordinates: showCoordinates,
      showAltitude: showAltitude,
      showAddress: showAddress,
      showHeading: showHeading,
      showAccuracy: showAccuracy,
      showGrid: showGrid,
      timerSeconds: timerSeconds,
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
    );
    await update(updated);
  }

  /// Reset all settings back to factory defaults and persist.
  Future<void> resetToDefaults() => update(const SettingsModel());
}
