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
        return 'Bottom Left';
      case WatermarkPosition.bottomRight:
        return 'Bottom Right';
      case WatermarkPosition.topLeft:
        return 'Top Left';
      case WatermarkPosition.topRight:
        return 'Top Right';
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
  final WatermarkPosition watermarkPosition;

  const SettingsModel({
    this.showAppName = true,
    this.appName = 'FULOOK',
    this.showDateTime = true,
    this.showCoordinates = true,
    this.showAltitude = true,
    this.showAddress = true,
    this.watermarkPosition = WatermarkPosition.bottomLeft,
  });

  static const String _keyShowAppName = 'fulook_show_app_name';
  static const String _keyAppName = 'fulook_app_name';
  static const String _keyShowDateTime = 'fulook_show_date_time';
  static const String _keyShowCoordinates = 'fulook_show_coordinates';
  static const String _keyShowAltitude = 'fulook_show_altitude';
  static const String _keyShowAddress = 'fulook_show_address';
  static const String _keyWatermarkPosition = 'fulook_watermark_position';

  SettingsModel copyWith({
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    WatermarkPosition? watermarkPosition,
  }) {
    return SettingsModel(
      showAppName: showAppName ?? this.showAppName,
      appName: appName ?? this.appName,
      showDateTime: showDateTime ?? this.showDateTime,
      showCoordinates: showCoordinates ?? this.showCoordinates,
      showAltitude: showAltitude ?? this.showAltitude,
      showAddress: showAddress ?? this.showAddress,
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
          watermarkPosition == other.watermarkPosition;

  @override
  int get hashCode =>
      showAppName.hashCode ^
      appName.hashCode ^
      showDateTime.hashCode ^
      showCoordinates.hashCode ^
      showAltitude.hashCode ^
      showAddress.hashCode ^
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
    WatermarkPosition? watermarkPosition,
  }) async {
    final updated = _settings.copyWith(
      showAppName: showAppName,
      appName: appName,
      showDateTime: showDateTime,
      showCoordinates: showCoordinates,
      showAltitude: showAltitude,
      showAddress: showAddress,
      watermarkPosition: watermarkPosition,
    );
    await update(updated);
  }
}
