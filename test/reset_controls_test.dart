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

const List<String> _mockChannels = [
  'com.fulook.fulook/camera_lens',
  'com.fulook.fulook/compass',
  'com.fulook.fulook/gnss',
  'com.fulook.fulook/level',
  'com.fulook.fulook/env',
  'com.fulook.fulook/environment',
  'com.fulook.fulook/orientation',
  'com.fulook.fulook/integrity',
];

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpAndFlushAsync(
  WidgetTester tester, {
  Duration duration = const Duration(milliseconds: 250),
}) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );
  await tester.pump();
  await tester.pump(duration);
}

Finder _verticalScrollableLast() {
  return find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .last;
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
    for (final ch in _mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    LocationService.instance.debugResetEnvironmentForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() {
    SettingsController.instance.debugResetForTest();
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    LocationService.instance.debugResetEnvironmentForTest();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in _mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('StampStudioScreen static reset helpers', () {
    test(
      'hasCustomStampSettings detects stamp changes (including showHash=false) and ignores camera/theme',
      () {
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
              shutterSound: true,
            ),
          ),
          isFalse,
        );
        expect(
          StampStudioScreen.hasCustomStampSettings(
            const SettingsModel(showHash: false),
          ),
          isTrue,
        );
        expect(
          StampStudioScreen.hasCustomStampSettings(
            const SettingsModel(customLogoBase64: _sampleLogoB64),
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
      },
    );

    test(
      'resetAllStampSettings resets stamp fields (with showHash=true default) while preserving theme & camera',
      () async {
        await SettingsController.instance.updateSettings(
          themeMode: FulookThemeMode.dark,
          gridType: GridOverlayType.thirds,
          shutterSound: true,
          watermarkStyle: 3,
          watermarkPosition: WatermarkPosition.topRight,
          showHash: false,
          customLogoBase64: _sampleLogoB64,
          logoSizePercent: 200.0,
          fontScalePercent: 140.0,
          stampBgOpacity: 0.4,
          accentBarColorValue: 0xFF38BDF8,
          shadowStyle: WatermarkShadowStyle.crisp,
          showProject: true,
          projectName: 'P1',
        );

        await StampStudioScreen.resetAllStampSettings(
          SettingsController.instance,
        );
        final s = SettingsController.instance.settings;

        expect(StampStudioScreen.hasCustomStampSettings(s), isFalse);
        expect(s.watermarkStyle, 0);
        expect(s.showHash, isTrue);
        expect(s.customLogoBase64, '');
        expect(s.logoSizePercent, 100.0);
        expect(s.projectName, '');
        expect(s.themeMode, FulookThemeMode.dark);
        expect(s.gridType, GridOverlayType.thirds);
        expect(s.shutterSound, isTrue);
      },
    );
  });

  group('StampStudioScreen reset controls', () {
    testWidgets('Tab 1 style reset restores default style 0', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.runAsync(() async {
        await SettingsController.instance.updateSettings(watermarkStyle: 3);
      });
      await _pumpNoOverflow(tester, const StampStudioScreen(initialTab: 0));

      final resetStyleBtn = find.byKey(
        const ValueKey('studio_reset_style_btn'),
      );
      expect(resetStyleBtn, findsOneWidget);
      await tester.tap(resetStyleBtn);
      await tester.pump(const Duration(milliseconds: 220));

      expect(SettingsController.instance.settings.watermarkStyle, 0);
      expect(
        find.byKey(const ValueKey('studio_reset_style_btn')),
        findsNothing,
      );
    });

    testWidgets(
      'Tab 2 shows auto GPS address notice and per-section, per-field, coordinate, time & logo resets work',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.updateSettings(
            use24HourFormat: false,
            showSeconds: true,
            showWeekday: false,
            showAddress: true,
            showCoordinates: true,
            coordinateFormat: CoordinateFormat.utm,
            showHash: false,
            customLogoBase64: _sampleLogoB64,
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

        // Address is strictly automatic GPS-only (manual clear button removed)
        expect(
          find.byKey(const ValueKey('studio_clear_custom_address_btn')),
          findsNothing,
        );
        final autoGpsNotice = find.byKey(
          const ValueKey('studio_auto_gps_address_notice'),
        );
        await tester.ensureVisible(autoGpsNotice);
        expect(autoGpsNotice, findsOneWidget);

        // Reset time format back to 24h, no seconds, weekday on
        final resetTimeBtn = find.byKey(
          const ValueKey('studio_reset_time_format_btn'),
        );
        await tester.ensureVisible(resetTimeBtn);
        await tester.tap(resetTimeBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.use24HourFormat, isTrue);
        expect(SettingsController.instance.settings.showSeconds, isFalse);
        expect(SettingsController.instance.settings.showWeekday, isTrue);

        // Reset coordinate format back to DEC
        final resetCoordBtn = find.byKey(
          const ValueKey('studio_reset_coord_format_btn'),
        );
        await tester.ensureVisible(resetCoordBtn);
        await tester.tap(resetCoordBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          SettingsController.instance.settings.coordinateFormat,
          CoordinateFormat.dec,
        );

        final tabScrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;

        // Reset logo & brand from Tab 2
        final tab2LogoReset = find.byKey(
          const ValueKey('studio_tab2_reset_logo_btn'),
        );
        await tester.scrollUntilVisible(
          tab2LogoReset,
          180.0,
          scrollable: tabScrollable,
        );
        await tester.pump();
        await tester.tap(tab2LogoReset);
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.customLogoBase64, '');
        expect(SettingsController.instance.settings.logoSizePercent, 100.0);

        // Reset metrics section (restores showHash=true & showAltitude=false)
        final resetMetricsBtn = find.byKey(
          const ValueKey('studio_reset_metrics_btn'),
        );
        await tester.scrollUntilVisible(
          resetMetricsBtn,
          -180.0,
          scrollable: tabScrollable,
        );
        await tester.pump();
        await tester.tap(resetMetricsBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.showHash, isTrue);
        expect(SettingsController.instance.settings.showAltitude, isFalse);

        // Clear individual project field, then reset whole notes section
        final clearProjectBtn = find.byKey(
          const ValueKey('studio_clear_project_btn'),
        );
        await tester.scrollUntilVisible(
          clearProjectBtn,
          180.0,
          scrollable: tabScrollable,
        );
        await tester.pump();
        await tester.tap(clearProjectBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.projectName, '');

        final resetNotesBtn = find.byKey(
          const ValueKey('studio_reset_notes_btn'),
        );
        await tester.scrollUntilVisible(
          resetNotesBtn,
          -140.0,
          scrollable: tabScrollable,
        );
        await Scrollable.ensureVisible(
          tester.element(resetNotesBtn),
          alignment: 0.5,
        );
        await tester.pump();
        await tester.tap(resetNotesBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.showProject, isFalse);
        expect(SettingsController.instance.settings.inspectorName, '');
        expect(SettingsController.instance.settings.customNote, '');

        await tester.pump(const Duration(seconds: 2));
        SettingsController.instance.debugResetForTest();
        LocationService.instance.debugResetEnvironmentForTest();
      },
    );

    testWidgets(
      'Tab 3 per-control resets work without overflow across 320x568 and 858x396',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
            await SettingsController.instance.updateSettings(
              watermarkPosition: WatermarkPosition.topRight,
              fontScalePercent: 150.0,
              stampBgOpacity: 0.45,
              customLogoBase64: _sampleLogoB64,
              logoSizePercent: 220.0,
              accentBarColorValue: 0xFFFBBF24,
              shadowStyle: WatermarkShadowStyle.crisp,
            );
          });

          await _pumpNoOverflow(
            tester,
            StampStudioScreen(key: UniqueKey(), initialTab: 2),
            themeMode:
                vp.width < 400 ? FulookThemeMode.soft : FulookThemeMode.dark,
          );

          final scrollable = find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first;

          Future<void> scrollAndTap(Key key) async {
            final f = find.byKey(key);
            await tester.scrollUntilVisible(f, 180.0, scrollable: scrollable);
            await tester.pump();
            expect(f, findsOneWidget);
            await tester.tap(f);
            await tester.pump(const Duration(milliseconds: 220));
          }

          await scrollAndTap(const ValueKey('studio_reset_position_btn'));
          expect(
            SettingsController.instance.settings.watermarkPosition,
            WatermarkPosition.bottomLeft,
          );

          await scrollAndTap(const ValueKey('studio_reset_font_scale_btn'));
          expect(SettingsController.instance.settings.fontScalePercent, 100.0);

          await scrollAndTap(const ValueKey('studio_reset_bg_opacity_btn'));
          expect(SettingsController.instance.settings.stampBgOpacity, 0.0);

          await scrollAndTap(const ValueKey('studio_reset_logo_size_btn'));
          expect(SettingsController.instance.settings.logoSizePercent, 100.0);

          await scrollAndTap(const ValueKey('studio_reset_logo_btn'));
          expect(SettingsController.instance.settings.customLogoBase64, '');

          await scrollAndTap(const ValueKey('studio_reset_accent_btn'));
          expect(
            SettingsController.instance.settings.accentBarColorValue,
            0xFFFFFFFF,
          );

          await scrollAndTap(const ValueKey('studio_reset_shadow_btn'));
          expect(
            SettingsController.instance.settings.shadowStyle,
            WatermarkShadowStyle.soft,
          );
          await tester.pump(const Duration(seconds: 2));
          SettingsController.instance.debugResetForTest();
          LocationService.instance.debugResetEnvironmentForTest();
        }
      },
    );

    testWidgets(
      'Studio header global reset resets all stamp fields with confirmation while keeping theme, and auto-saves on close',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.updateSettings(
            themeMode: FulookThemeMode.dark,
            watermarkStyle: 4,
            showHash: false,
            customLogoBase64: _sampleLogoB64,
            projectName: 'PRJ-1',
            showProject: true,
          );
        });

        bool? poppedResult;
        await _pumpNoOverflow(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('open_studio_for_test'),
                  onPressed: () async {
                    poppedResult = await Navigator.of(context).push<bool>(
                      MaterialPageRoute<bool>(
                        builder: (_) => const StampStudioScreen(),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
          themeMode: FulookThemeMode.dark,
        );

        await tester.tap(find.byKey(const ValueKey('open_studio_for_test')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        await tester.tap(find.byKey(const ValueKey('studio_reset_all_btn')));
        await tester.pump(const Duration(milliseconds: 220));

        final confirmBtn = find.byKey(
          const ValueKey('studio_confirm_reset_all_btn'),
        );
        expect(confirmBtn, findsOneWidget);
        await tester.tap(confirmBtn);
        await tester.pump(const Duration(milliseconds: 250));

        final s = SettingsController.instance.settings;
        expect(StampStudioScreen.hasCustomStampSettings(s), isFalse);
        expect(s.showHash, isTrue);
        expect(s.themeMode, FulookThemeMode.dark);

        // Close button pops with true and flushes auto-saved settings cleanly
        expect(
          find.byKey(const ValueKey('studio_apply_done_btn')),
          findsNothing,
        );
        final closeBtn = find.byIcon(Icons.close_rounded);
        expect(closeBtn, findsOneWidget);
        await tester.tap(closeBtn);
        await _pumpAndFlushAsync(
          tester,
          duration: const Duration(milliseconds: 350),
        );
        expect(poppedResult, isTrue);
        expect(find.byType(StampStudioScreen), findsNothing);
      },
    );
  });

  group('SettingsScreen reset controls', () {
    testWidgets(
      'per-section resets (with camera confirmation) work cleanly without overflow across 320x568 and 858x396',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
            await SettingsController.instance.updateSettings(
              themeMode: FulookThemeMode.dark,
              customLogoBase64: _sampleLogoB64,
              showHash: false,
              gridType: GridOverlayType.crosshair,
              videoQuality: VideoQualityPreset.hd720,
              burstMode: true,
              saveOriginal: true,
              shutterSound: true,
            );
          });

          await _pumpNoOverflow(
            tester,
            SettingsScreen(key: UniqueKey()),
            themeMode: FulookThemeMode.dark,
          );

          // Deduplicated / removed per-row reset buttons are absent
          expect(
            find.byKey(const ValueKey('settings_reset_filter_btn')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('settings_reset_counter_btn')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('settings_reset_coord_format_btn')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('settings_reset_video_quality_btn')),
            findsNothing,
          );

          // 1. Reset TEM GPS sub-screen
          await tester.tap(find.byKey(const ValueKey('settings_cat_stamp')));
          await tester.pumpAndSettle();
          final wmResetBtn = find.byKey(
            const ValueKey('settings_reset_watermark_btn'),
          );
          expect(wmResetBtn, findsOneWidget);
          await tester.tap(wmResetBtn);
          await tester.pump(const Duration(milliseconds: 220));
          await tester.tap(
            find.byKey(const ValueKey('settings_confirm_reset_watermark_btn')),
          );
          await tester.pump(const Duration(milliseconds: 220));
          expect(SettingsController.instance.settings.customLogoBase64, '');
          expect(SettingsController.instance.settings.showHash, isTrue);
          await tester.tap(find.byTooltip('Quay lại').last);
          await tester.pumpAndSettle();

          // 2. Reset GIAO DIỆN sub-screen
          await tester.tap(find.byKey(const ValueKey('settings_cat_appearance')));
          await tester.pumpAndSettle();
          final themeResetBtn = find.byKey(
            const ValueKey('settings_reset_theme_btn'),
          );
          expect(themeResetBtn, findsOneWidget);
          await tester.tap(themeResetBtn);
          await tester.pump(const Duration(milliseconds: 220));
          expect(
            SettingsController.instance.settings.themeMode,
            FulookThemeMode.soft,
          );
          await tester.tap(find.byTooltip('Quay lại').last);
          await tester.pumpAndSettle();

          // 3. Reset MÁY ẢNH sub-screen (with confirmation dialog)
          await tester.tap(find.byKey(const ValueKey('settings_cat_camera')));
          await tester.pumpAndSettle();
          final camResetBtn = find.byKey(
            const ValueKey('settings_reset_camera_btn'),
          );
          expect(camResetBtn, findsOneWidget);
          await tester.tap(camResetBtn);
          await tester.pump(const Duration(milliseconds: 220));
          final camConfirmBtn = find.byKey(
            const ValueKey('settings_confirm_reset_camera_btn'),
          );
          expect(camConfirmBtn, findsOneWidget);
          await tester.tap(camConfirmBtn);
          await tester.pump(const Duration(milliseconds: 220));
          await tester.tap(find.byTooltip('Quay lại').last);
          await tester.pumpAndSettle();

          final s = SettingsController.instance.settings;
          expect(s.gridType, GridOverlayType.none);
          expect(s.videoQuality, VideoQualityPreset.fhd1080);
          expect(s.burstMode, isFalse);
          expect(s.saveOriginal, isFalse);
          expect(s.shutterSound, isFalse);

          await tester.pump(const Duration(seconds: 2));
          SettingsController.instance.debugResetForTest();
          LocationService.instance.debugResetEnvironmentForTest();
        }
      },
    );

    testWidgets(
      'Settings global reset button restores all defaults after confirmation',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.updateSettings(
            themeMode: FulookThemeMode.white,
            customLogoBase64: _sampleLogoB64,
            shutterSound: true,
            showHash: false,
            watermarkStyle: 2,
          );
        });

        await _pumpNoOverflow(
          tester,
          const SettingsScreen(),
          themeMode: FulookThemeMode.white,
        );

        final scrollable = _verticalScrollableLast();
        final resetAllBtn = find.byKey(
          const ValueKey('settings_reset_all_btn'),
        );
        await tester.scrollUntilVisible(
          resetAllBtn,
          200.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(resetAllBtn);
        await tester.pump(const Duration(milliseconds: 220));

        final confirmBtn = find.byKey(
          const ValueKey('settings_confirm_reset_all_btn'),
        );
        expect(confirmBtn, findsOneWidget);
        await tester.tap(confirmBtn);
        await tester.pump(const Duration(milliseconds: 250));

        expect(SettingsController.instance.settings, const SettingsModel());
      },
    );

    testWidgets(
      'StampStudioScreen switches tabs, saves/applies/deletes custom presets, and toggles includeProjectInFilename',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.updateSettings(
            watermarkStyle: 2,
            showProject: true,
            projectName: 'CT-01',
          );
        });
        await _pumpNoOverflow(tester, const StampStudioScreen(initialTab: 0));

        // Save current stamp settings as a custom preset on Tab 0 (Kiểu dáng)
        final savePresetBtn = find.byKey(
          const ValueKey('studio_save_custom_preset_btn'),
        );
        final styleScrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          savePresetBtn,
          180.0,
          scrollable: styleScrollable,
        );
        await tester.pump();
        await tester.tap(savePresetBtn);
        await tester.pump(const Duration(milliseconds: 220));

        await tester.enterText(
          find.byKey(const ValueKey('studio_custom_preset_name_field')),
          'Mẫu test',
        );
        await tester.tap(
          find.byKey(const ValueKey('studio_custom_preset_confirm_btn')),
        );
        await _pumpAndFlushAsync(tester);

        expect(SettingsController.instance.customPresets.length, 1);
        final presetId = SettingsController.instance.customPresets.first.id;
        expect(
          find.byKey(ValueKey('studio_custom_preset_$presetId')),
          findsOneWidget,
        );

        // Change style away, then tap custom preset chip to restore it
        await tester.runAsync(
          () => SettingsController.instance.updateSettings(watermarkStyle: 0),
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.tap(find.byKey(ValueKey('studio_custom_preset_$presetId')));
        await _pumpAndFlushAsync(tester);
        expect(SettingsController.instance.settings.watermarkStyle, 2);

        // Delete custom preset via delete button
        await tester.tap(
          find.byKey(ValueKey('studio_delete_custom_preset_$presetId')),
        );
        await _pumpAndFlushAsync(tester);
        expect(SettingsController.instance.customPresets, isEmpty);

        // Switch to Tab 1 (Dữ liệu) and toggle includeProjectInFilename
        await tester.tap(find.text('Dữ liệu'));
        await tester.pump(const Duration(milliseconds: 250));
        final dataScrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;
        final filenameSwitch = find.byKey(
          const ValueKey('studio_include_project_filename_switch'),
        );
        await tester.scrollUntilVisible(
          filenameSwitch,
          180.0,
          scrollable: dataScrollable,
        );
        await tester.pump();
        await tester.tap(filenameSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          SettingsController.instance.settings.includeProjectInFilename,
          isTrue,
        );

        // Switch to Tab 2 (Giao diện) cleanly
        await tester.tap(find.text('Giao diện'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('0% (Không nền)'), findsOneWidget);
      },
    );
  });
}
