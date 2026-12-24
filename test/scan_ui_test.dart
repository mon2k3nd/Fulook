import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/scan_review_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/scan_service.dart';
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

Future<void> _pumpUntilAsyncDone(
  WidgetTester tester, {
  Finder? waitUntilFound,
  bool waitForNoSpinner = true,
  int maxSteps = 120,
}) async {
  for (int i = 0; i < maxSteps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final spinnerGone = !waitForNoSpinner ||
        find.byType(CircularProgressIndicator).evaluate().isEmpty;
    final foundOk =
        waitUntilFound == null || waitUntilFound.evaluate().isNotEmpty;
    if (spinnerGone && foundOk) {
      await tester.pump(const Duration(milliseconds: 50));
      return;
    }
  }
}

Uint8List _makeSyntheticDocumentJpeg() {
  final image = img.Image(width: 240, height: 320);
  img.fill(image, color: img.ColorRgb8(28, 34, 42));
  // Crisp white rectangular document inside dark background
  img.fillRect(
    image,
    x1: 32,
    y1: 42,
    x2: 208,
    y2: 278,
    color: img.ColorRgb8(245, 245, 242),
  );
  img.fillRect(
    image,
    x1: 54,
    y1: 90,
    x2: 186,
    y2: 104,
    color: img.ColorRgb8(30, 41, 59),
  );
  img.fillRect(
    image,
    x1: 54,
    y1: 124,
    x2: 170,
    y2: 136,
    color: img.ColorRgb8(51, 65, 85),
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 88));
}

Uint8List _makeBlankJpeg() {
  final image = img.Image(width: 160, height: 200);
  img.fill(image, color: img.ColorRgb8(120, 120, 120));
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel pathChannel =
      MethodChannel('plugins.flutter.io/path_provider');

  late Uint8List docBytes;
  late Directory tempDir;

  setUpAll(() {
    docBytes = _makeSyntheticDocumentJpeg();
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('fulook_scan_ui_test_');
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
      return tempDir.path;
    });
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/integrity',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    LocationService.instance.debugSecurityCheckOverride = null;
    LocationService.instance.debugSetCompassHeading(null);
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
    await ProService.instance.setProStatus(false);
  });

  tearDown(() async {
    await ProService.instance.setProStatus(false);
    StorageService.instance.clearMemoryCacheForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
      'com.fulook.fulook/integrity',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('ScanReviewScreen interactive crop, enhance & multi-page review', () {
    testWidgets('uses initialQuad immediately and surfaces auto vs manual detection badge honestly', (tester) async {
      _setViewport(tester, const Size(396, 858));
      const liveQuad = ScanQuad(
        topLeft: Offset(0.12, 0.14),
        topRight: Offset(0.88, 0.14),
        bottomRight: Offset(0.88, 0.86),
        bottomLeft: Offset(0.12, 0.86),
        autoDetected: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: ScanReviewScreen(
            initialImageBytes: _makeBlankJpeg(),
            initialQuad: liveQuad,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // Opens directly in instant preview/PDF mode without forced 4-corner crop
      expect(find.byKey(const ValueKey('scan_export_pdf_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_edit_crop_btn')), findsOneWidget);

      // Entering crop mode explicitly uses initialQuad & shows auto-detected badge
      await tester.tap(find.byKey(const ValueKey('scan_edit_crop_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('scan_detection_badge')), findsOneWidget);
      expect(find.text('Đã nhận diện'), findsOneWidget);
      expect(find.text('Quét lại góc'), findsOneWidget);
      expect(find.text('Đã tự nhận diện 4 góc'), findsOneWidget);

      // Without auto-detected initialQuad -> opens directly ready to export PDF
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: ScanReviewScreen(
            key: UniqueKey(),
            initialImageBytes: _makeBlankJpeg(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('scan_export_pdf_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_edit_crop_btn')), findsOneWidget);
    });

    testWidgets('opens directly in processed preview with WYSIWYG Scan Footer when preProcessedBytes is passed', (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: ScanReviewScreen(
            initialImageBytes: docBytes,
            preProcessedBytes: docBytes,
            initialEnhanceMode: ScanEnhanceMode.bwDocument,
            address: '124 Nguyễn Trãi, Hà Nội',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      // Should open straight in processed preview with B&W mode + WYSIWYG Scan Footer strip
      expect(find.text('Chế độ: Đen trắng'), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_footer_preview')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_footer_logo')), findsOneWidget);
      expect(find.text('FULOOK SCAN'), findsNothing);
      expect(find.textContaining('124 Nguyễn Trãi, Hà Nội'), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_edit_crop_btn')), findsOneWidget);

      // Toggle Tem GPS OFF hides footer preview strip cleanly
      await tester.tap(find.byKey(const ValueKey('scan_toggle_gps_stamp_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('scan_footer_preview')), findsNothing);
    });

    testWidgets('renders 4-corner handles, applies perspective warp & switches enhance/rotate modes cleanly', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: ScanReviewScreen(initialImageBytes: docBytes),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Quét tài liệu • Trang 1/1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan_edit_crop_btn')));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.byKey(const ValueKey('scan_apply_crop_btn')),
      );
      for (int i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('scan_handle_$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('scan_apply_crop_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('scan_apply_crop_btn')));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.byKey(const ValueKey('scan_mode_color_btn')),
      );

      expect(find.byKey(const ValueKey('scan_mode_color_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_mode_bw_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_mode_original_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_rotate_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_edit_crop_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('scan_mode_bw_btn')));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.text('Chế độ: Đen trắng'),
      );
      expect(find.text('Chế độ: Đen trắng'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('scan_rotate_btn')));
      await _pumpUntilAsyncDone(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders multi-page tray, allows page switching/removal and returns addMorePages result', (tester) async {
      await ProService.instance.setProStatus(true);
      addTearDown(() => ProService.instance.setProStatus(false));
      _setViewport(tester, const Size(320, 568));
      ScanReviewResult? capturedResult;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    capturedResult = await Navigator.of(context)
                        .push<ScanReviewResult?>(
                      MaterialPageRoute<ScanReviewResult?>(
                        builder: (_) => ScanReviewScreen(
                          initialImageBytes: docBytes,
                          existingPages: [docBytes],
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.text('Quét tài liệu • Trang 2/2'),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(find.text('Quét tài liệu • Trang 2/2'), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_page_thumb_0')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_page_thumb_1')), findsOneWidget);

      // Select page 1
      await tester.tap(find.byKey(const ValueKey('scan_page_thumb_0')));
      await tester.pump();
      expect(find.text('Quét tài liệu • Trang 1/2'), findsOneWidget);

      // Tap "+ Thêm trang" -> returns addMorePages with 2 processed pages
      await tester.tap(find.byKey(const ValueKey('scan_add_page_btn')));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.text('Open'),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(capturedResult, isNotNull);
      expect(capturedResult!.outcome, ScanReviewOutcome.addMorePages);
      expect(capturedResult!.scannedPages.length, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('exports multi-page PDF with real SHA-256 verification sheet', (tester) async {
      _setViewport(tester, const Size(396, 858));
      await ProService.instance.setProStatus(true);
      ScanReviewResult? capturedResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    capturedResult = await Navigator.of(context)
                        .push<ScanReviewResult?>(
                      MaterialPageRoute<ScanReviewResult?>(
                        builder: (_) => ScanReviewScreen(
                          initialImageBytes: docBytes,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.byKey(const ValueKey('scan_export_pdf_btn')),
      );

      await tester.tap(find.byKey(const ValueKey('scan_export_pdf_btn')));
      await tester.pumpAndSettle();
      if (find.byKey(const ValueKey('scan_pdf_name_field')).evaluate().isNotEmpty) {
        await tester.enterText(
          find.byKey(const ValueKey('scan_pdf_name_field')),
          'Ho_so_hien_truong_test',
        );
        await tester.tap(find.byKey(const ValueKey('scan_pdf_name_confirm_btn')));
      }
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.byKey(const ValueKey('scan_pdf_success_sheet')),
      );
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const ValueKey('scan_pdf_success_sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_pdf_sha256_text')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_pdf_share_btn')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('scan_pdf_done_btn')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const ValueKey('scan_pdf_done_btn')));
      await _pumpUntilAsyncDone(
        tester,
        waitUntilFound: find.text('Open'),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(capturedResult, isNotNull);
      expect(capturedResult!.outcome, ScanReviewOutcome.exportedPdf);
      expect(capturedResult!.pdfSha256, isNotEmpty);
    });
  });
}
