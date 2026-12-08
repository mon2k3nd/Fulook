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

        // Open batch audit sheet from Gallery header
        final auditBtn = find.byKey(const ValueKey('gallery_integrity_audit_btn'));
        expect(auditBtn, findsOneWidget);
        await tester.tap(auditBtn);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));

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
        await tester.pump(const Duration(milliseconds: 250));

        // Open photo in viewer & expand Thông số drawer
        await tester.tap(find.byType(GridTile).first);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Thông số'));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('viewer_integrity_card')), findsOneWidget);
        expect(find.text('Toàn vẹn • Khớp SHA-256'), findsOneWidget);

        // Copy sha256sum
        await tester.tap(find.byKey(const ValueKey('viewer_copy_sha256_btn')));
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
        await tester.tap(find.byKey(const ValueKey('viewer_verify_sha256_btn')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Cảnh báo: Metadata không khớp'), findsWidgets);

        // Tamper file bytes on disk -> fileTampered warning
        await tester.runAsync(() async {
          final bytes = await saved!.readAsBytes();
          await saved.writeAsBytes([...bytes, 0x00, 0xFF]);
        });
        await tester.tap(find.byKey(const ValueKey('viewer_verify_sha256_btn')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Cảnh báo: File đã bị sửa đổi!'), findsWidgets);
      },
    );
  });

  group('OfflineHubScreen, ReportModal & SettingsScreen SHA-256 UI', () {
    testWidgets('OfflineHubScreen runs library SHA-256 audit cleanly', (tester) async {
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
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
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

    testWidgets('SettingsScreen toggles Niêm phong SHA-256 trên tem and updates preview', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: const SettingsScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      final scrollable = find.byType(Scrollable).first;
      final hashRow = find.text('Niêm phong SHA-256 trên tem');
      await tester.scrollUntilVisible(hashRow, 150.0, scrollable: scrollable);
      await tester.pump();

      final sw = find.descendant(
        of: find.ancestor(of: hashRow, matching: find.byType(Row)).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(sw);
      await tester.pump(const Duration(milliseconds: 250));

      expect(SettingsController.instance.settings.showHash, isTrue);
      expect(find.text('Niêm phong SHA-256: Bật'), findsOneWidget);
      expect(find.text('SHA-256'), findsOneWidget);
    });
  });
}
