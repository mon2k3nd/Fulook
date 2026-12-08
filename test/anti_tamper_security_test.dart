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

  group('SettingsModel manual address lockdown', () {
    test('always forces customAddress empty and effectiveAddress GPS-only',
        () async {
      const constructed = SettingsModel(
        useCustomAddress: true,
        customAddress: 'Địa chỉ giả mạo',
      );
      expect(constructed.useCustomAddress, isFalse);
      expect(constructed.customAddress, '');
      expect(
        constructed.effectiveAddress('Hoàn Kiếm, Hà Nội'),
        'Hoàn Kiếm, Hà Nội',
      );
      expect(constructed.effectiveAddress(null), '');

      final copied = constructed.copyWith(
        useCustomAddress: true,
        customAddress: 'Địa chỉ tự nhập',
      );
      expect(copied.useCustomAddress, isFalse);
      expect(copied.customAddress, '');

      final fromMap = SettingsModel.fromMap({
        'useCustomAddress': true,
        'customAddress': 'Fake street 123',
      });
      expect(fromMap.useCustomAddress, isFalse);
      expect(fromMap.customAddress, '');
      expect(fromMap.toMap()['useCustomAddress'], isFalse);
      expect(fromMap.toMap()['customAddress'], '');
    });

    test('load and updateSettings clear legacy manual address prefs', () async {
      SharedPreferences.setMockInitialValues({
        'fulook_use_custom_address': true,
        'fulook_custom_address': 'Legacy Manual Address',
      });

      final loaded = await SettingsModel.load();
      expect(loaded.useCustomAddress, isFalse);
      expect(loaded.customAddress, '');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('fulook_use_custom_address'), isFalse);
      expect(prefs.containsKey('fulook_custom_address'), isFalse);

      await SettingsController.instance.updateSettings(
        useCustomAddress: true,
        customAddress: 'Should Be Ignored',
      );
      expect(SettingsController.instance.settings.useCustomAddress, isFalse);
      expect(SettingsController.instance.settings.customAddress, '');
      expect(prefs.containsKey('fulook_custom_address'), isFalse);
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

    test('rejects mocked Position and detects GPS clock drift tampering',
        () async {
      final loc = LocationService.instance;
      final emittedPositions = <Position>[];
      final securityEvents = <DeviceSecurityCheckResult>[];
      final pSub = loc.positionStream.listen(emittedPositions.add);
      final sSub = loc.deviceSecurityStream.listen(securityEvents.add);

      // 1. Mocked position must be dropped and flagged immediately.
      loc.debugApplyPositionForTest(_pos(isMocked: true));
      await pumpEventQueue();
      expect(loc.currentPosition, isNull);
      expect(emittedPositions, isEmpty);
      expect(loc.currentDeviceSecurity.isMockLocationDetected, isTrue);
      expect(loc.currentDeviceSecurity.isCompliant, isFalse);
      expect(securityEvents, isNotEmpty);

      // 2. Reset and test live GPS clock drift > 120s.
      loc.debugResetEnvironmentForTest();
      loc.debugApplyPositionForTest(
        _pos(
          timestamp: DateTime.now().subtract(const Duration(minutes: 15)),
        ),
        isLive: true,
        checkClockDrift: true,
      );
      await pumpEventQueue();
      expect(loc.currentDeviceSecurity.isTimeDriftDetected, isTrue);
      expect(loc.currentDeviceSecurity.isCompliant, isFalse);

      await pSub.cancel();
      await sSub.cancel();
    });

    test('debugSecurityCheckOverride controls currentDeviceSecurity cleanly',
        () async {
      final loc = LocationService.instance;
      final forced = DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        checkedAt: DateTime(2026, 12, 8),
      );
      loc.debugSecurityCheckOverride = forced;
      expect(loc.currentDeviceSecurity, forced);
      expect((await loc.checkDeviceSecurityNow()).isCompliant, isFalse);
    });
  });
}
