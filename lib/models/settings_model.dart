import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Offline settings model storing user watermark and camera preferences.
@immutable
class SettingsModel {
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
  });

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

    final rawTimer = map['timerSeconds'];
    final timer = rawTimer is num ? rawTimer.toInt().clamp(0, 60) : 0;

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
      timerSeconds: timer,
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
      final posString = prefs.getString(_keyWatermarkPosition);
      final position = WatermarkPosition.values.firstWhere(
        (e) => e.name == posString,
        orElse: () => WatermarkPosition.bottomLeft,
      );
      final ratioString = prefs.getString(_keyAspectRatio);
      final ratio = CameraAspectRatio.values.firstWhere(
        (e) => e.name == ratioString,
        orElse: () => CameraAspectRatio.ratio4_3,
      );

      return SettingsModel(
        showAppName: prefs.getBool(_keyShowAppName) ?? true,
        appName: prefs.getString(_keyAppName) ?? 'FULOOK',
        showDateTime: prefs.getBool(_keyShowDateTime) ?? true,
        showCoordinates: prefs.getBool(_keyShowCoordinates) ?? true,
        showAltitude: prefs.getBool(_keyShowAltitude) ?? true,
        showAddress: prefs.getBool(_keyShowAddress) ?? true,
        showHeading: prefs.getBool(_keyShowHeading) ?? true,
        showAccuracy: prefs.getBool(_keyShowAccuracy) ?? true,
        showGrid: prefs.getBool(_keyShowGrid) ?? false,
        timerSeconds: (prefs.getInt(_keyTimerSeconds) ?? 0).clamp(0, 60),
        showCustomNote: prefs.getBool(_keyShowCustomNote) ?? false,
        customNote: prefs.getString(_keyCustomNote) ?? '',
        watermarkPosition: position,
        aspectRatio: ratio,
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
          aspectRatio == other.aspectRatio;

  @override
  int get hashCode => Object.hash(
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
      );

  @override
  String toString() =>
      'SettingsModel(appName: $appName, pos: ${watermarkPosition.name}, ratio: ${aspectRatio.name}, timer: ${timerSeconds}s)';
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
    );
    await update(updated);
  }

  /// Reset all settings back to factory defaults and persist.
  Future<void> resetToDefaults() => update(const SettingsModel());
}
