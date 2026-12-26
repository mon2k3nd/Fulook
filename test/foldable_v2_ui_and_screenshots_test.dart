import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/foldable/external_preview_coordinator.dart';
import 'package:fulook/foldable/fold_layout_policy.dart';
import 'package:fulook/foldable/session_review_store.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/foldable/fold_rear_selfie_shell.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _generateSyntheticPhotoPng(int w, int h, int seed) {
  final pic = img.Image(width: w, height: h);
  for (int y = 0; y < h; y++) {
    final t = y / (h > 1 ? h - 1 : 1);
    for (int x = 0; x < w; x++) {
      final u = x / (w > 1 ? w - 1 : 1);
      final r = ((60 + seed * 35 + u * 110 + (1 - t) * 55) % 255).round();
      final g = ((95 + seed * 22 + t * 90) % 255).round();
      final b = ((75 + seed * 45 + (1 - u) * 80) % 255).round();
      pic.setPixelRgb(x, y, r, g, b);
    }
  }
  return Uint8List.fromList(img.encodePng(pic));
}

void _setViewport(WidgetTester tester, Size size, {double dpr = 1.0}) {
  tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  tester.view.devicePixelRatio = dpr;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _setupTestEnvironment({AppLanguage lang = AppLanguage.vi}) async {
  SettingsController.instance.debugResetForTest();
  AppStrings.updateFromLanguage(lang);
  SharedPreferences.setMockInitialValues({
    'fulook_app_language_v1': lang == AppLanguage.en ? 'en' : 'vi',
  });
  await SharedPreferences.getInstance();
  await SettingsController.instance.load();
  await SettingsController.instance.update(
    SettingsController.instance.settings.copyWith(language: lang),
    immediate: true,
  );
  AppStrings.updateFromLanguage(lang);

  for (final ch in const [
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
    'com.fulook.fulook/window_area',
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
    checkedAt: DateTime(2026, 12, 26, 9, 12, 0),
  );
  StorageService.instance.clearMemoryCacheForTest();
}

Future<void> _loadRealFontsForScreenshots() async {
  // Load real Windows Segoe UI (full Vietnamese glyphs) into default families
  // and real Flutter MaterialIcons so exported actual screenshots display real
  // typography and crisp vector icons rather than Ahem test placeholder boxes.
  final segoeRegular = File(r'C:\Windows\Fonts\segoeui.ttf');
  final segoeBold = File(r'C:\Windows\Fonts\segoeuib.ttf');
  if (await segoeRegular.exists()) {
    final regBytes = await segoeRegular.readAsBytes();
    final boldBytes = await segoeBold.exists()
        ? await segoeBold.readAsBytes()
        : regBytes;
    for (final family in const [
      'Roboto',
      '.SF UI Text',
      '.SF UI Display',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
    ]) {
      final loader = FontLoader(family);
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(regBytes)));
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(boldBytes)));
      await loader.load();
    }
  }
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ??
      '${Platform.environment['LOCALAPPDATA'] ?? ''}\\flutter';
  final iconFont = File(
    '$flutterRoot\\bin\\cache\\artifacts\\material_fonts\\materialicons-regular.otf',
  );
  if (await iconFont.exists()) {
    final iconBytes = await iconFont.readAsBytes();
    final iconLoader = FontLoader('MaterialIcons');
    iconLoader.addFont(Future<ByteData>.value(ByteData.sublistView(iconBytes)));
    await iconLoader.load();
  }
}

Future<void> _exportRepaintBoundaryPng(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String fileName,
) async {
  final dir = Directory('docs/foldable/actual');
  await tester.runAsync(() async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final boundary = boundaryKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final ui.Image image = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData != null) {
      final outFile = File('${dir.path}/$fileName');
      await outFile.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final samplePhoto1 = _generateSyntheticPhotoPng(180, 240, 1);
  final samplePhoto2 = _generateSyntheticPhotoPng(180, 240, 2);
  final samplePhoto3 = _generateSyntheticPhotoPng(180, 240, 3);

  setUp(() async {
    await _setupTestEnvironment();
  });

  tearDown(() {
    AppStrings.updateFromLanguage(AppLanguage.system);
    LocationService.instance.debugSecurityCheckOverride = null;
    StorageService.instance.clearMemoryCacheForTest();
  });

  group('Fulook Fold V2 — Adaptive UI, Panels, Dual Preview & Regressions', () {
    testWidgets('Regular phone 396x858 keeps exact phone portrait layout (no Fold V2 side panel)', (tester) async {
      _setViewport(tester, const Size(396, 858));
      late CameraScreenDebugBridge bridge;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
            externalDisplayAdapter: FakeExternalDisplayAdapter(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 120));

      expect(bridge.getLastFoldDecision?.call()?.kind, FoldLayoutKind.phonePortrait);
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsNothing);
      expect(find.byKey(const ValueKey('fold_v2_split_divider')), findsNothing);
      expect(find.byType(FulookWatermarkWidget), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Unfolded Flat (Fold8 816x616): empty state -> capture -> pin -> ghost -> quick settings -> swap side -> collapse', (tester) async {
      _setViewport(tester, const Size(816, 616));
      final fakeAdapter = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
      );
      final store = SessionReviewStore(sessionId: 'ui_fold8');
      late CameraScreenDebugBridge bridge;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
            externalDisplayAdapter: fakeAdapter,
            sessionReviewStore: store,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 120));

      // 1. Starts empty (never auto-loads full gallery)
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_empty_recent_state')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_split_divider')), findsOneWidget);

      // 2. Capture 3 photos into current session
      store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 9, 10),
        previewBytes: samplePhoto1,
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
        locationTitle: 'Ba Đình',
        locationSubtitle: 'Hà Nội · 26 tháng 12',
      );
      store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 9, 12),
        previewBytes: samplePhoto2,
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
        locationTitle: 'Cầu Giấy',
        locationSubtitle: 'Hà Nội · 26 tháng 12',
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('fold_v2_saved_pill')), findsOneWidget);
      expect(find.text('Cầu Giấy'), findsOneWidget);

      // 3. Pin + Ghost ("Căn lại") -> renders Ghost overlay + pill
      await tester.tap(find.byKey(const ValueKey('fold_v2_ghost_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_pinned_pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_ghost_image_layer')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_ghost_pill')), findsOneWidget);

      // New capture while pinned keeps pinned photo & shows +1 badge
      store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 9, 14),
        previewBytes: samplePhoto3,
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
        locationTitle: 'Tây Hồ',
        locationSubtitle: 'Hà Nội · 26 tháng 12',
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('fold_v2_unseen_new_pill')), findsOneWidget);

      // 4. Switch to Quick Settings tab ("Chỉnh nhanh") -> shows real Dual + Rear Selfie tiles
      await tester.tap(find.byKey(const ValueKey('fold_v2_tab_quick')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_quick_grid_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_quick_dual_preview')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_quick_rear_selfie')), findsOneWidget);

      // 5. Toggle Dual Preview -> shows active pill on viewfinder
      await tester.tap(find.byKey(const ValueKey('fold_v2_quick_dual_preview')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_dual_active_pill')), findsOneWidget);

      // 6. Swap panel right (default) -> left
      final panelLeftBefore = tester.getRect(find.byKey(const ValueKey('fold_v2_side_panel'))).left;
      await tester.tap(find.byKey(const ValueKey('fold_v2_swap_side_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      final panelLeftAfter = tester.getRect(find.byKey(const ValueKey('fold_v2_side_panel'))).left;
      expect(panelLeftAfter, lessThan(panelLeftBefore - 200.0));

      // 7. Collapse & re-expand panel
      await tester.tap(find.byKey(const ValueKey('fold_v2_collapse_panel_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('fold_v2_toggle_collapse_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsOneWidget);

      // 8. Start Rear Selfie -> automatically closes Dual Preview and switches to Rear Selfie Shell
      await tester.tap(find.byKey(const ValueKey('fold_v2_quick_rear_selfie')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_rear_selfie_shell')), findsOneWidget);
      expect(bridge.externalCoordinator?.isDualPreviewActive, isFalse);

      // Close Rear Selfie -> returns cleanly to unfolded side-by-side
      await tester.tap(find.byKey(const ValueKey('fold_v2_rear_selfie_close_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Unsupported external display hides Màn ngoài & Tự chụp tiles honestly (replaces with Bộ lọc & Mẫu dấu)', (tester) async {
      _setViewport(tester, const Size(816, 616));
      final store = SessionReviewStore(sessionId: 'ui_no_ext');
      store.setActiveTab(FoldSidePanelTab.quickSettings);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            externalDisplayAdapter: FakeExternalDisplayAdapter(
              initialCapabilities: WindowAreaCapabilities.unsupportedAll,
            ),
            sessionReviewStore: store,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const ValueKey('fold_v2_quick_dual_preview')), findsNothing);
      expect(find.byKey(const ValueKey('fold_v2_quick_rear_selfie')), findsNothing);
      expect(find.byKey(const ValueKey('fold_v2_top_dual_btn')), findsNothing);
      expect(find.byKey(const ValueKey('fold_v2_quick_filter')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_quick_stamp_studio')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Book Mode, Tabletop Mode, fontScale 2.0, EN locale & Dark theme render with zero overflow', (tester) async {
      // 1. Book Mode (vertical separating hinge)
      _setViewport(tester, const Size(816, 616));
      final bookStore = SessionReviewStore(sessionId: 'book');
      bookStore.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 9, 12),
        previewBytes: samplePhoto1,
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
        locationTitle: 'Cầu Giấy',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.dark),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            externalDisplayAdapter: FakeExternalDisplayAdapter(),
            sessionReviewStore: bookStore,
            debugFoldFeatures: const [
              FoldFeatureData(
                bounds: Rect.fromLTRB(398, 0, 418, 616),
                orientation: FoldFeatureOrientation.vertical,
                state: FoldFeatureState.halfOpened,
                isSeparating: true,
                occlusionType: FoldFeatureOcclusion.full,
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_split_divider')), findsNothing);
      expect(tester.takeException(), isNull);

      // 2. Tabletop Mode (horizontal separating hinge) + English + fontScale 1.3
      await _setupTestEnvironment(lang: AppLanguage.en);
      _setViewport(tester, const Size(816, 616));
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(816, 616),
            textScaler: TextScaler.linear(1.3),
          ),
          child: MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.white),
            navigatorObservers: [fulookRouteObserver],
            home: CameraScreen(
              key: UniqueKey(),
              externalDisplayAdapter: FakeExternalDisplayAdapter(),
              sessionReviewStore: bookStore,
              debugFoldFeatures: const [
                FoldFeatureData(
                  bounds: Rect.fromLTRB(0, 298, 816, 318),
                  orientation: FoldFeatureOrientation.horizontal,
                  state: FoldFeatureState.halfOpened,
                  isSeparating: true,
                  occlusionType: FoldFeatureOcclusion.full,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const ValueKey('fold_v2_tabletop_bottom')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Large fontScale 2.0 switches Quick Settings to single-column list cleanly
      bookStore.setActiveTab(FoldSidePanelTab.quickSettings);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(816, 616),
            textScaler: TextScaler.linear(2.0),
          ),
          child: MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            navigatorObservers: [fulookRouteObserver],
            home: CameraScreen(
              key: UniqueKey(),
              externalDisplayAdapter: FakeExternalDisplayAdapter(),
              sessionReviewStore: bookStore,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const ValueKey('fold_v2_quick_list')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Outer Presentation Canvas strictly contains ZERO GPS/address/album/buttons & honors privacy curtain', (tester) async {
      _setViewport(tester, const Size(416, 657));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FoldOuterPresentationCanvas(
              previewChild: ColoredBox(color: Color(0xFF1F3A33)),
              countdownSeconds: 3,
              privacyBlanked: false,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('FULOOK • XEM TRƯỚC'), findsOneWidget);
      expect(find.text('Nhìn vào ống kính'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.byType(FulookWatermarkWidget), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byKey(const ValueKey('fold_v2_outer_privacy_curtain')), findsNothing);

      // Privacy blanked engages opaque dark curtain
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FoldOuterPresentationCanvas(
              previewChild: ColoredBox(color: Color(0xFF1F3A33)),
              countdownSeconds: 3,
              privacyBlanked: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('fold_v2_outer_privacy_curtain')), findsOneWidget);
      expect(find.text('3'), findsNothing);
    });

    testWidgets('Direct fullscreen viewer engages privacy curtain, aligns & returns immediately; aspect ratio syncs live to Dual Preview', (tester) async {
      _setViewport(tester, const Size(816, 616));
      final fakeAdapter = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
      );
      final store = SessionReviewStore(sessionId: 'lightbox_sync');
      store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 10, 30),
        previewBytes: samplePhoto1,
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
        locationTitle: 'Hoàn Kiếm',
        locationSubtitle: 'Hà Nội · 26 tháng 12',
      );
      late CameraScreenDebugBridge bridge;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
            externalDisplayAdapter: fakeAdapter,
            sessionReviewStore: store,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 100));

      // 1. Start Dual Preview, then change aspect ratio -> syncs live to outer display!
      await bridge.externalCoordinator?.toggleDualPreview(aspectRatio: 4 / 3);
      await tester.pump(const Duration(milliseconds: 80));
      expect(fakeAdapter.lastPresentationState?.aspectRatio, closeTo(4 / 3, 0.01));

      await SettingsController.instance.updateSettings(
        aspectRatio: CameraAspectRatio.ratio1_1,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(fakeAdapter.lastPresentationState?.aspectRatio, closeTo(1.0, 0.01));

      // 2. Tap expand fullscreen -> blanks outer preview immediately & opens FoldFullScreenMediaViewer
      await tester.tap(find.byKey(const ValueKey('fold_v2_expand_fullscreen_btn')));
      await tester.pumpAndSettle();
      expect(fakeAdapter.isBlanked, isTrue);
      expect(bridge.externalCoordinator?.isDualPreviewActive, isFalse);
      expect(find.byKey(const ValueKey('fold_v2_fullscreen_viewer')), findsOneWidget);
      expect(find.text('Hoàn Kiếm'), findsOneWidget);

      // 3. Tap "Căn lại" inside fullscreen viewer -> enables Ghost & immediately pops back to camera!
      await tester.tap(find.byKey(const ValueKey('fold_v2_fullscreen_align_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fold_v2_fullscreen_viewer')), findsNothing);
      expect(store.ghostEnabled, isTrue);
      expect(find.byKey(const ValueKey('fold_v2_ghost_pill')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Round 2 fixes: Rear Selfie switches VIDEO->PHOTO->VIDEO + tap-focus layer, TRƯỚC-SAU picker in Fold V2, and inactive lifecycle blanks outer preview', (tester) async {
      _setViewport(tester, const Size(816, 616));
      final fakeAdapter = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
      );
      final store = SessionReviewStore(sessionId: 'round2_checks');
      late CameraScreenDebugBridge bridge;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
            externalDisplayAdapter: fakeAdapter,
            sessionReviewStore: store,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 100));

      // 1. Dual Preview active -> AppLifecycleState.inactive blanks outer display immediately, resumed restores
      await bridge.externalCoordinator?.toggleDualPreview(aspectRatio: 4 / 3);
      await tester.pump(const Duration(milliseconds: 80));
      expect(fakeAdapter.lastPresentationState?.privacyBlanked, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(milliseconds: 80));
      expect(fakeAdapter.lastPresentationState?.privacyBlanked, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 80));
      expect(fakeAdapter.lastPresentationState?.privacyBlanked, isFalse);

      await bridge.externalCoordinator?.stopDualPreview();
      await tester.pump(const Duration(milliseconds: 60));

      // 2. TRƯỚC-SAU mode renders compare picker strip cleanly inside Fold V2 Side-by-Side
      await tester.tap(find.text('TRƯỚC-SAU'));
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.byKey(const ValueKey('compare_recent_picker_strip')), findsOneWidget);

      // 3. Switch to VIDEO, then open Quick Settings -> tap "Tự chụp" (Rear Selfie)
      await tester.tap(find.text('VIDEO'));
      await tester.pump(const Duration(milliseconds: 160));
      await tester.tap(find.byKey(const ValueKey('fold_v2_tab_quick')));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.byKey(const ValueKey('fold_v2_quick_rear_selfie')));
      await tester.pump(const Duration(milliseconds: 220));

      // Rear Selfie shell mounts with tap-to-focus + pinch gesture layer
      expect(find.byKey(const ValueKey('fold_v2_rear_selfie_shell')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_rear_selfie_gesture_layer')), findsOneWidget);

      // Tapping viewfinder triggers focus cleanly without exception
      await tester.tap(find.byKey(const ValueKey('fold_v2_rear_selfie_gesture_layer')));
      await tester.pump(const Duration(milliseconds: 100));

      // Close Rear Selfie -> exits cleanly back to Side-by-Side
      await tester.tap(find.byKey(const ValueKey('fold_v2_rear_selfie_close_btn')));
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const ValueKey('fold_v2_rear_selfie_shell')), findsNothing);
      expect(find.byKey(const ValueKey('fold_v2_side_panel')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fold/Tablet UX V2.1: Left preview + Right controls default, ZERO preview shift on Ratio popover, 1-tap Ảnh ngang/Ảnh dọc sync, and 2-mode Outer Screen selector', (tester) async {
      _setViewport(tester, const Size(816, 616));
      final fakeAdapter = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
      );
      final store = SessionReviewStore(sessionId: 'v21_ux');
      late CameraScreenDebugBridge bridge;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
            externalDisplayAdapter: fakeAdapter,
            sessionReviewStore: store,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 120));

      // 1. Default Fold8/Tablet layout puts Camera Preview on LEFT and Controls+Panel on RIGHT
      final panelRect = tester.getRect(find.byKey(const ValueKey('fold_v2_side_panel')));
      final orientBtnRect = tester.getRect(find.byKey(const ValueKey('fold_v2_orient_toggle_btn')));
      expect(orientBtnRect.left, lessThan(panelRect.left));
      expect(panelRect.right, closeTo(816.0, 2.0));

      // 2. Opening Ratio bar floats inside Right Panel with ZERO movement of Left Camera Preview!
      final vfFinder = find.byType(ClipRRect).first;
      final vfRectBefore = tester.getRect(vfFinder);
      await tester.tap(find.byKey(const ValueKey('fold_v2_top_ratio_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('fold_v2_floating_picker_card')), findsOneWidget);
      final vfRectAfter = tester.getRect(vfFinder);
      expect(vfRectAfter, equals(vfRectBefore));

      // Close ratio popover by tapping ratio button again
      await tester.tap(find.byKey(const ValueKey('fold_v2_top_ratio_btn')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('fold_v2_floating_picker_card')), findsNothing);

      // 3. 1-tap Ảnh ngang <-> Ảnh dọc toggles orientation & syncs exact signed ratio to outer preview!
      await bridge.externalCoordinator?.toggleDualPreview(aspectRatio: 4 / 3);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Ảnh ngang · 4:3'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('fold_v2_orient_toggle_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('Ảnh dọc · 3:4'), findsOneWidget);
      expect(fakeAdapter.lastPresentationState?.aspectRatio, closeTo(3 / 4, 0.01));
      expect(fakeAdapter.lastPresentationState?.headerLabel, contains('DỌC'));

      // Toggle back to Ảnh ngang
      await tester.tap(find.byKey(const ValueKey('fold_v2_orient_toggle_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('Ảnh ngang · 4:3'), findsOneWidget);
      expect(fakeAdapter.lastPresentationState?.aspectRatio, closeTo(4 / 3, 0.01));
      expect(fakeAdapter.lastPresentationState?.headerLabel, contains('NGANG'));

      // 4. Tapping top Outer Screen button opens clear 2-mode selector popover
      await tester.tap(find.byKey(const ValueKey('fold_v2_top_dual_btn')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('fold_v2_outer_mode_popover')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_outer_mode_dual_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_outer_mode_selfie_btn')), findsOneWidget);

      // Selecting Mode 2 ("Chụp trực tiếp bằng màn ngoài") launches Rear Selfie with orientation pill
      await tester.tap(find.byKey(const ValueKey('fold_v2_outer_mode_selfie_btn')));
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.byKey(const ValueKey('fold_v2_rear_selfie_shell')), findsOneWidget);
      expect(find.byKey(const ValueKey('fold_v2_rear_selfie_orient_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // Opt-in real screenshot exporter (`--dart-define=EXPORT_FOLD_SHOTS=true`)
  // renders the REAL Fulook CameraScreen across every Fold8 & Ultra posture
  // into `docs/foldable/actual/` for visual verification & QA.
  const bool exportShots =
      bool.fromEnvironment('EXPORT_FOLD_SHOTS', defaultValue: false);

  testWidgets(
    'Export actual Fulook Fold V2 UI screenshots to docs/foldable/actual/',
    skip: !exportShots,
    (tester) async {
      await tester.runAsync(_loadRealFontsForScreenshots);
      final scenarios = <({
        String fileName,
        Size size,
        FulookThemeMode theme,
        List<FoldFeatureData>? features,
        bool? landLeft,
        FoldPanelSide side,
        FoldSidePanelTab tab,
        bool pinAndGhost,
        bool dualActive,
        bool rearSelfie,
        bool outerCanvas,
      })>[
        (
          fileName: 'Phone-Reference.png',
          size: const Size(396, 858),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-00.png',
          size: const Size(416, 657),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-01.png',
          size: const Size(657, 416),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: false,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-02.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-03.png',
          size: const Size(616, 816),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-04.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: const [
            FoldFeatureData(
              bounds: Rect.fromLTRB(400, 0, 416, 616),
              orientation: FoldFeatureOrientation.vertical,
              state: FoldFeatureState.halfOpened,
              isSeparating: true,
              occlusionType: FoldFeatureOcclusion.full,
            ),
          ],
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-05.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: const [
            FoldFeatureData(
              bounds: Rect.fromLTRB(0, 300, 816, 316),
              orientation: FoldFeatureOrientation.horizontal,
              state: FoldFeatureState.halfOpened,
              isSeparating: true,
              occlusionType: FoldFeatureOcclusion.full,
            ),
          ],
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-06.png',
          size: const Size(416, 657),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: true,
        ),
        (
          fileName: 'Fold8-07.png',
          size: const Size(416, 657),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: true,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-08.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.quickSettings,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-09.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: true,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-10.png',
          size: const Size(657, 416),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: true,
        ),
        (
          fileName: 'Fold8-11.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: true,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-12.png',
          size: const Size(657, 416),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: true,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-13.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.right,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Ultra-00.png',
          size: const Size(360, 840),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Ultra-03.png',
          size: const Size(752, 835),
          theme: FulookThemeMode.soft,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Ultra-04.png',
          size: const Size(752, 835),
          theme: FulookThemeMode.soft,
          features: const [
            FoldFeatureData(
              bounds: Rect.fromLTRB(368, 0, 384, 835),
              orientation: FoldFeatureOrientation.vertical,
              state: FoldFeatureState.halfOpened,
              isSeparating: true,
              occlusionType: FoldFeatureOcclusion.full,
            ),
          ],
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Ultra-05.png',
          size: const Size(835, 752),
          theme: FulookThemeMode.soft,
          features: const [
            FoldFeatureData(
              bounds: Rect.fromLTRB(0, 368, 835, 384),
              orientation: FoldFeatureOrientation.horizontal,
              state: FoldFeatureState.halfOpened,
              isSeparating: true,
              occlusionType: FoldFeatureOcclusion.full,
            ),
          ],
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
        (
          fileName: 'Fold8-Dark-02.png',
          size: const Size(816, 616),
          theme: FulookThemeMode.dark,
          features: null,
          landLeft: null,
          side: FoldPanelSide.left,
          tab: FoldSidePanelTab.recent,
          pinAndGhost: false,
          dualActive: false,
          rearSelfie: false,
          outerCanvas: false,
        ),
      ];

      for (final sc in scenarios) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await _setupTestEnvironment();
        tester.view.physicalSize = sc.size;
        tester.view.devicePixelRatio = 1.0;

        final boundaryKey = GlobalKey();
        if (sc.outerCanvas) {
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundaryKey,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: buildFulookTheme(sc.theme),
                home: Scaffold(
                  body: FoldOuterPresentationCanvas(
                    previewChild: Image.memory(samplePhoto1, fit: BoxFit.cover),
                    aspectRatio: 4 / 3,
                    countdownSeconds: 0,
                    privacyBlanked: false,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 120));
          final ctx = boundaryKey.currentContext;
          if (ctx != null) {
            await tester.runAsync(() async {
              await precacheImage(MemoryImage(samplePhoto1), ctx);
            });
            await tester.pump(const Duration(milliseconds: 50));
          }
          await _exportRepaintBoundaryPng(tester, boundaryKey, sc.fileName);
          continue;
        }

        final fakeAdapter = FakeExternalDisplayAdapter(
          initialCapabilities: const WindowAreaCapabilities(
            presentOnArea: WindowAreaCapabilityStatus.available,
            transferToArea: WindowAreaCapabilityStatus.available,
            hasRearDisplayArea: true,
          ),
        );
        final store = SessionReviewStore(sessionId: 'shot_${sc.fileName}');
        store.beginCapture(
          capturedAt: DateTime(2026, 12, 26, 9, 10),
          previewBytes: samplePhoto3,
          isDemo: true,
          initialStatus: SessionMediaStatus.saved,
          locationTitle: 'Ba Đình',
          locationSubtitle: 'Hà Nội · 26 tháng 12',
        );
        store.beginCapture(
          capturedAt: DateTime(2026, 12, 26, 9, 11),
          previewBytes: samplePhoto2,
          isDemo: true,
          initialStatus: SessionMediaStatus.saved,
          locationTitle: 'Tây Hồ',
          locationSubtitle: 'Hà Nội · 26 tháng 12',
        );
        final latest = store.beginCapture(
          capturedAt: DateTime(2026, 12, 26, 9, 12),
          previewBytes: samplePhoto1,
          isDemo: true,
          initialStatus: SessionMediaStatus.saved,
          locationTitle: 'Cầu Giấy',
          locationSubtitle: 'Hà Nội · 26 tháng 12',
        );
        store.setActiveTab(sc.tab);
        if (sc.pinAndGhost) {
          store.toggleGhost(latest.id);
        }

        late CameraScreenDebugBridge bridge;
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildFulookTheme(sc.theme),
              navigatorObservers: [fulookRouteObserver],
              home: CameraScreen(
                key: UniqueKey(),
                debugBridgeCallback: (b) => bridge = b,
                externalDisplayAdapter: fakeAdapter,
                sessionReviewStore: store,
                debugFoldFeatures: sc.features,
                debugLandscapeLeftHold: sc.landLeft,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        bridge.enableDemoMode();
        if (sc.side == FoldPanelSide.right) {
          bridge.setFoldPanelSideForTest?.call(FoldPanelSide.right);
        }
        if (sc.dualActive) {
          await bridge.externalCoordinator?.toggleDualPreview(aspectRatio: 4 / 3);
        }
        if (sc.rearSelfie) {
          await bridge.externalCoordinator?.startRearSelfie(
            isRecordingVideo: false,
            currentCameraState: const SavedCameraStateBeforeTransfer(
              wasFrontCamera: false,
              zoomRatio: 1.0,
              flashModeName: 'off',
            ),
          );
        }
        final capturedErrors = <FlutterErrorDetails>[];
        final prevErr = FlutterError.onError;
        FlutterError.onError = (details) {
          capturedErrors.add(details);
          debugPrint('ERR in ${sc.fileName}: ${details.exception}\n${details.stack}');
        };
        try {
          await tester.pump(const Duration(milliseconds: 200));
          final ctx = boundaryKey.currentContext;
          if (ctx != null) {
            await tester.runAsync(() async {
              await precacheImage(ResizeImage(MemoryImage(samplePhoto1), width: 1080), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto1), width: 720), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto1), width: 200), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto1), width: 180), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto2), width: 200), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto2), width: 180), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto3), width: 200), ctx);
              await precacheImage(ResizeImage(MemoryImage(samplePhoto3), width: 180), ctx);
              await Future<void>.delayed(const Duration(milliseconds: 40));
            });
            await tester.pump(const Duration(milliseconds: 180));
          }
          await _exportRepaintBoundaryPng(tester, boundaryKey, sc.fileName);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
        } finally {
          FlutterError.onError = prevErr;
        }
        expect(
          capturedErrors,
          isEmpty,
          reason: 'Errors in ${sc.fileName}: ${capturedErrors.map((e) => e.exceptionAsString()).join("; ")}',
        );
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );
}
