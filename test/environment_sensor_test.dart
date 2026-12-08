import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position _pos({
  double latitude = 21.0285,
  double longitude = 105.8542,
  double altitude = 25.0,
  double altitudeAccuracy = 8.0,
  double accuracy = 5.0,
  double heading = 0.0,
  double headingAccuracy = 0.0,
  double speed = 0.0,
  double speedAccuracy = 0.0,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: DateTime(2026, 12, 8, 8, 0, 0),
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

  const MethodChannel envCtrlChannel =
      MethodChannel('com.fulook.fulook/env_ctrl');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocationService.instance.debugResetEnvironmentForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(envCtrlChannel, null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(envCtrlChannel, null);
    LocationService.instance.debugResetEnvironmentForTest();
  });

  group('EnvironmentData model & honest unavailability', () {
    test('defaults, formatting, and unavailableSummary', () {
      const empty = EnvironmentData();
      expect(empty.hasData, isFalse);
      expect(empty.hasTemperature, isFalse);
      expect(empty.hasPressure, isFalse);
      expect(empty.formatted, '');
      expect(empty.temperatureSource, EnvironmentSource.none);
      expect(empty.pressureSource, EnvironmentSource.none);

      const sample = EnvironmentData(
        temperatureC: 26.44,
        pressureHpa: 1012.6,
        temperatureSource: EnvironmentSource.weatherApi,
        pressureSource: EnvironmentSource.hardwareSensor,
        hasHardwareBarometer: true,
      );
      expect(sample.hasData, isTrue);
      expect(sample.hasTemperature, isTrue);
      expect(sample.hasPressure, isTrue);
      expect(sample.formattedTemperature, '26.4°C');
      expect(sample.formattedPressure, '1013 hPa');
      expect(sample.formatted, '26.4°C • 1013 hPa');
      expect(sample.unavailableSummary, isNull);

      const unavailable = EnvironmentData(
        temperatureUnavailableReason: 'Không có cảm biến nhiệt độ',
        pressureUnavailableReason: 'Không có áp kế',
      );
      expect(unavailable.hasData, isFalse);
      expect(
        unavailable.unavailableSummary,
        'Không có cảm biến nhiệt độ • Không có áp kế',
      );
    });
  });

  group('Altitude accuracy & MSL datum validation', () {
    test('rejects missing vertical accuracy, zero placeholder, and >30m error',
        () {
      expect(LocationService.evaluateAltitude(null).isValid, isFalse);
      expect(
        LocationService.evaluateAltitude(
          _pos(altitude: 0.0, altitudeAccuracy: 0.0),
        ).isValid,
        isFalse,
      );
      expect(
        LocationService.evaluateAltitude(
          _pos(altitude: 42.0, altitudeAccuracy: 0.0),
        ).isValid,
        isFalse,
      );
      final tooNoisy = LocationService.evaluateAltitude(
        _pos(altitude: 15.0, altitudeAccuracy: 35.0),
      );
      expect(tooNoisy.isValid, isFalse);
      expect(tooNoisy.datum, AltitudeDatum.unavailable);
      expect(tooNoisy.unavailableReason, contains('30m'));
      expect(
        LocationService.effectiveAltitude(
          _pos(altitude: 15.0, altitudeAccuracy: 35.0),
        ),
        isNull,
      );
    });

    test('computes MSL altitude and prefers native AltitudeConverterCompat MSL',
        () {
      final hanoiFix = _pos(
        latitude: 21.0361,
        longitude: 105.7908,
        altitude: -15.0,
        altitudeAccuracy: 10.0,
      );
      final reading = LocationService.evaluateAltitude(hanoiFix);
      expect(reading.isValid, isTrue);
      expect(reading.datum, AltitudeDatum.msl);
      expect(reading.meters, greaterThan(5.0));
      expect(reading.meters, lessThan(20.0));
      expect(reading.formatted, '${reading.meters!.round()}m');

      final nativeReading = LocationService.evaluateAltitude(
        hanoiFix,
        nativeMslMeters: 12.6,
        nativeMslAccuracyMeters: 4.5,
        nativeDatum: AltitudeDatum.msl,
      );
      expect(nativeReading.isValid, isTrue);
      expect(nativeReading.meters, 12.6);
      expect(nativeReading.accuracyMeters, 4.5);
      expect(nativeReading.datum, AltitudeDatum.msl);
    });
  });

  group('Compass calibration & speed accuracy', () {
    test('refuses uncalibrated magnetometer and validates GPS speed', () {
      final loc = LocationService.instance;
      loc.debugSetCompassHeading(120.0);
      expect(loc.effectiveHeading(), 120.0);

      loc.debugSetCompassAccuracyForTest(CompassAccuracyLevel.uncalibrated);
      expect(loc.isCompassUncalibrated, isTrue);
      expect(loc.effectiveHeading(), isNull);
      expect(loc.compassUnavailableReason, contains('hiệu chuẩn'));

      loc.debugSetCompassAccuracyForTest(CompassAccuracyLevel.unavailable);
      expect(loc.hasCompassHardware, isFalse);
      expect(loc.compassUnavailableReason, contains('không có cảm biến la bàn'));

      // Speed rejects poor GPS accuracy (>35m) or noisy speedAccuracy (>5 m/s)
      expect(
        LocationService.effectiveSpeedKmh(
          _pos(speed: 10.0, accuracy: 60.0, speedAccuracy: 1.0),
        ),
        isNull,
      );
      expect(
        LocationService.effectiveSpeedKmh(
          _pos(speed: 10.0, accuracy: 8.0, speedAccuracy: 8.0),
        ),
        isNull,
      );
      // Clamps <0.5 m/s drift to 0 km/h when accurate
      expect(
        LocationService.effectiveSpeedKmh(
          _pos(speed: 0.3, accuracy: 6.0, speedAccuracy: 0.5),
        ),
        0.0,
      );
      expect(
        LocationService.effectiveSpeedKmh(
          _pos(speed: 5.0, accuracy: 6.0, speedAccuracy: 0.5),
        ),
        closeTo(18.0, 0.001),
      );
    });
  });

  group('Open-Meteo JSON parsing', () {
    test('parses valid current temperature_2m and surface_pressure', () {
      const json = '''
      {
        "latitude": 21.0,
        "longitude": 105.875,
        "current": {
          "time": "2026-12-08T01:00",
          "temperature_2m": 22.8,
          "surface_pressure": 1015.4
        }
      }
      ''';
      final parsed = LocationService.parseOpenMeteoResponse(json);
      expect(parsed, isNotNull);
      expect(parsed!.temperatureC, closeTo(22.8, 0.001));
      expect(parsed.pressureHpa, closeTo(1015.4, 0.001));
    });

    test('handles partial or malformed JSON safely', () {
      expect(LocationService.parseOpenMeteoResponse(''), isNull);
      expect(LocationService.parseOpenMeteoResponse('{not valid'), isNull);
      expect(LocationService.parseOpenMeteoResponse('{}'), isNull);
      expect(
        LocationService.parseOpenMeteoResponse(
          '{"current":{"temperature_2m":999,"surface_pressure":10}}',
        ),
        isNull,
      );

      final tempOnly = LocationService.parseOpenMeteoResponse(
        '{"current":{"temperature_2m":19.5}}',
      );
      expect(tempOnly, isNotNull);
      expect(tempOnly!.temperatureC, 19.5);
      expect(tempOnly.pressureHpa, isNull);
    });
  });

  group('Strict priority chain (no fake fallbacks)', () {
    test('uses only hardwareSensor > weatherApi, never fakes offline values', () {
      final allPresent = LocationService.resolveEnvironmentData(
        hardwarePressureHpa: 1008.0,
        hardwareAmbientTempC: 24.0,
        weatherPressureHpa: 1012.0,
        weatherTempC: 25.5,
        hasHardwareBarometer: true,
        hasHardwareAmbientTemp: true,
      );
      expect(allPresent.pressureHpa, 1008.0);
      expect(allPresent.pressureSource, EnvironmentSource.hardwareSensor);
      expect(allPresent.temperatureC, 24.0);
      expect(allPresent.temperatureSource, EnvironmentSource.hardwareSensor);

      // Barometer present, no ambient thermometer, weather API available.
      final barometerPlusWeather = LocationService.resolveEnvironmentData(
        hardwarePressureHpa: 1011.5,
        hardwareAmbientTempC: null,
        weatherPressureHpa: 1013.0,
        weatherTempC: 23.2,
        hasHardwareBarometer: true,
        hasHardwareAmbientTemp: false,
      );
      expect(barometerPlusWeather.pressureHpa, 1011.5);
      expect(barometerPlusWeather.pressureSource, EnvironmentSource.hardwareSensor);
      expect(barometerPlusWeather.temperatureC, 23.2);
      expect(barometerPlusWeather.temperatureSource, EnvironmentSource.weatherApi);

      // Offline & no hardware sensors -> MUST return null + clear reasons.
      final offlineNoSensors = LocationService.resolveEnvironmentData(
        hardwarePressureHpa: null,
        hardwareAmbientTempC: null,
        weatherPressureHpa: null,
        weatherTempC: null,
        hasHardwareBarometer: false,
        hasHardwareAmbientTemp: false,
        hasGpsFix: true,
        weatherFetchFailed: true,
      );
      expect(offlineNoSensors.pressureHpa, isNull);
      expect(offlineNoSensors.pressureSource, EnvironmentSource.none);
      expect(offlineNoSensors.pressureUnavailableReason, isNotNull);
      expect(offlineNoSensors.temperatureC, isNull);
      expect(offlineNoSensors.temperatureSource, EnvironmentSource.none);
      expect(offlineNoSensors.temperatureUnavailableReason, isNotNull);
    });
  });

  group('LocationService integration, caching, and honest offline notices', () {
    test('refreshEnvironmentNow uses weather cache (~1.5 km)', () async {
      final loc = LocationService.instance;
      int weatherCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(envCtrlChannel, (MethodCall call) async {
        if (call.method == 'getEnvironmentNow') {
          return <String, dynamic>{
            'pressureHpa': null,
            'ambientTemperatureC': null,
            'temperatureC': null,
            'temperatureSource': null,
            'hasBarometer': false,
            'hasAmbientTemp': false,
          };
        }
        return null;
      });

      loc.debugSetWeatherFetcherForTest((lat, lng) async {
        weatherCalls++;
        return (temperatureC: 25.5, pressureHpa: 1012.3);
      });

      loc.debugApplyPositionForTest(
        _pos(latitude: 21.0285, longitude: 105.8542, altitude: 30.0),
      );

      final first = await loc.refreshEnvironmentNow();
      expect(weatherCalls, 1);
      expect(first.temperatureC, 25.5);
      expect(first.temperatureSource, EnvironmentSource.weatherApi);
      expect(first.pressureHpa, 1012.3);
      expect(first.pressureSource, EnvironmentSource.weatherApi);

      // Small move (~300m) reuses weather cache without another network call.
      loc.debugApplyPositionForTest(
        _pos(latitude: 21.0310, longitude: 105.8542, altitude: 30.0),
      );
      final cached = await loc.refreshEnvironmentNow();
      expect(weatherCalls, 1);
      expect(cached.temperatureC, 25.5);

      // Larger move (>2km) refreshes weather for the new location.
      loc.debugApplyPositionForTest(
        _pos(latitude: 21.0600, longitude: 105.8542, altitude: 30.0),
      );
      await loc.refreshEnvironmentNow();
      expect(weatherCalls, 2);

      // Explicit forceWeather bypasses cache even at the same coordinate.
      await loc.refreshEnvironmentNow(forceWeather: true);
      expect(weatherCalls, 3);
    });

    test('offline with no hardware sensors emits null and explicit reasons',
        () async {
      final loc = LocationService.instance;
      final emitted = <EnvironmentData>[];
      final sub = loc.environmentStream.listen(emitted.add);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(envCtrlChannel, (MethodCall call) async {
        if (call.method == 'getEnvironmentNow') {
          return <String, dynamic>{
            'pressureHpa': null,
            'ambientTemperatureC': null,
            'temperatureC': null,
            'temperatureSource': null,
            'hasBarometer': false,
            'hasAmbientTemp': false,
          };
        }
        return null;
      });

      loc.debugSetWeatherFetcherForTest((lat, lng) async => null);
      loc.debugApplyPositionForTest(
        _pos(latitude: 11.9404, longitude: 108.4583, altitude: 1500.0),
      );

      final env = await loc.refreshEnvironmentNow();
      await pumpEventQueue();
      await sub.cancel();

      expect(env.temperatureC, isNull);
      expect(env.pressureHpa, isNull);
      expect(env.temperatureSource, EnvironmentSource.none);
      expect(env.pressureSource, EnvironmentSource.none);
      expect(env.temperatureUnavailableReason, isNotNull);
      expect(env.pressureUnavailableReason, isNotNull);
      expect(emitted, isNotEmpty);
      expect(emitted.last.unavailableSummary, isNotNull);
    });

    test('supports legacy native EventChannel payload without source metadata',
        () {
      final loc = LocationService.instance;
      loc.debugIngestNativeEnvironmentForTest({
        'temperatureC': 21.7,
        'pressureHpa': 1007.4,
      });

      final env = loc.currentEnvironment;
      expect(env.temperatureC, 21.7);
      expect(env.temperatureSource, EnvironmentSource.hardwareSensor);
      expect(env.pressureHpa, 1007.4);
      expect(env.pressureSource, EnvironmentSource.hardwareSensor);
    });
  });
}
