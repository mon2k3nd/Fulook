import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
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

  group('SettingsScreen Live Preview Tests', () {
    testWidgets(
      'renders sticky live preview dock cleanly across viewports & themes without overflow and supports collapse/expand in portrait',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [
            Size(320, 568),
            Size(396, 858),
            Size(858, 396),
          ]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
            });
            await _pumpNoOverflow(
              tester,
              SettingsScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            expect(
              find.byKey(const ValueKey('settings_live_preview_dock')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('settings_preview_canvas')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('settings_preview_status_strip')),
              findsOneWidget,
            );
            expect(find.byType(FulookWatermarkWidget), findsOneWidget);

            if (vp.width < 560) {
              final toggleBtn = find.byKey(
                const ValueKey('settings_preview_toggle_btn'),
              );
              expect(toggleBtn, findsOneWidget);
              await tester.tap(toggleBtn);
              await tester.pump(const Duration(milliseconds: 200));
              expect(
                find.byKey(const ValueKey('settings_preview_canvas')),
                findsNothing,
              );
              await tester.tap(toggleBtn);
              await tester.pump(const Duration(milliseconds: 200));
              expect(
                find.byKey(const ValueKey('settings_preview_canvas')),
                findsOneWidget,
              );
            }
          }
        }
      },
    );

    testWidgets(
      'toggling watermark, theme, grid, color filter, compass, level, counter, coordinate format & non-visual switches updates live preview immediately',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpNoOverflow(tester, const SettingsScreen());

        final scrollable = find.byType(Scrollable).first;

        // 1. Toggle Hiển thị tem GPS off -> on
        final wmRow = find.text('Hiển thị tem GPS');
        await tester.scrollUntilVisible(wmRow, 150.0, scrollable: scrollable);
        await tester.pump();
        final wmSwitch = find.descendant(
          of: find.ancestor(of: wmRow, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(wmSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('settings_preview_wm_off_badge')),
          findsOneWidget,
        );
        expect(find.text('Tem GPS: Đã tắt'), findsOneWidget);

        await tester.tap(wmSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(FulookWatermarkWidget), findsOneWidget);

        // 2. Switch theme to Tối dịu -> updates status strip & change badge
        final darkThemeBtn = find.text('Tối dịu');
        await tester.scrollUntilVisible(
          darkThemeBtn,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(darkThemeBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Giao diện: Tối dịu'), findsWidgets);

        // 3. Grid overlay (3×3 -> Tâm điểm)
        final thirdsBtn = find.text('3×3');
        await tester.scrollUntilVisible(
          thirdsBtn,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(thirdsBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('settings_preview_grid_thirds')),
          findsOneWidget,
        );
        expect(find.text('Lưới: 3×3'), findsOneWidget);

        await tester.tap(find.text('Tâm điểm'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('settings_preview_grid_crosshair')),
          findsOneWidget,
        );

        // 4. Compass HUD
        final compassRow = find.text('La bàn nổi trên màn hình');
        await tester.scrollUntilVisible(
          compassRow,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        final compassSwitch = find.descendant(
          of: find.ancestor(of: compassRow, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(compassSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('settings_preview_compass_hud')),
          findsOneWidget,
        );

        // 5. Color Filter (Phim dịu)
        final warmFilterBtn = find.text('Phim dịu');
        await tester.scrollUntilVisible(
          warmFilterBtn,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(warmFilterBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('settings_preview_filter_warm')),
          findsOneWidget,
        );
        expect(find.text('Lọc: Phim dịu'), findsOneWidget);

        // 6. Counter (#001) & Level
        final counterRow = find.text('Đếm số thứ tự (#001)');
        await tester.scrollUntilVisible(
          counterRow,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        final counterSwitch = find.descendant(
          of: find.ancestor(of: counterRow, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(counterSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Số #001'), findsOneWidget);

        final levelRow = find.text('Thước cân bằng');
        await tester.scrollUntilVisible(
          levelRow,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        final levelSwitch = find.descendant(
          of: find.ancestor(of: levelRow, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(levelSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('settings_preview_level_hud')),
          findsOneWidget,
        );

        // 7. Shutter sound (non-visual setting gives change badge + status strip feedback)
        final shutterRow = find.text('Âm thanh màn trập');
        await tester.scrollUntilVisible(
          shutterRow,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        final shutterSwitch = find.descendant(
          of: find.ancestor(of: shutterRow, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(shutterSwitch);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Im lặng'), findsOneWidget);
        expect(find.text('Âm thanh màn trập: Tắt'), findsOneWidget);

        // 8. Coordinate format cycle -> DMS
        final coordRow = find.text('Định dạng tọa độ');
        await tester.scrollUntilVisible(
          coordRow,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(coordRow);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Tọa độ: DMS'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping Chỉnh tem shortcut in live preview opens StampStudioScreen',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpNoOverflow(tester, const SettingsScreen());

        await tester.tap(
          find.byKey(const ValueKey('settings_preview_open_studio_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Studio Chỉnh sửa Ghim'), findsOneWidget);
      },
    );
  });
}
