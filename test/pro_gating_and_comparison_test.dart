import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/scan_review_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/settings/fulook_pro_comparison_screen.dart';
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

Uint8List _samplePngBytes() {
  final sample = img.Image(width: 120, height: 160);
  img.fill(sample, color: img.ColorRgb8(245, 245, 245));
  return Uint8List.fromList(img.encodePng(sample));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mockChannels = [
    'com.fulook.fulook/compass',
    'com.fulook.fulook/gnss',
    'com.fulook.fulook/level',
    'com.fulook.fulook/env',
    'com.fulook.fulook/environment',
    'com.fulook.fulook/orientation',
    'com.fulook.fulook/integrity',
    'com.fulook.fulook/network',
    'com.fulook.fulook/app_update',
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'fulook_coach_seen_settings': true,
      'fulook_coach_seen_stamp_studio': true,
      'fulook_coach_seen_offline_hub': true,
      'fulook_coach_seen_scan_review': true,
    });
    await SharedPreferences.getInstance();
    for (final ch in mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    await ProService.instance.setProStatus(false);
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugSetGnssSnapshotForTest(const GnssSnapshot());
    LocationService.instance.debugResetSavedPlacesForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
    await SettingsController.instance.setLanguage(AppLanguage.vi);
  });

  tearDown(() async {
    await ProService.instance.setProStatus(false);
    for (final ch in mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('Pro lock restoration & single source of truth', () {
    test('temporaryTesterUnlockAllPro is disabled and Free defaults to locked', () {
      expect(ProService.temporaryTesterUnlockAllPro, isFalse);
      expect(ProService.instance.isPro, isFalse);
      expect(ProService.instance.hasPaidPro, isFalse);
    });

    test('ProService.hasProOnlyStampSettings flags every Pro stamp capability', () {
      expect(ProService.hasProOnlyStampSettings(const SettingsModel()), isFalse);
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showWatermark: false),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showDateTime: false),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showAddress: false),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showAppName: false),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showHash: false),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showMiniMap: true),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(customDateTimeMs: 1700000000000),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(useCustomAddress: true, customAddress: 'Site A'),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(
            useCustomMapPin: true,
            customMapLatitude: 21.0285,
            customMapLongitude: 105.8542,
          ),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(showSensorData: true),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(customLogoBase64: 'YWJj'),
        ),
        isTrue,
      );
      expect(
        ProService.hasProOnlyStampSettings(
          const SettingsModel(saveOriginal: true),
        ),
        isTrue,
      );
    });
  });

  group('Settings root Pro card vs compact paywall everywhere else', () {
    testWidgets(
      'tapping Settings root Pro card opens full-screen Free vs Pro comparison with all categories and working filters',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const SettingsScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const ValueKey('settings_pro_card')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('settings_pro_card')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Opens full-screen Pro screen (NOT the compact bottom-sheet paywall)
        expect(
          find.byKey(const ValueKey('pro_full_comparison_screen')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);
        expect(find.byKey(const ValueKey('pro_highlights_card')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pro_full_plans_section')),
          findsOneWidget,
        );

        final catalog = FulookProComparisonScreen.buildCatalog();
        expect(catalog.length, 5);
        final totalFeatures =
            catalog.expand((c) => c.items).length;
        expect(totalFeatures, greaterThanOrEqualTo(15));

        // Expand the collapsible detailed Free vs Pro comparison table
        final toggleBtn = find.byKey(
          const ValueKey('pro_toggle_full_matrix_btn'),
        );
        await tester.scrollUntilVisible(
          toggleBtn,
          180.0,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(toggleBtn);
        await tester.pumpAndSettle();

        // Verify filter tabs switch cleanly without overflow
        await tester.tap(find.byKey(const ValueKey('pro_filter_pro_only')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const ValueKey('pro_filter_free_only')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const ValueKey('pro_filter_all')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('pro_full_upgrade_btn')), findsOneWidget);
      },
    );

    testWidgets(
      'full-screen comparison renders cleanly on compact 320x568 viewport with zero overflow',
      (tester) async {
        _setViewport(tester, const Size(320, 568));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.dark),
            home: const FulookProComparisonScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const ValueKey('pro_full_comparison_screen')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Free user can open interactive Custom Map Pin picker in Settings to preview before buying',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const SettingsScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.byKey(const ValueKey('settings_cat_stamp')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        await tester.tap(find.byKey(const ValueKey('settings_custom_map_pin_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Opens interactive map pin picker for live preview instead of immediately blocking
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);
        expect(
          find.byKey(const ValueKey('pro_full_comparison_screen')),
          findsNothing,
        );
      },
    );
  });

  group('Smart Try-Before-You-Buy Pro preview & strict capture/export gating', () {
    testWidgets(
      'Free user can preview Mini-Map & Pressure/Temp live in StampStudioScreen with Pro Preview banner & 1-tap Free revert',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const StampStudioScreen(initialTab: 0),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        final miniMapTitle = find.text('Bản đồ mini trên tem');
        await tester.scrollUntilVisible(
          miniMapTitle,
          180.0,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(miniMapTitle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Mini-map turns ON for live preview without blocking immediately
        expect(SettingsController.instance.settings.showMiniMap, isTrue);
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);
        expect(
          find.byKey(const ValueKey('studio_pro_preview_banner')),
          findsOneWidget,
        );

        // Data tab sensor switch also enables live preview
        await tester.tap(find.text('Dữ liệu'));
        await tester.pump(const Duration(milliseconds: 250));

        final sensorTitle = find.text('Áp suất / Nhiệt độ');
        await tester.scrollUntilVisible(
          sensorTitle,
          180.0,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        final sw = find.descendant(
          of: find.ancestor(of: sensorTitle, matching: find.byType(Row)).first,
          matching: find.byType(FulookIosSwitch),
        );
        await tester.tap(sw);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(SettingsController.instance.settings.showSensorData, isTrue);
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);

        // 1-tap "Tắt Pro" reverts all Pro preview toggles cleanly
        await tester.tap(
          find.byKey(const ValueKey('studio_revert_pro_preview_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(SettingsController.instance.settings.showMiniMap, isFalse);
        expect(SettingsController.instance.settings.showSensorData, isFalse);
        expect(
          find.byKey(const ValueKey('studio_pro_preview_banner')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'Free user can preview hidden GPS stamp in ScanReviewScreen, but Save, Add Page, and Export PDF are strictly gated',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final docBytes = _samplePngBytes();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: ScanReviewScreen(
              initialImageBytes: docBytes,
              preProcessedBytes: docBytes,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        // 1. Turning GPS stamp OFF lets user preview clean scan without blocking immediately
        expect(find.byKey(const ValueKey('scan_footer_preview')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('scan_toggle_gps_stamp_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);
        expect(find.byKey(const ValueKey('scan_footer_preview')), findsNothing);

        // 2. Trying to SAVE without GPS stamp blocks & opens paywall with 1-tap Free fallback
        await tester.tap(find.byKey(const ValueKey('scan_save_images_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pro_paywall_revert_free_btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('pro_paywall_revert_free_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('scan_footer_preview')), findsOneWidget);

        // 3. "+ Add page" requires Pro
        await tester.tap(find.byKey(const ValueKey('scan_add_page_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // 4. "Export PDF" requires Pro
        await tester.tap(find.byKey(const ValueKey('scan_export_pdf_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsOneWidget);
      },
    );

    testWidgets(
      'Free user sees Pro lock for GNSS Skyplot and Batch SHA-256 Audit in OfflineHubScreen',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const OfflineHubScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        // Live Skyplot radar is Pro-locked for Free users
        final skyLock = find.byKey(const ValueKey('hub_gnss_skyplot_pro_lock'));
        expect(skyLock, findsOneWidget);
        await tester.tap(skyLock);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('pro_paywall_sheet')),
            matching: find.byIcon(Icons.close_rounded),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);

        // Batch SHA-256 library audit button requires Pro
        final auditBtn = find.byKey(const ValueKey('hub_integrity_audit_btn'));
        await tester.scrollUntilVisible(
          auditBtn,
          180.0,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(auditBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsOneWidget);
      },
    );

    testWidgets(
      'Free user can preview Before-After Compare Pro Mini-Map preset live, and Shutter strictly blocks capture with 1-tap Free revert',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final tmpDir = Directory.systemTemp.createTempSync('fulook_free_cmp_');
        addTearDown(() {
          try {
            if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final beforeFile = File('${tmpDir.path}/before_pro.jpg');
        beforeFile.writeAsBytesSync(_samplePngBytes());
        const beforeSettings = SettingsModel(
          showWatermark: true,
          watermarkStyle: 2,
          showMiniMap: true,
          miniMapShape: MiniMapShape.circle,
          useCustomMapPin: true,
          customMapLatitude: 16.0544,
          customMapLongitude: 108.2022,
        );
        final beforeMeta = MediaMetadata(
          timestamp: DateTime(2026, 12, 21, 9, 0),
          watermarkPosition: beforeSettings.watermarkPosition,
          watermarkStyle: beforeSettings.watermarkStyle,
          burnedIn: true,
          stampSnapshot: beforeSettings.toStampAndMapSnapshot(),
        );
        File('${beforeFile.path}.meta.json')
            .writeAsStringSync(beforeMeta.toJson());
        await tester.runAsync(
          () => StorageService.instance.loadMediaMetadata(beforeFile),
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

        bridge?.loadCompareReferenceForTest?.call(beforeFile.path);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const ValueKey('compare_before_preset_prompt')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('compare_apply_before_preset_btn')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Pro Mini-Map & Custom Map Pin load into live viewfinder preview with Pro Preview pill
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsNothing);
        expect(SettingsController.instance.settings.showMiniMap, isTrue);
        expect(SettingsController.instance.settings.hasCustomMapPin, isTrue);
        expect(
          find.byKey(const ValueKey('camera_pro_preview_pill')),
          findsOneWidget,
        );

        // Pressing Shutter MUST block capture and open compact paywall with 1-tap Free revert
        await tester.tap(find.byKey(const ValueKey('camera_shutter_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const ValueKey('pro_paywall_sheet')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pro_paywall_revert_free_btn')),
          findsOneWidget,
        );

        // Tapping "Tắt tính năng Pro để chụp Miễn phí" reverts settings cleanly
        await tester.tap(
          find.byKey(const ValueKey('pro_paywall_revert_free_btn')),
        );
        await tester.pumpAndSettle();
        expect(SettingsController.instance.settings.showMiniMap, isFalse);
        expect(SettingsController.instance.settings.hasCustomMapPin, isFalse);
        expect(
          find.byKey(const ValueKey('camera_pro_preview_pill')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      },
    );
  });

  group('ProService entitlement reconciliation & expiry revocation', () {
    test(
      'retains active subscription, revokes expired/refunded subscription online, and preserves Pro offline',
      () async {
        await ProService.instance.setProStatus(false);
        expect(ProService.instance.isPro, isFalse);

        // 1. Active monthly subscription unlocks Pro and records SKU
        await ProService.instance.reconcileEntitlementsFromActiveSkus(
          const [ProService.skuMonthly],
          verifiedOnline: true,
        );
        expect(ProService.instance.isPro, isTrue);
        expect(ProService.instance.activeProSku, ProService.skuMonthly);

        // 2. Offline / failed Store check MUST NOT revoke cached Pro
        await ProService.instance.reconcileEntitlementsFromActiveSkus(
          const <String>[],
          verifiedOnline: false,
        );
        expect(ProService.instance.isPro, isTrue);
        expect(ProService.instance.activeProSku, ProService.skuMonthly);

        // 3. Authoritative empty Store response (expired/cancelled/refunded) revokes Pro
        await ProService.instance.reconcileEntitlementsFromActiveSkus(
          const <String>[],
          verifiedOnline: true,
        );
        expect(ProService.instance.isPro, isFalse);
        expect(ProService.instance.activeProSku, isNull);

        // 4. Higher-tier lifetime SKU takes precedence when multiple active SKUs exist
        await ProService.instance.reconcileEntitlementsFromActiveSkus(
          const [ProService.skuMonthly, ProService.skuLifetime],
          verifiedOnline: true,
        );
        expect(ProService.instance.isPro, isTrue);
        expect(ProService.instance.activeProSku, ProService.skuLifetime);

        // Cleanup
        await ProService.instance.setProStatus(false);
      },
    );
  });
}
