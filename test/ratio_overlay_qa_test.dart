import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/app_update_service.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:fulook/widgets/settings/app_update_screen.dart';
import 'package:fulook/widgets/stamp_studio/custom_map_pin_picker_sheet.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SettingsController.instance.debugResetForTest();
    LocationService.instance.debugSecurityCheckOverride =
        DeviceSecurityCheckResult(checkedAt: DateTime(2026, 12, 16));
  });

  tearDown(() {
    LocationService.instance.debugSecurityCheckOverride = null;
    SettingsController.instance.debugResetForTest();
  });

  testWidgets(
    '4 aspect ratios layout: 4:3 & 1:1 clear zoom bar, 16:9 fills full width, Full/16:9 anchor stamp at true frame edge',
    (tester) async {
      _setViewport(tester, const Size(396, 858));
      CameraScreenDebugBridge? bridge;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge?.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 250));

      for (final ratio in CameraAspectRatio.values) {
        for (final pos in WatermarkPosition.values) {
          await SettingsController.instance.updateSettings(
            aspectRatio: ratio,
            watermarkPosition: pos,
            showWatermark: true,
            showMiniMap: true,
            showCompassHud: true,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          final wmFinder = find.byType(FulookWatermarkWidget);
          expect(wmFinder, findsOneWidget, reason: '$ratio / $pos');
          final wmRect = tester.getRect(wmFinder);

          // 4:3 and 1:1 keep dedicated zoom bar below viewfinder -> zero overlap
          if (ratio == CameraAspectRatio.ratio4_3 ||
              ratio == CameraAspectRatio.ratio1_1) {
            final zoomFinder = find.text('1×');
            if (zoomFinder.evaluate().isNotEmpty) {
              final zoomRect = tester.getRect(zoomFinder.first);
              final overlap = wmRect.intersect(zoomRect);
              expect(
                overlap.width > 1.0 && overlap.height > 1.0,
                isFalse,
                reason:
                    'Watermark $wmRect overlapped zoom control $zoomRect in $ratio / $pos',
              );
            }
          }

          // 16:9 must fill full screen width (no left/right pillarboxing)
          if (ratio == CameraAspectRatio.ratio16_9) {
            final isLeft = pos == WatermarkPosition.bottomLeft ||
                pos == WatermarkPosition.topLeft;
            if (isLeft) {
              expect(
                wmRect.left,
                lessThan(20.0),
                reason: '16:9 preview should be full-width (wm left=${wmRect.left})',
              );
            } else {
              expect(
                wmRect.right,
                greaterThan(396.0 - 20.0),
                reason: '16:9 preview should be full-width (wm right=${wmRect.right})',
              );
            }
          }

          // Full ratio must anchor live watermark at the TRUE screen edge (WYSIWYG)
          if (ratio == CameraAspectRatio.ratioFull) {
            final isBottom = pos == WatermarkPosition.bottomLeft ||
                pos == WatermarkPosition.bottomRight;
            if (isBottom) {
              expect(
                wmRect.bottom,
                greaterThan(858.0 - 24.0),
                reason:
                    'Full preview bottom watermark must align with true bottom edge (pos=$pos, wmRect=$wmRect, actualRatio=${SettingsController.instance.settings.aspectRatio}, stackRect=${tester.getRect(find.byType(CameraScreen))})',
              );
            } else {
              expect(
                wmRect.top,
                lessThan(24.0),
                reason:
                    'Full preview top watermark must align with true top edge (got top=${wmRect.top})',
              );
            }
          }

          expect(
            tester.takeException(),
            isNull,
            reason: 'Layout exception in $ratio / $pos',
          );
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'Compare mode HUD notice flips opposite the watermark and never overlaps in any corner',
    (tester) async {
      _setViewport(tester, const Size(396, 858));
      AppStrings.updateFromLanguage(AppLanguage.vi);
      await SettingsController.instance.updateSettings(
        language: AppLanguage.vi,
        aspectRatio: CameraAspectRatio.ratio4_3,
        showWatermark: true,
        showCompassHud: true,
      );
      CameraScreenDebugBridge? bridge;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge?.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('TRƯỚC-SAU'));
      await tester.pump(const Duration(milliseconds: 300));

      for (final pos in WatermarkPosition.values) {
        await SettingsController.instance.updateSettings(
          watermarkPosition: pos,
          showWatermark: true,
        );
        await tester.pump(const Duration(milliseconds: 250));

        final wmFinder = find.byType(FulookWatermarkWidget);
        final noticeFinder = find.text('Chọn ảnh mẫu');
        expect(wmFinder, findsOneWidget, reason: '$pos');
        expect(noticeFinder, findsOneWidget, reason: '$pos');

        final wmRect = tester.getRect(wmFinder);
        final noticeRect = tester.getRect(noticeFinder);
        final overlap = wmRect.intersect(noticeRect);
        expect(
          overlap.width > 1.0 && overlap.height > 1.0,
          isFalse,
          reason:
              'Watermark $wmRect overlapped Compare notice $noticeRect in $pos',
        );
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    },
  );

  test(
    'renderWatermarkOverlayPng supports landscape targetAspectRatio with tight shadow pad',
    () async {
      final pngFile = await WatermarkService.instance.renderWatermarkOverlayPng(
        settings: const SettingsModel(
          showWatermark: true,
          showAppName: true,
          showDateTime: true,
          showAddress: true,
        ),
        address: 'Ba Đình, Hà Nội',
        timestamp: DateTime(2026, 12, 21, 9, 30),
        width: 720,
        targetAspectRatio: 16 / 9,
      );
      expect(pngFile, isNotNull);
      expect(await pngFile!.exists(), isTrue);
      expect(await pngFile.length(), greaterThan(200));
      try {
        await pngFile.delete();
      } catch (_) {}
      // Suppress unused imports if Platform/MethodChannel aren't referenced
      expect(Platform.operatingSystem.isNotEmpty, isTrue);
      expect(const MethodChannel('com.fulook.fulook/video_watermark').name,
          'com.fulook.fulook/video_watermark');
    },
  );

  test(
    'verifyTransparentOverlayPixels rejects stale opaque screen textures and blank textures, accepts valid overlays',
    () {
      const w = 64;
      const h = 32;

      // 1. Blank Vulkan readback (all alpha == 0) -> MUST be rejected
      final blank = Uint8List(w * h * 4);
      expect(
        WatermarkService.verifyTransparentOverlayPixelsForTest(blank, w, h),
        isFalse,
      );

      // 2. Stale Settings/Gallery UI texture (opaque cream #F6F4EE across frame) -> MUST be rejected
      final staleScreen = Uint8List(w * h * 4);
      for (int i = 0; i < w * h; i++) {
        staleScreen[i * 4] = 0xF6;
        staleScreen[i * 4 + 1] = 0xF4;
        staleScreen[i * 4 + 2] = 0xEE;
        staleScreen[i * 4 + 3] = 0xFF;
      }
      expect(
        WatermarkService.verifyTransparentOverlayPixelsForTest(
            staleScreen, w, h),
        isFalse,
      );

      // 3. Valid padded watermark overlay (transparent outer border + visible interior text) -> MUST pass
      final validOverlay = Uint8List(w * h * 4);
      for (int y = 8; y < h - 8; y++) {
        for (int x = 8; x < w - 8; x++) {
          final idx = (y * w + x) * 4;
          validOverlay[idx] = 0xFF;
          validOverlay[idx + 1] = 0xFF;
          validOverlay[idx + 2] = 0xFF;
          validOverlay[idx + 3] = 0xFF;
        }
      }
      expect(
        WatermarkService.verifyTransparentOverlayPixelsForTest(
            validOverlay, w, h),
        isTrue,
      );
    },
  );

  test(
    'Full aspect ratio photo crops 4:3 input to fullScreenPortraitRatio (and preserves 4:3 when omitted)',
    () async {
      // Raw 4:3 portrait sensor photo (300 x 400)
      final raw = img.Image(width: 300, height: 400);
      img.fill(raw, color: img.ColorRgb8(40, 80, 120));
      final rawJpg = Uint8List.fromList(img.encodeJpg(raw, quality: 90));

      const screenPortraitRatio = 396.0 / 858.0; // ~0.4615
      final croppedBytes = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawJpg,
        settings: const SettingsModel(
          showWatermark: true,
          aspectRatio: CameraAspectRatio.ratioFull,
        ),
        address: 'Ba Đình, Hà Nội',
        timestamp: DateTime(2026, 12, 21, 10, 0),
        fullScreenPortraitRatio: screenPortraitRatio,
      );
      final croppedDecoded = img.decodeImage(croppedBytes);
      expect(croppedDecoded, isNotNull);
      final actualRatio = croppedDecoded!.width / croppedDecoded.height;
      expect(
        (actualRatio - screenPortraitRatio).abs(),
        lessThan(0.025),
        reason:
            'Full photo should match screen ratio $screenPortraitRatio, got $actualRatio (${croppedDecoded.width}x${croppedDecoded.height})',
      );

      // Without fullScreenPortraitRatio (e.g. retroApplyWatermark), keep original 4:3
      final unchangedBytes =
          await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawJpg,
        settings: const SettingsModel(
          showWatermark: true,
          aspectRatio: CameraAspectRatio.ratioFull,
        ),
        address: 'Ba Đình, Hà Nội',
        timestamp: DateTime(2026, 12, 21, 10, 0),
      );
      final unchangedDecoded = img.decodeImage(unchangedBytes);
      expect(unchangedDecoded, isNotNull);
      expect(unchangedDecoded!.width / unchangedDecoded.height,
          closeTo(0.75, 0.02));
    },
  );

  test(
    'MiniMapShape & MiniMapPosition serialize cleanly and compass avoids standalone Mini-Map corner',
    () async {
      expect(MiniMapShape.mistyCorner.allowsCustomPosition, isFalse);
      expect(MiniMapShape.circle.allowsCustomPosition, isTrue);
      expect(MiniMapShape.roundedSquare.allowsCustomPosition, isTrue);
      expect(MiniMapShape.square.allowsCustomPosition, isTrue);

      const model = SettingsModel(
        showMiniMap: true,
        miniMapShape: MiniMapShape.circle,
        miniMapPosition: WatermarkPosition.topRight,
        watermarkPosition: WatermarkPosition.bottomLeft,
      );
      final roundTrip = SettingsModel.fromMap(model.toMap());
      expect(roundTrip.miniMapShape, MiniMapShape.circle);
      expect(roundTrip.miniMapPosition, WatermarkPosition.topRight);
      expect(roundTrip.isStandaloneMiniMap, isTrue);
      expect(roundTrip.isAttachedMistyMiniMap, isFalse);

      // Compass normally picks topRight when watermark is bottomLeft,
      // so with standalone Mini-Map at topRight it must shift to topLeft.
      expect(
        FulookWatermarkFormatter.resolveCompassPosition(model),
        WatermarkPosition.topLeft,
      );

      // Stamp is at bottomLeft -> Mini-Map is strictly restricted to the 3 OTHER corners
      expect(model.availableMiniMapPositions, hasLength(3));
      expect(
        model.availableMiniMapPositions,
        isNot(contains(WatermarkPosition.bottomLeft)),
      );
      expect(
        model.copyWith(miniMapPosition: WatermarkPosition.bottomLeft).miniMapPosition,
        WatermarkPosition.bottomRight,
      );
      // Moving stamp onto the corner currently occupied by Mini-Map swaps Mini-Map out of the way
      final swapped = model.copyWith(watermarkPosition: WatermarkPosition.topRight);
      expect(swapped.watermarkPosition, WatermarkPosition.topRight);
      expect(swapped.miniMapPosition, WatermarkPosition.bottomLeft);
      expect(swapped.effectiveMiniMapPosition, isNot(swapped.watermarkPosition));

      // Legacy serialized map with miniMapPosition == watermarkPosition auto-resolves off stamp corner
      final legacyCollision = SettingsModel.fromMap({
        'watermarkPosition': WatermarkPosition.topLeft.name,
        'miniMapPosition': WatermarkPosition.topLeft.name,
      });
      expect(legacyCollision.miniMapPosition, WatermarkPosition.topRight);
      expect(legacyCollision.effectiveMiniMapPosition, WatermarkPosition.topRight);

      // Render standalone circular Mini-Map across all 3 allowed non-stamp corners
      final raw = img.Image(width: 360, height: 480);
      img.fill(raw, color: img.ColorRgb8(28, 38, 52));
      final rawJpg = Uint8List.fromList(img.encodeJpg(raw, quality: 88));
      final testPos = Position(
        latitude: 21.0355,
        longitude: 105.8195,
        timestamp: DateTime(2026, 12, 21, 10, 15),
        accuracy: 6.0,
        altitude: 14.0,
        altitudeAccuracy: 3.0,
        heading: 0.0,
        headingAccuracy: 5.0,
        speed: 0.0,
        speedAccuracy: 0.0,
      );
      for (final pos in model.availableMiniMapPositions) {
        final out = await WatermarkService.instance.applyWatermarkToBytes(
          imageBytes: rawJpg,
          settings: model.copyWith(miniMapPosition: pos),
          position: testPos,
          address: 'Ba Đình, Hà Nội',
          timestamp: DateTime(2026, 12, 21, 10, 15),
        );
        expect(out.length, greaterThan(500));
      }
    },
  );

  testWidgets(
    'Stamp Studio hides Mini-Map position picker for built-in mistyCorner and shows it for circle/rounded/square',
    (tester) async {
      _setViewport(tester, const Size(396, 858));
      await SettingsController.instance.updateSettings(
        showWatermark: true,
        showMiniMap: true,
        miniMapShape: MiniMapShape.mistyCorner,
        miniMapPosition: WatermarkPosition.bottomRight,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const StampStudioScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Scroll down to Mini-Map card
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('studio_minimap_shape_circle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Built-in mistyCorner MUST NOT show custom position selector
      expect(find.byKey(const ValueKey('studio_minimap_shape_mistyCorner')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('studio_minimap_pos_topRight')),
          findsNothing);

      // Select Circle -> ONLY the 3 remaining non-stamp corner buttons appear + standalone preview renders
      await tester.tap(find.byKey(const ValueKey('studio_minimap_shape_circle')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(SettingsController.instance.settings.miniMapShape,
          MiniMapShape.circle);
      expect(find.byKey(const ValueKey('studio_minimap_pos_bottomLeft')),
          findsNothing,
          reason: 'Stamp is at bottomLeft so bottomLeft must not be offered for Mini-Map');
      expect(find.byKey(const ValueKey('studio_minimap_pos_bottomRight')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('studio_minimap_pos_topRight')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('studio_minimap_pos_topLeft')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('studio_standalone_minimap_preview')),
          findsOneWidget);

      // Pick topRight corner
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('studio_minimap_pos_topRight')),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('studio_minimap_pos_topRight')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.miniMapPosition,
          WatermarkPosition.topRight);

      // Switch back to built-in mistyCorner -> position selector hides again
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, 260),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.ensureVisible(
        find.byKey(const ValueKey('studio_minimap_shape_mistyCorner')),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(
          find.byKey(const ValueKey('studio_minimap_shape_mistyCorner')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('studio_minimap_pos_topRight')),
          findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
  );

  test(
    'Pro custom map pin persists, overrides live GPS in effectiveMiniMapCoords, and renders Mini-Map even without GPS',
    () async {
      // Coordinate parser checks
      final parsed1 = parseLatLngQuery('21.0285, 105.8542');
      expect(parsed1, isNotNull);
      expect(parsed1!.lat, closeTo(21.0285, 0.00001));
      expect(parsed1.lng, closeTo(105.8542, 0.00001));
      final parsed2 = parseLatLngQuery('-33.8688 151.2093');
      expect(parsed2, isNotNull);
      expect(parsed2!.lat, closeTo(-33.8688, 0.00001));
      expect(parsed2.lng, closeTo(151.2093, 0.00001));
      expect(parseLatLngQuery('not coords'), isNull);
      expect(parseLatLngQuery('95.0, 105.0'), isNull);
      expect(parseLatLngQuery('21.0, 190.0'), isNull);

      // Persistence & effectiveMiniMapCoords priority
      const customPinModel = SettingsModel(
        showWatermark: true,
        showMiniMap: true,
        miniMapShape: MiniMapShape.circle,
        miniMapPosition: WatermarkPosition.topRight,
        useCustomMapPin: true,
        customMapLatitude: 16.0544,
        customMapLongitude: 108.2022,
      );
      expect(customPinModel.hasCustomMapPin, isTrue);
      final fromMap = SettingsModel.fromMap(customPinModel.toMap());
      expect(fromMap.hasCustomMapPin, isTrue);
      expect(fromMap.customMapLatitude, closeTo(16.0544, 0.00001));
      expect(fromMap.customMapLongitude, closeTo(108.2022, 0.00001));

      await customPinModel.save();
      final reloaded = await SettingsModel.load();
      expect(reloaded.hasCustomMapPin, isTrue);
      expect(reloaded.customMapLatitude, closeTo(16.0544, 0.00001));
      expect(reloaded.customMapLongitude, closeTo(108.2022, 0.00001));

      // Custom pin overrides live GPS and works when GPS is null
      final overrideCoords = reloaded.effectiveMiniMapCoords(
        gpsLat: 21.0285,
        gpsLng: 105.8542,
      );
      expect(overrideCoords, isNotNull);
      expect(overrideCoords!.latitude, closeTo(16.0544, 0.00001));
      expect(overrideCoords.longitude, closeTo(108.2022, 0.00001));

      final noGpsCoords = reloaded.effectiveMiniMapCoords();
      expect(noGpsCoords, isNotNull);
      expect(noGpsCoords!.latitude, closeTo(16.0544, 0.00001));

      // Clearing falls back to live GPS
      final cleared = reloaded.copyWith(clearCustomMapPin: true);
      expect(cleared.hasCustomMapPin, isFalse);
      final fallbackCoords = cleared.effectiveMiniMapCoords(
        gpsLat: 21.0285,
        gpsLng: 105.8542,
      );
      expect(fallbackCoords!.latitude, closeTo(21.0285, 0.00001));
      expect(cleared.effectiveMiniMapCoords(), isNull);
      expect(cleared.effectiveMiniMapCoords(gpsLat: 0.0, gpsLng: 0.0), isNull);

      // StampStudio custom-settings detection + reset includes custom map pin
      const onlyCustomPin = SettingsModel(
        useCustomMapPin: true,
        customMapLatitude: 16.0544,
        customMapLongitude: 108.2022,
      );
      expect(StampStudioScreen.hasCustomStampSettings(onlyCustomPin), isTrue);

      // Watermark rendering works cleanly with position == null + custom pin
      final raw = img.Image(width: 360, height: 480);
      img.fill(raw, color: img.ColorRgb8(24, 34, 48));
      final rawJpg = Uint8List.fromList(img.encodeJpg(raw, quality: 88));
      for (final shape in [MiniMapShape.mistyCorner, MiniMapShape.circle]) {
        final out = await WatermarkService.instance.applyWatermarkToBytes(
          imageBytes: rawJpg,
          settings: customPinModel.copyWith(
            miniMapShape: shape,
            offlineMode: true,
          ),
          position: null,
          address: 'Đà Nẵng',
          timestamp: DateTime(2026, 12, 21, 14, 30),
        );
        expect(out.length, greaterThan(500));
      }
    },
  );

  testWidgets(
    'Stamp Studio custom map pin picker applies custom coordinates and resets back to live GPS',
    (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      _setViewport(tester, const Size(396, 858));
      await SettingsController.instance.updateSettings(
        showWatermark: true,
        showMiniMap: true,
        miniMapShape: MiniMapShape.roundedSquare,
        miniMapPosition: WatermarkPosition.topRight,
        clearCustomMapPin: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const StampStudioScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Scroll to the Custom Map Pin button inside Mini-Map section
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('studio_custom_map_pin_btn')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('studio_custom_map_pin_btn')),
          findsOneWidget);

      // Open interactive pin picker sheet
      await tester.tap(find.byKey(const ValueKey('studio_custom_map_pin_btn')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('custom_map_pin_picker_sheet')),
          findsOneWidget);

      // Enter Ho Chi Minh City coordinates and apply
      await tester.enterText(
        find.byKey(const ValueKey('custom_map_pin_search_field')),
        '10.7769, 106.7009',
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('custom_map_pin_go_btn')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('custom_map_pin_apply_btn')));
      await tester.pump(const Duration(milliseconds: 350));

      expect(SettingsController.instance.settings.hasCustomMapPin, isTrue);
      expect(SettingsController.instance.settings.customMapLatitude,
          closeTo(10.7769, 0.0001));
      expect(SettingsController.instance.settings.customMapLongitude,
          closeTo(106.7009, 0.0001));
      expect(find.byKey(const ValueKey('studio_reset_custom_map_pin_btn')),
          findsOneWidget);

      // Verify Studio live preview standalone map reflects the custom pin coords
      final previewMap = tester.widget<FulookStandaloneMiniMapWidget>(
        find.byKey(const ValueKey('studio_standalone_minimap_preview')),
      );
      expect(previewMap.latitude, closeTo(10.7769, 0.0001));
      expect(previewMap.longitude, closeTo(106.7009, 0.0001));

      // Reset directly via Studio default pill
      await tester
          .tap(find.byKey(const ValueKey('studio_reset_custom_map_pin_btn')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.hasCustomMapPin, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'Settings -> GPS Stamp custom map pin row sets pin, auto-enables Mini-Map, and resets to live GPS',
    (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      SharedPreferences.setMockInitialValues({
        'fulook_coach_seen_settings': true,
      });
      _setViewport(tester, const Size(396, 858));
      await SettingsController.instance.updateSettings(
        showWatermark: true,
        showMiniMap: false,
        clearCustomMapPin: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const SettingsScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Navigate into Tem GPS sub-screen
      await tester.tap(find.byKey(const ValueKey('settings_cat_stamp')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final mapPinRow = find.byKey(const ValueKey('settings_custom_map_pin_btn'));
      expect(mapPinRow, findsOneWidget);
      await tester.ensureVisible(mapPinRow);
      await tester.pump();
      await tester.tap(mapPinRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('custom_map_pin_picker_sheet')),
          findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('custom_map_pin_search_field')),
        '21.0285, 105.8542',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('custom_map_pin_go_btn')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('custom_map_pin_apply_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(SettingsController.instance.settings.hasCustomMapPin, isTrue);
      expect(SettingsController.instance.settings.showMiniMap, isTrue);
      expect(SettingsController.instance.settings.customMapLatitude,
          closeTo(21.0285, 0.0001));
      expect(SettingsController.instance.settings.customMapLongitude,
          closeTo(105.8542, 0.0001));

      // Reset via Settings inline Default button
      final resetBtn =
          find.byKey(const ValueKey('settings_reset_custom_map_pin_btn'));
      expect(resetBtn, findsOneWidget);
      await tester.tap(resetBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(SettingsController.instance.settings.hasCustomMapPin, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'Before-After Compare mode shows subtle preset sync prompt when Before photo has different stamp & map settings, applies on tap, and stays silent when already matching',
    (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      const sensorChannels = [
        'com.fulook.fulook/compass',
        'com.fulook.fulook/gnss',
        'com.fulook.fulook/level',
        'com.fulook.fulook/orientation',
        'com.fulook.fulook/env',
        'com.fulook.fulook/environment',
      ];
      for (final ch in sensorChannels) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
      }
      addTearDown(() {
        for (final ch in sensorChannels) {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(MethodChannel(ch), null);
        }
      });

      _setViewport(tester, const Size(396, 858));
      final tmpDir = Directory.systemTemp.createTempSync('fulook_cmp_preset_');
      addTearDown(() {
        try {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      // Create a sample Before photo + sidecar metadata with Technical style + Circle Mini-Map + Custom Pin
      final beforeFile = File('${tmpDir.path}/before_photo.jpg');
      final sampleImg = img.Image(width: 120, height: 160);
      img.fill(sampleImg, color: img.ColorRgb8(50, 70, 90));
      beforeFile.writeAsBytesSync(img.encodeJpg(sampleImg, quality: 85));

      const beforeSettings = SettingsModel(
        showWatermark: true,
        watermarkStyle: 2,
        watermarkPosition: WatermarkPosition.bottomRight,
        showMiniMap: true,
        miniMapShape: MiniMapShape.circle,
        miniMapPosition: WatermarkPosition.topLeft,
        useCustomMapPin: true,
        customMapLatitude: 16.0544,
        customMapLongitude: 108.2022,
        aspectRatio: CameraAspectRatio.ratio16_9,
      );
      final beforeMeta = MediaMetadata(
        timestamp: DateTime(2026, 12, 21, 9, 0),
        watermarkPosition: beforeSettings.watermarkPosition,
        watermarkStyle: beforeSettings.watermarkStyle,
        burnedIn: true,
        aspectRatio: beforeSettings.aspectRatio.displayName,
        stampSnapshot: beforeSettings.toStampAndMapSnapshot(),
      );
      File('${beforeFile.path}.meta.json')
          .writeAsStringSync(beforeMeta.toJson());
      // Prime metadata cache deterministically so test is immune to parallel CPU load
      await tester.runAsync(
        () => StorageService.instance.loadMediaMetadata(beforeFile),
      );

      // Current camera settings differ from Before photo
      await SettingsController.instance.updateSettings(
        showWatermark: true,
        watermarkStyle: 0,
        watermarkPosition: WatermarkPosition.bottomLeft,
        showMiniMap: false,
        miniMapShape: MiniMapShape.mistyCorner,
        clearCustomMapPin: true,
        aspectRatio: CameraAspectRatio.ratio4_3,
      );

      CameraScreenDebugBridge? bridge;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          navigatorObservers: [fulookRouteObserver],
          home: CameraScreen(
            key: UniqueKey(),
            debugBridgeCallback: (b) => bridge = b,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      bridge?.enableDemoMode();
      await tester.pump(const Duration(milliseconds: 150));

      // Load Before reference photo -> subtle prompt MUST appear
      bridge?.loadCompareReferenceForTest?.call(beforeFile.path);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.byKey(const ValueKey('compare_before_preset_prompt')),
        findsOneWidget,
      );

      // Tap Apply -> restores Before photo's stamp style, corner, Mini-Map shape/corner, custom pin & ratio
      await tester.tap(
        find.byKey(const ValueKey('compare_apply_before_preset_btn')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final applied = SettingsController.instance.settings;
      expect(applied.watermarkStyle, 2);
      expect(applied.watermarkPosition, WatermarkPosition.bottomRight);
      expect(applied.showMiniMap, isTrue);
      expect(applied.miniMapShape, MiniMapShape.circle);
      expect(applied.effectiveMiniMapPosition, WatermarkPosition.topLeft);
      expect(applied.hasCustomMapPin, isTrue);
      expect(applied.customMapLatitude, closeTo(16.0544, 0.0001));
      expect(applied.aspectRatio, CameraAspectRatio.ratio16_9);
      expect(
        find.byKey(const ValueKey('compare_before_preset_prompt')),
        findsNothing,
      );

      // Re-selecting the same Before photo now that settings already match -> MUST stay silent
      bridge?.loadCompareReferenceForTest?.call(beforeFile.path);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('compare_before_preset_prompt')),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
  );

  test(
    'AppUpdateService semver comparison & auto-download preference persistence',
    () async {
      AppUpdateService.instance.debugResetForTest();
      addTearDown(AppUpdateService.instance.debugResetForTest);

      expect(AppUpdateService.isNewerSemver('1.0.5', '1.0.4'), isTrue);
      expect(AppUpdateService.isNewerSemver('1.1.0', '1.0.9'), isTrue);
      expect(AppUpdateService.isNewerSemver('2.0.0', '1.9.9'), isTrue);
      expect(AppUpdateService.isNewerSemver('v1.0.5+14', '1.0.4'), isTrue);
      expect(AppUpdateService.isNewerSemver('1.0.4', '1.0.4'), isFalse);
      expect(AppUpdateService.isNewerSemver('1.0.3', '1.0.4'), isFalse);

      await AppUpdateService.instance.init();
      expect(AppUpdateService.instance.autoDownloadUpdates, isTrue);
      await AppUpdateService.instance.setAutoDownloadUpdates(false);
      expect(AppUpdateService.instance.autoDownloadUpdates, isFalse);

      AppUpdateService.instance.debugResetForTest();
      await AppUpdateService.instance.init();
      expect(AppUpdateService.instance.autoDownloadUpdates, isFalse);
    },
  );

  testWidgets(
    'AppVersionUpdateScreen renders live Flexible download progress, ready-to-install CTA, auto-update toggle, and Store shortcut cleanly',
    (tester) async {
      _setViewport(tester, const Size(396, 858));
      AppUpdateService.instance.debugResetForTest();
      final calls = <String>[];
      const updateCh = MethodChannel('com.fulook.fulook/app_update');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(updateCh, (call) async {
        calls.add(call.method);
        if (call.method == 'getAppBuildInfo') {
          return {
            'versionName': '1.0.4',
            'versionCode': 13,
            'installerPackage': 'com.android.vending',
          };
        }
        if (call.method == 'openStoreListing') return true;
        if (call.method == 'completeFlexibleUpdate') return true;
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(updateCh, null);
        AppUpdateService.instance.debugResetForTest();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const AppVersionUpdateScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('version_update_screen')), findsOneWidget);
      expect(find.text('v1.0.4 · Build 13'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('version_check_update_btn')),
        findsOneWidget,
      );

      // Simulate Flexible background download progress (Way 2)
      AppUpdateService.instance.debugSetStateForTest(
        status: AppUpdateStatus.downloading,
        bytesDownloaded: 15 * 1024 * 1024,
        totalBytesToDownload: 30 * 1024 * 1024,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.textContaining('50%'), findsOneWidget);

      // Simulate download finished -> emerald Restart & Install CTA appears
      AppUpdateService.instance.debugSetStateForTest(
        status: AppUpdateStatus.downloaded,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('version_install_update_btn')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('version_install_update_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(calls, contains('completeFlexibleUpdate'));

      // Toggle background auto-download switch & tap Google Play auto-update shortcut (Way 3)
      final autoSwitch = find.byKey(const ValueKey('version_auto_update_switch'));
      await tester.scrollUntilVisible(
        autoSwitch,
        140,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(autoSwitch);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(autoSwitch);
      await tester.pump(const Duration(milliseconds: 150));
      expect(AppUpdateService.instance.autoDownloadUpdates, isFalse);

      final storeBtn = find.byKey(const ValueKey('version_open_store_btn'));
      await tester.scrollUntilVisible(
        storeBtn,
        140,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(storeBtn);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(storeBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(calls, contains('openStoreListing'));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    },
  );
}
