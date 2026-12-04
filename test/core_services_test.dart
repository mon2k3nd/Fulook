import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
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
  });

  tearDown(() {
    LocationService.instance.debugSetCompassHeading(null);
  });

  group('SettingsModel Tests', () {
    test('default values are as required', () {
      const settings = SettingsModel();
      expect(settings.showAppName, isTrue);
      expect(settings.appName, 'FULOOK');
      expect(settings.showDateTime, isTrue);
      expect(settings.showCoordinates, isTrue);
      expect(settings.showAltitude, isTrue);
      expect(settings.showAddress, isTrue);
      expect(settings.showHeading, isTrue);
      expect(settings.showAccuracy, isTrue);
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
      expect(settings.showProject, isTrue);
      expect(settings.projectName, 'NT-CG26 • Nghiệm thu Cầu Giấy');
      expect(settings.showInspector, isFalse);
      expect(settings.inspectorName, '');
      expect(settings.fontScalePercent, 100.0);
      expect(settings.stampBgOpacity, 0.0);
      expect(settings.accentBarColorValue, 0xFF38BDF8);
      expect(settings.shadowStyle, WatermarkShadowStyle.soft);
      expect(settings.showLevel, isTrue);
      expect(settings.saveOriginal, isTrue);
      expect(settings.shutterSound, isTrue);
      expect(settings.offlineMode, isTrue);
    });

    test('copyWith works correctly and clamps timerSeconds and style bounds', () {
      const settings = SettingsModel();
      final updated = settings.copyWith(
        appName: 'TEST',
        showAltitude: false,
        timerSeconds: 999,
        watermarkPosition: WatermarkPosition.topRight,
        themeMode: FulookThemeMode.dark,
        watermarkStyle: 99,
        fontScalePercent: 200.0,
        stampBgOpacity: 1.5,
      );
      expect(updated.appName, 'TEST');
      expect(updated.showAltitude, isFalse);
      expect(updated.timerSeconds, 60);
      expect(updated.watermarkPosition, WatermarkPosition.topRight);
      expect(updated.showAppName, isTrue);
      expect(updated.themeMode, FulookThemeMode.dark);
      expect(updated.watermarkStyle, 4);
      expect(updated.fontScalePercent, 115.0);
      expect(updated.stampBgOpacity, 0.65);
    });

    test('serialization roundtrip preserves all legacy and Pro fields', () {
      const settings = SettingsModel(
        showAppName: true,
        appName: 'EXPEDITION',
        showDateTime: false,
        showCoordinates: true,
        showAltitude: false,
        watermarkPosition: WatermarkPosition.bottomRight,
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
      );
      final jsonStr = settings.toJson();
      final restored = SettingsModel.fromJson(jsonStr);
      expect(restored, equals(settings));
      expect(restored.hashCode, equals(settings.hashCode));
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

      expect(CameraAspectRatio.ratioFull.displayName, 'Đầy màn');
      expect(CameraAspectRatio.ratioFull.portraitRatio, isNull);

      const def = SettingsModel();
      expect(def.aspectRatio, CameraAspectRatio.ratio4_3);

      final modified = def.copyWith(aspectRatio: CameraAspectRatio.ratio16_9);
      expect(modified.aspectRatio, CameraAspectRatio.ratio16_9);
      final json = modified.toJson();
      final restored = SettingsModel.fromJson(json);
      expect(restored.aspectRatio, CameraAspectRatio.ratio16_9);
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
        'Hà Nội, Việt Nam (Offline)',
      );
      expect(
        LocationService.lookupOfflineVietnamProvince(10.7769, 106.7009),
        'TP. Hồ Chí Minh, Việt Nam (Offline)',
      );
      expect(
        LocationService.lookupOfflineVietnamProvince(48.8566, 2.3522),
        isNull,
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
        'SHA256:BA7816BF...15AD',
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
        address: '353 Cầu Giấy, Hà Nội, Việt Nam',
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
          address: '353 Cầu Giấy, Hà Nội',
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
          address: '353 Cầu Giấy, Hà Nội, Việt Nam',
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
          projectName: 'NT-CG26 • Nghiệm thu Cầu Giấy',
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
          address: '353 Cầu Giấy, Hà Nội, Việt Nam',
          compassHeading: 135.0,
          timestamp: DateTime(2026, 12, 3, 20, 37, 4),
          gnss: gnss,
          env: env,
          shortHash: 'SHA256:BA7816BF...15AD',
        );

        expect(stampedBytes, isNotEmpty, reason: 'Empty output for style $style');
        final decoded = img.decodeImage(stampedBytes);
        expect(decoded, isNotNull, reason: 'Undecodable for style $style');
        expect(decoded!.width, 900);
        expect(decoded.height, 675);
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
        address: '353 Cầu Giấy, Hà Nội, Việt Nam',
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
      expect(decoded.address, '353 Cầu Giấy, Hà Nội, Việt Nam');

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
          address: '353 Cầu Giấy, Hà Nội, Việt Nam',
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
          await tempDir.delete(recursive: true);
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
        final testImg = img.Image(width: 120, height: 90);
        img.fill(testImg, color: img.ColorRgba8(10, 80, 160, 255));
        await stampedTemp.writeAsBytes(img.encodeJpg(testImg));
        await rawTemp.writeAsBytes(img.encodeJpg(testImg));

        final capturedAt = DateTime(2026, 12, 3, 21, 5, 30);
        final meta = MediaMetadata(
          timestamp: capturedAt,
          latitude: 21.0361,
          longitude: 105.7908,
          altitude: 12.4,
          accuracy: 4.5,
          heading: 180.0,
          address: '353 Cầu Giấy, Hà Nội, Việt Nam',
          projectName: 'NT-CG26 • Nghiệm thu Cầu Giấy',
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
        final loaded = await StorageService.instance.loadMediaMetadata(saved);
        expect(loaded, isNotNull);
        expect(loaded!.sha256Hash, isNotNull);
        expect(loaded.originalPath, isNotNull);
        expect(loaded.originalPath!, contains('Originals'));
        expect(await File(loaded.originalPath!).exists(), isTrue);

        // getSavedPhotos must return ONLY stamped FUL_ file and NOT Originals/
        final galleryFiles = await StorageService.instance.getSavedPhotos();
        expect(galleryFiles.length, 1);
        expect(galleryFiles.first.path, saved.path);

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
        expect(noted.address, '353 Cầu Giấy, Hà Nội, Việt Nam');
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
          await tempDir.delete(recursive: true);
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
    });
  });
}
