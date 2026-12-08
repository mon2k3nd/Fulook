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
        appName: 'FIELD',
        showDateTime: true,
        showCoordinates: true,
        showAltitude: true,
        showAddress: true,
        showHeading: true,
        showAccuracy: true,
        gridType: GridOverlayType.crosshair,
        timerSeconds: 10,
        touchToCapture: true,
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
        showCounter: true,
        photoCounter: 42,
        showAnchorDistance: true,
        logoSizePercent: 140.0,
        compassHudBackground: true,
      );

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
        photoCounter: 0,
        fontScalePercent: double.nan,
        stampBgOpacity: 5.0,
        logoSizePercent: 10.0,
      );
      expect(clamped.timerSeconds, 60);
      expect(clamped.intervalSeconds, 0);
      expect(clamped.watermarkStyle, 4);
      expect(clamped.photoCounter, 1);
      expect(clamped.fontScalePercent, 100.0);
      expect(clamped.stampBgOpacity, 0.65);
      expect(clamped.logoSizePercent, 40.0);

      final fromMapBad = SettingsModel.fromMap({
        'timerSeconds': -10,
        'intervalSeconds': 120,
        'watermarkStyle': -2,
        'photoCounter': 99999999,
        'fontScalePercent': double.infinity,
        'stampBgOpacity': -0.5,
        'logoSizePercent': 500.0,
      });
      expect(fromMapBad.timerSeconds, 0);
      expect(fromMapBad.intervalSeconds, 60);
      expect(fromMapBad.watermarkStyle, 0);
      expect(fromMapBad.photoCounter, 999999);
      expect(fromMapBad.fontScalePercent, 100.0);
      expect(fromMapBad.stampBgOpacity, 0.0);
      expect(fromMapBad.logoSizePercent, 300.0);
    });

    test('consumeNextPhotoNumber increments atomically and resetToDefaults restores factory values',
        () async {
      final ctrl = SettingsController.instance;
      await ctrl.updateSettings(
        touchToCapture: true,
        burstMode: true,
        compassHudBackground: true,
        photoCounter: 7,
      );
      final used = await ctrl.consumeNextPhotoNumber();
      expect(used, 7);
      expect(ctrl.settings.photoCounter, 8);

      await ctrl.resetToDefaults();
      expect(ctrl.settings, equals(const SettingsModel()));
    });
  });

  group('Platform & hardware capability checks', () {
    test('reports Android support for volume shutter & shutter sound and queries flash capabilities',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(SettingsController.isVolumeShutterSupportedPlatform, isFalse);
      expect(SettingsController.isShutterSoundSupportedPlatform, isFalse);
      expect(
        await SettingsController.instance.getHardwareFlashCapabilities(),
        isEmpty,
      );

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
  });
}
