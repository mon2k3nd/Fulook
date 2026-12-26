import 'dart:convert';
import 'dart:io';
import 'package:camera/camera.dart' show ResolutionPreset;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/logo_picker.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

Position _makePosition({
  double latitude = 21.0361,
  double longitude = 105.7908,
  double altitude = -15.0,
  double altitudeAccuracy = 10.0,
  double accuracy = 7.0,
  double heading = 0.0,
  double headingAccuracy = 0.0,
  double speed = 0.0,
  double speedAccuracy = 0.0,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: DateTime(2026, 12, 3, 20, 37, 4),
    accuracy: accuracy,
    altitude: altitude,
    altitudeAccuracy: altitudeAccuracy,
    heading: heading,
    headingAccuracy: headingAccuracy,
    speed: speed,
    speedAccuracy: speedAccuracy,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
  });

  tearDown(() {
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
  });

  group('SettingsModel Tests', () {
    test('default values are as required', () {
      const settings = SettingsModel();
      expect(settings.showWatermark, isTrue);
      expect(settings.showAppName, isTrue);
      expect(settings.appName, 'FULOOK');
      expect(settings.showDateTime, isTrue);
      expect(settings.showCoordinates, isFalse);
      expect(settings.showAltitude, isFalse);
      expect(settings.showAddress, isTrue);
      expect(settings.showHeading, isFalse);
      expect(settings.showAccuracy, isFalse);
      expect(settings.showGrid, isFalse);
      expect(settings.timerSeconds, 0);
      expect(settings.showCustomNote, isFalse);
      expect(settings.customNote, '');
      expect(settings.watermarkPosition, WatermarkPosition.bottomLeft);
      expect(settings.themeMode, FulookThemeMode.soft);
      expect(settings.watermarkStyle, 0);
      expect(settings.use24HourFormat, isTrue);
      expect(settings.showSeconds, isFalse);
      expect(settings.showWeekday, isTrue);
      expect(settings.coordinateFormat, CoordinateFormat.dec);
      expect(settings.showHash, isTrue);
      expect(settings.showSensorData, isFalse);
      expect(settings.showProject, isFalse);
      expect(settings.projectName, '');
      expect(settings.showInspector, isFalse);
      expect(settings.inspectorName, '');
      expect(settings.fontScalePercent, 100.0);
      expect(settings.stampBgOpacity, 0.0);
      expect(settings.customLogoBase64, '');
      expect(settings.logoSizePercent, 100.0);
      expect(settings.accentBarColorValue, 0xFFFFFFFF);
      expect(settings.shadowStyle, WatermarkShadowStyle.soft);
      expect(settings.showLevel, isFalse);
      expect(settings.saveOriginal, isFalse);
      expect(settings.shutterSound, isFalse);
      expect(settings.offlineMode, isTrue);
      expect(settings.volumeKeyShutter, isTrue);
      expect(settings.mirrorFrontCamera, isFalse);
      expect(settings.videoQuality, VideoQualityPreset.fhd1080);
      expect(settings.useCustomAddress, isFalse);
      expect(settings.customAddress, '');
      expect(settings.compassHudBackground, isFalse);
    });

    test('copyWith works correctly and clamps timerSeconds and style bounds', () {
      const settings = SettingsModel();
      final updated = settings.copyWith(
        showWatermark: false,
        appName: 'TEST',
        showAltitude: false,
        timerSeconds: 999,
        watermarkPosition: WatermarkPosition.topRight,
        themeMode: FulookThemeMode.dark,
        watermarkStyle: 99,
        fontScalePercent: 200.0,
        stampBgOpacity: 1.5,
        logoSizePercent: 400.0,
      );
      expect(updated.showWatermark, isFalse);
      expect(updated.appName, 'TEST');
      expect(updated.showAltitude, isFalse);
      expect(updated.timerSeconds, 60);
      expect(updated.watermarkPosition, WatermarkPosition.topRight);
      expect(updated.showAppName, isTrue);
      expect(updated.themeMode, FulookThemeMode.dark);
      expect(updated.watermarkStyle, 4);
      expect(updated.fontScalePercent, 180.0);
      expect(updated.stampBgOpacity, 0.65);
      expect(updated.logoSizePercent, 300.0);

      final lowerBound = settings.copyWith(
        fontScalePercent: 25.0,
        logoSizePercent: 10.0,
      );
      expect(lowerBound.fontScalePercent, 60.0);
      expect(lowerBound.logoSizePercent, 40.0);
    });

    test('serialization roundtrip preserves all legacy and fieldwork fields', () {
      const settings = SettingsModel(
        showWatermark: false,
        showAppName: true,
        appName: 'EXPEDITION',
        showDateTime: false,
        showCoordinates: true,
        showAltitude: false,
        watermarkPosition: WatermarkPosition.bottomRight,
        miniMapPosition: WatermarkPosition.topLeft,
        aspectRatio: CameraAspectRatio.ratio16_9,
        themeMode: FulookThemeMode.white,
        watermarkStyle: 4,
        use24HourFormat: false,
        showSeconds: true,
        showWeekday: false,
        coordinateFormat: CoordinateFormat.utm,
        showHash: false,
        showSensorData: true,
        showProject: true,
        projectName: 'DA-09 • Trạm biến áp',
        showInspector: true,
        inspectorName: 'KS. Minh',
        fontScalePercent: 110.0,
        stampBgOpacity: 0.45,
        accentBarColorValue: 0xFF10B981,
        shadowStyle: WatermarkShadowStyle.crisp,
        showLevel: false,
        saveOriginal: false,
        shutterSound: false,
        offlineMode: true,
        volumeKeyShutter: false,
        mirrorFrontCamera: false,
        videoQuality: VideoQualityPreset.uhd4k,
        useCustomAddress: true,
        customAddress: 'Tầng 4, Trạm biến áp 110kV',
        customLogoBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
        logoSizePercent: 145.0,
        compassHudBackground: true,
      );
      final jsonStr = settings.toJson();
      final restored = SettingsModel.fromJson(jsonStr);
      expect(restored, equals(settings));
      expect(restored.hashCode, equals(settings.hashCode));
    });

    test('VideoQualityPreset metadata and effectiveAddress fallback behavior', () async {
      expect(VideoQualityPreset.hd720.displayName, '720p');
      expect(VideoQualityPreset.hd720.heightPx, 720);
      expect(VideoQualityPreset.hd720.resolutionPreset, ResolutionPreset.high);

      expect(VideoQualityPreset.fhd1080.displayName, '1080p');
      expect(VideoQualityPreset.fhd1080.heightPx, 1080);
      expect(VideoQualityPreset.fhd1080.resolutionPreset, ResolutionPreset.veryHigh);

      expect(VideoQualityPreset.uhd4k.displayName, '4K');
      expect(VideoQualityPreset.uhd4k.heightPx, 2160);
      expect(VideoQualityPreset.uhd4k.resolutionPreset, ResolutionPreset.ultraHigh);

      const defaultSettings = SettingsModel();
      expect(defaultSettings.effectiveAddress('Hoàn Kiếm, Hà Nội'), 'Hoàn Kiếm, Hà Nội');
      expect(defaultSettings.effectiveAddress(null), '');

      const enabledBlankCustom = SettingsModel(
        useCustomAddress: true,
        customAddress: '   ',
      );
      expect(enabledBlankCustom.effectiveAddress('Hoàn Kiếm, Hà Nội'), 'Hoàn Kiếm, Hà Nội');

      const enabledCustom = SettingsModel(
        useCustomAddress: true,
        customAddress: '  Phòng máy B2, Tầng 3  ',
      );
      expect(enabledCustom.effectiveAddress('Hoàn Kiếm, Hà Nội'), 'Phòng máy B2, Tầng 3');

      const disabledCustom = SettingsModel(
        useCustomAddress: false,
        customAddress: 'Phòng máy B2, Tầng 3',
      );
      expect(disabledCustom.effectiveAddress('Hoàn Kiếm, Hà Nội'), 'Hoàn Kiếm, Hà Nội');

      await enabledCustom.copyWith(
        volumeKeyShutter: false,
        mirrorFrontCamera: false,
        videoQuality: VideoQualityPreset.hd720,
      ).save();
      final loaded = await SettingsModel.load();
      expect(loaded.volumeKeyShutter, isFalse);
      expect(loaded.mirrorFrontCamera, isFalse);
      expect(loaded.videoQuality, VideoQualityPreset.hd720);
      expect(loaded.useCustomAddress, isTrue);
      expect(loaded.customAddress, '  Phòng máy B2, Tầng 3  ');
    });

    test('SettingsController gates VideoQualityPreset by hardware lens capabilities', () async {
      final ctrl = SettingsController.instance;
      ctrl.debugResetForTest();

      await ctrl.updateSettings(videoQuality: VideoQualityPreset.uhd4k);
      expect(ctrl.settings.videoQuality, VideoQualityPreset.uhd4k);

      // Front lens ('1') capped at 1080p; back main ('0') supports 4K.
      await ctrl.setCameraVideoCapabilities(
        {
          '0': {
            VideoQualityPreset.hd720,
            VideoQualityPreset.fhd1080,
            VideoQualityPreset.uhd4k,
          },
          '1': {
            VideoQualityPreset.hd720,
            VideoQualityPreset.fhd1080,
          },
        },
        activeCameraId: '1',
      );

      expect(ctrl.hasVideoCapabilityProbe, isTrue);
      expect(ctrl.isVideoQualitySupported(VideoQualityPreset.uhd4k), isFalse);
      expect(ctrl.isVideoQualitySupported(VideoQualityPreset.fhd1080), isTrue);
      expect(ctrl.maxSupportedVideoQuality, VideoQualityPreset.fhd1080);
      expect(ctrl.settings.videoQuality, VideoQualityPreset.fhd1080);

      // Switch to back lens ('0') -> 4K allowed
      await ctrl.setActiveCameraId('0');
      expect(ctrl.isVideoQualitySupported(VideoQualityPreset.uhd4k), isTrue);
      await ctrl.updateSettings(videoQuality: VideoQualityPreset.uhd4k);
      expect(ctrl.settings.videoQuality, VideoQualityPreset.uhd4k);

      // Switch back to front lens ('1') -> clamps down automatically to 1080p
      await ctrl.setActiveCameraId('1');
      expect(ctrl.settings.videoQuality, VideoQualityPreset.fhd1080);

      // Observed runtime ceiling (e.g. Web stream returning 720p for 1080p)
      final clamped = await ctrl.recordObservedVideoCeiling(
        cameraId: 'web0',
        attemptedQuality: VideoQualityPreset.fhd1080,
        actualShortPx: 720,
      );
      expect(clamped, VideoQualityPreset.hd720);
      expect(ctrl.isVideoQualitySupported(VideoQualityPreset.fhd1080), isFalse);
      expect(ctrl.settings.videoQuality, VideoQualityPreset.hd720);

      ctrl.debugResetForTest();
    });

    test('SettingsController.probeHardwareVideoCapabilitiesIfNeeded parses Android MethodChannel & clamps gracefully', () async {
      final ctrl = SettingsController.instance;
      ctrl.debugResetForTest();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      const lensChannel = MethodChannel('com.fulook.fulook/camera_lens');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(lensChannel, (call) async {
        if (call.method == 'getVideoQualityCapabilities') {
          return <String, dynamic>{
            '0': <String>['hd720', 'fhd1080'],
            '1': <String>['hd720'],
          };
        }
        return null;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(lensChannel, null);
        ctrl.debugResetForTest();
      });

      await ctrl.updateSettings(videoQuality: VideoQualityPreset.uhd4k);
      await ctrl.setActiveCameraId('1');
      await ctrl.probeHardwareVideoCapabilitiesIfNeeded();

      expect(ctrl.hasVideoCapabilityProbe, isTrue);
      expect(ctrl.maxSupportedVideoQuality, VideoQualityPreset.hd720);
      expect(ctrl.settings.videoQuality, VideoQualityPreset.hd720);
      expect(ctrl.isVideoQualitySupported(VideoQualityPreset.uhd4k), isFalse);

      await ctrl.setActiveCameraId('0');
      expect(ctrl.maxSupportedVideoQuality, VideoQualityPreset.fhd1080);
      expect(ctrl.isVideoQualitySupported(VideoQualityPreset.fhd1080), isTrue);

      // Switching back to front lens ('1') clamps down to 720p
      await ctrl.setActiveCameraId('1');
      expect(ctrl.settings.videoQuality, VideoQualityPreset.hd720);

      // Empty or failing capability probe leaves probe unset without crashing
      ctrl.debugResetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(lensChannel, (call) async => <String, dynamic>{});
      await ctrl.probeHardwareVideoCapabilitiesIfNeeded();
      expect(ctrl.hasVideoCapabilityProbe, isFalse);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        lensChannel,
        (call) async => throw PlatformException(code: 'CAMERA_UNAVAILABLE'),
      );
      await ctrl.probeHardwareVideoCapabilitiesIfNeeded();
      expect(ctrl.hasVideoCapabilityProbe, isFalse);
    });

    test('pickCustomLogoImageBytes handles valid bytes, empty bytes & PlatformException via media_picker channel', () async {
      const pickerChannel = MethodChannel('com.fulook.fulook/media_picker');
      var mode = 'valid';
      final samplePng = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pickerChannel, (call) async {
        if (call.method != 'pickImageBytes') return null;
        if (mode == 'valid') return samplePng;
        if (mode == 'empty') return Uint8List(0);
        throw PlatformException(code: 'CANCELLED');
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pickerChannel, null);
      });

      expect(await pickCustomLogoImageBytes(), equals(samplePng));
      mode = 'empty';
      expect(await pickCustomLogoImageBytes(), isNull);
      mode = 'error';
      expect(await pickCustomLogoImageBytes(), isNull);
    });

    test('WatermarkPosition display names', () {
      expect(WatermarkPosition.bottomLeft.displayName, 'Góc trái dưới');
      expect(WatermarkPosition.bottomRight.displayName, 'Góc phải dưới');
      expect(WatermarkPosition.topLeft.displayName, 'Góc trái trên');
      expect(WatermarkPosition.topRight.displayName, 'Góc phải trên');
    });

    test('CameraAspectRatio values and ratios', () {
      expect(CameraAspectRatio.ratio4_3.displayName, '4:3');
      expect(CameraAspectRatio.ratio4_3.portraitRatio, closeTo(3.0 / 4.0, 0.001));

      expect(CameraAspectRatio.ratio16_9.displayName, '16:9');
      expect(CameraAspectRatio.ratio16_9.portraitRatio, closeTo(9.0 / 16.0, 0.001));

      expect(CameraAspectRatio.ratio1_1.displayName, '1:1');
      expect(CameraAspectRatio.ratio1_1.portraitRatio, 1.0);

      expect(CameraAspectRatio.ratioFull.displayName, 'Full');
      expect(CameraAspectRatio.ratioFull.portraitRatio, isNull);

      const def = SettingsModel();
      expect(def.aspectRatio, CameraAspectRatio.ratio4_3);

      final modified = def.copyWith(aspectRatio: CameraAspectRatio.ratio16_9);
      expect(modified.aspectRatio, CameraAspectRatio.ratio16_9);
      final json = modified.toJson();
      final restored = SettingsModel.fromJson(json);
      expect(restored.aspectRatio, CameraAspectRatio.ratio16_9);
    });

    test('copyWith and load sanitize NaN/Infinity and corrupted SharedPreferences types', () async {
      const base = SettingsModel(fontScalePercent: 105.0, stampBgOpacity: 0.25);
      final sanitized = base.copyWith(
        fontScalePercent: double.nan,
        stampBgOpacity: double.infinity,
      );
      expect(sanitized.fontScalePercent, 105.0);
      expect(sanitized.stampBgOpacity, 0.25);

      final negInf = base.copyWith(
        fontScalePercent: double.negativeInfinity,
        stampBgOpacity: -0.5,
      );
      expect(negInf.fontScalePercent, 105.0);
      expect(negInf.stampBgOpacity, 0.0);

      SharedPreferences.setMockInitialValues({
        'fulook_clean_stamp_v2_migrated': true,
        'fulook_show_watermark': 'invalid_bool',
        'fulook_show_app_name': 'corrupted_string_instead_of_bool',
        'fulook_watermark_style': 'invalid_int',
        'fulook_font_scale_percent': double.nan,
        'fulook_project_name': 'DA-01 • Trạm biến áp',
        'fulook_save_original': false,
      });
      final loaded = await SettingsModel.load();
      expect(loaded.showWatermark, isTrue);
      expect(loaded.showAppName, isTrue);
      expect(loaded.watermarkStyle, 0);
      expect(loaded.fontScalePercent, 100.0);
      expect(loaded.projectName, 'DA-01 • Trạm biến áp');
      expect(loaded.saveOriginal, isFalse);
    });

    test('SettingsModel.load auto-migrates legacy NT-CG26 demo project tag and persists cleanup', () async {
      for (final legacyValue in const [
        'NT-CG26 • Nghiệm thu Cầu Giấy',
        '  NT-CG26 • Nghiệm thu Cầu Giấy  ',
      ]) {
        SharedPreferences.setMockInitialValues({
          'fulook_clean_stamp_v2_migrated': true,
          'fulook_project_name': legacyValue,
          'fulook_show_project': true,
        });

        final loaded = await SettingsModel.load();
        expect(loaded.projectName, isEmpty);
        expect(loaded.showProject, isFalse);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('fulook_project_name'), '');
        expect(prefs.getBool('fulook_show_project'), isFalse);
      }

      // Non-legacy project tag must remain untouched
      SharedPreferences.setMockInitialValues({
        'fulook_clean_stamp_v2_migrated': true,
        'fulook_project_name': 'DA-02 • Cầu Nhật Tân',
        'fulook_show_project': true,
      });
      final customLoaded = await SettingsModel.load();
      expect(customLoaded.projectName, 'DA-02 • Cầu Nhật Tân');
      expect(customLoaded.showProject, isTrue);
    });

    test('SettingsModel.load runs one-time clean-v2 migration and preserves subsequent manual toggles', () async {
      // Simulate legacy cluttered preferences without fulook_clean_stamp_v2_migrated
      SharedPreferences.setMockInitialValues({
        'fulook_show_coordinates': true,
        'fulook_show_altitude': true,
        'fulook_show_heading': true,
        'fulook_show_accuracy': true,
        'fulook_show_hash': true,
        'fulook_show_project': true,
        'fulook_project_name': 'DA-Cũ • Trạm cũ',
        'fulook_stamp_bg_opacity': 0.0,
      });

      final migrated = await SettingsModel.load();
      expect(migrated.showCoordinates, isFalse);
      expect(migrated.showAltitude, isFalse);
      expect(migrated.showHeading, isFalse);
      expect(migrated.showAccuracy, isFalse);
      expect(migrated.showHash, isTrue);
      expect(migrated.showProject, isFalse);
      expect(migrated.projectName, isEmpty);
      expect(migrated.stampBgOpacity, 0.0);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('fulook_clean_stamp_v2_migrated'), isTrue);
      expect(prefs.getBool('fulook_white_accent_v3_migrated'), isTrue);
      expect(prefs.getBool('fulook_clean_level_v4_migrated'), isTrue);
      expect(prefs.getBool('fulook_clean_nobg_v5_migrated'), isTrue);
      expect(migrated.accentBarColorValue, 0xFFFFFFFF);
      expect(migrated.showLevel, isFalse);

      // Re-enabling flags manually after migration MUST persist across reloads
      await migrated
          .copyWith(
            showCoordinates: true,
            showAltitude: true,
            showHeading: true,
            showAccuracy: true,
            showHash: true,
            showProject: true,
            projectName: 'DA-99 • Cầu Nhật Tân',
            fontScalePercent: 160.0,
            stampBgOpacity: 0.42,
            accentBarColorValue: 0xFF38BDF8,
            customLogoBase64: 'YWJj',
            logoSizePercent: 160.0,
          )
          .save();

      final reloaded = await SettingsModel.load();
      expect(reloaded.showCoordinates, isTrue);
      expect(reloaded.showAltitude, isTrue);
      expect(reloaded.showHeading, isTrue);
      expect(reloaded.showAccuracy, isTrue);
      expect(reloaded.showHash, isTrue);
      expect(reloaded.showProject, isTrue);
      expect(reloaded.projectName, 'DA-99 • Cầu Nhật Tân');
      expect(reloaded.fontScalePercent, 160.0);
      expect(reloaded.accentBarColorValue, 0xFF38BDF8);
      expect(reloaded.stampBgOpacity, 0.42);
      expect(reloaded.customLogoBase64, 'YWJj');
      expect(reloaded.logoSizePercent, 160.0);

      // Legacy non-zero opacity is cleanly reset to 0.0 on first v5 no-bg migration
      SharedPreferences.setMockInitialValues({
        'fulook_show_coordinates': true,
        'fulook_stamp_bg_opacity': 0.45,
      });
      final customOpacityMigrated = await SettingsModel.load();
      expect(customOpacityMigrated.showCoordinates, isFalse);
      expect(customOpacityMigrated.stampBgOpacity, 0.0);
    });
  });

  group('LocationService Formatter, Compass & Altitude Tests', () {
    test('formats coordinates correctly (N / E)', () {
      final formatted = LocationService.formatCoordinatesFromLatLng(10.7769, 106.7009);
      expect(formatted, '10.7769° N, 106.7009° E');
    });

    test('formats coordinates correctly (S / W)', () {
      final formatted = LocationService.formatCoordinatesFromLatLng(-33.8688, -151.2093);
      expect(formatted, '33.8688° S, 151.2093° W');
    });

    test('formats altitude correctly', () {
      final formatted = LocationService.formatAltitudeFromNum(15.4);
      expect(formatted, '15m');
    });

    test('formats heading and accuracy correctly', () {
      final heading = LocationService.formatHeading(135.0);
      expect(heading, contains('135°'));
      expect(heading, contains('SE'));

      expect(LocationService.formatHeading(null), isEmpty);
      expect(LocationService.formatHeading(-1.0), isEmpty);

      final accuracy = LocationService.formatAccuracy(3.4);
      expect(accuracy, '±3m');

      final highInaccuracy = LocationService.formatAccuracy(50000.0);
      expect(highInaccuracy, '>1km');
    });

    test('effectiveHeading returns null when stationary without compass (no fake 0° N)', () {
      final stationaryPos = _makePosition(
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 0.0,
      );
      expect(LocationService.instance.effectiveHeading(stationaryPos), isNull);

      // Even with headingAccuracy > 0, speed <= 1.0 m/s should NOT trust GPS heading
      final slowPos = _makePosition(
        heading: 45.0,
        headingAccuracy: 5.0,
        speed: 0.5,
      );
      expect(LocationService.instance.effectiveHeading(slowPos), isNull);
    });

    test('effectiveHeading falls back to GPS course only when genuinely moving', () {
      final movingPos = _makePosition(
        heading: 128.5,
        headingAccuracy: 8.0,
        speed: 2.5,
      );
      expect(
        LocationService.instance.effectiveHeading(movingPos),
        closeTo(128.5, 0.001),
      );
    });

    test('effectiveHeading prefers real magnetometer compass heading when present', () {
      final stationaryPos = _makePosition(
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 0.0,
      );
      LocationService.instance.debugSetCompassHeading(242.7);
      expect(
        LocationService.instance.effectiveHeading(stationaryPos),
        closeTo(242.7, 0.001),
      );

      // Verify modulo normalization for angles >= 360
      LocationService.instance.debugSetCompassHeading(725.25);
      expect(
        LocationService.instance.effectiveHeading(stationaryPos),
        closeTo(5.25, 0.001),
      );

      // Clearing compass restores stationary null behavior
      LocationService.instance.debugSetCompassHeading(null);
      expect(LocationService.instance.effectiveHeading(stationaryPos), isNull);
    });

    test('EGM96 geoid correction fixes Hanoi negative WGS84 ellipsoid altitude', () {
      final undulation = LocationService.estimateGeoidUndulation(21.0361, 105.7908);
      // Hanoi geoid undulation N is roughly -27m
      expect(undulation, lessThan(-20.0));
      expect(undulation, greaterThan(-35.0));

      final hanoiIndoor = _makePosition(
        latitude: 21.0361,
        longitude: 105.7908,
        altitude: -15.0,
        altitudeAccuracy: 10.0,
      );
      final msl = LocationService.effectiveAltitude(hanoiIndoor);
      expect(msl, isNotNull);
      expect(msl!, greaterThan(5.0));
      expect(msl, lessThan(20.0));
    });

    test('effectiveAltitude rejects unavailable or noisy indoor readings', () {
      final noAlt = _makePosition(altitude: 0.0, altitudeAccuracy: 0.0);
      expect(LocationService.effectiveAltitude(noAlt), isNull);
      expect(LocationService.formatAltitude(noAlt), '--');

      final noisyIndoor = _makePosition(altitude: -40.0, altitudeAccuracy: 75.0);
      expect(LocationService.effectiveAltitude(noisyIndoor), isNull);
    });

    test('DEC / DMS / UTM coordinate math formats Hanoi (21.0361, 105.7908) as Zone 48Q', () {
      final dec = LocationService.formatCoordinatesFromLatLngWithFormat(
        21.0361,
        105.7908,
        CoordinateFormat.dec,
      );
      expect(dec, '21.0361° N, 105.7908° E');

      final dms = LocationService.formatCoordinatesFromLatLngWithFormat(
        21.0361,
        105.7908,
        CoordinateFormat.dms,
      );
      expect(dms, contains('21°02\''));
      expect(dms, contains('105°47\''));
      expect(dms, contains('N'));
      expect(dms, contains('E'));

      final utm = LocationService.formatCoordinatesFromLatLngWithFormat(
        21.0361,
        105.7908,
        CoordinateFormat.utm,
      );
      expect(utm, startsWith('48Q '));
      expect(utm, contains('E '));
      expect(utm, contains('N (UTM)'));
    });

    test('offline Vietnam 63-province DB resolves Hanoi and rejects out-of-region coords', () {
      expect(LocationService.offlineVietnamProvinceCount, 63);
      expect(
        LocationService.lookupOfflineVietnamProvince(21.0361, 105.7908),
        'Hà Nội, Việt Nam',
      );
      expect(
        LocationService.lookupOfflineVietnamProvince(10.7769, 106.7009),
        'TP. Hồ Chí Minh, Việt Nam',
      );
      expect(
        LocationService.lookupOfflineVietnamProvince(48.8566, 2.3522),
        isNull,
      );
    });

    test('offline Vietnam urban district lookup resolves city districts and rejects out-of-range coords', () {
      expect(
        LocationService.lookupOfflineVietnamDistrict(21.0361, 105.7908),
        'Q. Cầu Giấy, Hà Nội',
      );
      expect(
        LocationService.lookupOfflineVietnamDistrict(10.7769, 106.7009),
        'Quận 1, TP. Hồ Chí Minh',
      );
      expect(
        LocationService.lookupOfflineVietnamDistrict(16.0604, 108.2165),
        'Q. Hải Châu, Đà Nẵng',
      );
      expect(
        LocationService.lookupOfflineVietnamDistrict(48.8566, 2.3522),
        isNull,
      );
    });

    test('cacheManualAddress & distance-tiered offline LRU resolution (<=35m / 35..120m / 120..400m / 400..3000m)', () async {
      final svc = LocationService.instance;
      // Start at Q. Hải Châu, Đà Nẵng (distinct from Hanoi test coordinates)
      final initial = await svc.resolveAddress(16.0604, 108.2165);
      expect(initial, 'Q. Hải Châu, Đà Nẵng');

      const manualAddr = '45 Bạch Đằng, Hải Châu 1, Q. Hải Châu, Đà Nẵng';
      await svc.cacheManualAddress(manualAddr);
      expect(svc.currentAddress, manualAddr);

      final prefs = await SharedPreferences.getInstance();
      final rawLru = prefs.getString('fulook_cached_addr_lru');
      expect(rawLru, isNotNull);
      expect(rawLru, contains('45 Bạch Đằng'));

      // <= 35m (~20m north): exact cached address including house number
      final tierExact = await svc.resolveAddress(16.06058, 108.2165);
      expect(tierExact, manualAddr);

      // 35m < d <= 120m (~75m north): "Gần 45 Bạch Đằng, ..."
      final tierNear = await svc.resolveAddress(16.06108, 108.2165);
      expect(tierNear, 'Gần 45 Bạch Đằng, Hải Châu 1, Q. Hải Châu, Đà Nẵng');

      // 120m < d <= 400m (~250m north): street without house number
      final tierStreet = await svc.resolveAddress(16.06265, 108.2165);
      expect(tierStreet, 'Bạch Đằng, Hải Châu 1, Q. Hải Châu, Đà Nẵng');

      // 400m < d <= 3000m (~1200m north): ward/district/province only
      final tierWard = await svc.resolveAddress(16.07120, 108.2165);
      expect(tierWard, 'Hải Châu 1, Q. Hải Châu, Đà Nẵng');

      // > 3000m away (Sơn Trà ~4.8km): falls back to urban district lookup
      final districtFallback = await svc.resolveAddress(16.0910, 108.2489);
      expect(districtFallback, 'Q. Sơn Trà, Đà Nẵng');
    });

    test('DMS and UTM handle edge cases (0/-0, IEEE-754 60" rounding, Southern, Norway/Svalbard, polar, non-finite)', () {
      // Non-finite coords
      expect(
        LocationService.formatCoordinatesFromLatLngWithFormat(
          double.nan,
          105.7908,
          CoordinateFormat.dms,
        ),
        'Chưa có tín hiệu GPS',
      );
      expect(
        LocationService.formatCoordinatesFromLatLngWithFormat(
          21.0361,
          double.infinity,
          CoordinateFormat.utm,
        ),
        'Chưa có tín hiệu GPS',
      );

      // -0.0 must stay N / E and never emit 60.0"
      final zeroDms = LocationService.formatCoordinatesFromLatLngWithFormat(
        -0.0,
        -0.0,
        CoordinateFormat.dms,
      );
      expect(zeroDms, '0°00\'00.0"N, 0°00\'00.0"E');

      // Near boundary rounding (21.999999° rounds up cleanly to 22°00'00.0"N, never 60.0")
      final boundaryDms = LocationService.formatCoordinatesFromLatLngWithFormat(
        21.999999,
        -105.999999,
        CoordinateFormat.dms,
      );
      expect(boundaryDms, isNot(contains('60.0"')));
      expect(boundaryDms, isNot(contains('60\'')));
      expect(boundaryDms, '22°00\'00.0"N, 106°00\'00.0"W');

      // Southern hemisphere UTM (Sydney: band H, northing includes +10,000,000m)
      final sydneyUtm = LocationService.formatCoordinatesFromLatLngWithFormat(
        -33.8688,
        151.2093,
        CoordinateFormat.utm,
      );
      expect(sydneyUtm, startsWith('56H '));
      expect(sydneyUtm, contains('N (UTM)'));

      // Norway Zone 32 exception (Bergen) and Svalbard Zone 33 exception
      expect(
        LocationService.formatCoordinatesFromLatLngWithFormat(
          60.3913,
          5.3221,
          CoordinateFormat.utm,
        ),
        startsWith('32V '),
      );
      expect(
        LocationService.formatCoordinatesFromLatLngWithFormat(
          78.2232,
          15.6267,
          CoordinateFormat.utm,
        ),
        startsWith('33X '),
      );

      // Polar zones (>84°N or <-80°S) fall back safely to DEC
      expect(
        LocationService.formatCoordinatesFromLatLngWithFormat(
          85.0,
          10.0,
          CoordinateFormat.utm,
        ),
        '85.0000° N, 10.0000° E',
      );
    });
  });

  group('Pure-Dart FIPS 180-4 SHA-256 Tests', () {
    test('matches official NIST SHA-256 vectors for empty string and "abc"', () {
      final emptyHash = StorageService.computeSha256Hex(Uint8List(0));
      expect(
        emptyHash,
        'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855',
      );

      final abcBytes = Uint8List.fromList(utf8.encode('abc'));
      final abcHash = StorageService.computeSha256Hex(abcBytes);
      expect(
        abcHash,
        'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
      );

      expect(
        StorageService.shortSha256(abcHash),
        'SHA:Q9W1-DFWF-077Y-MGA1',
      );
      expect(StorageService.shortSha256(abcHash), isNot(contains('...')));
      expect(StorageService.shortSha256(abcHash), isNot(contains('…')));
      expect(
        StorageService.verifyCompactCode(
          StorageService.shortSha256(abcHash),
          abcHash,
        ),
        isTrue,
      );
    });
  });

  group('WatermarkService Tests', () {
    Uint8List createSyntheticJpeg({int width = 800, int height = 600}) {
      final testImage = img.Image(width: width, height: height);
      img.fill(testImage, color: img.ColorRgba8(50, 100, 150, 255));
      return Uint8List.fromList(img.encodeJpg(testImage));
    }

    test('draws watermark onto image bytes and outputs valid JPEG', () async {
      final rawJpeg = createSyntheticJpeg();
      final service = WatermarkService.instance;
      const settings = SettingsModel(
        showWatermark: false,
        showAppName: true,
        appName: 'FULOOK TEST',
        showDateTime: true,
        showCoordinates: true,
        showAltitude: true,
        watermarkPosition: WatermarkPosition.bottomLeft,
      );

      final stampedBytes = await service.applyWatermarkToBytes(
        imageBytes: rawJpeg,
        settings: settings,
        position: _makePosition(),
        address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
        compassHeading: 135.0,
        timestamp: DateTime(2026, 12, 3, 20, 37, 4),
      );

      expect(stampedBytes, isNotEmpty);
      // Verify JPEG magic header (FF D8)
      expect(stampedBytes[0], 0xFF);
      expect(stampedBytes[1], 0xD8);
      final decoded = img.decodeImage(stampedBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 800);
      expect(decoded.height, 600);
    });

    test('applyWatermarkToBytes supports all 4 positions and showDateTime == false', () async {
      final rawJpeg = createSyntheticJpeg(width: 640, height: 480);
      final service = WatermarkService.instance;

      for (final pos in WatermarkPosition.values) {
        final settings = SettingsModel(
          showAppName: true,
          appName: 'FULOOK',
          showDateTime: false,
          showCoordinates: true,
          showAltitude: true,
          showHeading: true,
          showCustomNote: true,
          customNote: 'Khảo sát vị trí ${pos.name}',
          watermarkPosition: pos,
        );

        final stampedBytes = await service.applyWatermarkToBytes(
          imageBytes: rawJpeg,
          settings: settings,
          position: _makePosition(),
          address: 'Hoàn Kiếm, Hà Nội',
          compassHeading: 90.0,
          timestamp: DateTime(2026, 12, 3, 20, 37, 4),
        );

        expect(stampedBytes, isNotEmpty, reason: 'Failed for $pos');
        final decoded = img.decodeImage(stampedBytes);
        expect(decoded, isNotNull, reason: 'Undecodable for $pos');
        expect(decoded!.width, 640);
        expect(decoded.height, 480);
      }
    });

    test('renderWatermarkOverlayPng outputs valid transparent PNG for all 4 positions & showDateTime == false', () async {
      final service = WatermarkService.instance;

      for (final pos in WatermarkPosition.values) {
        final settings = SettingsModel(
          showAppName: true,
          appName: 'FULOOK',
          showDateTime: pos != WatermarkPosition.topRight,
          showCoordinates: true,
          showAltitude: true,
          showAccuracy: true,
          showHeading: true,
          showAddress: true,
          showCustomNote: true,
          customNote: 'Mốc A1',
          watermarkPosition: pos,
        );

        final overlayFile = await service.renderWatermarkOverlayPng(
          settings: settings,
          position: _makePosition(),
          address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
          compassHeading: 180.0,
          timestamp: DateTime(2026, 12, 3, 20, 37, 4),
          width: 720,
        );

        expect(overlayFile, isNotNull, reason: 'Null PNG for $pos');
        try {
          expect(await overlayFile!.exists(), isTrue);
          final bytes = await overlayFile.readAsBytes();
          expect(bytes.length, greaterThan(64));
          // Verify PNG magic signature (89 50 4E 47)
          expect(bytes[0], 0x89);
          expect(bytes[1], 0x50);
          expect(bytes[2], 0x4E);
          expect(bytes[3], 0x47);
          final decoded = img.decodePng(bytes);
          expect(decoded, isNotNull);
          expect(decoded!.width, greaterThan(10));
          expect(decoded.height, greaterThan(10));
        } finally {
          if (overlayFile != null && await overlayFile.exists()) {
            await overlayFile.delete();
          }
        }
      }

      // When all toggles are disabled, returns null cleanly
      const allOff = SettingsModel(
        showAppName: false,
        showDateTime: false,
        showCoordinates: false,
        showAltitude: false,
        showAccuracy: false,
        showHeading: false,
        showAddress: false,
        showCustomNote: false,
      );
      final emptyOverlay = await service.renderWatermarkOverlayPng(
        settings: allOff,
        position: _makePosition(),
      );
      expect(emptyOverlay, isNull);
    });

    test('renders all 5 watermark styles (0..4) with glass opacity, UTM, sensor data & SHA-256', () async {
      final rawJpeg = createSyntheticJpeg(width: 900, height: 675);
      final service = WatermarkService.instance;
      const gnss = GnssSnapshot(
        usedCount: 14,
        totalCount: 22,
        satellites: [
          GnssSatellite(
            constellation: 'gps',
            azimuth: 45,
            elevation: 62,
            cn0: 38,
            usedInFix: true,
          ),
        ],
      );
      const env = EnvironmentData(temperatureC: 26.4, pressureHpa: 1012.0);

      for (int style = 0; style <= 4; style++) {
        final settings = SettingsModel(
          watermarkStyle: style,
          coordinateFormat: style == 2 ? CoordinateFormat.utm : CoordinateFormat.dec,
          showHash: true,
          showSensorData: true,
          showProject: true,
          projectName: 'DA-01 • Trạm biến áp',
          showInspector: true,
          inspectorName: 'KS. Minh',
          showCustomNote: true,
          customNote: 'Kiểm tra style $style',
          fontScalePercent: 105.0,
          stampBgOpacity: style == 3 ? 0.35 : 0.0,
          accentBarColorValue: SettingsModel.accentPaletteValues[style],
          shadowStyle: style.isEven
              ? WatermarkShadowStyle.soft
              : WatermarkShadowStyle.crisp,
        );

        final stampedBytes = await service.applyWatermarkToBytes(
          imageBytes: rawJpeg,
          settings: settings,
          position: _makePosition(),
          address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
          compassHeading: 135.0,
          timestamp: DateTime(2026, 12, 3, 20, 37, 4),
          gnss: gnss,
          env: env,
          shortHash: 'SHA:Q9W1-DFWF-077Y-MGA1',
        );

        expect(stampedBytes, isNotEmpty, reason: 'Empty output for style $style');
        final decoded = img.decodeImage(stampedBytes);
        expect(decoded, isNotNull, reason: 'Undecodable for style $style');
        expect(decoded!.width, 900);
        expect(decoded.height, 675);
      }
    });

    test('showWatermark == false skips watermark stamping & overlay cleanly with isolate fallback', () async {
      final rawJpeg = createSyntheticJpeg(width: 800, height: 600);
      final service = WatermarkService.instance;

      const offFull = SettingsModel(
        showWatermark: false,
        aspectRatio: CameraAspectRatio.ratioFull,
      );
      final passthrough = await service.applyWatermarkToBytes(
        imageBytes: rawJpeg,
        settings: offFull,
        position: _makePosition(),
        address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
      );
      expect(passthrough, equals(rawJpeg));

      const offSquare = SettingsModel(
        showWatermark: false,
        aspectRatio: CameraAspectRatio.ratio1_1,
      );
      final croppedOnly = await service.applyWatermarkToBytes(
        imageBytes: rawJpeg,
        settings: offSquare,
        position: _makePosition(),
      );
      final decodedCropped = img.decodeImage(croppedOnly);
      expect(decodedCropped, isNotNull);
      expect(decodedCropped!.width, 600);
      expect(decodedCropped.height, 600);

      final emptyOverlay = await service.renderWatermarkOverlayPng(
        settings: offFull,
        position: _makePosition(),
      );
      expect(emptyOverlay, isNull);
    });

    test('mirrorPhoto: true flips photo horizontally while keeping watermark upright & un-mirrored', () async {
      // Create asymmetric image: left half pure red, right half pure blue
      final srcImg = img.Image(width: 640, height: 480);
      for (int y = 0; y < 480; y++) {
        for (int x = 0; x < 640; x++) {
          if (x < 320) {
            srcImg.setPixelRgba(x, y, 220, 30, 30, 255);
          } else {
            srcImg.setPixelRgba(x, y, 30, 60, 220, 255);
          }
        }
      }
      final rawBytes = Uint8List.fromList(img.encodeJpg(srcImg, quality: 95));
      final service = WatermarkService.instance;

      // 1) Watermark OFF + mirrorPhoto: true must bypass fast-path no-op and mirror canvas
      const noStampSettings = SettingsModel(
        showWatermark: false,
        aspectRatio: CameraAspectRatio.ratioFull,
      );
      final mirroredNoStamp = await service.applyWatermarkToBytes(
        imageBytes: rawBytes,
        settings: noStampSettings,
        position: _makePosition(),
        mirrorPhoto: true,
      );
      expect(identical(mirroredNoStamp, rawBytes), isFalse);
      final decodedNoStamp = img.decodeImage(mirroredNoStamp);
      expect(decodedNoStamp, isNotNull);
      expect(decodedNoStamp!.width, 640);
      expect(decodedNoStamp.height, 480);
      final leftPx = decodedNoStamp.getPixel(40, 240);
      final rightPx = decodedNoStamp.getPixel(600, 240);
      expect(leftPx.b, greaterThan(leftPx.r));
      expect(rightPx.r, greaterThan(rightPx.b));

      // 2) Watermark ON + mirrorPhoto: true + custom address keeps watermark upright
      const stampedSettings = SettingsModel(
        showWatermark: true,
        watermarkPosition: WatermarkPosition.bottomLeft,
        useCustomAddress: true,
        customAddress: 'Phòng Server B2',
      );
      final mirroredStamped = await service.applyWatermarkToBytes(
        imageBytes: rawBytes,
        settings: stampedSettings,
        position: _makePosition(),
        address: 'Hoàn Kiếm, Hà Nội',
        compassHeading: 90.0,
        timestamp: DateTime(2026, 12, 4, 15, 0, 0),
        mirrorPhoto: true,
      );
      final decodedStamped = img.decodeImage(mirroredStamped);
      expect(decodedStamped, isNotNull);
      expect(decodedStamped!.width, 640);
      expect(decodedStamped.height, 480);
      // Top area (free of bottom-left watermark) remains horizontally mirrored
      final topLeftPx = decodedStamped.getPixel(40, 40);
      final topRightPx = decodedStamped.getPixel(600, 40);
      expect(topLeftPx.b, greaterThan(topLeftPx.r));
      expect(topRightPx.r, greaterThan(topRightPx.b));
    });

    test('FulookWatermarkFormatter.shadowsFor emits downward ambient shadow without negative offsets or black outline halo', () {
      expect(FulookWatermarkFormatter.referenceShortEdge, 390.0);
      expect(FulookWatermarkFormatter.marginFraction, 0.014);
      expect(FulookWatermarkFormatter.maxWidthFraction, 0.972);

      for (final style in WatermarkShadowStyle.values) {
        for (final scale in const [0.6, 1.0, 1.8, 4.0]) {
          final shadows = FulookWatermarkFormatter.shadowsFor(style, scale);
          expect(shadows, hasLength(1), reason: '$style @ $scale');
          final shadow = shadows.single;
          expect(shadow.offset.dx, 0.0);
          expect(shadow.offset.dy, greaterThan(0.0));
          expect(shadow.blurRadius, greaterThan(0.0));
          expect(shadow.color.a, lessThan(0.5));
        }
      }
    });

    test('renderWatermarkOverlayPng scales entire cluster proportionally across 60%, 100%, 180% with 1:1 parity', () async {
      final service = WatermarkService.instance;
      const baseSettings = SettingsModel(
        showAppName: true,
        showDateTime: true,
        showAddress: true,
        stampBgOpacity: 0.28,
      );

      Future<(int w, int h)> renderSize(double scalePct, int frameWidth) async {
        final file = await service.renderWatermarkOverlayPng(
          settings: baseSettings.copyWith(fontScalePercent: scalePct),
          position: _makePosition(),
          address: '45 Bạch Đằng, Hải Châu, Đà Nẵng',
          timestamp: DateTime(2026, 12, 5, 10, 15, 0),
          width: frameWidth,
        );
        expect(file, isNotNull);
        try {
          final decoded = img.decodePng(await file!.readAsBytes());
          expect(decoded, isNotNull);
          return (decoded!.width, decoded.height);
        } finally {
          if (file != null && await file.exists()) {
            await file.delete();
          }
        }
      }

      final (w60, h60) = await renderSize(60.0, 390);
      final (w100, h100) = await renderSize(100.0, 390);
      final (w180, h180) = await renderSize(180.0, 390);

      expect(w60, lessThan(w100));
      expect(w100, lessThan(w180));
      expect(h60, lessThan(h100));
      expect(h100, lessThan(h180));

      // Verify 2x frame width (780 vs 390) scales 100% cluster linearly (~2x)
      final (w100At780, h100At780) = await renderSize(100.0, 780);
      expect(w100At780 / w100, closeTo(2.0, 0.08));
      expect(h100At780 / h100, closeTo(2.0, 0.08));
    });

    test('applyWatermarkToBytes renders clean defaults & 60/100/180% scales cleanly across aspect ratios', () async {
      final rawJpeg = createSyntheticJpeg(width: 800, height: 600);
      final service = WatermarkService.instance;

      for (final ratio in CameraAspectRatio.values) {
        for (final scalePct in const [60.0, 100.0, 180.0]) {
          final settings = SettingsModel(
            aspectRatio: ratio,
            fontScalePercent: scalePct,
          );
          final out = await service.applyWatermarkToBytes(
            imageBytes: rawJpeg,
            settings: settings,
            position: _makePosition(),
            address: 'Q. Cầu Giấy, Hà Nội',
            timestamp: DateTime(2026, 12, 5, 10, 30, 0),
          );
          expect(out, isNotEmpty, reason: '${ratio.name} @ $scalePct%');
          final decoded = img.decodeImage(out);
          expect(decoded, isNotNull, reason: '${ratio.name} @ $scalePct%');
          if (ratio == CameraAspectRatio.ratio1_1) {
            expect(decoded!.width, decoded.height);
          }
        }
      }
    });
  });

  group('VideoMetadata & StorageService Tests', () {
    test('VideoMetadata serialization roundtrip, copyWith, and equality', () {
      final original = VideoMetadata(
        timestamp: DateTime(2026, 12, 3, 20, 37, 4),
        latitude: 21.0361,
        longitude: 105.7908,
        altitude: 12.5,
        accuracy: 6.2,
        heading: 215.4,
        address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
        appName: 'FULOOK PRO',
        showAppName: true,
        customNote: 'Tuyến cáp quang #4',
        showCustomNote: true,
        watermarkPosition: WatermarkPosition.topRight,
        burnedIn: true,
      );

      final jsonStr = original.toJson();
      final decoded = VideoMetadata.fromJson(jsonStr);

      expect(decoded, equals(original));
      expect(decoded.hashCode, equals(original.hashCode));
      expect(decoded.burnedIn, isTrue);
      expect(decoded.watermarkPosition, WatermarkPosition.topRight);
      expect(decoded.address, 'Hoàn Kiếm, Hà Nội, Việt Nam');

      final copy = original.copyWith(burnedIn: false, customNote: 'Updated');
      expect(copy.burnedIn, isFalse);
      expect(copy.customNote, 'Updated');
      expect(copy.latitude, original.latitude);
    });

    test('VideoMetadata.fromMap handles missing/unknown fields gracefully', () {
      final parsed = VideoMetadata.fromMap({
        'timestamp': 1796305024000,
        'watermarkPosition': 'unknownCorner',
      });
      expect(parsed.watermarkPosition, WatermarkPosition.bottomLeft);
      expect(parsed.appName, 'FULOOK');
      expect(parsed.showAppName, isTrue);
      expect(parsed.burnedIn, isFalse);
      expect(parsed.latitude, isNull);
    });

    test('isVideo and isVideoFile helper accurately identifies video formats', () {
      expect(StorageService.isVideo('path/to/video.mp4'), isTrue);
      expect(StorageService.isVideo('path/to/video.MOV'), isTrue);
      expect(StorageService.isVideo('path/to/video.mov'), isTrue);
      expect(StorageService.isVideo('path/to/video.MP4'), isTrue);
      expect(StorageService.isVideo('path/to/photo.jpg'), isFalse);
      expect(StorageService.isVideo('path/to/photo.jpeg'), isFalse);
      expect(StorageService.isVideo('path/to/photo.png'), isFalse);
      expect(StorageService.isVideo('path/to/video.mp4.meta.json'), isFalse);
      expect(StorageService.isVideo('path/to/file.txt'), isFalse);
      expect(StorageService.isVideo(''), isFalse);

      final dummyVideo = File('test_clip.mp4');
      final dummyPhoto = File('test_photo.jpg');
      expect(StorageService.isVideoFile(dummyVideo), isTrue);
      expect(StorageService.isVideoFile(dummyPhoto), isFalse);
    });

    test('saveVideo persists .meta.json sidecar, getSavedPhotos excludes .meta.json, and deletePhoto cleans both', () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );

        final rawVideoFile = File('${tempDir.path}/raw_capture.mp4');
        await rawVideoFile.writeAsString('DUMMY_MP4_VIDEO_BYTES');

        final meta = VideoMetadata(
          timestamp: DateTime(2026, 12, 3, 20, 40, 0),
          latitude: 21.0361,
          longitude: 105.7908,
          altitude: 11.8,
          accuracy: 5.0,
          heading: 88.0,
          address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
          appName: 'FULOOK',
          showAppName: true,
          customNote: 'Trụ đèn T2',
          showCustomNote: true,
          watermarkPosition: WatermarkPosition.bottomRight,
          burnedIn: true,
        );

        final saved = await StorageService.instance.saveVideo(
          rawVideoFile,
          metadata: meta,
        );
        final sidecarFile = File(StorageService.metadataPathFor(saved.path));

        expect(await saved.exists(), isTrue);
        expect(await sidecarFile.exists(), isTrue);
        expect(saved.path, contains('Fulook'));
        expect(saved.path, contains('VID_'));
        expect(saved.path.endsWith('.mp4'), isTrue);

        // Verify sidecar load matches recorded metadata + populated real SHA-256
        final loadedMeta = await StorageService.instance.loadVideoMetadata(saved);
        expect(loadedMeta, isNotNull);
        expect(loadedMeta!.sha256Hash, isNotNull);
        expect(loadedMeta.sha256Hash!.length, 64);
        expect(loadedMeta, equals(meta.copyWith(sha256Hash: loadedMeta.sha256Hash)));

        // Verify getSavedPhotos returns the video and strictly excludes .meta.json
        final list = await StorageService.instance.getSavedPhotos();
        final normalizedSavedPath = saved.path.replaceAll('\\', '/');
        expect(
          list.any((f) => f.path.replaceAll('\\', '/') == normalizedSavedPath),
          isTrue,
        );
        expect(
          list.any((f) => f.path.toLowerCase().endsWith('.meta.json')),
          isFalse,
        );
        expect(
          list.any((f) => f.path.toLowerCase().endsWith('.json')),
          isFalse,
        );

        // Verify deletion removes BOTH the video and its .meta.json sidecar
        final deleted = await StorageService.instance.deletePhoto(saved);
        expect(deleted, isTrue);
        expect(await saved.exists(), isFalse);
        expect(await sidecarFile.exists(), isFalse);
        expect(await StorageService.instance.loadVideoMetadata(saved), isNull);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });

    test('savePhoto, verifyMediaIntegrity, updateMediaNote (locked fields), and Originals exclusion', () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_photo_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );

        final stampedTemp = File('${tempDir.path}/stamped.jpg');
        final rawTemp = File('${tempDir.path}/raw.jpg');
        final stampedImg = img.Image(width: 120, height: 90);
        img.fill(stampedImg, color: img.ColorRgba8(10, 80, 160, 255));
        final rawImg = img.Image(width: 120, height: 90);
        img.fill(rawImg, color: img.ColorRgba8(200, 40, 20, 255));
        final stampedBytes = Uint8List.fromList(img.encodeJpg(stampedImg));
        final rawBytes = Uint8List.fromList(img.encodeJpg(rawImg));
        await stampedTemp.writeAsBytes(stampedBytes);
        await rawTemp.writeAsBytes(rawBytes);

        final expectedStampedSha = StorageService.computeSha256Hex(stampedBytes);
        final expectedRawSha = StorageService.computeSha256Hex(rawBytes);
        expect(expectedStampedSha, isNot(equals(expectedRawSha)));

        final capturedAt = DateTime(2026, 12, 3, 21, 5, 30);
        final meta = MediaMetadata(
          timestamp: capturedAt,
          latitude: 21.0361,
          longitude: 105.7908,
          altitude: 12.4,
          accuracy: 4.5,
          heading: 180.0,
          address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
          projectName: 'DA-01 • Trạm biến áp',
          inspectorName: 'KS. An',
          zoomLevel: 2.0,
          aspectRatio: '4:3',
          watermarkStyle: 3,
          coordinateFormat: 'utm',
          burnedIn: true,
        );

        final saved = await StorageService.instance.savePhoto(
          stampedTemp,
          metadata: meta,
          originalRawFile: rawTemp,
        );

        expect(await saved.exists(), isTrue);
        expect(
          saved.path.replaceAll('\\', '/').split('/').last,
          matches(RegExp(r'^FUL_\d{8}_\d{6}\.jpg$')),
        );
        // Saving a second photo with the same timestamp appends a minimal _1 collision suffix
        final collisionTemp = File('${tempDir.path}/collision_src.jpg');
        await collisionTemp.writeAsBytes(stampedBytes);
        final savedCollision = await StorageService.instance.savePhoto(
          collisionTemp,
          metadata: meta,
        );
        expect(
          savedCollision.path.replaceAll('\\', '/').split('/').last,
          matches(RegExp(r'^FUL_\d{8}_\d{6}_1\.jpg$')),
        );
        await StorageService.instance.deletePhoto(savedCollision);
        final loaded = await StorageService.instance.loadMediaMetadata(saved);
        expect(loaded, isNotNull);
        expect(loaded!.sha256Hash, expectedStampedSha);
        expect(loaded.originalPath, isNotNull);
        expect(loaded.originalPath!, contains('Originals'));
        final originalFile = File(loaded.originalPath!);
        expect(await originalFile.exists(), isTrue);
        // Verify saveOriginal preserved exact unwatermarked bytes separately from stamped photo
        expect(
          StorageService.computeSha256Hex(await originalFile.readAsBytes()),
          expectedRawSha,
        );

        // Place 0-byte corrupt file, .tmp, .part, and hidden file in Fulook/
        final fulookDir = saved.parent;
        await File('${fulookDir.path}/corrupt_zero.jpg').writeAsBytes(const []);
        await File('${fulookDir.path}/incomplete.jpg.tmp').writeAsString('tmp');
        await File('${fulookDir.path}/partial.mp4.part').writeAsString('part');
        await File('${fulookDir.path}/.hidden.jpg').writeAsBytes(stampedBytes);

        // getSavedPhotos must return ONLY non-empty stamped FUL_ file and NOT Originals/, 0-byte, .tmp, .part, or hidden files
        final galleryFiles = await StorageService.instance.getSavedPhotos();
        expect(galleryFiles.length, 1);
        expect(
          galleryFiles.first.path.replaceAll('\\', '/'),
          saved.path.replaceAll('\\', '/'),
        );

        // verifyMediaIntegrity -> verified
        final verified = await StorageService.instance.verifyMediaIntegrity(saved);
        expect(verified.state, IntegrityState.verified);
        expect(verified.storedHash, loaded.sha256Hash);
        expect(verified.computedHash, loaded.sha256Hash);

        // updateMediaNote updates ONLY note while keeping timestamp/GPS/address/hash locked
        final noted = await StorageService.instance.updateMediaNote(
          saved,
          'Đã nghiệm thu cọc C12',
        );
        expect(noted, isNotNull);
        expect(noted!.customNote, 'Đã nghiệm thu cọc C12');
        expect(noted.showCustomNote, isTrue);
        expect(noted.timestamp, capturedAt);
        expect(noted.latitude, 21.0361);
        expect(noted.longitude, 105.7908);
        expect(noted.address, 'Hoàn Kiếm, Hà Nội, Việt Nam');
        expect(noted.sha256Hash, loaded.sha256Hash);

        // Tampering photo bytes triggers IntegrityState.tampered
        await saved.writeAsBytes([1, 2, 3, 4, 5], flush: true);
        final tampered = await StorageService.instance.verifyMediaIntegrity(saved);
        expect(tampered.state, IntegrityState.tampered);
        expect(tampered.computedHash, isNot(equals(tampered.storedHash)));

        final stats = await StorageService.instance.getLocalStorageStats();
        expect(stats.photoCount, 1);
        expect(stats.totalBytes, greaterThan(0));
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });

    test('rotatePhoto90 rotates photo 90° clockwise and updates .meta.json SHA-256 atomically', () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_rotate_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );

        // Non-square 120x80 image with distinct green marker in top-left quadrant
        final srcImg = img.Image(width: 120, height: 80);
        img.fill(srcImg, color: img.ColorRgba8(30, 50, 180, 255));
        for (int y = 0; y < 20; y++) {
          for (int x = 0; x < 30; x++) {
            srcImg.setPixelRgba(x, y, 20, 220, 40, 255);
          }
        }
        final rawFile = File('${tempDir.path}/rect_src.jpg');
        await rawFile.writeAsBytes(img.encodeJpg(srcImg, quality: 95));

        final saved = await StorageService.instance.savePhoto(
          rawFile,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 4, 16, 0, 0),
            latitude: 21.0361,
            longitude: 105.7908,
            address: 'Hoàn Kiếm, Hà Nội',
            burnedIn: true,
          ),
        );
        final metaBefore = await StorageService.instance.loadMediaMetadata(saved);
        expect(metaBefore, isNotNull);

        final rotated = await StorageService.instance.rotatePhoto90(saved);
        expect(rotated, isNotNull);
        expect(rotated!.path, saved.path);

        final rotatedBytes = await rotated.readAsBytes();
        final decoded = img.decodeImage(rotatedBytes);
        expect(decoded, isNotNull);
        expect(decoded!.width, 80);
        expect(decoded.height, 120);
        // Original top-left green corner rotates clockwise to top-right
        final topRightPx = decoded.getPixel(70, 10);
        expect(topRightPx.g, greaterThan(topRightPx.b));

        final metaAfter = await StorageService.instance.loadMediaMetadata(rotated);
        expect(metaAfter, isNotNull);
        expect(metaAfter!.sha256Hash, StorageService.computeSha256Hex(rotatedBytes));
        expect(metaAfter.sha256Hash, isNot(equals(metaBefore!.sha256Hash)));

        final integrity = await StorageService.instance.verifyMediaIntegrity(rotated);
        expect(integrity.state, IntegrityState.verified);

        final missingResult = await StorageService.instance.rotatePhoto90(
          File('${tempDir.path}/does_not_exist.jpg'),
        );
        expect(missingResult, isNull);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });
  });

  group('OfflinePdfService Tests', () {
    test('buildPdf14Document creates valid PDF 1.4 container with xref and %%EOF', () {
      final pageImg = img.Image(width: 120, height: 170);
      img.fill(pageImg, color: img.ColorRgba8(247, 250, 253, 255));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(pageImg, quality: 85));

      final pdfBytes = OfflinePdfService.buildPdf14Document([
        (jpegBytes: jpgBytes, width: 120, height: 170),
        (jpegBytes: jpgBytes, width: 120, height: 170),
      ]);

      final pdfText = latin1.decode(pdfBytes);
      expect(pdfText.startsWith('%PDF-1.4\n'), isTrue);
      expect(pdfText, contains('/Type /Catalog'));
      expect(pdfText, contains('/Count 2'));
      expect(pdfText, contains('/Filter /DCTDecode'));
      expect(pdfText, contains('xref\n'));
      expect(pdfText, contains('startxref\n'));
      expect(pdfText.trimRight().endsWith('%%EOF'), isTrue);

      // Exact PDF 1.4 20-byte xref entry format & byte-offset validation
      final xrefIdx = pdfText.indexOf('xref\n');
      final trailerIdx = pdfText.indexOf('trailer\n');
      expect(xrefIdx, greaterThan(0));
      expect(trailerIdx, greaterThan(xrefIdx));

      final xrefSection = pdfText.substring(xrefIdx, trailerIdx);
      final xrefLines = xrefSection.split('\n');
      // xref, "0 9", 9 entries (1 free + 8 objects = 2 + 2*3), trailing ""
      expect(xrefLines[0], 'xref');
      expect(xrefLines[1], '0 9');
      expect(xrefLines[2], '0000000000 65535 f ');
      expect(utf8.encode('${xrefLines[2]}\n').length, 20);

      for (int objId = 1; objId <= 8; objId++) {
        final entry = xrefLines[2 + objId];
        // Every PDF 1.4 xref line MUST be exactly 20 bytes including '\n'
        expect(utf8.encode('$entry\n').length, 20, reason: 'obj $objId xref line');
        expect(
          RegExp(r'^\d{10} 00000 n $').hasMatch(entry),
          isTrue,
          reason: 'obj $objId format: "$entry"',
        );
        final byteOffset = int.parse(entry.substring(0, 10));
        final expectedHeader = ascii.encode('$objId 0 obj\n');
        expect(
          pdfBytes.sublist(byteOffset, byteOffset + expectedHeader.length),
          equals(expectedHeader),
          reason: 'obj $objId byte offset mismatch',
        );
      }

      final startxrefMatch = RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(pdfText);
      expect(startxrefMatch, isNotNull);
      expect(int.parse(startxrefMatch!.group(1)!), xrefIdx);
    });

    test('buildPdf14Document throws ArgumentError on empty pages', () {
      expect(
        () => OfflinePdfService.buildPdf14Document(const []),
        throwsArgumentError,
      );
    });
  });

  group('Pure-Local Offline Features & Memory Cache Tests', () {
    test('SettingsModel new fields serialization, copyWith, clamping & backward-compat showGrid migration', () async {
      const defaults = SettingsModel();
      expect(defaults.gridType, GridOverlayType.none);
      expect(defaults.showGrid, isFalse);
      expect(defaults.burstMode, isFalse);
      expect(defaults.intervalSeconds, 0);
      expect(defaults.showCompassHud, isFalse);
      expect(defaults.activeSavedPlaceId, isNull);
      expect(defaults.offlineMode, isTrue);

      expect(GridOverlayType.none.displayName, 'Tắt');
      expect(GridOverlayType.thirds.displayName, '3×3');
      expect(GridOverlayType.crosshair.displayName, 'Tâm điểm');

      // Backward-compatible showGrid copyWith mapping & interval clamping
      final legacyOn = defaults.copyWith(showGrid: true, intervalSeconds: 99);
      expect(legacyOn.gridType, GridOverlayType.thirds);
      expect(legacyOn.showGrid, isTrue);
      expect(legacyOn.intervalSeconds, 60);

      final legacyOff = legacyOn.copyWith(showGrid: false, intervalSeconds: -5);
      expect(legacyOff.gridType, GridOverlayType.none);
      expect(legacyOff.showGrid, isFalse);
      expect(legacyOff.intervalSeconds, 0);

      final configured = defaults.copyWith(
        gridType: GridOverlayType.crosshair,
        burstMode: true,
        intervalSeconds: 5,
        showCompassHud: true,
        activeSavedPlaceId: 'place_42',
      );
      expect(configured.showGrid, isTrue);
      expect(configured.gridType, GridOverlayType.crosshair);
      expect(configured.burstMode, isTrue);
      expect(configured.intervalSeconds, 5);
      expect(configured.showCompassHud, isTrue);
      expect(configured.activeSavedPlaceId, 'place_42');
      expect(configured.offlineMode, isTrue);

      // JSON roundtrip preserves all new fields
      final restoredJson = SettingsModel.fromJson(configured.toJson());
      expect(restoredJson, equals(configured));
      expect(restoredJson.hashCode, equals(configured.hashCode));

      // clearActiveSavedPlaceId clears activeSavedPlaceId cleanly
      final cleared = configured.copyWith(clearActiveSavedPlaceId: true);
      expect(cleared.activeSavedPlaceId, isNull);

      // SharedPreferences save/load roundtrip
      await configured.save();
      final loaded = await SettingsModel.load();
      expect(loaded, equals(configured));

      // Legacy migration: fulook_show_grid: true without fulook_grid_type -> GridOverlayType.thirds
      SharedPreferences.setMockInitialValues({
        'fulook_clean_stamp_v2_migrated': true,
        'fulook_show_grid': true,
      });
      final migratedLegacyGrid = await SettingsModel.load();
      expect(migratedLegacyGrid.gridType, GridOverlayType.thirds);
      expect(migratedLegacyGrid.showGrid, isTrue);

      // JSON fromMap backward compatibility when gridType missing and showGrid present
      final mapFromLegacy = SettingsModel.fromMap({'showGrid': true});
      expect(mapFromLegacy.gridType, GridOverlayType.thirds);
      expect(mapFromLegacy.showGrid, isTrue);
    });

    test('StorageService synchronous memory cache, flipPhotoHorizontal & retroApplyWatermark', () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_local_ops_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );

        final storage = StorageService.instance;
        storage.clearMemoryCacheForTest();
        expect(storage.peekCachedPhotos, isNull);
        expect(storage.peekCachedStats, isNull);
        expect(storage.peekCachedMetadata('missing.jpg'), isNull);

        // Warm index & stats from empty directory
        expect(await storage.getSavedPhotos(), isEmpty);
        expect(storage.peekCachedPhotos, isEmpty);
        final initialStats = await storage.getLocalStorageStats();
        expect(initialStats.photoCount, 0);
        expect(storage.peekCachedStats, equals(initialStats));

        // Build asymmetric 120x80 image: blue background with green top-left quadrant
        final srcImg = img.Image(width: 120, height: 80);
        img.fill(srcImg, color: img.ColorRgba8(30, 60, 210, 255));
        for (int y = 0; y < 24; y++) {
          for (int x = 0; x < 36; x++) {
            srcImg.setPixelRgba(x, y, 20, 220, 40, 255);
          }
        }
        final rawFile = File('${tempDir.path}/src_asym.jpg');
        await rawFile.writeAsBytes(img.encodeJpg(srcImg, quality: 95));

        final origRawImg = img.Image(width: 120, height: 80);
        img.fill(origRawImg, color: img.ColorRgba8(210, 40, 30, 255));
        final origRawFile = File('${tempDir.path}/orig_raw.jpg');
        await origRawFile.writeAsBytes(img.encodeJpg(origRawImg, quality: 95));

        final saved = await storage.savePhoto(
          rawFile,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 5, 11, 0, 0),
            latitude: 21.0361,
            longitude: 105.7908,
            address: 'Cầu Giấy, Hà Nội',
            burnedIn: false,
          ),
          originalRawFile: origRawFile,
        );

        // Synchronous memory cache updated on savePhoto
        final peekList = storage.peekCachedPhotos;
        expect(peekList, isNotNull);
        expect(peekList!.map((f) => f.path), contains(saved.path));
        final peekMeta = storage.peekCachedMetadata(saved.path);
        expect(peekMeta, isNotNull);
        expect(peekMeta!.address, 'Cầu Giấy, Hà Nội');
        expect(storage.peekCachedStats, isNotNull);
        expect(storage.peekCachedStats!.photoCount, 1);

        // flipPhotoHorizontal mirrors image horizontally & updates SHA-256 + memory cache
        final flipped = await storage.flipPhotoHorizontal(saved);
        expect(flipped, isNotNull);
        final flippedBytes = await flipped!.readAsBytes();
        final decodedFlipped = img.decodeImage(flippedBytes);
        expect(decodedFlipped, isNotNull);
        expect(decodedFlipped!.width, 120);
        expect(decodedFlipped.height, 80);
        // Green quadrant moved from top-left (x=10) to top-right (x=105)
        final topLeftAfterFlip = decodedFlipped.getPixel(10, 10);
        final topRightAfterFlip = decodedFlipped.getPixel(105, 10);
        expect(topLeftAfterFlip.b, greaterThan(topLeftAfterFlip.g));
        expect(topRightAfterFlip.g, greaterThan(topRightAfterFlip.b));

        final metaAfterFlip = storage.peekCachedMetadata(saved.path);
        expect(metaAfterFlip, isNotNull);
        expect(
          metaAfterFlip!.sha256Hash,
          StorageService.computeSha256Hex(flippedBytes),
        );
        expect(
          (await storage.verifyMediaIntegrity(saved)).state,
          IntegrityState.verified,
        );

        // retroApplyWatermark burns stamp offline using archived originalRawFile
        const stampSettings = SettingsModel(
          showWatermark: true,
          useCustomAddress: true,
          customAddress: 'Mốc C12 Offline',
        );
        final restamped = await storage.retroApplyWatermark(saved, stampSettings);
        expect(restamped, isNotNull);
        final restampedBytes = await restamped!.readAsBytes();
        expect(img.decodeImage(restampedBytes), isNotNull);

        final metaAfterStamp = storage.peekCachedMetadata(saved.path);
        expect(metaAfterStamp, isNotNull);
        expect(metaAfterStamp!.burnedIn, isTrue);
        expect(
          metaAfterStamp.sha256Hash,
          StorageService.computeSha256Hex(restampedBytes),
        );
        expect(
          (await storage.verifyMediaIntegrity(saved)).state,
          IntegrityState.verified,
        );

        // deletePhoto removes from memory cache & stats synchronously
        expect(await storage.deletePhoto(saved), isTrue);
        expect(storage.peekCachedPhotos, isEmpty);
        expect(storage.peekCachedMetadata(saved.path), isNull);
        expect(storage.peekCachedStats!.photoCount, 0);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });

    test('LocationService SavedPlace save/nearest-match/delete & strict offlineMode zero-network guarantee', () async {
      // SavedPlace serialization roundtrip
      final samplePlace = SavedPlace(
        id: 'p1',
        name: 'Trạm A1',
        address: '12 Xuân Thủy, Cầu Giấy, Hà Nội',
        latitude: 21.0368,
        longitude: 105.7830,
        createdAt: DateTime(2026, 12, 5, 12, 0, 0),
      );
      expect(SavedPlace.fromMap(samplePlace.toMap()), equals(samplePlace));

      final svc = LocationService.instance;
      // Fails cleanly when both name and address are blank
      final blankPlace = await svc.savePlace(name: '   ', address: '   ');
      expect(blankPlace, isNull);

      final saved = await svc.savePlace(
        name: 'Trạm A1',
        address: '12 Xuân Thủy, Cầu Giấy, Hà Nội',
        latitude: 21.0368,
        longitude: 105.7830,
      );
      expect(saved, isNotNull);
      expect(svc.savedPlaces, hasLength(1));

      // Reload from SharedPreferences preserves saved places
      svc.debugResetSavedPlacesForTest();
      expect(svc.savedPlaces, isEmpty);
      await svc.loadSavedPlaces();
      expect(svc.savedPlaces, hasLength(1));
      expect(svc.savedPlaces.first.name, 'Trạm A1');

      // Nearest match within 65m succeeds, >65m (~150m away) returns null
      final near = svc.findNearestSavedPlace(21.0369, 105.7830);
      expect(near, isNotNull);
      expect(near!.id, saved!.id);
      expect(svc.findNearestSavedPlace(21.0382, 105.7830), isNull);

      // Strict offlineMode == true zero-network guarantee:
      // Any HttpClient creation or native geocoding call throws immediately.
      await SettingsController.instance.updateSettings(offlineMode: true);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.fulook.fulook/geocoder'),
        (call) async => throw StateError('Native geocoder forbidden in offlineMode'),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.fulook.fulook/env'),
        (call) async {
          if (call.method == 'isNetworkOnline') {
            throw StateError('Network check forbidden in offlineMode');
          }
          return null;
        },
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.fulook.fulook/network'),
        (call) async => throw StateError('Network channel forbidden in offlineMode'),
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.fulook.fulook/geocoder'),
          null,
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.fulook.fulook/env'),
          null,
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.fulook.fulook/network'),
          null,
        );
      });

      await HttpOverrides.runZoned(
        () async {
          // Primary SavedPlace resolution inside 65m
          final resolvedSaved = await svc.resolveAddress(21.03685, 105.7830);
          expect(resolvedSaved, '12 Xuân Thủy, Cầu Giấy, Hà Nội');

          // Urban district offline fallback outside 65m (Ho Chi Minh City District 1)
          final resolvedDistrict = await svc.resolveAddress(10.7769, 106.7009);
          expect(resolvedDistrict, 'Quận 1, TP. Hồ Chí Minh');

          // Outside Vietnam (e.g. Android Emulator Mountain View) resolves offline place name
          final resolvedOutsideVn = await svc.resolveAddress(37.422, -122.084);
          expect(resolvedOutsideVn, 'Amphitheatre Pkwy, Mountain View, California');
          expect(await svc.resolveAddress(48.8566, 2.3522), 'Paris, Pháp');
        },
        createHttpClient: (_) =>
            throw StateError('HTTP socket forbidden in offlineMode'),
      );

      // Delete saved place removes from memory & SharedPreferences
      await svc.deleteSavedPlace(saved.id);
      expect(svc.savedPlaces, isEmpty);
      svc.debugResetSavedPlacesForTest();
      await svc.loadSavedPlaces();
      expect(svc.savedPlaces, isEmpty);
    });
  });

  group('Local Field Toolkit Tests', () {
    Uint8List createSyntheticJpeg({int width = 800, int height = 600}) {
      final testImage = img.Image(width: width, height: height);
      img.fill(testImage, color: img.ColorRgba8(50, 100, 150, 255));
      return Uint8List.fromList(img.encodeJpg(testImage));
    }

    setUp(() async {
      await LocationService.instance.clearDistanceAnchor();
    });

    tearDown(() async {
      await LocationService.instance.clearDistanceAnchor();
    });

    test('SettingsModel new toolkit fields & CameraFilterPreset', () async {
      const defaults = SettingsModel();
      expect(defaults.colorFilter, CameraFilterPreset.none);
      expect(defaults.showAnchorDistance, isFalse);

      expect(CameraFilterPreset.none.displayName, 'Gốc');
      expect(CameraFilterPreset.vivid.displayName, 'Rõ nét');
      expect(CameraFilterPreset.document.displayName, 'Tài liệu');
      expect(CameraFilterPreset.night.displayName, 'Sáng đêm');
      expect(CameraFilterPreset.warm.displayName, 'Phim dịu');

      expect(CameraFilterPreset.none.colorMatrix, isNull);
      for (final preset in CameraFilterPreset.values.where(
        (p) => p != CameraFilterPreset.none,
      )) {
        expect(preset.colorMatrix, isNotNull);
        expect(preset.colorMatrix!.length, 20);
      }

      final configured = defaults.copyWith(
        colorFilter: CameraFilterPreset.document,
        showAnchorDistance: true,
      );
      expect(configured.colorFilter, CameraFilterPreset.document);
      expect(configured.showAnchorDistance, isTrue);

      // JSON & SharedPreferences roundtrips
      final restoredJson = SettingsModel.fromJson(configured.toJson());
      expect(restoredJson, equals(configured));
      expect(restoredJson.hashCode, equals(configured.hashCode));

      await configured.save();
      final loaded = await SettingsModel.load();
      expect(loaded, equals(configured));
    });

    test('LocationService Distance Anchor set, distanceFromAnchor & clearDistanceAnchor (offline)', () async {
      final svc = LocationService.instance;
      expect(svc.hasDistanceAnchor, isFalse);
      expect(svc.anchorLatitude, isNull);
      expect(svc.anchorLongitude, isNull);
      expect(svc.anchorLabel, isNull);
      expect(svc.distanceFromAnchor(_makePosition()), isNull);

      final emitted = <bool>[];
      final sub = svc.anchorStream.listen(emitted.add);
      addTearDown(sub.cancel);

      // Zero/missing coords return false cleanly
      expect(
        await svc.setDistanceAnchor(latitude: 0.0, longitude: 0.0),
        isFalse,
      );
      expect(await svc.setDistanceAnchor(), isFalse);

      // Set explicit anchor in Hanoi
      final ok = await svc.setDistanceAnchor(
        label: '  Mốc Cổng Chính  ',
        latitude: 21.0361,
        longitude: 105.7908,
      );
      expect(ok, isTrue);
      expect(svc.hasDistanceAnchor, isTrue);
      expect(svc.anchorLatitude, closeTo(21.0361, 1e-6));
      expect(svc.anchorLongitude, closeTo(105.7908, 1e-6));
      expect(svc.anchorLabel, 'Mốc Cổng Chính');

      // Persisted in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('fulook_anchor_lat'), closeTo(21.0361, 1e-6));
      expect(prefs.getDouble('fulook_anchor_lng'), closeTo(105.7908, 1e-6));
      expect(prefs.getString('fulook_anchor_label'), 'Mốc Cổng Chính');

      // Short distance (~111m North)
      final nearNorth = _makePosition(latitude: 21.0371, longitude: 105.7908);
      final nearDist = svc.distanceFromAnchor(nearNorth);
      expect(nearDist, isNotNull);
      expect(nearDist!.meters, inInclusiveRange(100.0, 125.0));
      expect(nearDist.bearingDeg, lessThan(5.0));
      expect(nearDist.formatted, startsWith('Cách mốc: '));
      expect(nearDist.formatted, contains('m · '));
      expect(nearDist.formatted, endsWith('N'));

      // Long distance (>= 1000m East -> km formatting)
      final farEast = _makePosition(latitude: 21.0361, longitude: 105.8058);
      final farDist = svc.distanceFromAnchor(farEast);
      expect(farDist, isNotNull);
      expect(farDist!.meters, greaterThan(1000.0));
      expect(farDist.bearingDeg, closeTo(90.0, 2.0));
      expect(farDist.formatted, contains('km · '));
      expect(farDist.formatted, endsWith('E'));

      await svc.clearDistanceAnchor();
      expect(svc.hasDistanceAnchor, isFalse);
      expect(svc.anchorLatitude, isNull);
      expect(svc.anchorLongitude, isNull);
      expect(svc.anchorLabel, isNull);
      expect(svc.distanceFromAnchor(nearNorth), isNull);
      expect(prefs.getDouble('fulook_anchor_lat'), isNull);

      await Future<void>.delayed(Duration.zero);
      expect(emitted, [true, false]);
    });

    test('WatermarkService & FulookWatermarkFormatter apply colorFilter matrix & anchor distance', () async {
      await LocationService.instance.setDistanceAnchor(
        label: 'Mốc 0',
        latitude: 21.0361,
        longitude: 105.7908,
      );
      final pos = _makePosition(latitude: 21.0371, longitude: 105.7908);

      const settings = SettingsModel(
        showAnchorDistance: true,
        showCoordinates: false,
        showAltitude: false,
        showAccuracy: false,
        showHeading: false,
        showSensorData: false,
      );

      final items = FulookWatermarkFormatter.buildTelemetryItems(
        settings: settings,
        position: pos,
      );
      expect(items.last, startsWith('Cách mốc: '));

      // Color filter bypasses no-op fast-path even when showWatermark == false
      final rawJpeg = createSyntheticJpeg(width: 120, height: 90);
      final filteredOnly = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawJpeg,
        settings: const SettingsModel(
          showWatermark: false,
          aspectRatio: CameraAspectRatio.ratioFull,
          colorFilter: CameraFilterPreset.document,
        ),
        position: pos,
      );
      expect(filteredOnly, isNot(equals(rawJpeg)));
      final decodedFiltered = img.decodeImage(filteredOnly);
      expect(decodedFiltered, isNotNull);
      expect(decodedFiltered!.width, 120);
      expect(decodedFiltered.height, 90);
      // Document filter converts color to grayscale (R == G == B within JPEG compression tolerance)
      final centerPx = decodedFiltered.getPixel(60, 45);
      expect((centerPx.r - centerPx.g).abs(), lessThanOrEqualTo(4));
      expect((centerPx.g - centerPx.b).abs(), lessThanOrEqualTo(4));

      // Stamped photo with watermark + anchor + warm color filter
      final stampedFiltered = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawJpeg,
        settings: settings.copyWith(colorFilter: CameraFilterPreset.warm),
        position: pos,
        address: 'Cầu Giấy, Hà Nội',
      );
      expect(img.decodeImage(stampedFiltered), isNotNull);

      // Invalid/corrupted customLogoBase64 falls back cleanly without crashing
      final fallbackLogoBytes = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawJpeg,
        settings: settings.copyWith(customLogoBase64: '!!!not-valid-base64!!!'),
        position: pos,
        address: 'Cầu Giấy, Hà Nội',
      );
      expect(img.decodeImage(fallbackLogoBytes), isNotNull);
    });

    test('StorageService prewarmIndex, cropPhotoToAspectRatio, enhancePhotoClarity, stitchBeforeAfterPhotos & buildCsvLocationLog', () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_lab_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );

        final storage = StorageService.instance;
        storage.clearMemoryCacheForTest();

        // Create two distinct photos: 160x100 red-ish & 200x100 green-ish
        final imgA = img.Image(width: 160, height: 100);
        img.fill(imgA, color: img.ColorRgba8(180, 60, 50, 255));
        final rawA = File('${tempDir.path}/raw_a.jpg');
        await rawA.writeAsBytes(img.encodeJpg(imgA, quality: 95));

        final imgB = img.Image(width: 200, height: 100);
        img.fill(imgB, color: img.ColorRgba8(50, 170, 90, 255));
        final rawB = File('${tempDir.path}/raw_b.jpg');
        await rawB.writeAsBytes(img.encodeJpg(imgB, quality: 95));

        final savedA = await storage.savePhoto(
          rawA,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 5, 14, 0, 0),
            latitude: 21.0361,
            longitude: 105.7908,
            address: '12 Xuân Thủy, "Cầu Giấy", Hà Nội',
            customNote: 'Trước thi công, mốc A',
            showCustomNote: true,
          ),
        );
        final savedB = await storage.savePhoto(
          rawB,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 5, 14, 5, 0),
            latitude: 21.0370,
            longitude: 105.7915,
            address: 'Trạm B1',
            customNote: 'Sau thi công',
            showCustomNote: true,
          ),
        );

        // Clear memory cache and verify prewarmIndex populates photos, stats & metadata
        storage.clearMemoryCacheForTest();
        expect(storage.peekCachedPhotos, isNull);
        expect(storage.peekCachedStats, isNull);
        expect(storage.peekCachedMetadata(savedA.path), isNull);

        await storage.prewarmIndex();
        await storage.prewarmIndex(); // idempotent second call
        expect(storage.peekCachedPhotos, hasLength(2));
        expect(storage.peekCachedStats, isNotNull);
        expect(storage.peekCachedStats!.photoCount, 2);
        expect(storage.peekCachedMetadata(savedA.path), isNotNull);
        expect(storage.peekCachedMetadata(savedB.path), isNotNull);

        // cropPhotoToAspectRatio: ratioFull is no-op, ratio1_1 crops centered to 100x100
        final fullNoOp = await storage.cropPhotoToAspectRatio(
          savedA,
          CameraAspectRatio.ratioFull,
        );
        expect(fullNoOp?.path, savedA.path);

        final cropped11 = await storage.cropPhotoToAspectRatio(
          savedA,
          CameraAspectRatio.ratio1_1,
        );
        expect(cropped11, isNotNull);
        final decoded11 = img.decodeImage(await cropped11!.readAsBytes());
        expect(decoded11, isNotNull);
        expect(decoded11!.width, 100);
        expect(decoded11.height, 100);
        expect(storage.peekCachedMetadata(savedA.path)?.aspectRatio, '1:1');
        expect(
          (await storage.verifyMediaIntegrity(savedA)).state,
          IntegrityState.verified,
        );

        // cropPhotoToAspectRatio: 16:9 on 200x100 -> 178x100 (or 177x100)
        final cropped169 = await storage.cropPhotoToAspectRatio(
          savedB,
          CameraAspectRatio.ratio16_9,
        );
        expect(cropped169, isNotNull);
        final decoded169 = img.decodeImage(await cropped169!.readAsBytes());
        expect(decoded169, isNotNull);
        expect(decoded169!.width / decoded169.height, closeTo(16.0 / 9.0, 0.05));

        // enhancePhotoClarity updates pixels & keeps integrity verified
        final bytesBeforeEnhance = await savedA.readAsBytes();
        final enhanced = await storage.enhancePhotoClarity(savedA);
        expect(enhanced, isNotNull);
        final bytesAfterEnhance = await enhanced!.readAsBytes();
        expect(bytesAfterEnhance, isNot(equals(bytesBeforeEnhance)));
        expect(
          (await storage.verifyMediaIntegrity(savedA)).state,
          IntegrityState.verified,
        );

        // stitchBeforeAfterPhotos produces side-by-side JPEG <= 1600px wide with merged note
        final stitched = await storage.stitchBeforeAfterPhotos(savedA, savedB);
        expect(stitched, isNotNull);
        final stitchedDecoded = img.decodeImage(await stitched!.readAsBytes());
        expect(stitchedDecoded, isNotNull);
        expect(stitchedDecoded!.width, lessThanOrEqualTo(1600));
        expect(stitchedDecoded.width, greaterThan(stitchedDecoded.height));
        final stitchedMeta = storage.peekCachedMetadata(stitched.path);
        expect(stitchedMeta, isNotNull);
        expect(stitchedMeta!.customNote, 'Đối chiếu Trước – Sau');
        expect(
          (await storage.verifyMediaIntegrity(stitched)).state,
          IntegrityState.verified,
        );

        // buildCsvLocationLog builds RFC-4180 escaped CSV offline
        final csv = storage.buildCsvLocationLog(
          [savedA, savedB],
          {
            savedA.path: storage.peekCachedMetadata(savedA.path),
            savedB.path: storage.peekCachedMetadata(savedB.path),
          },
        );
        final lines = csv.split('\n');
        expect(lines, hasLength(3));
        expect(lines[0], 'STT,Tep,ThoiGian,ViDo,KinhDo,DiaChi,GhiChu');
        expect(lines[1], contains('"12 Xuân Thủy, ""Cầu Giấy"", Hà Nội"'));
        expect(lines[1], contains('"Trước thi công, mốc A"'));
        expect(lines[2], contains(',21.037000,105.791500,Trạm B1,Sau thi công'));
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });

    test('rotatePhoto90 & cropPhotoToAspectRatio synchronize originalRawFile so retroApplyWatermark preserves geometry', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'fulook_transform_retro_sync_',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async {
          if (call.method == 'getApplicationDocumentsDirectory' ||
              call.method == 'getTemporaryDirectory') {
            return tempDir.path;
          }
          return null;
        },
      );

      final storage = StorageService.instance;
      storage.clearMemoryCacheForTest();

      try {
        // Asymmetric 160x80 photo: left half green, right half blue
        final asym = img.Image(width: 160, height: 80);
        for (int y = 0; y < 80; y++) {
          for (int x = 0; x < 160; x++) {
            asym.setPixelRgb(
              x,
              y,
              15,
              x < 80 ? 220 : 25,
              x < 80 ? 25 : 220,
            );
          }
        }
        final origRawFile = File('${tempDir.path}/raw_asym.jpg');
        await origRawFile.writeAsBytes(img.encodeJpg(asym, quality: 92));
        final workFile = File('${tempDir.path}/work_asym.jpg');
        await workFile.writeAsBytes(await origRawFile.readAsBytes());

        final saved = await storage.savePhoto(
          workFile,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 5, 16, 0, 0),
            latitude: 21.0361,
            longitude: 105.7908,
            address: 'Hoàn Kiếm, Hà Nội',
            burnedIn: false,
          ),
          originalRawFile: origRawFile,
        );

        // 1. Rotate 90° clockwise: 160x80 -> 80x160
        final rotated = await storage.rotatePhoto90(saved);
        expect(rotated, isNotNull);
        final rotatedImg = img.decodeImage(await rotated!.readAsBytes())!;
        expect(rotatedImg.width, 80);
        expect(rotatedImg.height, 160);

        // 2. Crop 1:1 -> 80x80
        final cropped = await storage.cropPhotoToAspectRatio(
          saved,
          CameraAspectRatio.ratio1_1,
        );
        expect(cropped, isNotNull);
        final croppedImg = img.decodeImage(await cropped!.readAsBytes())!;
        expect(croppedImg.width, 80);
        expect(croppedImg.height, 80);

        // 3. retroApplyWatermark MUST keep the 80x80 cropped/rotated geometry,
        // NOT revert to the raw 160x80 original!
        const stampSettings = SettingsModel(
          showWatermark: true,
          useCustomAddress: true,
          customAddress: 'Sau xoay & cắt 1:1',
        );
        final stamped = await storage.retroApplyWatermark(saved, stampSettings);
        expect(stamped, isNotNull);
        final stampedImg = img.decodeImage(await stamped!.readAsBytes())!;
        expect(stampedImg.width, 80);
        expect(stampedImg.height, 80);

        final finalMeta = storage.peekCachedMetadata(saved.path);
        expect(finalMeta?.burnedIn, isTrue);
        expect(finalMeta?.aspectRatio, '1:1');
        expect(
          (await storage.verifyMediaIntegrity(saved)).state,
          IntegrityState.verified,
        );
      } finally {
        storage.clearMemoryCacheForTest();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });

    test('StorageService sanitizeProjectSlug & includeProjectInFilename photo naming', () async {
      expect(StorageService.sanitizeProjectSlug('Dự án 01'), 'DU_AN_01');
      expect(StorageService.sanitizeProjectSlug('Trạm biến áp 110kV'), 'TRAM_BIEN');
      expect(StorageService.sanitizeProjectSlug('   ---   '), '');

      final tempDir = await Directory.systemTemp.createTemp('fulook_slug_test_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        },
      );

      try {
        final storage = StorageService.instance;
        storage.clearMemoryCacheForTest();
        await SettingsController.instance.updateSettings(
          includeProjectInFilename: true,
          projectName: 'Dự án 01',
        );

        final src1 = File('${tempDir.path}/src1.jpg');
        await src1.writeAsBytes(createSyntheticJpeg(width: 40, height: 30));
        final ts = DateTime(2026, 12, 14, 9, 15, 30);
        final saved1 = await storage.savePhoto(
          src1,
          metadata: MediaMetadata(
            timestamp: ts,
            projectName: 'Dự án 01',
          ),
        );
        expect(
          saved1.path.replaceAll('\\', '/').split('/').last,
          matches(RegExp(r'^FUL_DU_AN_01_\d{8}_\d{6}\.jpg$')),
        );

        final src2 = File('${tempDir.path}/src2.jpg');
        await src2.writeAsBytes(createSyntheticJpeg(width: 40, height: 30));
        final saved2 = await storage.savePhoto(
          src2,
          metadata: MediaMetadata(
            timestamp: ts,
            projectName: 'Dự án 01',
          ),
        );
        expect(
          saved2.path.replaceAll('\\', '/').split('/').last,
          matches(RegExp(r'^FUL_DU_AN_01_\d{8}_\d{6}(_\d+)?\.jpg$')),
        );
      } finally {
        StorageService.instance.clearMemoryCacheForTest();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {
            // Windows may briefly hold a background file handle during teardown.
          }
        }
      }
    });
  });
}
