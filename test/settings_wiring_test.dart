import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel cameraLensChannel =
      MethodChannel('com.fulook.fulook/camera_lens');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SettingsController.instance.debugResetForTest();
    LocationService.instance.debugResetEnvironmentForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(cameraLensChannel, null);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(cameraLensChannel, null);
    SettingsController.instance.debugResetForTest();
    LocationService.instance.debugResetEnvironmentForTest();
  });

  group('SettingsModel full persistence & clamping audit', () {
    test('round-trips every camera, stamp, and sensor setting via SharedPreferences & JSON',
        () async {
      const configured = SettingsModel(
        showWatermark: true,
        showAppName: false,
        showDateTime: true,
        showCoordinates: true,
        showAltitude: true,
        showAddress: true,
        showHeading: true,
        showAccuracy: true,
        gridType: GridOverlayType.crosshair,
        timerSeconds: 10,
        burstMode: true,
        intervalSeconds: 5,
        showCompassHud: true,
        activeSavedPlaceId: 'place_1',
        showCustomNote: true,
        customNote: 'Trạm A2',
        watermarkPosition: WatermarkPosition.topRight,
        aspectRatio: CameraAspectRatio.ratio16_9,
        themeMode: FulookThemeMode.dark,
        watermarkStyle: 4,
        use24HourFormat: false,
        showSeconds: true,
        showWeekday: false,
        coordinateFormat: CoordinateFormat.utm,
        showHash: true,
        showSensorData: true,
        showProject: true,
        projectName: 'DA-99',
        showInspector: true,
        inspectorName: 'KS. Bình',
        fontScalePercent: 125.0,
        stampBgOpacity: 0.45,
        accentBarColorValue: 0xFF10B981,
        shadowStyle: WatermarkShadowStyle.crisp,
        showLevel: true,
        saveOriginal: false,
        shutterSound: false,
        volumeKeyShutter: false,
        mirrorFrontCamera: false,
        videoQuality: VideoQualityPreset.uhd4k,
        colorFilter: CameraFilterPreset.document,
        showAnchorDistance: true,
        includeProjectInFilename: true,
        logoSizePercent: 140.0,
        compassHudBackground: true,
      );

      // Run one-time defaults/clean migrations before saving configured values.
      await SettingsModel.load();
      await configured.save();
      final loaded = await SettingsModel.load();
      expect(loaded, equals(configured));

      final fromJson = SettingsModel.fromJson(configured.toJson());
      expect(fromJson, equals(configured));
    });

    test('clamps numeric boundaries and rejects non-finite doubles', () {
      const base = SettingsModel();
      final clamped = base.copyWith(
        timerSeconds: 999,
        intervalSeconds: -4,
        watermarkStyle: 99,
        fontScalePercent: double.nan,
        stampBgOpacity: 5.0,
        logoSizePercent: 10.0,
      );
      expect(clamped.timerSeconds, 60);
      expect(clamped.intervalSeconds, 0);
      expect(clamped.watermarkStyle, 4);
      expect(clamped.fontScalePercent, 100.0);
      expect(clamped.stampBgOpacity, 0.65);
      expect(clamped.logoSizePercent, 40.0);

      final fromMapBad = SettingsModel.fromMap({
        'timerSeconds': -10,
        'intervalSeconds': 120,
        'watermarkStyle': -2,
        'fontScalePercent': double.infinity,
        'stampBgOpacity': -0.5,
        'logoSizePercent': 500.0,
      });
      expect(fromMapBad.timerSeconds, 0);
      expect(fromMapBad.intervalSeconds, 60);
      expect(fromMapBad.watermarkStyle, 0);
      expect(fromMapBad.fontScalePercent, 100.0);
      expect(fromMapBad.stampBgOpacity, 0.0);
      expect(fromMapBad.logoSizePercent, 300.0);
    });

    test('resetToDefaults restores factory values',
        () async {
      final ctrl = SettingsController.instance;
      await ctrl.updateSettings(
        burstMode: true,
        compassHudBackground: true,
      );
      expect(ctrl.settings.burstMode, isTrue);

      await ctrl.resetToDefaults();
      expect(ctrl.settings, equals(const SettingsModel()));
      expect(ctrl.settings.includeProjectInFilename, isFalse);
    });

    test('CustomStampPreset save, apply, delete, and persistence', () async {
      final ctrl = SettingsController.instance;
      await ctrl.updateSettings(
        watermarkStyle: 3,
        watermarkPosition: WatermarkPosition.topRight,
        fontScalePercent: 130.0,
        stampBgOpacity: 0.4,
        showProject: true,
        projectName: 'CT-09',
        includeProjectInFilename: true,
      );

      final saved = await ctrl.saveCustomPreset('Mẫu công trình');
      expect(saved.name, 'Mẫu công trình');
      expect(ctrl.customPresets.length, 1);
      expect(ctrl.customPresets.first.id, saved.id);

      // Modify settings away from preset, then apply preset back
      await ctrl.updateSettings(
        watermarkStyle: 0,
        watermarkPosition: WatermarkPosition.bottomLeft,
        fontScalePercent: 100.0,
        showProject: false,
        projectName: '',
      );
      expect(ctrl.settings.watermarkStyle, 0);

      final applied = await ctrl.applyCustomPreset(saved.id);
      expect(applied, isTrue);
      expect(ctrl.settings.watermarkStyle, 3);
      expect(ctrl.settings.watermarkPosition, WatermarkPosition.topRight);
      expect(ctrl.settings.fontScalePercent, 130.0);
      expect(ctrl.settings.stampBgOpacity, 0.4);
      expect(ctrl.settings.showProject, isTrue);

      // Reload from SharedPreferences to verify persistence
      ctrl.debugResetForTest();
      await ctrl.load();
      expect(ctrl.customPresets.length, 1);
      expect(ctrl.customPresets.first.name, 'Mẫu công trình');

      final deleted = await ctrl.deleteCustomPreset(saved.id);
      expect(deleted, isTrue);
      expect(ctrl.customPresets, isEmpty);
      expect(await ctrl.applyCustomPreset(saved.id), isFalse);
    });
  });

  group('Platform & hardware capability checks', () {
    test('reports Android/iOS support for volume shutter & shutter sound and queries flash capabilities',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(SettingsController.isVolumeShutterSupportedPlatform, isFalse);
      expect(SettingsController.isShutterSoundSupportedPlatform, isTrue);
      expect(
        await SettingsController.instance.getHardwareFlashCapabilities(),
        isEmpty,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(SettingsController.isShutterSoundSupportedPlatform, isFalse);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(SettingsController.isVolumeShutterSupportedPlatform, isTrue);
      expect(SettingsController.isShutterSoundSupportedPlatform, isTrue);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(cameraLensChannel, (MethodCall call) async {
        if (call.method == 'getFlashCapabilities') {
          return <String, dynamic>{'0': true, '1': false};
        }
        return null;
      });

      final flashCaps =
          await SettingsController.instance.getHardwareFlashCapabilities();
      expect(flashCaps, equals({'0': true, '1': false}));
    });

    test('LocationService exposes hardware capability flags cleanly', () {
      final loc = LocationService.instance;
      expect(loc.hasLevelHardware, isTrue);
      expect(loc.hasCompassHardware, isTrue);
      loc.stopLevelMonitoring();
      loc.startLevelMonitoring();
    });

    test('SettingsModel.load persists offlineMode: false and fromJson handles malformed JSON',
        () async {
      final ctrl = SettingsController.instance;
      await ctrl.updateSettings(offlineMode: false);
      await ctrl.flushSave();

      ctrl.debugResetForTest();
      await ctrl.load();
      expect(ctrl.settings.offlineMode, isFalse);

      expect(SettingsModel.fromJson('not valid json'), const SettingsModel());
      expect(SettingsModel.fromJson(''), const SettingsModel());
      expect(SettingsModel.fromJson('[]'), const SettingsModel());
    });
  });
}
