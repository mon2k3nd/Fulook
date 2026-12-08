import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _sampleLogoB64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpNoOverflow(
  WidgetTester tester,
  Widget child, {
  FulookThemeMode themeMode = FulookThemeMode.soft,
}) async {
  final errors = <FlutterErrorDetails>[];
  final prevHandler = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details);

  try {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildFulookTheme(themeMode),
        home: child,
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
  } finally {
    FlutterError.onError = prevHandler;
  }

  expect(
    errors,
    isEmpty,
    reason: errors.map((e) => e.exceptionAsString()).join('\n'),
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

  group('StampStudioScreen static reset helpers', () {
    test('hasCustomStampSettings detects stamp changes and ignores camera/theme', () {
      expect(
        StampStudioScreen.hasCustomStampSettings(const SettingsModel()),
        isFalse,
      );
      expect(
        StampStudioScreen.hasCustomStampSettings(
          const SettingsModel(
            themeMode: FulookThemeMode.dark,
            gridType: GridOverlayType.thirds,
            colorFilter: CameraFilterPreset.vivid,
            shutterSound: false,
          ),
        ),
        isFalse,
      );
      expect(
        StampStudioScreen.hasCustomStampSettings(
          const SettingsModel(customLogoBase64: _sampleLogoB64),
        ),
        isTrue,
      );
      expect(
        StampStudioScreen.hasCustomStampSettings(
          const SettingsModel(appName: 'MY BRAND'),
        ),
        isTrue,
      );
      expect(
        StampStudioScreen.hasCustomStampSettings(
          const SettingsModel(logoSizePercent: 180.0),
        ),
        isTrue,
      );
      expect(
        StampStudioScreen.hasCustomStampSettings(
          const SettingsModel(accentBarColorValue: 0xFFFBBF24),
        ),
        isTrue,
      );
    });

    test('resetAllStampSettings resets stamp fields while preserving theme & camera', () async {
      await SettingsController.instance.updateSettings(
        themeMode: FulookThemeMode.dark,
        gridType: GridOverlayType.thirds,
        shutterSound: false,
        watermarkStyle: 3,
        watermarkPosition: WatermarkPosition.topRight,
        customLogoBase64: _sampleLogoB64,
        appName: 'ACME',
        logoSizePercent: 200.0,
        fontScalePercent: 140.0,
        stampBgOpacity: 0.4,
        accentBarColorValue: 0xFF38BDF8,
        shadowStyle: WatermarkShadowStyle.crisp,
        showProject: true,
        projectName: 'P1',
      );

      await StampStudioScreen.resetAllStampSettings(SettingsController.instance);
      final s = SettingsController.instance.settings;

      expect(StampStudioScreen.hasCustomStampSettings(s), isFalse);
      expect(s.watermarkStyle, 0);
      expect(s.customLogoBase64, '');
      expect(s.appName, 'FULOOK');
      expect(s.logoSizePercent, 100.0);
      expect(s.projectName, '');
      expect(s.themeMode, FulookThemeMode.dark);
      expect(s.gridType, GridOverlayType.thirds);
      expect(s.shutterSound, isFalse);
    });
  });

  group('StampStudioScreen reset controls', () {
    testWidgets('Tab 1 style reset restores default style 0', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.runAsync(() async {
        await SettingsController.instance.updateSettings(watermarkStyle: 3);
      });
      await _pumpNoOverflow(tester, const StampStudioScreen(initialTab: 0));

      final resetStyleBtn = find.byKey(const ValueKey('studio_reset_style_btn'));
      expect(resetStyleBtn, findsOneWidget);
      await tester.tap(resetStyleBtn);
      await tester.pump(const Duration(milliseconds: 200));

      expect(SettingsController.instance.settings.watermarkStyle, 0);
      expect(find.byKey(const ValueKey('studio_reset_style_btn')), findsNothing);
    });

    testWidgets('Tab 2 per-section, per-field, coordinate, time & logo resets work', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.runAsync(() async {
        await SettingsController.instance.updateSettings(
          use24HourFormat: false,
          showSeconds: true,
          showWeekday: false,
          useCustomAddress: true,
          customAddress: 'Tầng 5 Khu B',
          showCoordinates: true,
          coordinateFormat: CoordinateFormat.utm,
          customLogoBase64: _sampleLogoB64,
          appName: 'SITE A',
          logoSizePercent: 180.0,
          showAltitude: true,
          showProject: true,
          projectName: 'Trạm 110kV',
          showInspector: true,
          inspectorName: 'Kỹ sư Bình',
          showCustomNote: true,
          customNote: 'Kiểm tra móng',
        );
      });
      await _pumpNoOverflow(tester, const StampStudioScreen(initialTab: 1));

      // Clear custom address via inline suffix button
      final clearAddrBtn = find.byKey(const ValueKey('studio_clear_custom_address_btn'));
      await tester.ensureVisible(clearAddrBtn);
      await tester.tap(clearAddrBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(SettingsController.instance.settings.customAddress, '');

      // Reset time format back to 24h, no seconds, weekday on
      final resetTimeBtn = find.byKey(const ValueKey('studio_reset_time_format_btn'));
      await tester.ensureVisible(resetTimeBtn);
      await tester.tap(resetTimeBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(SettingsController.instance.settings.use24HourFormat, isTrue);
      expect(SettingsController.instance.settings.showSeconds, isFalse);
      expect(SettingsController.instance.settings.showWeekday, isTrue);

      // Reset coordinate format back to DEC
      final resetCoordBtn = find.byKey(const ValueKey('studio_reset_coord_format_btn'));
      await tester.ensureVisible(resetCoordBtn);
      await tester.tap(resetCoordBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(SettingsController.instance.settings.coordinateFormat, CoordinateFormat.dec);

      // Reset logo & brand from Tab 2
      final tab2LogoReset = find.byKey(const ValueKey('studio_tab2_reset_logo_btn'));
      final tabScrollable = find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(tab2LogoReset, 180.0, scrollable: tabScrollable);
      await tester.pump();
      await tester.tap(tab2LogoReset);
      await tester.pump(const Duration(milliseconds: 150));
      expect(SettingsController.instance.settings.customLogoBase64, '');
      expect(SettingsController.instance.settings.appName, 'FULOOK');
      expect(SettingsController.instance.settings.logoSizePercent, 100.0);

      // Clear individual project field, then reset whole notes section
      final clearProjectBtn = find.byKey(const ValueKey('studio_clear_project_btn'));
      await tester.scrollUntilVisible(clearProjectBtn, 180.0, scrollable: tabScrollable);
      await tester.pump();
      await tester.tap(clearProjectBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(SettingsController.instance.settings.projectName, '');

      final resetNotesBtn = find.byKey(const ValueKey('studio_reset_notes_btn'));
      await tester.ensureVisible(resetNotesBtn);
      await tester.tap(resetNotesBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(SettingsController.instance.settings.showProject, isFalse);
      expect(SettingsController.instance.settings.inspectorName, '');
      expect(SettingsController.instance.settings.customNote, '');
    });

    testWidgets('Tab 3 per-control resets & BrandNameDialog reset work without overflow across 320x568 and 858x396', (tester) async {
      for (final vp in const [Size(320, 568), Size(858, 396)]) {
        _setViewport(tester, vp);
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
          await SettingsController.instance.updateSettings(
            watermarkPosition: WatermarkPosition.topRight,
            fontScalePercent: 150.0,
            stampBgOpacity: 0.45,
            customLogoBase64: _sampleLogoB64,
            appName: 'CUSTOM CO',
            logoSizePercent: 220.0,
            accentBarColorValue: 0xFFFBBF24,
            shadowStyle: WatermarkShadowStyle.crisp,
          );
        });

        await _pumpNoOverflow(
          tester,
          StampStudioScreen(key: UniqueKey(), initialTab: 2),
          themeMode: vp.width < 400 ? FulookThemeMode.soft : FulookThemeMode.dark,
        );

        final scrollable = find.descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        ).first;

        Future<void> scrollAndTap(Key key) async {
          final f = find.byKey(key);
          await tester.scrollUntilVisible(f, 180.0, scrollable: scrollable);
          await tester.pump();
          expect(f, findsOneWidget);
          await tester.tap(f);
          await tester.pump(const Duration(milliseconds: 160));
        }

        await scrollAndTap(const ValueKey('studio_reset_position_btn'));
        expect(SettingsController.instance.settings.watermarkPosition, WatermarkPosition.bottomLeft);

        await scrollAndTap(const ValueKey('studio_reset_font_scale_btn'));
        expect(SettingsController.instance.settings.fontScalePercent, 100.0);

        await scrollAndTap(const ValueKey('studio_reset_bg_opacity_btn'));
        expect(SettingsController.instance.settings.stampBgOpacity, 0.0);

        await scrollAndTap(const ValueKey('studio_reset_logo_size_btn'));
        expect(SettingsController.instance.settings.logoSizePercent, 100.0);

        await scrollAndTap(const ValueKey('studio_reset_logo_btn'));
        expect(SettingsController.instance.settings.customLogoBase64, '');

        // Test BrandNameDialog inline reset
        final editBrandBtn = find.byKey(const ValueKey('studio_edit_brand_btn'));
        await tester.ensureVisible(editBrandBtn);
        await tester.tap(editBrandBtn);
        await tester.pump(const Duration(milliseconds: 200));
        final dialogResetBtn = find.byKey(const ValueKey('studio_brand_dialog_reset_btn'));
        expect(dialogResetBtn, findsOneWidget);
        await tester.tap(dialogResetBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(SettingsController.instance.settings.appName, 'FULOOK');

        await scrollAndTap(const ValueKey('studio_reset_accent_btn'));
        expect(SettingsController.instance.settings.accentBarColorValue, 0xFFFFFFFF);

        await scrollAndTap(const ValueKey('studio_reset_shadow_btn'));
        expect(SettingsController.instance.settings.shadowStyle, WatermarkShadowStyle.soft);
      }
    });

    testWidgets('Studio header global reset resets all stamp fields with confirmation while keeping theme', (tester) async {
      _setViewport(tester, const Size(320, 568));
      await tester.runAsync(() async {
        await SettingsController.instance.updateSettings(
          themeMode: FulookThemeMode.dark,
          watermarkStyle: 4,
          customLogoBase64: _sampleLogoB64,
          appName: 'TEST CO',
          projectName: 'PRJ-1',
          showProject: true,
        );
      });

      await _pumpNoOverflow(
        tester,
        const StampStudioScreen(),
        themeMode: FulookThemeMode.dark,
      );

      await tester.tap(find.byKey(const ValueKey('studio_reset_all_btn')));
      await tester.pump(const Duration(milliseconds: 200));

      final confirmBtn = find.byKey(const ValueKey('studio_confirm_reset_all_btn'));
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await tester.pump(const Duration(milliseconds: 250));

      final s = SettingsController.instance.settings;
      expect(StampStudioScreen.hasCustomStampSettings(s), isFalse);
      expect(s.themeMode, FulookThemeMode.dark);
    });
  });

  group('SettingsScreen reset controls', () {
    testWidgets('per-section, per-row & global resets work cleanly without overflow across 320x568 and 858x396', (tester) async {
      for (final vp in const [Size(320, 568), Size(858, 396)]) {
        _setViewport(tester, vp);
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
          await SettingsController.instance.updateSettings(
            themeMode: FulookThemeMode.dark,
            customLogoBase64: _sampleLogoB64,
            appName: 'SITE B',
            colorFilter: CameraFilterPreset.vivid,
            photoCounter: 9,
            videoQuality: VideoQualityPreset.hd720,
            coordinateFormat: CoordinateFormat.dms,
            gridType: GridOverlayType.crosshair,
          );
        });

        await _pumpNoOverflow(
          tester,
          SettingsScreen(key: UniqueKey()),
          themeMode: FulookThemeMode.dark,
        );

        final scrollable = find.byType(Scrollable).first;

        // 1. Reset TEM GPS section
        final wmResetBtn = find.byKey(const ValueKey('settings_reset_watermark_btn'));
        await tester.scrollUntilVisible(wmResetBtn, 160.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(wmResetBtn);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.byKey(const ValueKey('settings_confirm_reset_watermark_btn')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(SettingsController.instance.settings.customLogoBase64, '');
        expect(SettingsController.instance.settings.appName, 'FULOOK');

        // 2. Reset GIAO DIỆN section
        final themeResetBtn = find.byKey(const ValueKey('settings_reset_theme_btn'));
        await tester.scrollUntilVisible(themeResetBtn, -160.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(themeResetBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(SettingsController.instance.settings.themeMode, FulookThemeMode.soft);

        // 3. Per-row resets inside MÁY ẢNH & ĐỊNH VỊ
        final filterReset = find.byKey(const ValueKey('settings_reset_filter_btn'));
        await tester.scrollUntilVisible(filterReset, 180.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(filterReset);
        await tester.pump(const Duration(milliseconds: 160));
        expect(SettingsController.instance.settings.colorFilter, CameraFilterPreset.none);

        final counterReset = find.byKey(const ValueKey('settings_reset_counter_btn'));
        await tester.scrollUntilVisible(counterReset, 180.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(counterReset);
        await tester.pump(const Duration(milliseconds: 160));
        expect(SettingsController.instance.settings.photoCounter, 1);

        final videoReset = find.byKey(const ValueKey('settings_reset_video_quality_btn'));
        await tester.scrollUntilVisible(videoReset, 180.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(videoReset);
        await tester.pump(const Duration(milliseconds: 160));
        expect(SettingsController.instance.settings.videoQuality, VideoQualityPreset.fhd1080);

        final coordReset = find.byKey(const ValueKey('settings_reset_coord_format_btn'));
        await tester.scrollUntilVisible(coordReset, 180.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(coordReset);
        await tester.pump(const Duration(milliseconds: 160));
        expect(SettingsController.instance.settings.coordinateFormat, CoordinateFormat.dec);

        // 4. Camera section reset (gridType still crosshair)
        final camResetBtn = find.byKey(const ValueKey('settings_reset_camera_btn'));
        await tester.scrollUntilVisible(camResetBtn, -180.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(camResetBtn);
        await tester.pump(const Duration(milliseconds: 160));
        expect(SettingsController.instance.settings.gridType, GridOverlayType.none);
      }
    });

    testWidgets('Settings global reset button restores all defaults after confirmation', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.runAsync(() async {
        await SettingsController.instance.updateSettings(
          themeMode: FulookThemeMode.white,
          customLogoBase64: _sampleLogoB64,
          appName: 'DELTA',
          shutterSound: false,
          watermarkStyle: 2,
        );
      });

      await _pumpNoOverflow(
        tester,
        const SettingsScreen(),
        themeMode: FulookThemeMode.white,
      );

      final scrollable = find.byType(Scrollable).first;
      final resetAllBtn = find.byKey(const ValueKey('settings_reset_all_btn'));
      await tester.scrollUntilVisible(resetAllBtn, 200.0, scrollable: scrollable);
      await tester.pump();
      await tester.tap(resetAllBtn);
      await tester.pump(const Duration(milliseconds: 200));

      final confirmBtn = find.byKey(const ValueKey('settings_confirm_reset_all_btn'));
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await tester.pump(const Duration(milliseconds: 250));

      expect(SettingsController.instance.settings, const SettingsModel());
    });
  });
}
