import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Position _makePos({
  double lat = 21.0434,
  double lng = 105.8100,
  double accuracy = 8.0,
  double altitude = 28.0,
  double altitudeAccuracy = 6.0,
  bool isMocked = false,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: DateTime.now(),
    accuracy: accuracy,
    altitude: altitude,
    altitudeAccuracy: altitudeAccuracy,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: 0.0,
    speedAccuracy: 0.0,
    isMocked: isMocked,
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
      'com.fulook.fulook/integrity',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugSetGnssSnapshotForTest(const GnssSnapshot());
    LocationService.instance.debugResetSavedPlacesForTest();
    await LocationService.instance.clearDistanceAnchor();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() async {
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugSetGnssSnapshotForTest(const GnssSnapshot());
    LocationService.instance.debugResetSavedPlacesForTest();
    await LocationService.instance.clearDistanceAnchor();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/integrity',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('OfflineHubScreen GNSS, Altitude & Skyplot Honesty', () {
    testWidgets('renders live constellations, avg C/N0, used/total fix count, and GPS source', (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      _setViewport(tester, const Size(396, 858));
      LocationService.instance.debugApplyPositionForTest(
        _makePos(accuracy: 6.0, altitude: 28.0, altitudeAccuracy: 8.0),
      );
      LocationService.instance.debugSetGnssSnapshotForTest(
        const GnssSnapshot(
          usedCount: 4,
          totalCount: 5,
          isProviderActive: true,
          avgCn0DbHz: 33.5,
          satellites: [
            GnssSatellite(
              constellation: 'gps',
              azimuth: 45,
              elevation: 62,
              cn0: 36,
              usedInFix: true,
            ),
            GnssSatellite(
              constellation: 'gps',
              azimuth: 110,
              elevation: 25,
              cn0: 21,
              usedInFix: false,
            ),
            GnssSatellite(
              constellation: 'glonass',
              azimuth: 200,
              elevation: 48,
              cn0: 34,
              usedInFix: true,
            ),
            GnssSatellite(
              constellation: 'galileo',
              azimuth: 290,
              elevation: 55,
              cn0: 38,
              usedInFix: true,
            ),
            GnssSatellite(
              constellation: 'beidou',
              azimuth: 320,
              elevation: 40,
              cn0: 38.5,
              usedInFix: true,
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const OfflineHubScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Khóa 4/5 vệ tinh • ±6m'), findsOneWidget);
      expect(find.text('33.5 dB-Hz'), findsOneWidget);
      expect(find.textContaining('Nguồn: GNSS vệ tinh'), findsOneWidget);
      expect(find.text('GPS (1/2)'), findsOneWidget);
      expect(find.text('GLONASS (1/1)'), findsOneWidget);
      expect(find.text('Galileo (1/1)'), findsOneWidget);
      expect(find.text('BeiDou (1/1)'), findsOneWidget);
      // Pure-Dart geoid undulation converts valid WGS-84 altitude to MSL on all platforms.
      expect(find.text('Cao độ MSL'), findsOneWidget);
      expect(find.text('Cao độ WGS-84'), findsNothing);
    });

    testWidgets('shows honest Wi-Fi/Network warning & hides fake MSL when satellites are 0 and altitude is noisy', (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      _setViewport(tester, const Size(396, 858));
      LocationService.instance.debugApplyPositionForTest(
        _makePos(accuracy: 14.0, altitude: 5.0, altitudeAccuracy: 60.0),
      );
      LocationService.instance.debugSetGnssSnapshotForTest(
        const GnssSnapshot(
          usedCount: 0,
          totalCount: 0,
          isProviderActive: true,
          unavailableReason: 'Chưa nhận tín hiệu vệ tinh (trong nhà)',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const OfflineHubScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Chưa khóa vệ tinh • ±14m'), findsOneWidget);
      expect(find.textContaining('Nguồn: Wi-Fi/mạng di động'), findsOneWidget);
      expect(find.text('Cao độ'), findsOneWidget);
      expect(find.text('Cao độ MSL'), findsNothing);
      expect(find.byKey(const ValueKey('hub_altitude_hint')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('hub_no_satellite_hint')),
        findsOneWidget,
      );
      expect(find.text('GPS (0)'), findsOneWidget);
      expect(find.text('GLONASS (0)'), findsOneWidget);
      expect(find.text('Galileo (0)'), findsOneWidget);
    });
  });

  group('OfflineHubScreen Distance Anchor, Saved Places, Storage & Integrity', () {
    testWidgets('0m anchor rejects noisy/missing fix, updates live with uncertainty, and clears cleanly', (tester) async {
      _setViewport(tester, const Size(396, 858));
      LocationService.instance.debugApplyPositionForTest(
        _makePos(accuracy: 85.0, altitudeAccuracy: 8.0),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const OfflineHubScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.byType(Scrollable).first;
      final setAnchorBtn = find.text('Đặt mốc 0m');
      await tester.scrollUntilVisible(setAnchorBtn, 160.0, scrollable: scrollable);
      await tester.pump();

      // Untrusted ±85m fix (> 50m threshold) must be rejected cleanly.
      await tester.tap(setAnchorBtn);
      await tester.pump(const Duration(milliseconds: 200));
      expect(LocationService.instance.hasDistanceAnchor, isFalse);
      expect(find.textContaining('quá lớn'), findsOneWidget);

      // Valid ±8m fix succeeds and displays honest GPS uncertainty note.
      LocationService.instance.debugApplyPositionForTest(
        _makePos(lat: 21.0434, lng: 105.8100, accuracy: 8.0),
      );
      await tester.pump(const Duration(milliseconds: 150));

      await tester.tap(setAnchorBtn);
      await tester.pump(const Duration(milliseconds: 200));
      expect(LocationService.instance.hasDistanceAnchor, isTrue);
      expect(find.byKey(const ValueKey('hub_distance_uncertainty')), findsOneWidget);
      expect(find.textContaining('±8m'), findsWidgets);

      final clearBtn = find.text('Xóa mốc');
      await tester.ensureVisible(clearBtn);
      await tester.tap(clearBtn);
      await tester.pump(const Duration(milliseconds: 200));
      expect(LocationService.instance.hasDistanceAnchor, isFalse);
    });

    testWidgets('saved place row anchors without overriding customAddress and exposes copy + delete + storage refresh', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await LocationService.instance.savePlace(
        name: 'Trạm Bơm K2',
        address: 'Đống Đa, Hà Nội',
        latitude: 21.0190,
        longitude: 105.8290,
      );
      final saved = LocationService.instance.savedPlaces.single;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const OfflineHubScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.byType(Scrollable).first;
      final placeRow = find.text('Trạm Bơm K2');
      await tester.scrollUntilVisible(placeRow, 160.0, scrollable: scrollable);
      await tester.pump();

      await tester.tap(placeRow);
      await tester.pump(const Duration(milliseconds: 200));
      expect(LocationService.instance.hasDistanceAnchor, isTrue);
      expect(SettingsController.instance.settings.useCustomAddress, isFalse);
      expect(SettingsController.instance.settings.customAddress, isEmpty);

      final copyBtn = find.byKey(ValueKey('hub_copy_place_${saved.id}'));
      expect(copyBtn, findsOneWidget);
      await tester.tap(copyBtn);
      await tester.pump(const Duration(milliseconds: 150));

      final refreshStorageBtn = find.byKey(
        const ValueKey('hub_refresh_storage_btn'),
      );
      await tester.scrollUntilVisible(
        refreshStorageBtn,
        160.0,
        scrollable: scrollable,
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('hub_storage_size_text')), findsOneWidget);
      await tester.tap(refreshStorageBtn);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    });
  });
}
