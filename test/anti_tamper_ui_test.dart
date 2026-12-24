import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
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

Position _hanoiPosition() {
  return Position(
    latitude: 21.0361,
    longitude: 105.7908,
    timestamp: DateTime(2026, 12, 8, 10, 0, 0),
    accuracy: 5.0,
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

  final integrityCalls = <String>[];

  setUp(() async {
    integrityCalls.clear();
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();

    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/env_ctrl',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/volume_shutter_ctrl',
      'com.fulook.fulook/audio',
      'com.fulook.fulook/camera_lens',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.fulook.fulook/integrity'),
      (call) async {
        integrityCalls.add(call.method);
        if (call.method == 'openDateSettings' ||
            call.method == 'openLocationSettings' ||
            call.method == 'openDeveloperSettings') {
          return true;
        }
        return null;
      },
    );

    LocationService.instance.debugResetEnvironmentForTest();
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
    await SettingsController.instance.setLanguage(AppLanguage.vi);
    AppStrings.updateFromLanguage(AppLanguage.vi);
  });

  tearDown(() {
    AppStrings.updateFromLanguage(AppLanguage.system);
    LocationService.instance.debugResetEnvironmentForTest();
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/env_ctrl',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/volume_shutter_ctrl',
      'com.fulook.fulook/audio',
      'com.fulook.fulook/camera_lens',
      'com.fulook.fulook/integrity',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('Anti-tamper automatic GPS address enforcement', () {
    testWidgets('StampStudioScreen Tab 2 has no manual address input and displays read-only GPS notice', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const StampStudioScreen(initialTab: 1),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Tự nhập địa chỉ'), findsNothing);
      expect(find.text('Lưu số nhà cho vị trí này'), findsNothing);
      expect(
        find.byKey(const ValueKey('studio_auto_gps_address_notice')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Địa chỉ lấy tự động 100% từ GPS'),
        findsOneWidget,
      );
    });

    testWidgets('FulookWatermarkWidget renders resolved address prop cleanly', (tester) async {
      _setViewport(tester, const Size(396, 858));
      const defaultSettings = SettingsModel(showAddress: true);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: Scaffold(
            body: Center(
              child: FulookWatermarkWidget(
                settings: defaultSettings,
                position: _hanoiPosition(),
                timestamp: DateTime(2026, 12, 8, 10, 0, 0),
                address: defaultSettings.effectiveAddress('Cầu Giấy, Hà Nội'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Cầu Giấy, Hà Nội'), findsOneWidget);
    });
  });

  group('CameraScreen anti-tamper security gate', () {
    testWidgets('shows non-dismissible blocking gate on manual time & fake GPS, triggers Settings redirects, blocks capture, and unlocks when compliant', (tester) async {
      _setViewport(tester, const Size(396, 858));
      LocationService.instance.debugSecurityCheckOverride =
          DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isAutoTimeZoneEnabled: false,
        isLocationEnabled: false,
        isMockLocationDetected: true,
        isTimeDriftDetected: true,
        gpsTimeDriftSeconds: 320,
        checkedAt: DateTime(2026, 12, 8, 10, 0, 0),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const CameraScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Non-dismissible hard-block security dialog must appear immediately on Fake GPS.
      expect(find.byKey(const ValueKey('security_gate_dialog')), findsOneWidget);
      expect(find.text('Cảnh báo gian lận thời gian / GPS'), findsOneWidget);
      expect(
        find.textContaining('Tắt ứng dụng giả lập GPS / Fake GPS'),
        findsOneWidget,
      );
      expect(find.textContaining('bật Thời gian tự động'), findsOneWidget);
      expect(find.textContaining('Phát hiện giả lập GPS'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('security_continue_unverified_btn')),
        findsNothing,
      );

      // Redirect buttons present and wired to native integrity channel.
      final dateBtn = find.byKey(const ValueKey('security_open_date_settings_btn'));
      final locBtn = find.byKey(const ValueKey('security_open_location_settings_btn'));
      final devBtn = find.byKey(const ValueKey('security_open_developer_settings_btn'));
      final recheckBtn = find.byKey(const ValueKey('security_recheck_btn'));

      expect(dateBtn, findsOneWidget);
      expect(locBtn, findsOneWidget);
      expect(devBtn, findsOneWidget);
      expect(recheckBtn, findsOneWidget);

      await tester.tap(dateBtn);
      await tester.pump();
      await tester.tap(locBtn);
      await tester.pump();
      await tester.tap(devBtn);
      await tester.pump();

      expect(
        integrityCalls,
        containsAll([
          'openDateSettings',
          'openLocationSettings',
          'openDeveloperSettings',
        ]),
      );

      // Tapping outside dialog must NOT dismiss it.
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      expect(find.byKey(const ValueKey('security_gate_dialog')), findsOneWidget);

      // While non-compliant, re-check keeps the gate locked and Demo capture toast cannot happen.
      await tester.tap(recheckBtn);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('security_gate_dialog')), findsOneWidget);
      expect(find.text('Đã chụp (Demo)'), findsNothing);

      // Fix settings -> compliant -> tap re-check -> gate unlocks cleanly.
      LocationService.instance.debugSecurityCheckOverride =
          DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: true,
        isAutoTimeZoneEnabled: true,
        isLocationEnabled: true,
        isMockLocationDetected: false,
        isTimeDriftDetected: false,
        gpsTimeDriftSeconds: 0,
        checkedAt: DateTime(2026, 12, 8, 10, 1, 0),
      );

      await tester.tap(recheckBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('security_gate_dialog')), findsNothing);
    });

    testWidgets(
        'does not lock out manual clock/timezone or Location off, and allows unverified bypass on non-mock drift advisory',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      CameraScreenDebugBridge? bridge;

      // Normal user with manual time/timezone and GPS off is not blocked.
      LocationService.instance.debugSecurityCheckOverride =
          DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isAutoTimeZoneEnabled: false,
        isLocationEnabled: false,
        isMockLocationDetected: false,
        isTimeDriftDetected: false,
        checkedAt: DateTime(2026, 12, 8, 10, 0, 0),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: CameraScreen(
            debugBridgeCallback: (b) => bridge = b,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('security_gate_dialog')), findsNothing);

      bridge!.enableDemoMode();
      await tester.pump();

      final shutter = find.byWidgetPredicate(
        (w) =>
            w is GestureDetector &&
            w.onTap != null &&
            w.onLongPressStart != null,
      );
      await tester.tap(shutter);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('security_gate_dialog')), findsNothing);
      expect(find.text('Đã chụp (Demo)'), findsOneWidget);

      // Non-mock confirmed time drift shows dismissible advisory on capture
      // with "Tiếp tục chụp (không xác thực GPS/giờ)" bypass.
      LocationService.instance.debugSecurityCheckOverride =
          DeviceSecurityCheckResult(
        isSupportedPlatform: true,
        isAutoTimeEnabled: false,
        isAutoTimeZoneEnabled: true,
        isLocationEnabled: true,
        isMockLocationDetected: false,
        isTimeDriftDetected: true,
        gpsTimeDriftSeconds: 1200,
        checkedAt: DateTime(2026, 12, 8, 10, 0, 0),
      );

      await tester.tap(shutter);
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('security_gate_dialog')), findsOneWidget);
      expect(find.text('Lưu ý xác thực thời gian / GPS'), findsOneWidget);
      final continueBtn =
          find.byKey(const ValueKey('security_continue_unverified_btn'));
      expect(continueBtn, findsOneWidget);
      expect(
        find.text('Tiếp tục chụp (không xác thực GPS/giờ)'),
        findsOneWidget,
      );

      await tester.tap(continueBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('security_gate_dialog')), findsNothing);
      expect(find.text('Đã chụp (Demo)'), findsOneWidget);
    });
  });
}
