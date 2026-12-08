import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Position _makePosition({
  double latitude = 21.0361,
  double longitude = 105.7908,
  double altitude = 42.0,
  double altitudeAccuracy = 8.0,
  double accuracy = 6.0,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: DateTime(2026, 12, 8, 10, 0, 0),
    accuracy: accuracy,
    altitude: altitude,
    altitudeAccuracy: altitudeAccuracy,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: 0.0,
    speedAccuracy: 0.0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() {
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('No-fake-data telemetry formatting & altitude accuracy', () {
    test('buildTelemetryItems omits empty env data (no placeholders) and formats real values only', () {
      const settings = SettingsModel(showSensorData: true);

      // Missing env -> completely omitted in both preview and capture.
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          env: const EnvironmentData(),
          isCapture: false,
        ),
        isEmpty,
      );
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          env: const EnvironmentData(),
          isCapture: true,
        ),
        isEmpty,
      );

      // Partial real values -> only the real field is emitted (never --.- or ----).
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          env: const EnvironmentData(
            temperatureC: 28.4,
            temperatureSource: EnvironmentSource.weatherApi,
          ),
          isCapture: true,
        ),
        equals(['28.4°C']),
      );

      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          env: const EnvironmentData(
            pressureHpa: 1012.2,
            pressureSource: EnvironmentSource.hardwareSensor,
          ),
          isCapture: true,
        ),
        equals(['1012 hPa']),
      );

      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          env: const EnvironmentData(
            temperatureC: 29.1,
            pressureHpa: 1009.6,
            temperatureSource: EnvironmentSource.hardwareSensor,
            pressureSource: EnvironmentSource.hardwareSensor,
          ),
          isCapture: true,
        ),
        equals(['29.1°C • 1010 hPa']),
      );
    });

    test('buildTelemetryItems rejects invalid/noisy altitude and formats valid MSL altitude', () {
      const settings = SettingsModel(showAltitude: true);

      // Unavailable / zero / noisy (> 30m) altitude must be omitted cleanly.
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          altitudeReading: const AltitudeReading(
            unavailableReason: 'Sai số cao độ lớn (±45m > 30m)',
          ),
          isCapture: true,
        ),
        isEmpty,
      );

      final noisyPos = _makePosition(altitude: 42.0, altitudeAccuracy: 45.0);
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          position: noisyPos,
          isCapture: true,
        ),
        isEmpty,
      );

      final zeroAccuracyPos = _makePosition(altitude: 42.0, altitudeAccuracy: 0.0);
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          position: zeroAccuracyPos,
          isCapture: true,
        ),
        isEmpty,
      );

      // Valid MSL altitude reading formats with MSL tag.
      expect(
        FulookWatermarkFormatter.buildTelemetryItems(
          settings: settings,
          altitudeReading: const AltitudeReading(
            meters: 42.3,
            accuracyMeters: 8.0,
            datum: AltitudeDatum.msl,
            isValid: true,
          ),
          isCapture: true,
        ),
        equals(['Cao độ: 42m MSL']),
      );

      // Valid Position with altitudeAccuracy <= 30m formats real MSL altitude.
      final validPos = _makePosition(altitude: 42.0, altitudeAccuracy: 8.0);
      final items = FulookWatermarkFormatter.buildTelemetryItems(
        settings: settings,
        position: validPos,
        isCapture: true,
      );
      expect(items, hasLength(1));
      expect(items.first, startsWith('Cao độ: '));
      expect(items.first, endsWith('m MSL'));
    });

    test('formatEnvironmentSummary and formatAltitudeSummary show honest labels & reasons', () {
      expect(
        FulookWatermarkFormatter.formatEnvironmentSummary(
          const EnvironmentData(),
        ),
        '',
      );
      expect(
        FulookWatermarkFormatter.formatEnvironmentSummary(
          const EnvironmentData(
            temperatureC: 30.2,
            pressureHpa: 1008.0,
            temperatureSource: EnvironmentSource.weatherApi,
            pressureSource: EnvironmentSource.hardwareSensor,
          ),
        ),
        '30.2°C (thời tiết) • 1008 hPa (áp kế)',
      );
      expect(
        FulookWatermarkFormatter.formatEnvironmentSummary(
          const EnvironmentData(
            temperatureC: 31.5,
            temperatureSource: EnvironmentSource.hardwareSensor,
          ),
        ),
        '31.5°C (cảm biến)',
      );

      expect(
        FulookWatermarkFormatter.formatAltitudeSummary(
          const AltitudeReading(
            meters: 14.4,
            accuracyMeters: 6.2,
            datum: AltitudeDatum.msl,
            isValid: true,
          ),
        ),
        'MSL: 14m • ±6m',
      );
      expect(
        FulookWatermarkFormatter.formatAltitudeSummary(
          const AltitudeReading(
            unavailableReason: 'Chưa khóa được độ cao GPS',
          ),
        ),
        'Chưa khóa được độ cao GPS',
      );
    });

    testWidgets('FulookWatermarkWidget renders real sensor data and never renders fake placeholders', (tester) async {
      _setViewport(tester, const Size(396, 858));
      for (int style = 0; style <= 4; style++) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: Scaffold(
              body: Center(
                child: FulookWatermarkWidget(
                  settings: SettingsModel(
                    watermarkStyle: style,
                    showSensorData: true,
                    showAltitude: true,
                  ),
                  timestamp: DateTime(2026, 12, 8, 10, 0, 0),
                  address: 'Hoàn Kiếm, Hà Nội',
                  env: const EnvironmentData(
                    temperatureC: 27.5,
                    pressureHpa: 1013.0,
                    temperatureSource: EnvironmentSource.weatherApi,
                    pressureSource: EnvironmentSource.weatherApi,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('27.5°C • 1013 hPa'), findsOneWidget);
        expect(find.textContaining('--.-°C'), findsNothing);
        expect(find.textContaining('---- hPa'), findsNothing);
      }

      // Empty env & no GPS fix must not paint placeholders onto watermark.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: Scaffold(
            body: Center(
              child: FulookWatermarkWidget(
                settings: const SettingsModel(
                  showSensorData: true,
                  showAltitude: true,
                ),
                timestamp: DateTime(2026, 12, 8, 10, 0, 0),
                address: 'Hoàn Kiếm, Hà Nội',
                env: const EnvironmentData(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('--.-°C'), findsNothing);
      expect(find.textContaining('---- hPa'), findsNothing);
      expect(find.textContaining('Cao độ:'), findsNothing);
    });
  });

  group('UI honest notices in StampStudioScreen & SettingsScreen', () {
    testWidgets('StampStudioScreen Tab 2 altitude toggle shows notice when GPS altitude is unavailable', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const StampStudioScreen(initialTab: 1),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ).first;

      final altLabel = find.text('Cao độ');
      await tester.scrollUntilVisible(altLabel, 180.0, scrollable: scrollable);
      await tester.pump();

      final sw = find.descendant(
        of: find.ancestor(of: altLabel, matching: find.byType(Row)).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(sw);
      await tester.pump(const Duration(milliseconds: 250));

      expect(SettingsController.instance.settings.showAltitude, isTrue);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Cao độ:'), findsNothing);
    });

    testWidgets('StampStudioScreen Tab 2 sensor toggle shows honest status without watermark placeholders', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const StampStudioScreen(initialTab: 1),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ).first;

      final sensorLabel = find.text('Áp suất / Nhiệt độ');
      await tester.scrollUntilVisible(sensorLabel, 180.0, scrollable: scrollable);
      await tester.pump();

      final sw = find.descendant(
        of: find.ancestor(of: sensorLabel, matching: find.byType(Row)).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(sw);
      await tester.pump(const Duration(milliseconds: 250));

      expect(SettingsController.instance.settings.showSensorData, isTrue);
      expect(find.textContaining('--.-°C'), findsNothing);
      expect(find.textContaining('---- hPa'), findsNothing);
    });

    testWidgets('SettingsScreen sensor toggle updates preview strip honestly without placeholders', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const SettingsScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.byType(Scrollable).first;
      final sensorLabel = find.text('Áp suất / Nhiệt độ');
      await tester.scrollUntilVisible(sensorLabel, 150.0, scrollable: scrollable);
      await tester.pump();

      final sw = find.descendant(
        of: find.ancestor(of: sensorLabel, matching: find.byType(Row)).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(sw);
      await tester.pump(const Duration(milliseconds: 250));

      expect(SettingsController.instance.settings.showSensorData, isTrue);
      expect(find.textContaining('Cảm biến:'), findsOneWidget);
      expect(find.textContaining('--.-°C'), findsNothing);
      expect(find.textContaining('---- hPa'), findsNothing);
    });
  });
}
