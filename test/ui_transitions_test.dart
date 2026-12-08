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
    LocationService.instance.debugResetSavedPlacesForTest();
    await LocationService.instance.clearDistanceAnchor();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() async {
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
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

  group('Shared FulookTransitions & Hero tag flights', () {
    test('FulookHeroTags and FulookTransitions produce consistent tags & routes', () {
      expect(FulookHeroTags.photoHeroTag('/a/b.jpg'), 'gallery_photo_/a/b.jpg');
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
    });

    testWidgets('SettingsScreen expands/collapses Live Preview and launches StampStudioScreen with shared Hero', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const SettingsScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const ValueKey('settings_preview_canvas')), findsOneWidget);

      // Toggle collapse smoothly via AnimatedSize
      final toggleBtn = find.byKey(const ValueKey('settings_preview_toggle_btn'));
      await tester.tap(toggleBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_preview_canvas')), findsNothing);

      await tester.tap(toggleBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_preview_canvas')), findsOneWidget);

      // Tap Chỉnh tem -> verticalSheetRoute + shared settingsToStudioPreview Hero
      await tester.tap(
        find.byKey(const ValueKey('settings_preview_open_studio_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(StampStudioScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen GPS & Vệ tinh launches OfflineHubScreen with shared Hero', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const SettingsScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('GPS & Vệ tinh'));
      await tester.pumpAndSettle();
      expect(find.byType(OfflineHubScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsScreen complete control audit', () {
    testWidgets('0m anchor inline button works cleanly and all rows show accurate descriptions', (tester) async {
      _setViewport(tester, const Size(396, 858));
      LocationService.instance.debugApplyPositionForTest(_validPos());

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const SettingsScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.byType(Scrollable).first;
      final anchorBtn = find.byKey(const ValueKey('settings_set_anchor_btn'));
      await tester.scrollUntilVisible(anchorBtn, 160.0, scrollable: scrollable);
      await tester.pump();

      expect(anchorBtn, findsOneWidget);
      await tester.tap(anchorBtn);
      await tester.pump(const Duration(milliseconds: 250));

      expect(LocationService.instance.hasDistanceAnchor, isTrue);
      expect(
        find.byKey(const ValueKey('settings_clear_anchor_btn')),
        findsOneWidget,
      );

      // Verify honest platform/behavior descriptions exist
      expect(find.text('Lưu ảnh gốc'), findsOneWidget);
      expect(find.text('Âm thanh màn trập'), findsOneWidget);
      expect(find.text('Chụp bằng nút Âm lượng'), findsOneWidget);
      expect(find.text('Lật gương camera trước'), findsOneWidget);
      expect(
        find.textContaining('Chỉ hỗ trợ'),
        findsWidgets,
      );

      await tester.tap(find.byKey(const ValueKey('settings_clear_anchor_btn')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(LocationService.instance.hasDistanceAnchor, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
