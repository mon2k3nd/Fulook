import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position _pos({
  double latitude = 21.0285,
  double longitude = 105.8542,
  DateTime? timestamp,
  bool isMocked = false,
  double accuracy = 5.0,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: timestamp ?? DateTime.now(),
    accuracy: accuracy,
    altitude: 15.0,
    altitudeAccuracy: 6.0,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: 0.0,
    speedAccuracy: 0.0,
    isMocked: isMocked,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel integrityChannel =
      MethodChannel('com.fulook.fulook/integrity');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocationService.instance.debugResetEnvironmentForTest();
    SettingsController.instance.debugResetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(integrityChannel, null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(integrityChannel, null);
    LocationService.instance.debugResetEnvironmentForTest();
    SettingsController.instance.debugResetForTest();
  });

  group('SettingsModel Pro custom address & date/time', () {
    test('supports customAddress when useCustomAddress is enabled and falls back to GPS',
        () async {
      const def = SettingsModel();
      expect(def.useCustomAddress, isFalse);
      expect(def.hasCustomAddress, isFalse);
      expect(def.effectiveAddress('Hoàn Kiếm, Hà Nội'), 'Hoàn Kiếm, Hà Nội');
      expect(def.effectiveAddress(null), '');

      const custom = SettingsModel(
        useCustomAddress: true,
        customAddress: 'Địa chỉ tùy chỉnh',
      );
      expect(custom.useCustomAddress, isTrue);
      expect(custom.hasCustomAddress, isTrue);
      expect(
        custom.effectiveAddress('Hoàn Kiếm, Hà Nội'),
        'Địa chỉ tùy chỉnh',
      );

      final copied = custom.copyWith(useCustomAddress: false, customAddress: '');
      expect(copied.useCustomAddress, isFalse);
      expect(copied.hasCustomAddress, isFalse);

      final fromMap = SettingsModel.fromMap({
        'useCustomAddress': true,
        'customAddress': 'Custom street 123',
      });
      expect(fromMap.useCustomAddress, isTrue);
      expect(fromMap.customAddress, 'Custom street 123');
      expect(fromMap.toMap()['useCustomAddress'], isTrue);
      expect(fromMap.toMap()['customAddress'], 'Custom street 123');
    });

    test('load and updateSettings persist custom address and date/time', () async {
      SharedPreferences.setMockInitialValues({
        'fulook_use_custom_address': true,
        'fulook_custom_address': 'Saved Custom Address',
      });

      final loaded = await SettingsModel.load();
      expect(loaded.useCustomAddress, isTrue);
      expect(loaded.customAddress, 'Saved Custom Address');

      await SettingsController.instance.updateSettings(
        useCustomAddress: false,
        customAddress: '',
      );
      expect(SettingsController.instance.settings.useCustomAddress, isFalse);
      expect(SettingsController.instance.settings.customAddress, '');
    });
  });

  group('DeviceSecurityCheckResult compliance & reasons', () {
    test('reports compliant only when all time and GPS checks pass', () {
      final now = DateTime(2026, 12, 8, 12, 0);
      final ok = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: true,
        isAutoTimeZoneEnabled: true,
        isLocationEnabled: true,
        isMockLocationDetected: false,
        isTimeDriftDetected: false,
        checkedAt: now,
      );
      expect(ok.isCompliant, isTrue);
      expect(ok.needsDateSettings, isFalse);
      expect(ok.needsLocationSettings, isFalse);
      expect(ok.needsDeveloperSettings, isFalse);
      expect(ok.violationReasons, isEmpty);

      final allViolated = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isAutoTimeZoneEnabled: false,
        isLocationEnabled: false,
        isMockLocationDetected: true,
        isTimeDriftDetected: true,
        gpsTimeDriftSeconds: 3600,
        checkedAt: now,
      );
      expect(allViolated.isCompliant, isFalse);
      expect(allViolated.needsDateSettings, isTrue);
      expect(allViolated.needsLocationSettings, isTrue);
      expect(allViolated.needsDeveloperSettings, isTrue);
      expect(allViolated.violationReasons.length, 5);

      // Manual clock/timezone or Location off alone do not brick capture.
      final manualOnly = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isAutoTimeZoneEnabled: false,
        isLocationEnabled: false,
        isMockLocationDetected: false,
        isTimeDriftDetected: false,
        checkedAt: now,
      );
      expect(manualOnly.isCompliant, isTrue);
      expect(manualOnly.needsDateSettings, isTrue);
      expect(manualOnly.needsLocationSettings, isTrue);
      expect(manualOnly.needsDeveloperSettings, isFalse);

      // Unconfirmed time drift (with auto time & timezone enabled) stays compliant.
      final unconfirmedDrift = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: true,
        isAutoTimeZoneEnabled: true,
        isTimeDriftDetected: true,
        gpsTimeDriftSeconds: 1200,
        checkedAt: now,
      );
      expect(unconfirmedDrift.isCompliant, isTrue);

      // Confirmed time drift (manual clock + drift) or mock location is non-compliant.
      final confirmedDrift = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isTimeDriftDetected: true,
        gpsTimeDriftSeconds: 1200,
        checkedAt: now,
      );
      expect(confirmedDrift.isCompliant, isFalse);

      final mockOnly = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isMockLocationDetected: true,
        checkedAt: now,
      );
      expect(mockOnly.isCompliant, isFalse);
    });
  });

  group('LocationService anti-tamper & native Settings bridge', () {
    test('defaults to compliant when native integrity channel is unavailable',
        () async {
      final result = await LocationService.instance.checkDeviceSecurityNow();
      expect(result.isSupportedPlatform, isFalse);
      expect(result.isCompliant, isTrue);
    });

    test('parses native time/GPS check and opens system Settings actions',
        () async {
      final invoked = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(integrityChannel, (MethodCall call) async {
        invoked.add(call.method);
        if (call.method == 'checkDeviceTimeAndGpsIntegrity') {
          return <String, dynamic>{
            'isAutoTimeEnabled': false,
            'isAutoTimeZoneEnabled': true,
            'isLocationEnabled': false,
            'isMockLocationDetected': true,
            'isTimeDriftDetected': true,
            'gpsTimeDriftSeconds': -540,
          };
        }
        if (call.method == 'openDateSettings' ||
            call.method == 'openLocationSettings' ||
            call.method == 'openDeveloperSettings') {
          return true;
        }
        return null;
      });

      final events = <DeviceSecurityCheckResult>[];
      final sub = LocationService.instance.deviceSecurityStream.listen(events.add);

      final result = await LocationService.instance.checkDeviceSecurityNow();
      await pumpEventQueue();
      await sub.cancel();

      expect(result.isSupportedPlatform, isTrue);
      expect(result.isCompliant, isFalse);
      expect(result.needsDateSettings, isTrue);
      expect(result.needsLocationSettings, isTrue);
      expect(result.needsDeveloperSettings, isTrue);
      expect(result.gpsTimeDriftSeconds, -540);
      expect(events, isNotEmpty);

      expect(await LocationService.instance.openSystemDateSettings(), isTrue);
      expect(
        await LocationService.instance.openSystemLocationSettings(),
        isTrue,
      );
      expect(
        await LocationService.instance.openSystemDeveloperSettings(),
        isTrue,
      );
      expect(
        invoked,
        containsAll([
          'checkDeviceTimeAndGpsIntegrity',
          'openDateSettings',
          'openLocationSettings',
          'openDeveloperSettings',
        ]),
      );
    });

    test(
        'getLastKnownPosition mocked/stale fixes never latch mock flag and 1 clean live fix clears it',
        () async {
      final loc = LocationService.instance;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(integrityChannel, (MethodCall call) async {
        if (call.method == 'checkDeviceTimeAndGpsIntegrity') {
          return <String, dynamic>{
            'isAutoTimeEnabled': true,
            'isAutoTimeZoneEnabled': true,
            'isLocationEnabled': true,
            'isMockLocationDetected': false,
          };
        }
        return null;
      });

      // Stale mocked last-known fix (isLive: false) must be dropped without
      // latching _mockLocationObservedInStream = true.
      loc.debugApplyPositionForTest(
        _pos(
          isMocked: true,
          timestamp: DateTime.now().subtract(const Duration(minutes: 10)),
        ),
        isLive: false,
        checkClockDrift: true,
      );
      await pumpEventQueue();
      expect(loc.currentPosition, isNull);
      expect(loc.currentDeviceSecurity.isMockLocationDetected, isFalse);
      expect(loc.currentDeviceSecurity.isCompliant, isTrue);

      // Live mocked fix latches mock detection.
      loc.debugApplyPositionForTest(_pos(isMocked: true), isLive: true);
      await pumpEventQueue();
      expect(loc.currentPosition, isNull);
      expect(loc.currentDeviceSecurity.isMockLocationDetected, isTrue);
      expect(loc.currentDeviceSecurity.isCompliant, isFalse);

      // 1 clean live non-mocked fix immediately clears the mock latch.
      final cleanFix = _pos(isMocked: false);
      loc.debugApplyPositionForTest(cleanFix, isLive: true);
      await pumpEventQueue();
      expect(loc.currentPosition, equals(cleanFix));
      expect(loc.currentDeviceSecurity.isMockLocationDetected, isFalse);
      expect(loc.currentDeviceSecurity.isCompliant, isTrue);

      final rechecked = await loc.checkDeviceSecurityNow();
      expect(rechecked.isMockLocationDetected, isFalse);
      expect(rechecked.isCompliant, isTrue);
    });

    test('rejects mocked Position and detects 3-sample GPS clock drift tampering',
        () async {
      final loc = LocationService.instance;
      final emittedPositions = <Position>[];
      final securityEvents = <DeviceSecurityCheckResult>[];
      final pSub = loc.positionStream.listen(emittedPositions.add);
      final sSub = loc.deviceSecurityStream.listen(securityEvents.add);

      // 1. Live mocked position must be dropped and flagged immediately.
      loc.debugApplyPositionForTest(_pos(isMocked: true));
      await pumpEventQueue();
      expect(loc.currentPosition, isNull);
      expect(emittedPositions, isEmpty);
      expect(loc.currentDeviceSecurity.isMockLocationDetected, isTrue);
      expect(loc.currentDeviceSecurity.isCompliant, isFalse);
      expect(securityEvents, isNotEmpty);

      // 2. Stale 15-minute-old fix is rejected by _applyPosition (>15s age) and
      // does not falsely trigger drift detection.
      loc.debugResetEnvironmentForTest();
      loc.debugApplyPositionForTest(
        _pos(
          timestamp: DateTime.now().subtract(const Duration(minutes: 15)),
        ),
        isLive: true,
        checkClockDrift: true,
      );
      await pumpEventQueue();
      expect(loc.currentDeviceSecurity.isTimeDriftDetected, isFalse);
      expect(loc.currentDeviceSecurity.isCompliant, isTrue);

      // 3. 3-sample drift logic via native integrity check: requires 3 distinct
      // consecutive samples > 900s AND manual clock/timezone to mark non-compliant.
      var driftSeconds = 1200;
      var fixTimeMs = 1000;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(integrityChannel, (MethodCall call) async {
        if (call.method == 'checkDeviceTimeAndGpsIntegrity') {
          return <String, dynamic>{
            'isAutoTimeEnabled': false,
            'isAutoTimeZoneEnabled': true,
            'isLocationEnabled': true,
            'isMockLocationDetected': false,
            'gpsTimeDriftSeconds': driftSeconds,
            'gpsFixTimeMs': fixTimeMs,
          };
        }
        return null;
      });

      // Sample 1 + duplicate fixTimeMs should not reach streak 3.
      var check = await loc.checkDeviceSecurityNow();
      expect(check.isTimeDriftDetected, isFalse);
      expect(check.isCompliant, isTrue);

      check = await loc.checkDeviceSecurityNow();
      expect(check.isTimeDriftDetected, isFalse);
      expect(check.isCompliant, isTrue);

      // Sample 2 (distinct fixTimeMs).
      fixTimeMs = 2000;
      check = await loc.checkDeviceSecurityNow();
      expect(check.isTimeDriftDetected, isFalse);
      expect(check.isCompliant, isTrue);

      // Sample 3 (distinct fixTimeMs) confirms time drift -> non-compliant.
      fixTimeMs = 3000;
      check = await loc.checkDeviceSecurityNow();
      expect(check.isTimeDriftDetected, isTrue);
      expect(check.isCompliant, isFalse);

      // A subsequent in-bounds sample resets the drift streak.
      driftSeconds = 0;
      fixTimeMs = 4000;
      check = await loc.checkDeviceSecurityNow();
      expect(check.isTimeDriftDetected, isFalse);
      expect(check.isCompliant, isTrue);

      await pSub.cancel();
      await sSub.cancel();
    });

    test('debugSecurityCheckOverride controls currentDeviceSecurity cleanly',
        () async {
      final loc = LocationService.instance;
      final manualClockOnly = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        checkedAt: DateTime(2026, 12, 8),
      );
      loc.debugSecurityCheckOverride = manualClockOnly;
      expect(loc.currentDeviceSecurity, manualClockOnly);
      expect((await loc.checkDeviceSecurityNow()).isCompliant, isTrue);
      expect(manualClockOnly.needsDateSettings, isTrue);

      final mocked = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isMockLocationDetected: true,
        checkedAt: DateTime(2026, 12, 8),
      );
      loc.debugSecurityCheckOverride = mocked;
      expect((await loc.checkDeviceSecurityNow()).isCompliant, isFalse);

      final confirmedDrift = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isTimeDriftDetected: true,
        gpsTimeDriftSeconds: 1200,
        checkedAt: DateTime(2026, 12, 8),
      );
      loc.debugSecurityCheckOverride = confirmedDrift;
      expect((await loc.checkDeviceSecurityNow()).isCompliant, isFalse);
    });
  });
}
