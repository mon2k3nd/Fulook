import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/scan_review_screen.dart';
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

Finder _findShutterButton() {
  return find.byWidgetPredicate(
    (w) =>
        w is GestureDetector &&
        w.onTap != null &&
        w.onLongPressStart != null,
  );
}

Future<void> _resetToVietnameseDefaults() async {
  await SettingsController.instance.resetToDefaults();
  await SettingsController.instance.setLanguage(AppLanguage.vi);
}

Future<void> _pumpCamera(
  WidgetTester tester, {
  FulookThemeMode themeMode = FulookThemeMode.soft,
  void Function(CameraScreenDebugBridge bridge)? onBridge,
}) async {
  final errors = <FlutterErrorDetails>[];
  final prevHandler = FlutterError.onError;
  FlutterError.onError = errors.add;
  try {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildFulookTheme(themeMode),
        navigatorObservers: [fulookRouteObserver],
        home: CameraScreen(
          key: UniqueKey(),
          debugBridgeCallback: onBridge,
        ),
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
    SettingsController.instance.debugResetForTest();
    AppStrings.updateFromLanguage(AppLanguage.vi);
    SharedPreferences.setMockInitialValues({'fulook_app_language_v1': 'vi'});
    await SharedPreferences.getInstance();
    await SettingsController.instance.load();
    await SettingsController.instance.update(
      SettingsController.instance.settings.copyWith(language: AppLanguage.vi),
      immediate: true,
    );
    AppStrings.updateFromLanguage(AppLanguage.vi);
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/volume_shutter_ctrl',
      'com.fulook.fulook/audio',
      'com.fulook.fulook/camera_lens',
      'com.fulook.fulook/daily_reminder',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    LocationService.instance.debugSecurityCheckOverride =
        DeviceSecurityCheckResult(
      isSupportedPlatform: true,
      isAutoTimeEnabled: true,
      isAutoTimeZoneEnabled: true,
      isLocationEnabled: true,
      isMockLocationDetected: false,
      isTimeDriftDetected: false,
      gpsTimeDriftSeconds: 0,
      checkedAt: DateTime(2026, 12, 8, 11, 0, 0),
    );
    LocationService.instance.debugSetCompassHeading(45.0);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await _resetToVietnameseDefaults();
  });

  tearDown(() {
    AppStrings.updateFromLanguage(AppLanguage.system);
    LocationService.instance.debugSecurityCheckOverride = null;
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
      'com.fulook.fulook/volume_shutter_ctrl',
      'com.fulook.fulook/audio',
      'com.fulook.fulook/camera_lens',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('Camera UX polish & bug fixes', () {
    testWidgets(
      'Watermark and Compass HUD NEVER move when filter bar, zoom dial, or AE/AF lock open',
      (tester) async {
        for (final pos in const [
          WatermarkPosition.bottomLeft,
          WatermarkPosition.topRight,
        ]) {
          for (final ratio in const [
            CameraAspectRatio.ratio4_3,
            CameraAspectRatio.ratioFull,
          ]) {
            _setViewport(tester, const Size(396, 858));
            await tester.runAsync(() async {
              await _resetToVietnameseDefaults();
              await SettingsController.instance.updateSettings(
                showCompassHud: true,
                watermarkPosition: pos,
                aspectRatio: ratio,
              );
            });

            late CameraScreenDebugBridge bridge;
            await _pumpCamera(tester, onBridge: (b) => bridge = b);
            bridge.enableDemoMode();
            await tester.pump(const Duration(milliseconds: 100));

            final wmFinder = find.byType(FulookWatermarkWidget);
            final compassFinder =
                find.byKey(const ValueKey('compass_hud_compact'));
            expect(wmFinder, findsOneWidget);
            expect(compassFinder, findsOneWidget);

            final wmBase = tester.getRect(wmFinder);
            final compassBase = tester.getRect(compassFinder);

            // 1. Open Filter Bar -> neither watermark nor compass moves
            await tester.tap(find.byKey(const ValueKey('top_filter_btn')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 260));
            expect(find.byKey(const ValueKey('filter_picker_bar')),
                findsOneWidget);
            expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
            expect(
                tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
            expect(
                tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));

            // Close filter bar
            await tester.tap(find.byKey(const ValueKey('top_filter_btn')));
            await tester.pump(const Duration(milliseconds: 240));

            // 2. Open Flash quick-picker bar -> neither watermark nor compass moves
            await tester.tap(find.byTooltip('Đèn Flash'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 260));
            expect(find.byKey(const ValueKey('flash_picker_bar')),
                findsOneWidget);
            expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
            expect(
                tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
            expect(
                tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));

            // Close flash bar
            await tester.tap(find.byTooltip('Đèn Flash'));
            await tester.pump(const Duration(milliseconds: 240));

            // 3. Long-press viewfinder for focus/EV -> watermark & compass fixed
            await tester.longPressAt(const Offset(198, 420));
            await tester.pump(const Duration(milliseconds: 240));
            expect(bridge.getHasCustomTapFocusPoint(), isTrue);
            expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
            expect(
                tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
            expect(
                tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));
          }
        }
      },
    );

    testWidgets(
      'Filter strip drops directly below top bar with balanced ~15px spacing and zero dark background',
      (tester) async {
        for (final themeMode in const [
          FulookThemeMode.soft,
          FulookThemeMode.dark,
        ]) {
          for (final vp in const [Size(320, 568), Size(396, 858)]) {
            _setViewport(tester, vp);
            await tester
                .runAsync(() => _resetToVietnameseDefaults());
            await _pumpCamera(tester, themeMode: themeMode);

            final filterBtn = find.byKey(const ValueKey('top_filter_btn'));
            await tester.tap(filterBtn);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 260));
            expect(tester.takeException(), isNull);

            final filterBar = find.byKey(const ValueKey('filter_picker_bar'));
            expect(filterBar, findsOneWidget);

            final btnRect = tester.getRect(filterBtn);
            final barRect = tester.getRect(filterBar);
            expect(barRect.top, greaterThanOrEqualTo(btnRect.bottom - 1.0));

            // Verify comfortable ~14-18px spacing between adjacent swatches
            final s0 = tester
                .getRect(find.byKey(const ValueKey('filter_swatch_none')));
            final s1 = tester
                .getRect(find.byKey(const ValueKey('filter_swatch_vivid')));
            final gap = s1.left - s0.right;
            expect(gap, greaterThanOrEqualTo(13.0));
            expect(gap, lessThanOrEqualTo(19.0));

            // Verify no dark container box behind the filter strip
            final darkFilterBox = find.descendant(
              of: filterBar,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Container &&
                    w.decoration is BoxDecoration &&
                    ((w.decoration! as BoxDecoration).color ==
                            const Color(0xCC0F172A) ||
                        (w.decoration! as BoxDecoration).color ==
                            const Color(0xD90B1120)),
              ),
            );
            expect(darkFilterBox, findsNothing);
          }
        }
      },
    );

    testWidgets(
      'Pinch zoom & AE/AF lock on viewfinder render with zero dark #0F172A pill boxes on HUDs',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => _resetToVietnameseDefaults());

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        for (int i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        // Two-finger pinch zoom gesture on viewfinder
        final g1 = await tester.startGesture(const Offset(160, 420));
        final g2 = await tester.startGesture(const Offset(236, 420));
        await g1.moveBy(const Offset(-40, 0));
        await g2.moveBy(const Offset(40, 0));
        await tester.pump(const Duration(milliseconds: 120));
        await g1.up();
        await g2.up();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);

        // Trigger focus/EV overlay -> zero dark #0F172A pills
        await tester.longPressAt(const Offset(198, 420));
        await tester.pump(const Duration(milliseconds: 200));
        expect(bridge.getHasCustomTapFocusPoint(), isTrue);
        final darkHudPills = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).color == const Color(0xCC0F172A),
        );
        expect(darkHudPills, findsNothing);
      },
    );

    testWidgets(
      'Session unseen badge starts hidden, increments on saves, caps at 99+, and resets immediately on Gallery tap',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => _resetToVietnameseDefaults());

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);

        expect(bridge.getSessionUnseenCount(), 0);
        final unseenBadge = find.byKey(const ValueKey('gallery_unseen_badge'));
        expect(unseenBadge, findsNothing);
        // Portrait compact zoom dial renders alongside the bottom deck
        expect(find.byKey(const ValueKey('compact_zoom')), findsOneWidget);

        // Simulate 2 saved captures in this session
        bridge.simulateSavedCapture();
        await tester.pump(const Duration(milliseconds: 80));
        // Flying thumbnail animation is active mid-flight
        expect(bridge.getFlyingThumbCount(), greaterThanOrEqualTo(1));
        await tester.pump(const Duration(milliseconds: 450));
        expect(bridge.getSessionUnseenCount(), 1);
        expect(unseenBadge, findsOneWidget);
        expect(
          find.descendant(of: unseenBadge, matching: find.text('1')),
          findsOneWidget,
        );

        bridge.simulateSavedCapture(isVideo: true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(bridge.getSessionUnseenCount(), 2);
        expect(
          find.descendant(of: unseenBadge, matching: find.text('2')),
          findsOneWidget,
        );

        // > 99 caps display at 99+
        bridge.setSessionUnseenForTest(105);
        await tester.pump();
        expect(
          find.descendant(of: unseenBadge, matching: find.text('99+')),
          findsOneWidget,
        );

        // Tapping gallery button resets unseen counter immediately to 0
        await tester.tap(find.byIcon(Icons.photo_library_outlined));
        await tester.pump(const Duration(milliseconds: 80));
        expect(bridge.getSessionUnseenCount(), 0);
      },
    );

    testWidgets(
      'Flash quick-picker bar selects each mode directly, Photo uses high-res presets, and tap-to-focus auto-unlocks after settle',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await _resetToVietnameseDefaults();
          await SettingsController.instance.updateSettings(
            videoQuality: VideoQualityPreset.hd720,
          );
        });

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        for (int i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        // Photo mode always uses high-res presets (never degraded by hd720)
        final fallbacks = bridge.getPhotoResolutionFallbacks();
        expect(fallbacks.first, ResolutionPreset.max);
        expect(fallbacks, contains(ResolutionPreset.veryHigh));
        expect(fallbacks, isNot(contains(ResolutionPreset.medium)));

        // Flash quick-picker bar opens on tap and each chip selects its mode directly
        final flashBtn = find.byTooltip('Đèn Flash');
        final flashBar = find.byKey(const ValueKey('flash_picker_bar'));
        expect(bridge.getFlashMode(), FlashMode.off);
        expect(flashBar, findsNothing);

        Future<void> selectFlashChip(String chipKey, FlashMode expected) async {
          await tester.tap(flashBtn);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
          expect(flashBar, findsOneWidget);
          expect(find.byKey(const ValueKey('flash_chip_off')), findsOneWidget);
          expect(find.byKey(const ValueKey('flash_chip_auto')), findsOneWidget);
          expect(find.byKey(const ValueKey('flash_chip_always')), findsOneWidget);
          expect(find.byKey(const ValueKey('flash_chip_torch')), findsOneWidget);

          await tester.tap(find.byKey(ValueKey(chipKey)));
          await tester.pump(const Duration(milliseconds: 220));
          expect(bridge.getFlashMode(), expected);
          expect(flashBar, findsNothing);
        }

        await selectFlashChip('flash_chip_always', FlashMode.always);
        await selectFlashChip('flash_chip_auto', FlashMode.auto);
        await selectFlashChip('flash_chip_torch', FlashMode.torch);
        await selectFlashChip('flash_chip_off', FlashMode.off);

        // Mode switch Photo <-> Video shows zero CircularProgressIndicator spinner
        await tester.tap(find.text('VIDEO'));
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await tester.tap(find.text('ẢNH'));
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.byType(CircularProgressIndicator), findsNothing);

        // Tap-to-focus sets custom focus point and auto-unlocks after fade settle
        await tester.tapAt(const Offset(198, 420));
        await tester.pump(const Duration(milliseconds: 120));
        expect(bridge.getIsAeAfLocked(), isFalse);
        expect(bridge.getHasCustomTapFocusPoint(), isTrue);

        await tester.pump(const Duration(milliseconds: 3200));
        expect(bridge.getHasCustomTapFocusPoint(), isFalse);
      },
    );

    testWidgets(
      'Shared Hero tags are mounted for Stamp Studio watermark and Gallery thumbnail',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => _resetToVietnameseDefaults());

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        bridge.simulateSavedCapture(path: '/tmp/sample_photo.jpg');
        await tester.pump(const Duration(milliseconds: 500));

        expect(
          find.byWidgetPredicate(
            (w) => w is Hero && w.tag == FulookHeroTags.cameraToStudioCard,
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Hero &&
                w.tag == FulookHeroTags.photoHeroTag('/tmp/sample_photo.jpg'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SCAN mode appears cleanly on 320px/396px/858px viewports, shows framing guide, and keeps watermark/compass fixed',
      (tester) async {
        for (final vp in const [
          Size(320, 568),
          Size(396, 858),
          Size(858, 396),
        ]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await _resetToVietnameseDefaults();
            await SettingsController.instance
                .updateSettings(showCompassHud: true);
          });

          await _pumpCamera(tester);

          final wmFinder = find.byType(FulookWatermarkWidget);
          final compassFinder =
              find.byKey(const ValueKey('compass_hud_compact'));
          final wmBase = tester.getRect(wmFinder);
          final compassBase = tester.getRect(compassFinder);

          expect(find.text('SCAN'), findsOneWidget);
          await tester.tap(find.text('SCAN'));
          await tester.pump(const Duration(milliseconds: 260));
          expect(tester.takeException(), isNull);

          expect(
              find.byKey(const ValueKey('scan_framing_guide')), findsOneWidget);
          expect(wmFinder, findsNothing);
          expect(
              tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));

          await tester.tap(find.text('ẢNH'));
          await tester.pump(const Duration(milliseconds: 260));
          expect(wmFinder, findsOneWidget);
          expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
          expect(
              tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
        }
      },
    );

    testWidgets(
      'mode switcher orders ANH, VIDEO, TRUOC-SAU & SCAN cleanly inside viewport on 320px and 396px',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(396, 858)]) {
          _setViewport(tester, vp);
          await tester
              .runAsync(() => _resetToVietnameseDefaults());
          await _pumpCamera(tester);

          final shutterRect = tester.getRect(_findShutterButton());
          final photoRect = tester.getRect(find.text('ẢNH'));
          final videoRect = tester.getRect(find.text('VIDEO'));
          final compareRect = tester.getRect(find.text('TRƯỚC-SAU'));
          final scanRect = tester.getRect(find.text('SCAN'));

          expect(photoRect.left, greaterThanOrEqualTo(0.0));
          expect(scanRect.right, lessThanOrEqualTo(vp.width));
          expect(photoRect.right, lessThan(videoRect.left));
          expect(videoRect.right, lessThan(compareRect.left));
          expect(compareRect.right, lessThan(scanRect.left));

          final trackCenterX = (photoRect.left + scanRect.right) / 2.0;
          expect(trackCenterX, closeTo(shutterRect.center.dx, 16.0));
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Rapid shutter presses are never dropped while capture/flying animations run',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => _resetToVietnameseDefaults());
        LocationService.instance.debugSecurityCheckOverride =
            DeviceSecurityCheckResult(
          isSupportedPlatform: true,
          isAutoTimeEnabled: true,
          isAutoTimeZoneEnabled: true,
          isLocationEnabled: true,
          isMockLocationDetected: false,
          isTimeDriftDetected: false,
          gpsTimeDriftSeconds: 0,
          checkedAt: DateTime.now(),
        );

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        for (int i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        final shutterBtn = _findShutterButton();
        expect(shutterBtn, findsOneWidget);
        expect(bridge.getFlyingThumbCount(), 0);

        // Tap shutter 4 times rapidly (50ms apart) while 420ms flights are running
        for (int i = 1; i <= 4; i++) {
          await tester.tap(shutterBtn);
          await tester.pump(const Duration(milliseconds: 50));
          expect(bridge.getFlyingThumbCount(), i);
        }
        expect(tester.takeException(), isNull);

        // Allow all 4 concurrent flights to finish cleanly
        await tester.pump(const Duration(milliseconds: 600));
        expect(bridge.getFlyingThumbCount(), 0);

        // Rapid saved-capture updates also accumulate without dropping counts
        for (int i = 1; i <= 3; i++) {
          bridge.simulateSavedCapture();
          await tester.pump(const Duration(milliseconds: 40));
          expect(bridge.getSessionUnseenCount(), i);
          expect(bridge.getFlyingThumbCount(), i);
        }
        await tester.pump(const Duration(milliseconds: 600));
        expect(bridge.getFlyingThumbCount(), 0);
        expect(bridge.getSessionUnseenCount(), 3);
      },
    );

    testWidgets(
      'SCAN shutter opens ScanReviewScreen, preserves multi-page batch pill, and clears on save or cancel',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => _resetToVietnameseDefaults());
        LocationService.instance.debugSecurityCheckOverride =
            DeviceSecurityCheckResult(
          isSupportedPlatform: true,
          isAutoTimeEnabled: true,
          isAutoTimeZoneEnabled: true,
          isLocationEnabled: true,
          isMockLocationDetected: false,
          isTimeDriftDetected: false,
          gpsTimeDriftSeconds: 0,
          checkedAt: DateTime.now(),
        );

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        for (int i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.text('SCAN'));
        await tester.pump(const Duration(milliseconds: 240));
        expect(
            find.byKey(const ValueKey('scan_framing_guide')), findsOneWidget);
        expect(bridge.getSessionUnseenCount(), 0);

        Future<void> captureAndWaitForReview() async {
          await tester.tap(_findShutterButton());
          for (int i = 0;
              i < 10 && find.byType(ScanReviewScreen).evaluate().isEmpty;
              i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 150)),
            );
            await tester.pump(const Duration(milliseconds: 150));
          }
          await tester.pump(const Duration(milliseconds: 300));
        }

        // Capture page 1 -> opens ScanReviewScreen
        await captureAndWaitForReview();
        expect(find.byType(ScanReviewScreen), findsOneWidget);

        // Pop back with ScanReviewOutcome.addMorePages -> shows batch pill
        final navState = tester.state<NavigatorState>(find.byType(Navigator));
        navState.pop(
          ScanReviewResult(
            outcome: ScanReviewOutcome.addMorePages,
            scannedPages: [Uint8List.fromList([1, 2, 3])],
          ),
        );
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(find.byType(ScanReviewScreen), findsNothing);
        expect(find.text('Đang quét: 1 trang'), findsOneWidget);

        // Shooting again while pending batch is non-empty opens ScanReviewScreen with existing page
        await captureAndWaitForReview();
        final reviewFinder = find.byType(ScanReviewScreen);
        expect(reviewFinder, findsOneWidget);
        final reviewWidget = tester.widget<ScanReviewScreen>(reviewFinder);
        expect(reviewWidget.existingPages.length, 1);

        // Pop with 2 saved files -> increments unseen counter by 2 and clears batch pill
        navState.pop(
          ScanReviewResult(
            outcome: ScanReviewOutcome.savedImages,
            savedFiles: [File('scan_p1.jpg'), File('scan_p2.jpg')],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.byType(ScanReviewScreen), findsNothing);
        expect(find.text('Đang quét: 1 trang'), findsNothing);
        expect(bridge.getSessionUnseenCount(), 2);

        // Test clear batch pill button after another addMorePages return
        await captureAndWaitForReview();
        navState.pop(
          ScanReviewResult(
            outcome: ScanReviewOutcome.addMorePages,
            scannedPages: [Uint8List.fromList([4, 5, 6])],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.text('Đang quét: 1 trang'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('scan_batch_clear_btn')));
        await tester.pumpAndSettle();
        // Confirm clearing temporary scanned pages in the safety dialog.
        expect(find.text('Xóa'), findsOneWidget);
        await tester.tap(find.text('Xóa'));
        await tester.pumpAndSettle();
        expect(find.text('Đang quét: 1 trang'), findsNothing);
      },
    );
  });
}
