import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/report_modal.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/gallery/media_details_sheet.dart';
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
        key: UniqueKey(),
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

  Directory? tempDir;
  String? clipboardText;
  Map<String, dynamic>? openedMapArgs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'fulook_coach_seen_gallery': true,
      'fulook_coach_seen_settings': true,
      'fulook_coach_seen_offline_hub': true,
    });
    await SharedPreferences.getInstance();
    tempDir = await Directory.systemTemp.createTemp('fulook_sha_ui_');
    clipboardText = null;
    openedMapArgs = null;

    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/network',
      'com.fulook.fulook/app_update',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.fulook.fulook/integrity'),
      (MethodCall call) async {
        if (call.method == 'openMapCoordinates') {
          openedMapArgs = Map<String, dynamic>.from(call.arguments as Map);
          return true;
        }
        return null;
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.fulook.fulook/camera_lens'),
      (MethodCall call) async {
        switch (call.method) {
          case 'getVideoQualityCapabilities':
          case 'getHardwareFlashCapabilities':
          case 'getBackCameraFocalSpecs':
            return <String, dynamic>{};
          default:
            return null;
        }
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return tempDir!.path;
        }
        return tempDir!.path;
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map?;
          clipboardText = args?['text'] as String?;
        } else if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboardText ?? ''};
        }
        return null;
      },
    );

    await ProService.instance.setProStatus(false);
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() async {
    await ProService.instance.setProStatus(false);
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
      'com.fulook.fulook/integrity',
      'com.fulook.fulook/network',
      'com.fulook.fulook/app_update',
      'com.fulook.fulook/camera_lens',
      'plugins.flutter.io/path_provider',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    try {
      if (tempDir != null && tempDir!.existsSync()) {
        tempDir!.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  Future<File> createSavedPhoto(String name) async {
    final im = img.Image(width: 48, height: 36);
    img.fill(im, color: img.ColorRgba8(24, 144, 255, 255));
    final jpgBytes = Uint8List.fromList(img.encodeJpg(im));
    final raw = File('${tempDir!.path}/$name');
    await raw.writeAsBytes(jpgBytes);
    return StorageService.instance.savePhoto(
      raw,
      metadata: MediaMetadata(
        timestamp: DateTime(2026, 12, 8, 10, 0, 0),
        latitude: 21.0361,
        longitude: 105.7908,
        altitude: 18.5,
        accuracy: 6.0,
        heading: 90.0,
        address: 'Hoàn Kiếm, Hà Nội',
        projectName: 'DA-SHA256',
        inspectorName: 'KS. An',
        customNote: 'Kiểm tra cột mốc số 4',
        burnedIn: true,
      ),
    );
  }

  group('Clean Photo & Video Details UI (Integrity hidden from everyday view)', () {
    testWidgets(
      'viewer Photo Details shows tidy File/Location/Project cards with Copy & Open Maps and hides all SHA-256/integrity clutter',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final saved = await tester.runAsync(() => createSavedPhoto('src_1.jpg'));
        expect(saved, isNotNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const GalleryScreen(),
          ),
        );
        for (int i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }

        // Open photo in FullScreenPhotoViewer
        final firstPhotoTile = find.byWidgetPredicate(
          (w) =>
              w is Hero &&
              w.tag is String &&
              (w.tag as String).startsWith('gallery_photo_'),
        );
        await tester.tap(firstPhotoTile.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Viewer overflow menu hides Integrity Verification & SHA-256
        await tester.tap(find.byKey(const ValueKey('viewer_header_more_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Kiểm tra tính toàn vẹn'), findsNothing);
        expect(find.textContaining('SHA-256'), findsNothing);
        expect(find.byKey(const ValueKey('viewer_menu_details_btn')), findsOneWidget);

        // Open clean Photo Details sheet
        await tester.tap(find.byKey(const ValueKey('viewer_menu_details_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byKey(const ValueKey('media_details_sheet')), findsOneWidget);
        expect(find.byKey(const ValueKey('details_location_card')), findsOneWidget);
        expect(find.byKey(const ValueKey('details_project_note_card')), findsOneWidget);
        expect(find.text('Hoàn Kiếm, Hà Nội'), findsOneWidget);
        expect(find.text('DA-SHA256'), findsOneWidget);
        expect(find.text('KS. An'), findsOneWidget);
        expect(find.text('Kiểm tra cột mốc số 4'), findsOneWidget);

        // Integrity verification / SHA-256 clutter is completely hidden here
        expect(find.byKey(const ValueKey('viewer_integrity_card')), findsNothing);
        expect(find.byKey(const ValueKey('viewer_integrity_badge')), findsNothing);
        expect(find.byKey(const ValueKey('viewer_verify_sha256_btn')), findsNothing);
        expect(find.byKey(const ValueKey('viewer_copy_sha256_btn')), findsNothing);
        expect(find.text('Toàn vẹn • Khớp SHA-256'), findsNothing);
        expect(find.textContaining('Niêm phong'), findsNothing);
        expect(find.textContaining('HMAC'), findsNothing);

        // Copy coordinates works
        final copyCoordsBtn = find.byKey(const ValueKey('details_copy_coords_btn'));
        await tester.ensureVisible(copyCoordsBtn);
        await tester.tap(copyCoordsBtn);
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboardText, contains('21.0361'));

        // Open Maps triggers native openMapCoordinates
        final openMapBtn = find.byKey(const ValueKey('details_open_map_btn'));
        await tester.ensureVisible(openMapBtn);
        await tester.tap(openMapBtn);
        await tester.pump(const Duration(milliseconds: 150));
        expect(openedMapArgs, isNotNull);
        expect(openedMapArgs!['lat'], closeTo(21.0361, 0.0001));
        expect(openedMapArgs!['lng'], closeTo(105.7908, 0.0001));
      },
    );

    testWidgets(
      'MediaDetailsSheet renders Photo and Video cleanly with zero overflow across 320x568, 396x858, 858x396 and all 3 themes',
      (tester) async {
        final photoFile = await tester.runAsync(
          () => createSavedPhoto('layout_photo.jpg'),
        );
        final videoFile = File('${tempDir!.path}/clip_01.mp4');
        await tester.runAsync(() => videoFile.writeAsBytes([0, 1, 2, 3, 4]));

        final meta = MediaMetadata(
          timestamp: DateTime(2026, 12, 8, 14, 30, 0),
          latitude: 21.0361,
          longitude: 105.7908,
          altitude: 22.0,
          accuracy: 5.0,
          heading: 180.0,
          address: 'Số 12 Phố Hàng Đào, Quận Hoàn Kiếm, Thành phố Hà Nội',
          projectName: 'Khảo sát hiện trường A1',
          inspectorName: 'Nguyễn Văn A',
          customNote: 'Góc quay rõ nét',
          zoomLevel: 2.0,
          aspectRatio: '16:9',
          burnedIn: true,
        );

        const viewports = [
          (Size(320, 568), FulookThemeMode.soft),
          (Size(396, 858), FulookThemeMode.white),
          (Size(858, 396), FulookThemeMode.dark),
        ];

        for (final (vp, theme) in viewports) {
          _setViewport(tester, vp);

          // Photo details
          await _pumpNoOverflow(
            tester,
            Scaffold(
              body: MediaDetailsSheet(
                key: UniqueKey(),
                file: photoFile!,
                isVideo: false,
                metadata: meta,
                timestamp: meta.timestamp,
                fileSizeBytes: 2450000,
                coordinateFormat: CoordinateFormat.dec,
                onShare: () {},
                onEditNote: () {},
              ),
            ),
            themeMode: theme,
          );
          expect(find.text('Ảnh'), findsOneWidget);
          expect(find.byKey(const ValueKey('details_location_card')), findsOneWidget);
          expect(find.byKey(const ValueKey('details_project_note_card')), findsOneWidget);

          // Video details (without location/notes to verify conditional card hiding)
          await _pumpNoOverflow(
            tester,
            Scaffold(
              body: MediaDetailsSheet(
                key: UniqueKey(),
                file: videoFile,
                isVideo: true,
                metadata: null,
                timestamp: DateTime(2026, 12, 8, 15, 0, 0),
                fileSizeBytes: 8400000,
                videoDuration: const Duration(seconds: 42),
                videoResolution: const Size(1920, 1080),
                coordinateFormat: CoordinateFormat.dec,
                onShare: () {},
              ),
            ),
            themeMode: theme,
          );
          expect(find.text('Video'), findsOneWidget);
          expect(find.text('1920 × 1080'), findsOneWidget);
          expect(find.text('00:42'), findsOneWidget);
          expect(find.byKey(const ValueKey('details_location_card')), findsNothing);
          expect(find.byKey(const ValueKey('details_project_note_card')), findsNothing);
        }
      },
    );
  });

  group('Dedicated IntegrityVerifyScreen End-to-End', () {
    testWidgets(
      'dedicated Integrity Verification from Gallery verifies verified -> metadataTampered -> fileTampered, copies sha256sum, and runs Pro-gated batch audit',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final saved = await tester.runAsync(() => createSavedPhoto('verify_1.jpg'));
        expect(saved, isNotNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const GalleryScreen(),
          ),
        );
        for (int i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }

        // Open dedicated IntegrityVerifyScreen via Gallery overflow menu
        final moreBtn = find.byKey(const ValueKey('gallery_more_menu_btn'));
        expect(moreBtn, findsOneWidget);
        await tester.tap(moreBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final verifyMenuBtn = find.byKey(
          const ValueKey('gallery_open_integrity_verify_btn'),
        );
        expect(verifyMenuBtn, findsOneWidget);
        await tester.tap(verifyMenuBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(
          find.byKey(const ValueKey('integrity_verify_screen')),
          findsOneWidget,
        );

        // 1. Single File mode: select recent Fulook file -> Verified
        final recentRow = find.byKey(const ValueKey('integrity_recent_file_0'));
        expect(recentRow, findsOneWidget);
        await tester.tap(recentRow);
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('Toàn vẹn • Khớp SHA-256').evaluate().isNotEmpty) break;
        }
        expect(
          find.byKey(const ValueKey('integrity_single_result_card')),
          findsOneWidget,
        );
        expect(find.text('Toàn vẹn • Khớp SHA-256'), findsOneWidget);

        // Copy sha256sum
        final copyShaBtn = find.byKey(const ValueKey('integrity_copy_sha256_btn'));
        await tester.ensureVisible(copyShaBtn);
        await tester.tap(copyShaBtn);
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboardText, isNotNull);
        expect(clipboardText, contains('  '));

        // 2. Full Library tab: Free user gets Pro paywall, Pro user gets batch audit + manifest copy
        await tester.tap(find.byKey(const ValueKey('integrity_tab_library')));
        await tester.pump(const Duration(milliseconds: 250));
        final batchBtn = find.byKey(const ValueKey('integrity_batch_audit_btn'));
        expect(batchBtn, findsOneWidget);
        await tester.tap(batchBtn);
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

        await ProService.instance.setProStatus(true);
        await tester.tap(batchBtn);
        for (int i = 0; i < 25; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('Toàn vẹn: 1').evaluate().isNotEmpty) break;
        }
        expect(find.text('Toàn vẹn: 1'), findsOneWidget);

        clipboardText = null;
        await tester.tap(
          find.byKey(const ValueKey('integrity_batch_copy_manifest_btn')),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboardText, isNotNull);
        expect(clipboardText!.length, 64);

        clipboardText = null;
        await tester.tap(
          find.byKey(const ValueKey('integrity_batch_copy_sha256sum_btn')),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboardText, isNotNull);
        expect(clipboardText, contains('  '));

        // Tap per-file audit result to jump back to Single File inspection
        await tester.tap(find.byKey(const ValueKey('integrity_batch_item_0')));
        await tester.pump(const Duration(milliseconds: 250));

        // 3. Tamper metadata sidecar on disk -> metadataTampered warning
        await tester.runAsync(() async {
          final metaFile = File('${saved!.path}.meta.json');
          final map =
              jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
          map['projectName'] = 'TAMPERED_PROJECT';
          await metaFile.writeAsString(jsonEncode(map));
          StorageService.instance.clearMemoryCacheForTest();
        });
        final reverifyBtn = find.byKey(const ValueKey('integrity_reverify_btn'));
        await tester.ensureVisible(reverifyBtn);
        await tester.tap(reverifyBtn);
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('Cảnh báo: Metadata không khớp').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('Cảnh báo: Metadata không khớp'), findsWidgets);

        // 4. Tamper file bytes on disk -> fileTampered warning
        await tester.runAsync(() async {
          final bytes = await saved!.readAsBytes();
          await saved.writeAsBytes([...bytes, 0x00, 0xFF]);
        });
        await tester.ensureVisible(reverifyBtn);
        await tester.tap(reverifyBtn);
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('Cảnh báo: File đã bị sửa đổi!').evaluate().isNotEmpty) {
            break;
          }
        }
        expect(find.text('Cảnh báo: File đã bị sửa đổi!'), findsWidgets);
      },
    );

    testWidgets(
      'SettingsScreen and OfflineHubScreen navigate cleanly to dedicated IntegrityVerifyScreen without overflow on compact screens',
      (tester) async {
        _setViewport(tester, const Size(320, 568));
        await _pumpNoOverflow(
          tester,
          const SettingsScreen(),
          themeMode: FulookThemeMode.soft,
        );

        final scrollable = find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last;
        final securityRow = find.byKey(
          const ValueKey('settings_loc_security_row'),
        );
        await tester.scrollUntilVisible(
          securityRow,
          160.0,
          scrollable: scrollable,
        );
        await tester.pump();
        expect(securityRow, findsOneWidget);
        await tester.tap(securityRow);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey('integrity_verify_screen')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Also check OfflineHubScreen entry
        await _pumpNoOverflow(
          tester,
          const OfflineHubScreen(initialSection: OfflineHubSection.integrity),
          themeMode: FulookThemeMode.dark,
        );
        final openBtn = find.byKey(
          const ValueKey('hub_open_integrity_screen_btn'),
        );
        expect(openBtn, findsOneWidget);
        await tester.tap(openBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey('integrity_verify_screen')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('OfflineHubScreen, ReportModal & SettingsScreen SHA-256 UI', () {
    testWidgets('OfflineHubScreen runs library SHA-256 audit cleanly', (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      _setViewport(tester, const Size(320, 568));
      await tester.runAsync(() => createSavedPhoto('hub_1.jpg'));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const OfflineHubScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.byType(Scrollable).first;
      final auditBtn = find.byKey(const ValueKey('hub_integrity_audit_btn'));
      await tester.scrollUntilVisible(auditBtn, 180.0, scrollable: scrollable);
      await tester.pump();
      await tester.tap(auditBtn);
      for (int i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        if (find.text('Toàn vẹn: 1').evaluate().isNotEmpty) break;
      }
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Toàn vẹn: 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('hub_copy_manifest_btn')), findsOneWidget);
    });

    testWidgets('OfflineReportModal shows pre-export integrity summary & item SHA-256 without overflow', (tester) async {
      _setViewport(tester, const Size(320, 568));
      final saved = await tester.runAsync(() => createSavedPhoto('rep_1.jpg'));
      final meta = await tester.runAsync(
        () => StorageService.instance.loadMediaMetadata(saved!),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: OfflineReportModal(
            projectName: 'DA-SHA256',
            items: [ReportEvidenceItem(file: saved!, metadata: meta)],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('report_integrity_summary')), findsOneWidget);
      expect(find.text('Niêm phong SHA-256 (1/1)'), findsOneWidget);
      expect(find.byKey(const ValueKey('report_item_sha_0')), findsOneWidget);
    });
  });
}
