import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/report_modal.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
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

  Directory? tempDir;
  String? clipboardText;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    tempDir = await Directory.systemTemp.createTemp('fulook_sha_ui_');
    clipboardText = null;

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

    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() async {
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
        address: 'Hoàn Kiếm, Hà Nội',
        projectName: 'DA-SHA256',
        inspectorName: 'KS. An',
        burnedIn: true,
      ),
    );
  }

  group('GalleryScreen SHA-256 Viewer & Batch Audit UI', () {
    testWidgets(
      'viewer displays verified -> fileTampered -> metadataTampered badges, copy sha256sum, and batch audit sheet',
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

        // Open batch audit sheet from Gallery header overflow menu (Pro feature)
        await ProService.instance.setProStatus(true);
        addTearDown(() => ProService.instance.setProStatus(false));
        final moreBtn = find.byKey(const ValueKey('gallery_more_menu_btn'));
        expect(moreBtn, findsOneWidget);
        await tester.tap(moreBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.text('Kiểm tra toàn vẹn SHA-256'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('Toàn vẹn: 1').evaluate().isNotEmpty) break;
        }

        expect(find.byKey(const ValueKey('batch_integrity_audit_sheet')), findsOneWidget);
        expect(find.text('Toàn vẹn: 1'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('batch_audit_copy_manifest_btn')));
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboardText, isNotNull);
        expect(clipboardText!.length, 64);

        // Close audit sheet
        await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('batch_integrity_audit_sheet')),
          matching: find.byIcon(Icons.close_rounded),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Open photo in viewer & expand Chi tiết & Thông số ảnh drawer
        final firstPhotoTile = find.byWidgetPredicate(
          (w) =>
              w is Hero &&
              w.tag is String &&
              (w.tag as String).startsWith('gallery_photo_'),
        );
        await tester.tap(firstPhotoTile.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(const ValueKey('viewer_header_more_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.text('Chi tiết & Thông số ảnh'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text('Toàn vẹn • Khớp SHA-256').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.byKey(const ValueKey('viewer_integrity_card')), findsOneWidget);
        expect(find.text('Toàn vẹn • Khớp SHA-256'), findsOneWidget);

        // Copy sha256sum
        final copyShaBtn = find.byKey(const ValueKey('viewer_copy_sha256_btn'));
        await tester.ensureVisible(copyShaBtn);
        await tester.pump();
        await tester.tap(copyShaBtn);
        await tester.pump(const Duration(milliseconds: 150));
        expect(clipboardText, contains('  '));

        // Tamper metadata sidecar on disk -> metadataTampered warning
        await tester.runAsync(() async {
          final metaFile = File('${saved!.path}.meta.json');
          final map = jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
          map['projectName'] = 'TAMPERED_PROJECT';
          await metaFile.writeAsString(jsonEncode(map));
          StorageService.instance.clearMemoryCacheForTest();
        });
        final verifyBtn = find.byKey(const ValueKey('viewer_verify_sha256_btn'));
        await tester.ensureVisible(verifyBtn);
        await tester.pump();
        await tester.tap(verifyBtn);
        await tester.pump(const Duration(milliseconds: 50));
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

        // Tamper file bytes on disk -> fileTampered warning
        await tester.runAsync(() async {
          final bytes = await saved!.readAsBytes();
          await saved.writeAsBytes([...bytes, 0x00, 0xFF]);
        });
        await tester.ensureVisible(verifyBtn);
        await tester.pump();
        await tester.tap(verifyBtn);
        await tester.pump(const Duration(milliseconds: 50));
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
