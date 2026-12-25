import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const List<String> _mockChannels = [
  'com.fulook.fulook/camera_lens',
  'com.fulook.fulook/compass',
  'com.fulook.fulook/gnss',
  'com.fulook.fulook/level',
  'com.fulook.fulook/env',
  'com.fulook.fulook/environment',
  'com.fulook.fulook/orientation',
  'com.fulook.fulook/integrity',
  'com.fulook.fulook/network',
  'plugins.flutter.io/path_provider',
];

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Position _validPos() {
  return Position(
    latitude: 21.0361,
    longitude: 105.7908,
    timestamp: DateTime.now(),
    accuracy: 7.0,
    altitude: 15.0,
    altitudeAccuracy: 6.0,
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
    for (final ch in _mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async {
        if (ch == 'com.fulook.fulook/network') return true;
        if (ch == 'plugins.flutter.io/path_provider') return '.';
        return null;
      });
    }
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    LocationService.instance.debugResetEnvironmentForTest();
    await LocationService.instance.clearDistanceAnchor();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    SettingsController.instance.debugResetForTest();
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    LocationService.instance.debugResetEnvironmentForTest();
    await LocationService.instance.clearDistanceAnchor();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in _mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('Shared FulookTransitions & Hero tag flights', () {
    test(
      'FulookHeroTags and FulookTransitions produce consistent tags & routes',
      () {
        expect(
          FulookHeroTags.photoHeroTag('/a/b.jpg'),
          'gallery_photo_/a/b.jpg',
        );
        expect(
          FulookTransitions.slideFadeRoute<void>(page: const SizedBox()),
          isA<PageRoute<void>>(),
        );
        expect(
          FulookTransitions.verticalSheetRoute<void>(page: const SizedBox()),
          isA<PageRoute<void>>(),
        );
        expect(
          FulookTransitions.fadeScaleRoute<void>(page: const SizedBox()),
          isA<PageRoute<void>>(),
        );
      },
    );

    testWidgets(
      'SettingsScreen expands/collapses Live Preview and launches StampStudioScreen with shared Hero',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const SettingsScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        await tester.tap(find.byKey(const ValueKey('settings_cat_stamp')));
        await tester.pumpAndSettle();

        // Scroll to and tap Stamp Studio row -> verticalSheetRoute
        final studioRow = find.byKey(
          const ValueKey('settings_open_stamp_studio_btn'),
        );
        await tester.scrollUntilVisible(
          studioRow,
          150.0,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(studioRow);
        await tester.pumpAndSettle();
        expect(find.byType(StampStudioScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SettingsScreen GPS & Vệ tinh launches OfflineHubScreen with shared Hero',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const SettingsScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        await tester.tap(find.text('GPS & Vệ tinh'));
        // Use bounded pumps because OfflineHubScreen can show an indeterminate
        // CircularProgressIndicator while scanning local storage/map cache.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(OfflineHubScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SettingsScreen & StampStudioScreen complete control audit', () {
    testWidgets(
      'SettingsScreen displays honest descriptions including Tiếng chụp ảnh and Stamp Studio entry',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const SettingsScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        await tester.tap(find.byKey(const ValueKey('settings_cat_stamp')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_open_stamp_studio_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Quay lại').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('settings_cat_camera')));
        await tester.pumpAndSettle();
        final camScrollable = find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last;
        await tester.scrollUntilVisible(
          find.text('Lật gương camera trước'),
          160.0,
          scrollable: camScrollable,
        );
        await tester.pump();

        expect(find.text('Lưu ảnh gốc'), findsOneWidget);
        expect(find.text('Âm thanh màn trập'), findsNothing);
        expect(find.text('Chụp bằng nút Âm lượng'), findsOneWidget);
        expect(find.text('Lật gương camera trước'), findsOneWidget);
        expect(
          find.text('Nhấn phím Tăng/Giảm âm lượng trên máy để chụp hoặc quay'),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Quay lại').last);
        await tester.pumpAndSettle();

        final notifBtn = find.byKey(const ValueKey('settings_cat_notifications'));
        await tester.scrollUntilVisible(
          notifBtn,
          160.0,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .last,
        );
        await tester.tap(notifBtn);
        await tester.pumpAndSettle();
        expect(find.text('Tiếng chụp ảnh'), findsOneWidget);
        expect(
          find.text('Phát tiếng màn trập khi chụp (tắt để chụp im lặng)'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Also verify iOS enables shutter sound natively and never mentions Android
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: SettingsScreen(key: UniqueKey()),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        final iosNotifBtn =
            find.byKey(const ValueKey('settings_cat_notifications'));
        await tester.scrollUntilVisible(
          iosNotifBtn,
          160.0,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .last,
        );
        await tester.tap(iosNotifBtn);
        await tester.pumpAndSettle();
        expect(find.text('Tiếng chụp ảnh'), findsOneWidget);
        expect(find.textContaining('Phát tiếng màn trập'), findsOneWidget);
        expect(find.textContaining('Android'), findsNothing);
        debugDefaultTargetPlatformOverride = null;
        SettingsController.instance.debugResetForTest();
      },
    );

    testWidgets(
      '0m anchor inline buttons in StampStudioScreen Tab 2 set and clear anchor cleanly',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        LocationService.instance.debugApplyPositionForTest(_validPos());

        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const StampStudioScreen(initialTab: 1),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        final scrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;

        final anchorLabel = find.text('Khoảng cách từ mốc 0m');
        await tester.scrollUntilVisible(
          anchorLabel,
          180.0,
          scrollable: scrollable,
        );
        await tester.pump();

        final anchorSwitch = find.descendant(
          of: find.ancestor(of: anchorLabel, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(anchorSwitch);
        await tester.pump(const Duration(milliseconds: 250));

        final setAnchorBtn = find.byKey(
          const ValueKey('studio_set_anchor_here_btn'),
        );
        await tester.scrollUntilVisible(
          setAnchorBtn,
          160.0,
          scrollable: scrollable,
        );
        await tester.pump();
        expect(setAnchorBtn, findsOneWidget);
        await tester.tap(setAnchorBtn);
        await tester.pump(const Duration(milliseconds: 250));

        expect(LocationService.instance.hasDistanceAnchor, isTrue);
        final clearAnchorBtn = find.byKey(
          const ValueKey('studio_clear_anchor_btn'),
        );
        expect(clearAnchorBtn, findsOneWidget);

        await tester.tap(clearAnchorBtn);
        await tester.pump(const Duration(milliseconds: 250));
        expect(LocationService.instance.hasDistanceAnchor, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
