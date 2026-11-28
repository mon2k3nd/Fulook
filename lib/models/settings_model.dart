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

/// Offline settings model storing user watermark preferences.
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
      timerSeconds: timerSeconds ?? this.timerSeconds,
      showCustomNote: showCustomNote ?? this.showCustomNote,
      customNote: customNote ?? this.customNote,
      watermarkPosition: watermarkPosition ?? this.watermarkPosition,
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
    };
  }

  factory SettingsModel.fromMap(Map<String, dynamic> map) {
    return SettingsModel(
      showAppName: map['showAppName'] as bool? ?? true,
      appName: map['appName'] as String? ?? 'FULOOK',
      showDateTime: map['showDateTime'] as bool? ?? true,
      showCoordinates: map['showCoordinates'] as bool? ?? true,
      showAltitude: map['showAltitude'] as bool? ?? true,
      showAddress: map['showAddress'] as bool? ?? true,
      showHeading: map['showHeading'] as bool? ?? true,
      showAccuracy: map['showAccuracy'] as bool? ?? true,
      showGrid: map['showGrid'] as bool? ?? false,
      timerSeconds: map['timerSeconds'] as int? ?? 0,
      showCustomNote: map['showCustomNote'] as bool? ?? false,
      customNote: map['customNote'] as String? ?? '',
      watermarkPosition: WatermarkPosition.values.firstWhere(
        (e) => e.name == map['watermarkPosition'],
        orElse: () => WatermarkPosition.bottomLeft,
      ),
    );
  }

  String toJson() => jsonEncode(toMap());

  factory SettingsModel.fromJson(String source) =>
      SettingsModel.fromMap(jsonDecode(source) as Map<String, dynamic>);

  /// Load persisted settings from SharedPreferences (with graceful defaults).
  static Future<SettingsModel> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final posString = prefs.getString(_keyWatermarkPosition);
      final position = WatermarkPosition.values.firstWhere(
        (e) => e.name == posString,
        orElse: () => WatermarkPosition.bottomLeft,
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
        timerSeconds: prefs.getInt(_keyTimerSeconds) ?? 0,
        showCustomNote: prefs.getBool(_keyShowCustomNote) ?? false,
        customNote: prefs.getString(_keyCustomNote) ?? '',
        watermarkPosition: position,
      );
    } catch (_) {
      return const SettingsModel();
    }
  }

  /// Persist current settings to SharedPreferences.
  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyShowAppName, showAppName);
      await prefs.setString(_keyAppName, appName);
      await prefs.setBool(_keyShowDateTime, showDateTime);
      await prefs.setBool(_keyShowCoordinates, showCoordinates);
      await prefs.setBool(_keyShowAltitude, showAltitude);
      await prefs.setBool(_keyShowAddress, showAddress);
      await prefs.setBool(_keyShowHeading, showHeading);
      await prefs.setBool(_keyShowAccuracy, showAccuracy);
      await prefs.setBool(_keyShowGrid, showGrid);
      await prefs.setInt(_keyTimerSeconds, timerSeconds);
      await prefs.setBool(_keyShowCustomNote, showCustomNote);
      await prefs.setString(_keyCustomNote, customNote);
      await prefs.setString(_keyWatermarkPosition, watermarkPosition.name);
    } catch (_) {}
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
          watermarkPosition == other.watermarkPosition;

  @override
  int get hashCode =>
      showAppName.hashCode ^
      appName.hashCode ^
      showDateTime.hashCode ^
      showCoordinates.hashCode ^
      showAltitude.hashCode ^
      showAddress.hashCode ^
      showHeading.hashCode ^
      showAccuracy.hashCode ^
      showGrid.hashCode ^
      timerSeconds.hashCode ^
      showCustomNote.hashCode ^
      customNote.hashCode ^
      watermarkPosition.hashCode;
}

/// Global observable controller for settings state.
class SettingsController extends ChangeNotifier {
  static final SettingsController instance = SettingsController._();
  SettingsController._();

  SettingsModel _settings = const SettingsModel();
  bool _isLoaded = false;

  SettingsModel get settings => _settings;
  bool get isLoaded => _isLoaded;

  Future<void> load() async {
    _settings = await SettingsModel.load();
    _isLoaded = true;
    notifyListeners();
  }

  Future<void> update(SettingsModel newSettings) async {
    _settings = newSettings;
    notifyListeners();
    await _settings.save();
  }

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
    );
    await update(updated);
  }
}
