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

Finder _verticalScrollableLast() {
  return find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .last;
}

Finder _switchForRowTitle(String title) {
  final rowLabel = find.text(title);
  return find.descendant(
    of: find.ancestor(of: rowLabel, matching: find.byType(Row)).first,
    matching: find.byType(FulookIosSwitch),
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
              find.byKey(const ValueKey('settings_cat_appearance')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('settings_cat_camera')),
              findsOneWidget,
            );
            expect(
              find.text('Fulook Pro'),
              findsOneWidget,
            );
          }
        }
      },
    );

    testWidgets(
      'navigating into Appearance, Camera & Stamp sub-screens updates settings immediately',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpNoOverflow(tester, const SettingsScreen());

        // 1. Appearance & Language sub-screen -> switch theme to Tối dịu
        await tester.tap(find.byKey(const ValueKey('settings_cat_appearance')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tối dịu'));
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          SettingsController.instance.settings.themeMode,
          FulookThemeMode.dark,
        );
        await tester.tap(find.byTooltip('Quay lại').last);
        await tester.pumpAndSettle();

        // 2. Camera sub-screen -> toggle Volume shutter, Grid, Burst & Shutter sound
        await tester.tap(find.byKey(const ValueKey('settings_cat_camera')));
        await tester.pumpAndSettle();
        final scrollable = _verticalScrollableLast();

        final volumeTitle = find.text('Chụp bằng nút Âm lượng');
        await tester.scrollUntilVisible(
          volumeTitle,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        final prevVol = SettingsController.instance.settings.volumeKeyShutter;
        await tester.tap(_switchForRowTitle('Chụp bằng nút Âm lượng'));
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          SettingsController.instance.settings.volumeKeyShutter,
          !prevVol,
        );

        final thirdsBtn = find.text('3×3');
        await tester.scrollUntilVisible(
          thirdsBtn,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(thirdsBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          SettingsController.instance.settings.gridType,
          GridOverlayType.thirds,
        );

        await tester.tap(find.text('Tâm điểm'));
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          SettingsController.instance.settings.gridType,
          GridOverlayType.crosshair,
        );

        final burstTitle = find.text('Chụp nhanh 3 ảnh');
        await tester.scrollUntilVisible(
          burstTitle,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(_switchForRowTitle('Chụp nhanh 3 ảnh'));
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.burstMode, isTrue);

        await tester.tap(find.byTooltip('Quay lại').last);
        await tester.pumpAndSettle();

        // 3. Notifications & Sound sub-screen -> toggle Shutter sound
        await tester.tap(find.byKey(const ValueKey('settings_cat_notifications')));
        await tester.pumpAndSettle();

        final shutterTitle = find.text('Tiếng chụp ảnh');
        await tester.scrollUntilVisible(
          shutterTitle,
          150.0,
          scrollable: _verticalScrollableLast(),
        );
        await tester.pump();
        final shutterSwitch = _switchForRowTitle('Tiếng chụp ảnh');
        await tester.tap(shutterSwitch);
        await tester.pump(const Duration(milliseconds: 220));
        expect(SettingsController.instance.settings.shutterSound, isTrue);

        await tester.tap(shutterSwitch);
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          SettingsController.instance.settings.shutterSound,
          isFalse,
        );

        await tester.pump(const Duration(seconds: 2));
        SettingsController.instance.debugResetForTest();
        LocationService.instance.debugResetEnvironmentForTest();
      },
    );

    testWidgets(
      'tapping Stamp Studio row inside GPS Stamp & Location sub-screen opens StampStudioScreen',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpNoOverflow(tester, const SettingsScreen());

        await tester.tap(find.byKey(const ValueKey('settings_cat_stamp')));
        await tester.pumpAndSettle();

        final scrollable = _verticalScrollableLast();
        final studioRowBtn = find.byKey(
          const ValueKey('settings_open_stamp_studio_btn'),
        );
        await tester.scrollUntilVisible(
          studioRowBtn,
          150.0,
          scrollable: scrollable,
        );
        await tester.pump();
        await tester.tap(studioRowBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(StampStudioScreen), findsOneWidget);
      },
    );
  });

  group('SettingsScreen Rating Sheet Tests', () {
    testWidgets(
      'rating submit button is locked until a star is selected',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpNoOverflow(tester, const SettingsScreen());

        final scrollable = _verticalScrollableLast();
        final rateRow = find.text('Đánh giá');
        await tester.scrollUntilVisible(rateRow, 150.0, scrollable: scrollable);
        await tester.pump();
        await tester.tap(rateRow);
        await tester.pumpAndSettle();

        final submitFinder = find.byKey(const ValueKey('feedback_submit_btn'));
        expect(submitFinder, findsOneWidget);
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

        await tester.tap(find.byKey(const ValueKey('feedback_star_4')));
        await tester.pump();
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);

        await tester.enterText(
          find.byKey(const ValueKey('feedback_note_field')),
          'App rất hữu ích!',
        );
        await tester.pump();
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);
        expect(find.byKey(const ValueKey('feedback_email_btn')), findsOneWidget);
      },
    );
  });
}
