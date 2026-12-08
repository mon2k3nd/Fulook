import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/scan_review_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/scan_service.dart';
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
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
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
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() {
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
              await SettingsController.instance.resetToDefaults();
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

            // 2. Expand bottom Zoom Dial -> watermark stays strictly fixed
            await tester.tap(find.descendant(
              of: find.byKey(const ValueKey('compact_zoom')),
              matching: find.text('1×'),
            ));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 260));
            expect(
                find.byKey(const ValueKey('expanded_vernier')), findsOneWidget);
            expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
            expect(
                tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
            expect(
                tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));

            // 3. Long-press viewfinder for AE/AF lock -> watermark & compass fixed
            await tester.longPressAt(const Offset(198, 420));
            await tester.pump(const Duration(milliseconds: 240));
            expect(find.text('Khóa nét/sáng (AE/AF)'), findsOneWidget);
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
                .runAsync(() => SettingsController.instance.resetToDefaults());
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
      'Bottom zoom dial opens in control deck zone with zero dark pill boxes on viewfinder HUDs',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => SettingsController.instance.resetToDefaults());

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        // Expand zoom dial
        await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('compact_zoom')),
          matching: find.text('1×'),
        ));
        await tester.pump(const Duration(milliseconds: 260));

        final dialFinder = find.byKey(const ValueKey('expanded_vernier'));
        expect(dialFinder, findsOneWidget);
        final wmRect = tester.getRect(find.byType(FulookWatermarkWidget));
        final dialRect = tester.getRect(dialFinder);
        expect(dialRect.top, greaterThanOrEqualTo(wmRect.bottom));

        // Drag & fling horizontally on dial -> updates focal readout without dark pill
        await tester.fling(dialFinder, const Offset(-80, 0), 420);
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        expect(find.textContaining('mm'), findsOneWidget);

        // Trigger AE/AF lock + EV drag -> zero dark #0F172A pills
        await tester.longPressAt(const Offset(198, 420));
        await tester.pump(const Duration(milliseconds: 200));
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
            .runAsync(() => SettingsController.instance.resetToDefaults());

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);

        expect(bridge.getSessionUnseenCount(), 0);
        expect(find.byKey(const ValueKey('gallery_unseen_badge')), findsNothing);

        // Simulate 2 saved captures in this session
        bridge.simulateSavedCapture();
        await tester.pump(const Duration(milliseconds: 80));
        // Flying thumbnail animation is active mid-flight
        expect(bridge.getFlyingThumbCount(), greaterThanOrEqualTo(1));
        await tester.pump(const Duration(milliseconds: 450));
        expect(bridge.getSessionUnseenCount(), 1);
        expect(find.byKey(const ValueKey('gallery_unseen_badge')), findsOneWidget);
        expect(find.text('1'), findsOneWidget);

        bridge.simulateSavedCapture(isVideo: true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(bridge.getSessionUnseenCount(), 2);
        expect(find.text('2'), findsOneWidget);

        // > 99 caps display at 99+
        bridge.setSessionUnseenForTest(105);
        await tester.pump();
        expect(find.text('99+'), findsOneWidget);

        // Tapping gallery button resets unseen counter immediately to 0
        await tester.tap(find.byIcon(Icons.photo_library_outlined));
        await tester.pump(const Duration(milliseconds: 80));
        expect(bridge.getSessionUnseenCount(), 0);
      },
    );

    testWidgets(
      'Flash modes cycle reliably, Photo uses high-res presets, and tap-to-focus auto-unlocks after settle',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
          await SettingsController.instance.updateSettings(
            videoQuality: VideoQualityPreset.hd720,
          );
        });

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        // Photo mode always starts with ResolutionPreset.max (never degraded by hd720)
        expect(bridge.getPhotoResolutionFallbacks().first, ResolutionPreset.max);

        // Flash cycles: off -> auto -> always -> torch -> off
        final flashBtn = find.byTooltip('Đèn Flash');
        expect(bridge.getFlashMode(), FlashMode.off);
        await tester.tap(flashBtn);
        await tester.pump(const Duration(milliseconds: 100));
        expect(bridge.getFlashMode(), FlashMode.auto);
        await tester.tap(flashBtn);
        await tester.pump(const Duration(milliseconds: 100));
        expect(bridge.getFlashMode(), FlashMode.always);
        await tester.tap(flashBtn);
        await tester.pump(const Duration(milliseconds: 100));
        expect(bridge.getFlashMode(), FlashMode.torch);
        await tester.tap(flashBtn);
        await tester.pump(const Duration(milliseconds: 100));
        expect(bridge.getFlashMode(), FlashMode.off);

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
            .runAsync(() => SettingsController.instance.resetToDefaults());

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
            await SettingsController.instance.resetToDefaults();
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
          expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
          expect(
              tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
          expect(
              tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));
        }
      },
    );

    testWidgets(
      'mode switcher centers ANH + VIDEO under shutter and flanks TRUOC-SAU & SCAN on 320px and 396px',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(396, 858)]) {
          _setViewport(tester, vp);
          await tester
              .runAsync(() => SettingsController.instance.resetToDefaults());
          await _pumpCamera(tester);

          final shutterRect = tester.getRect(
            find.byKey(const ValueKey('camera_shutter_btn')),
          );
          final compareRect = tester.getRect(find.text('TRƯỚC-SAU'));
          final photoRect = tester.getRect(find.text('ẢNH'));
          final videoRect = tester.getRect(find.text('VIDEO'));
          final scanRect = tester.getRect(find.text('SCAN'));

          expect(compareRect.left, greaterThanOrEqualTo(0.0));
          expect(scanRect.right, lessThanOrEqualTo(vp.width));
          expect(compareRect.right, lessThan(photoRect.left));
          expect(photoRect.right, lessThan(videoRect.left));
          expect(videoRect.right, lessThan(scanRect.left));

          final pairCenterX =
              (tester.getRect(find.byKey(const ValueKey('mode_tab_photo'))).left +
                      tester
                          .getRect(find.byKey(const ValueKey('mode_tab_video')))
                          .right) /
                  2.0;
          expect(pairCenterX, closeTo(shutterRect.center.dx, 2.0));
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      '1-tap SCAN shutter saves directly, increments unseen counter, and opens ScanReviewScreen only when tapping Chinh / PDF',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester
            .runAsync(() => SettingsController.instance.resetToDefaults());

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.text('SCAN'));
        await tester.pump(const Duration(milliseconds: 240));
        expect(
            find.byKey(const ValueKey('scan_framing_guide')), findsOneWidget);
        expect(find.text('Rõ nét'), findsOneWidget);

        // Quick toggle chip Rõ nét <-> Đen trắng
        await tester.tap(find.byKey(const ValueKey('scan_enhance_toggle')));
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.text('Đen trắng'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('scan_enhance_toggle')));
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.text('Rõ nét'), findsOneWidget);

        expect(bridge.getSessionUnseenCount(), 0);

        await tester.tap(find.byKey(const ValueKey('camera_shutter_btn')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 700)),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // 1-tap scan MUST NOT force ScanReviewScreen open
        expect(find.byType(ScanReviewScreen), findsNothing);
        expect(bridge.getSessionUnseenCount(), 1);
        expect(find.text('Đã lưu ảnh scan'), findsOneWidget);
        expect(find.byKey(const ValueKey('scan_edit_pdf_btn')), findsOneWidget);

        // Tapping optional "Chỉnh / PDF" opens ScanReviewScreen
        await tester.tap(find.byKey(const ValueKey('scan_edit_pdf_btn')));
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(ScanReviewScreen), findsOneWidget);

        // Pop back with ScanReviewOutcome.addMorePages -> shows batch pill
        final navState = tester.state<NavigatorState>(find.byType(Navigator));
        navState.pop(
          ScanReviewResult(
            outcome: ScanReviewOutcome.addMorePages,
            scannedPages: [Uint8List.fromList([1, 2, 3])],
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(ScanReviewScreen), findsNothing);
        expect(find.text('Đang quét: 1 trang'), findsOneWidget);

        // Clear batch pill cleanly
        await tester.tap(find.byKey(const ValueKey('scan_batch_clear_btn')));
        await tester.pump(const Duration(milliseconds: 160));
        expect(find.text('Đang quét: 1 trang'), findsNothing);
      },
    );

    testWidgets(
      'SCAN mode live quad detection animates detected label/overlay and fades back cleanly without moving watermark or compass',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
          await SettingsController.instance
              .updateSettings(showCompassHud: true);
        });

        late CameraScreenDebugBridge bridge;
        await _pumpCamera(tester, onBridge: (b) => bridge = b);
        bridge.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 100));

        final wmFinder = find.byType(FulookWatermarkWidget);
        final compassFinder =
            find.byKey(const ValueKey('compass_hud_compact'));
        final wmBase = tester.getRect(wmFinder);
        final compassBase = tester.getRect(compassFinder);

        await tester.tap(find.text('SCAN'));
        await tester.pump(const Duration(milliseconds: 240));
        expect(
            find.byKey(const ValueKey('scan_framing_guide')), findsOneWidget);
        expect(find.text('Đã nhận diện tài liệu'), findsNothing);

        // Simulate detected document contour
        bridge.setLiveScanQuadForTest(
          const ScanQuad(
            topLeft: Offset(0.14, 0.20),
            topRight: Offset(0.84, 0.18),
            bottomRight: Offset(0.88, 0.78),
            bottomLeft: Offset(0.12, 0.80),
            autoDetected: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.text('Đã nhận diện tài liệu'), findsOneWidget);
        expect(
            find.byKey(const ValueKey('scan_framing_guide')), findsOneWidget);

        // Watermark & compass remain strictly unmoved
        expect(tester.getRect(wmFinder).top, closeTo(wmBase.top, 0.2));
        expect(tester.getRect(wmFinder).bottom, closeTo(wmBase.bottom, 0.2));
        expect(
            tester.getRect(compassFinder).top, closeTo(compassBase.top, 0.2));

        // Simulate document lost -> fades back to static brackets
        bridge.setLiveScanQuadForTest(ScanQuad.defaultInset);
        await tester.pump(const Duration(milliseconds: 320));
        expect(tester.takeException(), isNull);
        expect(find.text('Đã nhận diện tài liệu'), findsNothing);
        expect(
            find.byKey(const ValueKey('scan_framing_guide')), findsOneWidget);
      },
    );
  });
}
