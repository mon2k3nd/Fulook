import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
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
    });

    test('copyWith works correctly and clamps timerSeconds', () {
      const settings = SettingsModel();
      final updated = settings.copyWith(
        appName: 'TEST',
        showAltitude: false,
        timerSeconds: 999,
        watermarkPosition: WatermarkPosition.topRight,
      );
      expect(updated.appName, 'TEST');
      expect(updated.showAltitude, isFalse);
      expect(updated.timerSeconds, 60);
      expect(updated.watermarkPosition, WatermarkPosition.topRight);
      expect(updated.showAppName, isTrue);
    });

    test('serialization roundtrip', () {
      const settings = SettingsModel(
        showAppName: true,
        appName: 'EXPEDITION',
        showDateTime: false,
        showCoordinates: true,
        showAltitude: false,
        watermarkPosition: WatermarkPosition.bottomRight,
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

        // Verify sidecar load matches recorded metadata 1:1
        final loadedMeta = await StorageService.instance.loadVideoMetadata(saved);
        expect(loadedMeta, equals(meta));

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
  });
}
