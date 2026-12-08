import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/scan_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

/// Build a synthetic camera frame with a bright tilted/perspective paper sheet
/// containing dark mock text lines and a red stamp against a dark wooden desk.
Uint8List _buildSyntheticDocumentScene({
  int width = 320,
  int height = 420,
  bool includePaper = true,
  bool includeShadowGradient = false,
}) {
  final image = img.Image(width: width, height: height, numChannels: 3);

  // Dark textured desk surface
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final grain = ((x * 7 + y * 13) % 10) - 5;
      image.setPixelRgb(
        x,
        y,
        (36 + grain).clamp(0, 255),
        (42 + grain).clamp(0, 255),
        (52 + grain).clamp(0, 255),
      );
    }
  }

  if (includePaper) {
    // Tilted perspective trapezoid inside image
    // TL=(0.18, 0.14), TR=(0.84, 0.18), BR=(0.88, 0.86), BL=(0.12, 0.82)
    final p0 = Offset(0.18 * width, 0.14 * height);
    final p1 = Offset(0.84 * width, 0.18 * height);
    final p2 = Offset(0.88 * width, 0.86 * height);
    final p3 = Offset(0.12 * width, 0.82 * height);

    bool insideQuad(double x, double y) {
      final pts = [p0, p1, p2, p3];
      for (int i = 0; i < 4; i++) {
        final a = pts[i];
        final b = pts[(i + 1) % 4];
        final cross = (b.dx - a.dx) * (y - a.dy) - (b.dy - a.dy) * (x - a.dx);
        if (cross < 0) return false;
      }
      return true;
    }

    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        if (!insideQuad(x + 0.5, y + 0.5)) continue;

        double shade = 1.0;
        if (includeShadowGradient) {
          shade = 0.65 + 0.35 * (x / width);
        }

        int r = (242 * shade).round();
        int g = (244 * shade).round();
        int b = (247 * shade).round();

        // Draw crisp dark horizontal text bars inside central region
        final nx = (x - 0.25 * width) / (0.55 * width);
        final ny = (y - 0.25 * height) / (0.50 * height);
        if (nx > 0.05 && nx < 0.90 && ny > 0.05 && ny < 0.90) {
          if ((y % 28) >= 6 && (y % 28) <= 10 && x < width * 0.72) {
            r = (26 * shade).round();
            g = (32 * shade).round();
            b = (44 * shade).round();
          }
        }

        // Red circular approval stamp near bottom-right of paper
        final dx = x - 0.72 * width;
        final dy = y - 0.70 * height;
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist >= 10 && dist <= 16) {
          r = (205 * shade).round();
          g = (38 * shade).round();
          b = (38 * shade).round();
        }

        image.setPixelRgb(
          x,
          y,
          r.clamp(0, 255),
          g.clamp(0, 255),
          b.clamp(0, 255),
        );
      }
    }
  }

  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel pathChannel =
      MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('fulook_scan_test_');
    SharedPreferences.setMockInitialValues({});
    StorageService.instance.clearMemoryCacheForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return tempDir.path;
      }
      return tempDir.path;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    StorageService.instance.clearMemoryCacheForTest();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('ScanQuad geometry & homography math', () {
    test('defaultInset is strictly convex and clamped inside [0..1]', () {
      const quad = ScanQuad.defaultInset;
      expect(quad.autoDetected, isFalse);
      expect(quad.isConvex, isTrue);
      expect(quad.normalizedArea, closeTo(0.84 * 0.76, 1e-6));
      expect(quad.clamped(), equals(quad));
    });

    test('rejects bow-tie self-intersecting quad as non-convex', () {
      const bowtie = ScanQuad(
        topLeft: Offset(0.1, 0.1),
        topRight: Offset(0.9, 0.9),
        bottomRight: Offset(0.9, 0.1),
        bottomLeft: Offset(0.1, 0.9),
      );
      expect(bowtie.isConvex, isFalse);
    });

    test('orders unordered quad corners clockwise as TL, TR, BR, BL', () {
      final ordered = ScanService.orderCornersClockwise(const [
        Offset(0.88, 0.85),
        Offset(0.12, 0.15),
        Offset(0.10, 0.82),
        Offset(0.84, 0.18),
      ]);
      expect(ordered.topLeft, const Offset(0.12, 0.15));
      expect(ordered.topRight, const Offset(0.84, 0.18));
      expect(ordered.bottomRight, const Offset(0.88, 0.85));
      expect(ordered.bottomLeft, const Offset(0.10, 0.82));
      expect(ordered.isConvex, isTrue);
    });

    test('computeTargetSize preserves quad aspect ratio and caps maxDimension', () {
      const a4Like = ScanQuad(
        topLeft: Offset(0.15, 0.10),
        topRight: Offset(0.85, 0.10),
        bottomRight: Offset(0.85, 0.90),
        bottomLeft: Offset(0.15, 0.90),
      );
      final size = ScanService.computeTargetSize(a4Like, 1000, 1250);
      expect(size.width, 700);
      expect(size.height, 1000);

      final capped = ScanService.computeTargetSize(
        ScanQuad.fullFrame,
        4000,
        3000,
        maxDimension: 2048,
      );
      expect(capped.width, 2048);
      expect(capped.height, 1536);
    });

    test('solveHomographyMatrix accurately maps destination corners to quad', () {
      const dstPts = <Offset>[
        Offset(0, 0),
        Offset(599, 0),
        Offset(599, 799),
        Offset(0, 799),
      ];
      const srcPts = <Offset>[
        Offset(140, 110),
        Offset(820, 150),
        Offset(880, 910),
        Offset(95, 860),
      ];

      final h = ScanService.solveHomographyMatrix(dstPts, srcPts);
      expect(h, isNotNull);
      for (int i = 0; i < 4; i++) {
        final u = dstPts[i].dx;
        final v = dstPts[i].dy;
        final w = h![6] * u + h[7] * v + h[8];
        final x = (h[0] * u + h[1] * v + h[2]) / w;
        final y = (h[3] * u + h[4] * v + h[5]) / w;
        expect(x, closeTo(srcPts[i].dx, 1e-4));
        expect(y, closeTo(srcPts[i].dy, 1e-4));
      }
    });
  });

  group('ScanService.detectDocumentCorners & warpAndEnhanceDocument', () {
    test('returns fullFrame (autoDetected=false) when bytes lack paper border',
        () async {
      final flatScene = _buildSyntheticDocumentScene(includePaper: false);
      final quad = await ScanService.instance.detectDocumentCorners(flatScene);

      expect(quad.autoDetected, isFalse);
      expect(quad, equals(ScanQuad.fullFrame));

      final emptyQuad =
          await ScanService.instance.detectDocumentCorners(Uint8List(0));
      expect(emptyQuad, equals(ScanQuad.fullFrame));
    });

    test('detects tilted paper trapezoid corners accurately (autoDetected=true)',
        () async {
      final docScene = _buildSyntheticDocumentScene(includePaper: true);
      final quad = await ScanService.instance.detectDocumentCorners(docScene);

      expect(quad.autoDetected, isTrue);
      expect(quad.isConvex, isTrue);
      expect(quad.topLeft.dx, closeTo(0.18, 0.08));
      expect(quad.topLeft.dy, closeTo(0.14, 0.08));
      expect(quad.topRight.dx, closeTo(0.84, 0.08));
      expect(quad.topRight.dy, closeTo(0.18, 0.08));
      expect(quad.bottomRight.dx, closeTo(0.88, 0.08));
      expect(quad.bottomRight.dy, closeTo(0.86, 0.08));
      expect(quad.bottomLeft.dx, closeTo(0.12, 0.08));
      expect(quad.bottomLeft.dy, closeTo(0.82, 0.08));
    });

    test('warps, rotates 90 deg, and enhances in all 3 ScanEnhanceMode modes',
        () async {
      final scene = _buildSyntheticDocumentScene(
        includePaper: true,
        includeShadowGradient: true,
      );
      const quad = ScanQuad(
        topLeft: Offset(0.18, 0.14),
        topRight: Offset(0.84, 0.18),
        bottomRight: Offset(0.88, 0.86),
        bottomLeft: Offset(0.12, 0.82),
        autoDetected: true,
      );

      final origBytes = await ScanService.instance.warpAndEnhanceDocument(
        imageBytes: scene,
        quad: quad,
        mode: ScanEnhanceMode.original,
      );
      final colorBytes = await ScanService.instance.warpAndEnhanceDocument(
        imageBytes: scene,
        quad: quad,
        mode: ScanEnhanceMode.colorEnhanced,
      );
      final bwBytes = await ScanService.instance.warpAndEnhanceDocument(
        imageBytes: scene,
        quad: quad,
        mode: ScanEnhanceMode.bwDocument,
        quarterTurns: 1,
      );

      final origDecoded = img.decodeImage(origBytes)!;
      final colorDecoded = img.decodeImage(colorBytes)!;
      final bwDecoded = img.decodeImage(bwBytes)!;

      // Dewarped portrait document stays portrait; quarterTurns=1 swaps dims
      expect(origDecoded.height, greaterThan(origDecoded.width));
      expect(colorDecoded.width, equals(origDecoded.width));
      expect(colorDecoded.height, equals(origDecoded.height));
      expect(bwDecoded.width, equals(origDecoded.height));
      expect(bwDecoded.height, equals(origDecoded.width));

      // Color enhanced brightens shaded top-left paper margin toward white
      final cornerSample = colorDecoded.getPixel(4, 4);
      expect(cornerSample.r, greaterThan(225));
      expect(cornerSample.g, greaterThan(225));
      expect(cornerSample.b, greaterThan(225));

      // B&W document output is pure monochrome (R == G == B within JPEG tolerance)
      final bwSample = bwDecoded.getPixel(4, 4);
      expect((bwSample.r - bwSample.g).abs(), lessThan(6));
      expect((bwSample.g - bwSample.b).abs(), lessThan(6));
    });
  });

  group('ScanQuad.lerp & live detectDocumentCornersFromLuma', () {
    Uint8List buildLumaFrame({
      int width = 160,
      int height = 120,
      int bgLuma = 40,
      int paperLuma = 235,
      bool includePaper = true,
      double x0 = 0.10,
      double y0 = 0.15,
      double x1 = 0.60,
      double y1 = 0.65,
      double skew = 0.03,
    }) {
      final bytes = Uint8List(width * height);
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          final grain = ((x * 5 + y * 9) % 5) - 2;
          int v = bgLuma + grain;

          if (includePaper) {
            final nx = (x + 0.5) / width;
            final ny = (y + 0.5) / height;
            final leftEdge = x0 + skew * (ny - y0);
            final rightEdge = x1 - skew * (y1 - ny);
            final topEdge = y0 + skew * (nx - x0);
            final botEdge = y1 - skew * (x1 - nx);
            if (nx >= leftEdge &&
                nx <= rightEdge &&
                ny >= topEdge &&
                ny <= botEdge) {
              v = paperLuma + grain;
              if ((y % 12) == 4 && nx > leftEdge + 0.06 && nx < rightEdge - 0.12) {
                v = 45;
              }
            }
          }
          bytes[y * width + x] = v.clamp(0, 255);
        }
      }
      return bytes;
    }

    test('ScanQuad.lerp interpolates corners smoothly and clamps t', () {
      const a = ScanQuad.defaultInset;
      const b = ScanQuad(
        topLeft: Offset(0.20, 0.20),
        topRight: Offset(0.80, 0.24),
        bottomRight: Offset(0.84, 0.80),
        bottomLeft: Offset(0.16, 0.76),
        autoDetected: true,
      );

      final q0 = ScanQuad.lerp(a, b, -0.5);
      expect(q0, equals(a));

      final qMid = ScanQuad.lerp(a, b, 0.5);
      expect(qMid.topLeft.dx, closeTo(0.14, 1e-6));
      expect(qMid.topLeft.dy, closeTo(0.16, 1e-6));
      expect(qMid.autoDetected, isTrue);

      final q1 = ScanQuad.lerp(a, b, 1.5);
      expect(q1, equals(b));
    });

    test('returns fullFrame (autoDetected=false) on blank or invalid luma',
        () async {
      final blank = buildLumaFrame(includePaper: false, bgLuma: 128);
      final qBlank = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: blank,
        width: 160,
        height: 120,
      );
      expect(qBlank.autoDetected, isFalse);
      expect(qBlank, equals(ScanQuad.fullFrame));

      final qInvalid = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: Uint8List(10),
        width: 160,
        height: 120,
      );
      expect(qInvalid, equals(ScanQuad.fullFrame));
    });

    test('detects skewed paper on both dark and medium backgrounds', () async {
      final darkBg = buildLumaFrame(bgLuma: 38, paperLuma: 235);
      final qDark = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: darkBg,
        width: 160,
        height: 120,
      );
      expect(qDark.autoDetected, isTrue);
      expect(qDark.isConvex, isTrue);

      final medBg = buildLumaFrame(bgLuma: 105, paperLuma: 215);
      final qMed = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: medBg,
        width: 160,
        height: 120,
      );
      expect(qMed.autoDetected, isTrue);
      expect(qMed.isConvex, isTrue);
    });

    test('applies rotationDegrees (0, 90, 270) into upright display space',
        () async {
      // Off-center paper around cx~0.35, cy~0.40 in raw sensor buffer
      final luma = buildLumaFrame(
        width: 160,
        height: 120,
        x0: 0.10,
        y0: 0.15,
        x1: 0.60,
        y1: 0.65,
        skew: 0.0,
      );

      Offset centerOf(ScanQuad q) => Offset(
            (q.topLeft.dx + q.topRight.dx + q.bottomRight.dx + q.bottomLeft.dx) /
                4.0,
            (q.topLeft.dy + q.topRight.dy + q.bottomRight.dy + q.bottomLeft.dy) /
                4.0,
          );

      final q0 = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: luma,
        width: 160,
        height: 120,
        rotationDegrees: 0,
      );
      final q90 = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: luma,
        width: 160,
        height: 120,
        rotationDegrees: 90,
      );
      final q270 = await ScanService.instance.detectDocumentCornersFromLuma(
        lumaBytes: luma,
        width: 160,
        height: 120,
        rotationDegrees: 270,
      );

      expect(q0.autoDetected, isTrue);
      expect(q90.autoDetected, isTrue);
      expect(q270.autoDetected, isTrue);

      final c0 = centerOf(q0);
      final c90 = centerOf(q90);
      final c270 = centerOf(q270);

      expect(c0.dx, closeTo(0.35, 0.08));
      expect(c0.dy, closeTo(0.40, 0.08));
      // 90 deg CW: (u', v') = (1 - v, u) -> (0.60, 0.35)
      expect(c90.dx, closeTo(0.60, 0.08));
      expect(c90.dy, closeTo(0.35, 0.08));
      // 270 deg CW: (u', v') = (v, 1 - u) -> (0.40, 0.65)
      expect(c270.dx, closeTo(0.40, 0.08));
      expect(c270.dy, closeTo(0.65, 0.08));
    });
  });

  group('Smart 1-Tap autoScanDocument & Scan Footer Pin', () {
    test('isConfidentDocumentQuad rejects tiny, non-convex, or razor-skew quads',
        () {
      // Too small (< 0.18 area)
      const tiny = ScanQuad(
        topLeft: Offset(0.35, 0.35),
        topRight: Offset(0.60, 0.35),
        bottomRight: Offset(0.60, 0.60),
        bottomLeft: Offset(0.35, 0.60),
        autoDetected: true,
      );
      expect(ScanService.isConfidentDocumentQuad(tiny), isFalse);

      // Sharp razor corner (< 35 deg)
      const razor = ScanQuad(
        topLeft: Offset(0.10, 0.48),
        topRight: Offset(0.90, 0.10),
        bottomRight: Offset(0.90, 0.90),
        bottomLeft: Offset(0.10, 0.52),
        autoDetected: true,
      );
      expect(ScanService.isConfidentDocumentQuad(razor), isFalse);

      // Healthy document quad
      expect(
        ScanService.isConfidentDocumentQuad(
          ScanQuad.defaultInset.copyWith(autoDetected: true),
        ),
        isTrue,
      );
    });

    test('autoScanDocument crops confident paper or preserves full frame safely',
        () async {
      final docScene = _buildSyntheticDocumentScene(includePaper: true);
      final autoDoc = await ScanService.instance.autoScanDocument(
        imageBytes: docScene,
        mode: ScanEnhanceMode.colorEnhanced,
      );
      expect(autoDoc.autoCropped, isTrue);
      expect(autoDoc.quadUsed.autoDetected, isTrue);
      expect(autoDoc.processedBytes, isNotEmpty);

      // Uncertain scene falls back safely to fullFrame without losing edge content
      final fullPageScene = _buildSyntheticDocumentScene(
        width: 320,
        height: 420,
        includePaper: false,
      );
      final autoFull = await ScanService.instance.autoScanDocument(
        imageBytes: fullPageScene,
        mode: ScanEnhanceMode.bwDocument,
      );
      expect(autoFull.autoCropped, isFalse);
      expect(autoFull.quadUsed, equals(ScanQuad.fullFrame));

      final decodedFull = img.decodeImage(autoFull.processedBytes)!;
      expect(decodedFull.width, equals(320));
      expect(decodedFull.height, equals(420));

      // Rejects unconfident hintedQuad and re-detects / preserves full frame
      const badHint = ScanQuad(
        topLeft: Offset(0.4, 0.4),
        topRight: Offset(0.5, 0.4),
        bottomRight: Offset(0.5, 0.5),
        bottomLeft: Offset(0.4, 0.5),
        autoDetected: true,
      );
      final rescued = await ScanService.instance.autoScanDocument(
        imageBytes: docScene,
        hintedQuad: badHint,
      );
      expect(rescued.autoCropped, isTrue);
      expect(rescued.quadUsed.normalizedArea, greaterThanOrEqualTo(0.18));
    });

    test('applyScanFooterToBytes appends footer below document cleanly',
        () async {
      final scanImg = img.Image(width: 640, height: 800, numChannels: 3);
      img.fill(scanImg, color: img.ColorRgb8(255, 255, 255));
      final rawBytes = Uint8List.fromList(img.encodeJpg(scanImg, quality: 92));

      // When showWatermark == false and forceFooter == false -> untouched bytes
      final untouched =
          await WatermarkService.instance.applyScanFooterToBytes(
        rawBytes,
        settings: const SettingsModel(showWatermark: false),
        timestamp: DateTime(2026, 12, 8, 11, 50),
      );
      expect(identical(untouched, rawBytes), isTrue);

      // With showWatermark == true -> appends footer BELOW without overlapping page
      final withFooter =
          await WatermarkService.instance.applyScanFooterToBytes(
        rawBytes,
        settings: const SettingsModel(
          showWatermark: true,
          showDateTime: true,
          showAddress: true,
          showCoordinates: true,
          showHash: true,
          showProject: true,
          projectName: 'Dự án A',
          showInspector: true,
          inspectorName: 'Kỹ sư Minh',
        ),
        timestamp: DateTime(2026, 12, 8, 11, 50),
        position: Position(
          longitude: 106.7009,
          latitude: 10.7769,
          timestamp: DateTime(2026, 12, 8, 11, 50),
          accuracy: 5.0,
          altitude: 12.0,
          altitudeAccuracy: 2.0,
          heading: 90.0,
          headingAccuracy: 5.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        ),
        address: 'Phường Bến Nghé, Quận 1',
        shortHash: 'ABCD1234',
      );

      final outImg = img.decodeImage(withFooter)!;
      expect(outImg.width, equals(640));
      expect(outImg.height, greaterThan(800));
      // Top document area remains pure white (footer does NOT overlap document)
      final docPixel = outImg.getPixel(320, 400);
      expect(docPixel.r, greaterThan(245));
      expect(docPixel.g, greaterThan(245));
      expect(docPixel.b, greaterThan(245));

      // forceFooter works even when showWatermark == false
      final forced = await WatermarkService.instance.applyScanFooterToBytes(
        rawBytes,
        settings: const SettingsModel(showWatermark: false),
        timestamp: DateTime(2026, 12, 8, 11, 50),
        forceFooter: true,
      );
      final forcedImg = img.decodeImage(forced)!;
      expect(forcedImg.width, equals(640));
      expect(forcedImg.height, greaterThan(800));
    });
  });

  group('OfflinePdfService.generateScannedDocumentPdf & StorageService scan save',
      () {
    test('rejects empty page list', () async {
      await expectLater(
        () => OfflinePdfService.instance.generateScannedDocumentPdf(
          pageBytes: const [],
        ),
        throwsArgumentError,
      );
    });

    test('builds multi-page PDF 1.4 with SHA-256 sidecar on disk', () async {
      final page1 = _buildSyntheticDocumentScene(width: 240, height: 320);
      final page2 = _buildSyntheticDocumentScene(
        width: 240,
        height: 320,
        includeShadowGradient: true,
      );

      final bundle =
          await OfflinePdfService.instance.generateScannedDocumentPdf(
        pageBytes: [page1, page2],
        title: 'Biên bản nghiệm thu',
        address: 'Quận 1, TP. Hồ Chí Minh',
        latitude: 10.7769,
        longitude: 106.7009,
        saveToDisk: true,
      );

      expect(bundle.totalCount, 2);
      expect(bundle.verifiedCount, 2);
      expect(bundle.tamperedCount, 0);
      expect(bundle.file, isNotNull);
      expect(bundle.file!.existsSync(), isTrue);
      expect(
        StorageService.computeBytesSha256(bundle.bytes),
        equals(bundle.pdfSha256),
      );
      expect(
        ascii.decode(bundle.bytes.sublist(0, 8)),
        startsWith('%PDF-1.4'),
      );

      final shaSidecar = File('${bundle.file!.path}.sha256');
      expect(shaSidecar.existsSync(), isTrue);
      final sidecarText = shaSidecar.readAsStringSync();
      expect(sidecarText, contains(bundle.pdfSha256.toLowerCase()));
      expect(sidecarText, contains(bundle.manifestSha256.toLowerCase()));
    });

    test('saveScannedPhotoBytes persists full SHA-256 + seals + original archive',
        () async {
      final rawBytes = _buildSyntheticDocumentScene(width: 240, height: 320);
      final scannedBytes = await ScanService.instance.warpAndEnhanceDocument(
        imageBytes: rawBytes,
        quad: ScanQuad.defaultInset,
        mode: ScanEnhanceMode.colorEnhanced,
      );

      final saved = await StorageService.instance.saveScannedPhotoBytes(
        scannedBytes,
        originalRawBytes: rawBytes,
        syncToGallery: false,
        targetDirectory: tempDir,
        metadata: MediaMetadata(
          timestamp: DateTime(2026, 12, 8, 11, 30),
          latitude: 10.7769,
          longitude: 106.7009,
          address: '123 Lê Lợi, TP.HCM',
          customNote: 'Trang quét 1',
          showCustomNote: true,
        ),
      );

      expect(saved.existsSync(), isTrue);
      expect(saved.path.split(RegExp(r'[/\\]')).last, startsWith('SCAN_'));

      final loadedMeta = await StorageService.instance.loadMediaMetadata(saved);
      expect(loadedMeta, isNotNull);
      expect(loadedMeta!.sha256Hash, StorageService.computeBytesSha256(scannedBytes));
      expect(loadedMeta.originalSha256, StorageService.computeBytesSha256(rawBytes));
      expect(loadedMeta.captureSealSha256, isNotEmpty);
      expect(loadedMeta.metadataSealSha256, isNotEmpty);
      expect(loadedMeta.deviceHmacSha256, isNotEmpty);

      final report = await StorageService.instance.verifyMediaIntegrity(saved);
      expect(report.status, IntegrityStatus.verified);
      expect(report.isVerified, isTrue);
      expect(report.captureSealValid, isTrue);
      expect(report.metadataSealValid, isTrue);
      expect(report.hmacValid, isTrue);
      expect(report.originalValid, isTrue);
    });
  });
}
