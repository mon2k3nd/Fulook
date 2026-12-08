import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position _pos({
  double latitude = 21.0434,
  double longitude = 105.8100,
  double altitude = -14.0,
  double altitudeAccuracy = 8.0,
  double accuracy = 14.0,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: DateTime(2026, 12, 8, 9, 0, 0),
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocationService.instance.debugResetEnvironmentForTest();
  });

  tearDown(() {
    LocationService.instance.debugResetEnvironmentForTest();
  });

  group('GnssSnapshot model & constellation breakdown', () {
    test('counts constellations and computes mean C/N0 excluding zero values',
        () {
      const snap = GnssSnapshot(
        usedCount: 3,
        totalCount: 5,
        isProviderActive: true,
        satellites: [
          GnssSatellite(
            constellation: 'gps',
            azimuth: 10,
            elevation: 45,
            cn0: 32.0,
            usedInFix: true,
          ),
          GnssSatellite(
            constellation: 'gps',
            azimuth: 110,
            elevation: 60,
            cn0: 38.0,
            usedInFix: true,
          ),
          GnssSatellite(
            constellation: 'glonass',
            azimuth: 200,
            elevation: 30,
            cn0: 26.0,
            usedInFix: true,
          ),
          GnssSatellite(
            constellation: 'galileo',
            azimuth: 300,
            elevation: 20,
            cn0: 0.0,
            usedInFix: false,
          ),
          GnssSatellite(
            constellation: 'beidou',
            azimuth: 50,
            elevation: 15,
            cn0: 24.0,
            usedInFix: false,
          ),
        ],
      );

      expect(snap.hasFix, isTrue);
      expect(snap.summary, '3/5');
      expect(snap.gpsCount, 2);
      expect(snap.glonassCount, 1);
      expect(snap.galileoCount, 1);
      expect(snap.beidouCount, 1);
      expect(snap.constellationCounts['gps'], 2);
      // Average over non-zero C/N0: (32 + 38 + 26 + 24) / 4 = 30.0
      expect(snap.computedAvgCn0DbHz, closeTo(30.0, 0.001));
    });
  });

  group('LocationService GNSS ingestion & reference-counted lifecycle', () {
    test('ingests native GnssStatus maps and emits status reasons', () async {
      final loc = LocationService.instance;
      final emitted = <GnssSnapshot>[];
      final sub = loc.gnssStream.listen(emitted.add);

      loc.debugIngestGnssMapForTest({
        'usedCount': 0,
        'totalCount': 0,
        'satellites': <dynamic>[],
        'isProviderActive': false,
        'permissionGranted': false,
        'gpsProviderEnabled': true,
        'status': 'permission_denied',
      });
      expect(loc.currentGnss.permissionGranted, isFalse);
      expect(loc.currentGnss.unavailableReason, contains('quyền'));

      loc.debugIngestGnssMapForTest({
        'usedCount': 0,
        'totalCount': 0,
        'satellites': <dynamic>[],
        'isProviderActive': false,
        'permissionGranted': true,
        'gpsProviderEnabled': false,
        'status': 'provider_disabled',
      });
      expect(loc.currentGnss.gpsProviderEnabled, isFalse);
      expect(loc.currentGnss.unavailableReason, contains('GPS'));

      loc.debugIngestGnssMapForTest({
        'usedCount': 2,
        'totalCount': 3,
        'isProviderActive': true,
        'permissionGranted': true,
        'gpsProviderEnabled': true,
        'avgCn0DbHz': 34.5,
        'status': 'locked',
        'satellites': [
          {
            'constellation': 'gps',
            'azimuth': 45,
            'elevation': 55,
            'cn0': 36.0,
            'usedInFix': true,
          },
          {
            'constellation': 'galileo',
            'azimuth': 180,
            'elevation': 40,
            'cn0': 33.0,
            'usedInFix': true,
          },
          {
            'constellation': 'glonass',
            'azimuth': 270,
            'elevation': 20,
            'cn0': 21.0,
            'usedInFix': false,
          },
        ],
      });

      await pumpEventQueue();
      await sub.cancel();

      expect(emitted.length, greaterThanOrEqualTo(3));
      expect(loc.currentGnss.usedCount, 2);
      expect(loc.currentGnss.totalCount, 3);
      expect(loc.currentGnss.isProviderActive, isTrue);
      expect(loc.currentGnss.avgCn0DbHz, closeTo(34.5, 0.01));
      expect(loc.currentGnss.unavailableReason, isNull);
    });

    test('ref-counted GNSS monitoring keeps stream alive across route pause',
        () {
      final loc = LocationService.instance;
      loc.startGnssMonitoring(ownerId: 'camera');
      loc.startGnssMonitoring(ownerId: 'offline_hub');

      // Camera pausing its holder must NOT kill OfflineHub's GNSS holder.
      loc.stopGnssMonitoring(ownerId: 'camera');
      loc.debugIngestGnssMapForTest({
        'usedCount': 1,
        'totalCount': 1,
        'isProviderActive': true,
        'satellites': [
          {
            'constellation': 'gps',
            'azimuth': 90,
            'elevation': 45,
            'cn0': 31.0,
            'usedInFix': true,
          },
        ],
      });
      expect(loc.currentGnss.usedCount, 1);

      // Releasing final holder stops cleanly.
      loc.stopGnssMonitoring(ownerId: 'offline_hub');
    });

    test('currentAltitudeReading and distance anchor stay accurate', () async {
      final loc = LocationService.instance;
      loc.debugApplyPositionForTest(
        _pos(
          latitude: 21.0434,
          longitude: 105.8100,
          altitude: -14.0,
          altitudeAccuracy: 8.0,
          accuracy: 14.0,
        ),
      );
      final altReading = loc.currentAltitudeReading;
      expect(altReading.isValid, isTrue);
      expect(altReading.datum, AltitudeDatum.msl);

      await loc.setDistanceAnchor(
        latitude: 21.0434,
        longitude: 105.8100,
        label: 'Mốc A',
      );
      final dist = loc.distanceFromAnchor(
        _pos(latitude: 21.0444, longitude: 105.8100),
      );
      expect(dist, isNotNull);
      expect(dist!.meters, closeTo(111.0, 3.0));
      await loc.clearDistanceAnchor();
    });
  });
}
