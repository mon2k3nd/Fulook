import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

    test('copyWith works correctly', () {
      const settings = SettingsModel();
      final updated = settings.copyWith(
        appName: 'TEST',
        showAltitude: false,
        watermarkPosition: WatermarkPosition.topRight,
      );
      expect(updated.appName, 'TEST');
      expect(updated.showAltitude, isFalse);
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
    });

    test('WatermarkPosition display names', () {
      expect(WatermarkPosition.bottomLeft.displayName, 'Góc trái dưới');
      expect(WatermarkPosition.bottomRight.displayName, 'Góc phải dưới');
      expect(WatermarkPosition.topLeft.displayName, 'Góc trái trên');
      expect(WatermarkPosition.topRight.displayName, 'Góc phải trên');
    });
  });

  group('LocationService Formatter Tests', () {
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
      expect(formatted, 'Cao do: 15m');
    });

    test('formats heading and accuracy correctly', () {
      final heading = LocationService.formatHeading(135.0);
      expect(heading, contains('135°'));
      expect(heading, contains('SE'));

      final accuracy = LocationService.formatAccuracy(3.4);
      expect(accuracy, '±3m');
    });
  });

  group('WatermarkService Tests', () {
    test('draws watermark onto image bytes', () async {
      // Create a test synthetic image
      final testImage = img.Image(width: 800, height: 600);
      img.fill(testImage, color: img.ColorRgba8(50, 100, 150, 255));
      final rawJpeg = Uint8List.fromList(img.encodeJpg(testImage));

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
        address: '123 Đường Lê Lợi, Quận 1, TP. Hồ Chí Minh',
        timestamp: DateTime(2026, 11, 28, 12, 0, 0),
      );

      expect(stampedBytes, isNotEmpty);
      final decoded = img.decodeImage(stampedBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 800);
      expect(decoded.height, 600);
    });
  });
}
