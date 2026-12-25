import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/app_strings.dart';
import '../models/settings_model.dart';
import 'location_service.dart';
import 'storage_service.dart';
import 'watermark_service.dart';

/// Single evidence entry (photo or video + sidecar metadata) included in an
/// offline PDF field report.
@immutable
class ReportEvidenceItem {
  final File file;
  final MediaMetadata? metadata;
  final bool isVideo;

  const ReportEvidenceItem({
    required this.file,
    this.metadata,
    this.isVideo = false,
  });
}

/// Thrown when report generation is cancelled while in progress (e.g., modal closed).
class ReportCancelledException implements Exception {
  const ReportCancelledException();
}

/// Complete generated PDF report bundle including cryptographic manifest and
/// file-level SHA-256 verification summary.
@immutable
class GeneratedReportBundle {
  final Uint8List bytes;
  final String fileName;
  final File? file;
  final String manifestSha256;
  final String pdfSha256;
  final int totalCount;
  final int verifiedCount;
  final int tamperedCount;
  final int missingCount;
  final int unsealedCount;
  final DateTime generatedAt;

  const GeneratedReportBundle({
    required this.bytes,
    required this.fileName,
    this.file,
    required this.manifestSha256,
    required this.pdfSha256,
    required this.totalCount,
    required this.verifiedCount,
    required this.tamperedCount,
    this.missingCount = 0,
    required this.unsealedCount,
    required this.generatedAt,
  });

  bool get allVerified =>
      totalCount > 0 &&
      tamperedCount == 0 &&
      missingCount == 0 &&
      unsealedCount == 0;

  /// Returns a lightweight copy without retaining the full PDF bytes in RAM
  /// once [file] has been persisted to disk.
  GeneratedReportBundle withoutBytes() => GeneratedReportBundle(
        bytes: Uint8List(0),
        fileName: fileName,
        file: file,
        manifestSha256: manifestSha256,
        pdfSha256: pdfSha256,
        totalCount: totalCount,
        verifiedCount: verifiedCount,
        tamperedCount: tamperedCount,
        missingCount: missingCount,
        unsealedCount: unsealedCount,
        generatedAt: generatedAt,
      );
}

class _PdfPageJpegRequest {
  final Uint8List rgbaBytes;
  final int width;
  final int height;
  final int quality;

  const _PdfPageJpegRequest({
    required this.rgbaBytes,
    required this.width,
    required this.height,
    required this.quality,
  });
}

Uint8List _encodePdfPageJpeg(_PdfPageJpegRequest req) {
  final image = img.Image.fromBytes(
    width: req.width,
    height: req.height,
    bytes: req.rgbaBytes.buffer,
    bytesOffset: req.rgbaBytes.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: req.quality));
}

String _computePdfSha256Isolate(Uint8List bytes) =>
    StorageService.computeBytesSha256(bytes);

List<String?> _computeScanPageHashesIsolate(List<Uint8List> pages) => [
      for (final p in pages)
        p.isNotEmpty ? StorageService.computeBytesSha256(p) : null,
    ];

({int width, int height})? _readImageHeaderDims(Uint8List bytes) {
  // PNG IHDR
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    final w = (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
    final h = (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
    if (w > 0 && h > 0) return (width: w, height: h);
  }
  // JPEG SOF0..SOF15
  if (bytes.length >= 10 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    int i = 2;
    while (i + 8 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      while (i < bytes.length && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i++];
      if (marker == 0xD9 || marker == 0xDA) break;
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
      if (i + 1 >= bytes.length) break;
      final len = (bytes[i] << 8) | bytes[i + 1];
      if (len < 2 || i + len > bytes.length) break;
      final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF);
      if (isSof && i + 7 < bytes.length) {
        final h = (bytes[i + 3] << 8) | bytes[i + 4];
        final w = (bytes[i + 5] << 8) | bytes[i + 6];
        if (w > 0 && h > 0) return (width: w, height: h);
        break;
      }
      i += len;
    }
  }
  return null;
}

/// Pure-Dart offline PDF 1.4 field report generator (ZERO external PDF packages).
/// Renders crisp A4-proportioned (`1240×1754`) Vietnamese UTF-8 daylight pages
/// via Flutter Canvas, encodes each page off-thread as JPEG q=88, and writes a
/// standards-compliant PDF 1.4 `/DCTDecode` document with exact `xref` offsets.
class OfflinePdfService {
  static final OfflinePdfService instance = OfflinePdfService._();
  OfflinePdfService._();

  factory OfflinePdfService() => instance;

  static const int _pageWidth = 1240;
  static const int _pageHeight = 1754;
  static const int _itemsPerPage = 5;
  static const int _jpegQuality = 88;
  static const MethodChannel _imageEncodeChannel =
      MethodChannel('com.fulook.fulook/image_encode');

  /// Compute canonical SHA-256 manifest digest over report metadata and item digests.
  static String computeReportManifestSha256({
    required String projectName,
    required String inspectorName,
    required DateTime generatedAt,
    required List<({String fileName, String? sha256, String status})> entries,
  }) {
    final payload = jsonEncode({
      'schema': 'fulook.report.manifest.v1',
      'projectName': projectName,
      'inspectorName': inspectorName,
      'generatedAt': generatedAt.toUtc().toIso8601String(),
      'entries': [
        for (final e in entries)
          {
            'file': e.fileName,
            'sha256': (e.sha256 ?? '').trim().toUpperCase(),
            'status': e.status,
          },
      ],
    });
    return StorageService.computeBytesSha256(
      Uint8List.fromList(utf8.encode(payload)),
    );
  }

  /// Generate a verified offline PDF 1.4 field report bundle containing live
  /// SHA-256 verification per evidence item, report manifest SHA-256, and
  /// optionally persist both `.pdf` and sibling `.pdf.sha256` to disk.
  Future<GeneratedReportBundle> generateVerifiedFieldReport({
    required String projectName,
    required List<ReportEvidenceItem> items,
    String? inspectorName,
    bool saveToDisk = true,
    bool Function()? isCancelled,
  }) async {
    final now = DateTime.now();
    final effectiveProject = projectName.trim().isNotEmpty
        ? projectName.trim()
        : AppStrings.t('Báo cáo hiện trường', 'Field Report');
    final effectiveInspector = inspectorName?.trim() ?? '';

    final reports = <MediaIntegrityReport>[];
    int verifiedCount = 0;
    int tamperedCount = 0;
    int missingCount = 0;
    int unsealedCount = 0;

    for (final item in items) {
      if (isCancelled?.call() == true) {
        throw const ReportCancelledException();
      }
      final report = await StorageService.instance.verifyMediaIntegrity(item.file);
      reports.add(report);
      if (report.status == IntegrityStatus.verified) {
        verifiedCount++;
      } else if (report.isTampered) {
        tamperedCount++;
      } else if (report.status == IntegrityStatus.missingFile) {
        missingCount++;
      } else {
        unsealedCount++;
      }
    }

    final manifestEntries = <({String fileName, String? sha256, String status})>[
      for (int i = 0; i < items.length; i++)
        (
          fileName: items[i].file.path.split(RegExp(r'[/\\]')).last,
          sha256: reports[i].liveSha256 ??
              reports[i].storedSha256 ??
              items[i].metadata?.sha256Hash,
          status: reports[i].status.name,
        ),
    ];
    final manifestSha256 = computeReportManifestSha256(
      projectName: effectiveProject,
      inspectorName: effectiveInspector,
      generatedAt: now,
      entries: manifestEntries,
    );

    final totalPages =
        items.isEmpty ? 1 : ((items.length + _itemsPerPage - 1) ~/ _itemsPerPage);
    final encodedPages = <({Uint8List jpegBytes, int width, int height})>[];

    for (int pageIndex = 0; pageIndex < totalPages; pageIndex++) {
      if (isCancelled?.call() == true) {
        throw const ReportCancelledException();
      }
      final start = pageIndex * _itemsPerPage;
      final end = math.min(items.length, start + _itemsPerPage);
      final pageItems =
          items.isEmpty ? const <ReportEvidenceItem>[] : items.sublist(start, end);
      final pageReports = items.isEmpty
          ? const <MediaIntegrityReport>[]
          : reports.sublist(start, end);

      final jpegBytes = await _renderAndEncodePage(
        pageIndex: pageIndex,
        totalPages: totalPages,
        startNumber: start + 1,
        totalItemsCount: items.length,
        projectName: effectiveProject,
        inspectorName: effectiveInspector,
        generatedAt: now,
        pageItems: pageItems,
        pageReports: pageReports,
        manifestSha256: manifestSha256,
        verifiedCount: verifiedCount,
        tamperedCount: tamperedCount,
        missingCount: missingCount,
      );

      encodedPages.add((
        jpegBytes: jpegBytes,
        width: _pageWidth,
        height: _pageHeight,
      ));
    }

    if (isCancelled?.call() == true) {
      encodedPages.clear();
      throw const ReportCancelledException();
    }

    final pdfBytes = buildPdf14Document(encodedPages);
    encodedPages.clear();
    final pdfSha256 = pdfBytes.length > 256 * 1024
        ? await compute(_computePdfSha256Isolate, pdfBytes)
        : StorageService.computeBytesSha256(pdfBytes);
    if (isCancelled?.call() == true) {
      throw const ReportCancelledException();
    }
    final tsSlug = DateFormat('yyyyMMdd_HHmmss').format(now);
    final fileName = 'FULOOK_Report_$tsSlug.pdf';

    final savedFile = saveToDisk
        ? await _persistPdfAndSidecar(
            pdfBytes: pdfBytes,
            pdfSha256: pdfSha256,
            manifestSha256: manifestSha256,
            fileName: fileName,
            generatedAt: now,
          )
        : null;

    return GeneratedReportBundle(
      bytes: pdfBytes,
      fileName: savedFile?.path.split(RegExp(r'[/\\]')).last ?? fileName,
      file: savedFile,
      manifestSha256: manifestSha256,
      pdfSha256: pdfSha256,
      totalCount: items.length,
      verifiedCount: verifiedCount,
      tamperedCount: tamperedCount,
      missingCount: missingCount,
      unsealedCount: unsealedCount,
      generatedAt: now,
    );
  }

  /// Persist PDF bytes atomically under `Fulook/Reports/` together with a
  /// sibling `.pdf.sha256` verification sidecar.
  Future<File> _persistPdfAndSidecar({
    required Uint8List pdfBytes,
    required String pdfSha256,
    required String manifestSha256,
    required String fileName,
    required DateTime generatedAt,
  }) async {
    final reportsDir = await StorageService.instance.getReportsDirectory();
    final sep = Platform.pathSeparator;
    var outPath = '${reportsDir.path}$sep$fileName';
    final baseSlug = fileName.replaceAll('.pdf', '');
    var suffix = 2;
    while (await File(outPath).exists()) {
      outPath = '${reportsDir.path}$sep${baseSlug}_$suffix.pdf';
      suffix++;
    }
    final outFile = File(outPath);
    final tmpFile = File('$outPath.${generatedAt.microsecondsSinceEpoch}.tmp');
    try {
      await tmpFile.writeAsBytes(pdfBytes, flush: true);
      await tmpFile.rename(outFile.path);
    } catch (e) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      rethrow;
    }

    // Best-effort sibling .sha256 file in standard sha256sum format.
    try {
      final shaFile = File('$outPath.sha256');
      final sumLine = StorageService.formatSha256SumLine(pdfSha256, outPath);
      await shaFile.writeAsString(
        '$sumLine\n# manifest-sha256: ${manifestSha256.toLowerCase()}\n',
        flush: true,
      );
    } catch (e) {
      debugPrint('OfflinePdfService .sha256 sidecar write warning: $e');
    }

    return outFile;
  }

  /// Build a multi-page A4 PDF 1.4 document from scanned page bytes with
  /// full-bleed crisp page imagery, optional GPS/timestamp metadata strip, and
  /// real SHA-256 + `.pdf.sha256` sidecar file.
  Future<GeneratedReportBundle> generateScannedDocumentPdf({
    required List<Uint8List> pageBytes,
    String? title,
    String? customFileName,
    String? address,
    double? latitude,
    double? longitude,
    bool saveToDisk = true,
  }) async {
    if (pageBytes.isEmpty) {
      throw ArgumentError(
        AppStrings.t(
          'Cần ít nhất 1 trang quét để xuất PDF.',
          'At least 1 scanned page is required to export PDF.',
        ),
      );
    }

    final now = DateTime.now();
    final fallbackTitle =
        AppStrings.t('Tài liệu quét Fulook', 'Fulook Scanned Document');
    final effectiveTitle =
        (title == null || title.trim().isEmpty) ? fallbackTitle : title.trim();

    int totalScanBytes = 0;
    for (final p in pageBytes) {
      totalScanBytes += p.length;
    }
    final pageHashes = totalScanBytes > 128 * 1024
        ? await compute(_computeScanPageHashesIsolate, pageBytes)
        : _computeScanPageHashesIsolate(pageBytes);

    final manifestEntries = <({String fileName, String? sha256, String status})>[
      for (int i = 0; i < pageBytes.length; i++)
        (
          fileName: 'scan_page_${(i + 1).toString().padLeft(2, '0')}.jpg',
          sha256: pageHashes[i],
          status: 'scanned',
        ),
    ];

    final manifestSha256 = computeReportManifestSha256(
      projectName: effectiveTitle,
      inspectorName: '',
      generatedAt: now,
      entries: manifestEntries,
    );

    final encodedPages = <({Uint8List jpegBytes, int width, int height})>[];
    final totalPages = pageBytes.length;
    for (int i = 0; i < totalPages; i++) {
      final jpegBytes = await _renderAndEncodeScanPage(
        rawImageBytes: pageBytes[i],
        pageIndex: i,
        totalPages: totalPages,
        title: effectiveTitle,
        generatedAt: now,
        manifestSha256: manifestSha256,
        address: address,
        latitude: latitude,
        longitude: longitude,
      );
      encodedPages.add((
        jpegBytes: jpegBytes,
        width: _pageWidth,
        height: _pageHeight,
      ));
    }

    final pdfBytes = buildPdf14Document(encodedPages);
    encodedPages.clear();
    final pdfSha256 = pdfBytes.length > 256 * 1024
        ? await compute(_computePdfSha256Isolate, pdfBytes)
        : StorageService.computeBytesSha256(pdfBytes);
    final tsSlug = DateFormat('yyyyMMdd_HHmmss').format(now);
    var sanitizedCustom = (customFileName ?? '')
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceFirst(RegExp(r'^\.+'), '');
    if (utf8.encode(sanitizedCustom).length > 120) {
      final buf = StringBuffer();
      int usedBytes = 0;
      for (final rune in sanitizedCustom.runes) {
        final ch = String.fromCharCode(rune);
        final chBytes = utf8.encode(ch).length;
        if (usedBytes + chBytes > 120) break;
        buf.write(ch);
        usedBytes += chBytes;
      }
      sanitizedCustom = buf.toString();
    }
    final String fileName;
    if (sanitizedCustom.isEmpty) {
      fileName = 'FULOOK_Scan_$tsSlug.pdf';
    } else {
      fileName = sanitizedCustom.toLowerCase().endsWith('.pdf')
          ? sanitizedCustom
          : '$sanitizedCustom.pdf';
    }

    final savedFile = saveToDisk
        ? await _persistPdfAndSidecar(
            pdfBytes: pdfBytes,
            pdfSha256: pdfSha256,
            manifestSha256: manifestSha256,
            fileName: fileName,
            generatedAt: now,
          )
        : null;

    return GeneratedReportBundle(
      bytes: pdfBytes,
      fileName: savedFile?.path.split(RegExp(r'[/\\]')).last ?? fileName,
      file: savedFile,
      manifestSha256: manifestSha256,
      pdfSha256: pdfSha256,
      totalCount: totalPages,
      verifiedCount: totalPages,
      tamperedCount: 0,
      unsealedCount: 0,
      generatedAt: now,
    );
  }

  Future<Uint8List> _renderAndEncodeScanPage({
    required Uint8List rawImageBytes,
    required int pageIndex,
    required int totalPages,
    required String title,
    required DateTime generatedAt,
    required String manifestSha256,
    String? address,
    double? latitude,
    double? longitude,
  }) async {
    if (rawImageBytes.isEmpty) {
      throw ArgumentError(
        AppStrings.t(
          'Trang quét ${pageIndex + 1} không có dữ liệu ảnh.',
          'Scanned page ${pageIndex + 1} has no image data.',
        ),
      );
    }

    final painters = <TextPainter>[];
    ui.Codec? codec;
    ui.Image? decodedPage;
    ui.Picture? picture;
    Uint8List? rgbaBytes;

    try {
      try {
        // Bound the constraining axis only so tall narrow scans never upscale
        // past GPU texture limits while preserving exact aspect ratio.
        final dims = _readImageHeaderDims(rawImageBytes);
        int? targetW;
        int? targetH;
        if (dims != null && dims.width > 0 && dims.height > 0) {
          final imgAspect = dims.width / dims.height;
          const pageAspect = _pageWidth / _pageHeight;
          if (imgAspect >= pageAspect) {
            if (dims.width > _pageWidth) targetW = _pageWidth;
          } else {
            if (dims.height > _pageHeight) targetH = _pageHeight;
          }
        } else {
          targetW = _pageWidth;
        }
        codec = await ui.instantiateImageCodec(
          rawImageBytes,
          targetWidth: targetW,
          targetHeight: targetH,
        );
        final frame = await codec.getNextFrame();
        decodedPage = frame.image;
      } catch (e) {
        debugPrint('OfflinePdfService scan page ${pageIndex + 1} decode error: $e');
        decodedPage = null;
      }

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const w = 1240.0;
      const h = 1754.0;
      const footerH = 56.0;

      // Pure crisp white ground for scanned documents
      canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = Colors.white);

      // Full-bleed aspect-preserving document drawing area
      const docBounds = Rect.fromLTWH(0, 0, w, h - footerH);
      if (decodedPage != null && decodedPage.width > 0 && decodedPage.height > 0) {
        final srcSize = Size(
          decodedPage.width.toDouble(),
          decodedPage.height.toDouble(),
        );
        final fitted = applyBoxFit(BoxFit.contain, srcSize, docBounds.size);
        final dstRect = Alignment.center.inscribe(fitted.destination, docBounds);
        final srcRect = Alignment.center.inscribe(
          fitted.source,
          Offset.zero & srcSize,
        );
        canvas.drawImageRect(
          decodedPage,
          srcRect,
          dstRect,
          Paint()..filterQuality = FilterQuality.high,
        );
      } else {
        final errTp = TextPainter(
          text: TextSpan(
            text: AppStrings.t(
              'Không thể đọc ảnh trang ${pageIndex + 1}',
              'Unable to decode page ${pageIndex + 1} image',
            ),
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 24,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          textAlign: TextAlign.center,
        )..layout(maxWidth: w - 96);
        painters.add(errTp);
        errTp.paint(
          canvas,
          Offset((w - errTp.width) / 2.0, (h - footerH - errTp.height) / 2.0),
        );
      }

      // Sleek compact metadata strip at bottom
      canvas.drawRect(
        const Rect.fromLTWH(0, h - footerH, w, footerH),
        Paint()..color = const Color(0xFFF8FAFC),
      );
      canvas.drawLine(
        const Offset(0, h - footerH),
        const Offset(w, h - footerH),
        Paint()
          ..color = const Color(0xFFE2E8F0)
          ..strokeWidth = 1.2,
      );

      final compactHash = StorageService.shortSha256(manifestSha256);
      final timeStr = DateFormat('HH:mm dd/MM/yyyy').format(generatedAt);
      final metaParts = <String>[
        title,
        timeStr,
        if (latitude != null &&
            longitude != null &&
            latitude.isFinite &&
            longitude.isFinite)
          LocationService.formatCoordinatesFromLatLngWithFormat(
            latitude,
            longitude,
            CoordinateFormat.dec,
          ),
        if (address != null && address.trim().isNotEmpty) address.trim(),
      ];

      final rightTp = TextPainter(
        text: TextSpan(
          text: AppStrings.t(
            'Trang ${pageIndex + 1} / $totalPages',
            'Page ${pageIndex + 1} / $totalPages',
          ),
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 140);
      painters.add(rightTp);

      final hashTp = TextPainter(
        text: TextSpan(
          text: compactHash,
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 13.0,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 320);
      painters.add(hashTp);

      final leftMaxW = math.max(
        120.0,
        w - 28 - 28 - rightTp.width - 18 - hashTp.width - 18,
      );
      final leftTp = TextPainter(
        text: TextSpan(
          text: metaParts.join('  •  '),
          style: const TextStyle(
            color: Color(0xFF475569),
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: leftMaxW);
      painters.add(leftTp);
      leftTp.paint(
        canvas,
        Offset(28, (h - footerH) + (footerH - leftTp.height) / 2.0),
      );

      hashTp.paint(
        canvas,
        Offset(
          w - 28 - rightTp.width - 18 - hashTp.width,
          (h - footerH) + (footerH - hashTp.height) / 2.0,
        ),
      );
      rightTp.paint(
        canvas,
        Offset(
          w - 28 - rightTp.width,
          (h - footerH) + (footerH - rightTp.height) / 2.0,
        ),
      );

      picture = recorder.endRecording();
      final verifiedRgba = await WatermarkService.rasterizePictureVerified(
        picture,
        width: _pageWidth,
        height: _pageHeight,
        format: ui.ImageByteFormat.rawRgba,
        isTransparentOverlay: false,
      );
      if (verifiedRgba == null) {
        throw StateError(
          AppStrings.t(
            'Không thể kết xuất điểm ảnh trang quét PDF.',
            'Unable to render scanned PDF page pixels.',
          ),
        );
      }
      rgbaBytes = verifiedRgba;
    } finally {
      for (final tp in painters) {
        tp.dispose();
      }
      codec?.dispose();
      decodedPage?.dispose();
      picture?.dispose();
    }

    return _encodeRgbaToJpeg(rgbaBytes);
  }

  /// Generate offline PDF 1.4 bytes and suggested filename (works on Android,
  /// Desktop, and Web with zero network calls).
  Future<({Uint8List bytes, String fileName})> generateFieldReportPdfBytes({
    required String projectName,
    required List<ReportEvidenceItem> items,
    String? inspectorName,
  }) async {
    final bundle = await generateVerifiedFieldReport(
      projectName: projectName,
      items: items,
      inspectorName: inspectorName,
      saveToDisk: false,
    );
    return (bytes: bundle.bytes, fileName: bundle.fileName);
  }

  /// Generate an offline PDF field report under `Fulook/Reports/` and return
  /// the created [File].
  Future<File> generateFieldReportPdf({
    required String projectName,
    required List<ReportEvidenceItem> items,
    String? inspectorName,
  }) async {
    final bundle = await generateVerifiedFieldReport(
      projectName: projectName,
      items: items,
      inspectorName: inspectorName,
      saveToDisk: true,
    );
    final outFile = bundle.file;
    if (outFile == null) {
      throw StateError(
        AppStrings.t(
          'Không thể lưu tệp báo cáo PDF.',
          'Unable to save PDF report file.',
        ),
      );
    }
    return outFile;
  }

  Future<Uint8List> _renderAndEncodePage({
    required int pageIndex,
    required int totalPages,
    required int startNumber,
    required int totalItemsCount,
    required String projectName,
    required String inspectorName,
    required DateTime generatedAt,
    required List<ReportEvidenceItem> pageItems,
    required List<MediaIntegrityReport> pageReports,
    required String manifestSha256,
    required int verifiedCount,
    required int tamperedCount,
    int missingCount = 0,
  }) async {
    final painters = <TextPainter>[];
    final decodedThumbs = <ui.Image?>[];
    final fallbackTimestamps = <DateTime>[];
    ui.Picture? picture;
    Uint8List? rgbaBytes;

    TextPainter layoutText(
      String text,
      TextStyle style, {
      required double maxWidth,
      int? maxLines,
      String? ellipsis,
      TextAlign textAlign = TextAlign.left,
    }) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: ui.TextDirection.ltr,
        textAlign: textAlign,
        maxLines: maxLines,
        ellipsis: ellipsis,
      );
      tp.layout(maxWidth: maxWidth);
      painters.add(tp);
      return tp;
    }

    try {
      // Decode thumbnails for this page cleanly with bounded targetWidth and
      // immediate codec disposal to keep peak memory minimal on Android.
      for (final item in pageItems) {
        ui.Image? thumb;
        DateTime itemTime = item.metadata?.timestamp ?? generatedAt;
        if (item.metadata == null) {
          try {
            itemTime = await item.file.lastModified();
          } catch (_) {}
        }
        fallbackTimestamps.add(itemTime);

        if (!item.isVideo && !StorageService.isVideoFile(item.file)) {
          ui.Codec? codec;
          try {
            final Uint8List? raw = await item.file.exists()
                ? await item.file.readAsBytes()
                : null;
            if (raw != null && raw.isNotEmpty) {
              codec = await ui.instantiateImageCodec(
                raw,
                targetWidth: 320,
              );
              final frame = await codec.getNextFrame();
              thumb = frame.image;
            }
          } catch (e) {
            debugPrint('OfflinePdfService thumb decode skipped: $e');
          } finally {
            codec?.dispose();
          }
        }
        decodedThumbs.add(thumb);
      }

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      const w = 1240.0;
      const h = 1754.0;
      const marginX = 56.0;
      const contentW = w - marginX * 2;

      // Soft Daylight page ground
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, w, h),
        Paint()..color = const Color(0xFFFAFAFA),
      );

      // Top monochrome accent ribbon
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, w, 10),
        Paint()..color = const Color(0xFF0F172A),
      );

      double cursorY = 48.0;

      if (pageIndex == 0) {
        // Full summary header card with dynamic height so 2-line project titles
        // never overlap metadata.
        final kTp = layoutText(
          AppStrings.t('BÁO CÁO HIỆN TRƯỜNG', 'FIELD REPORT'),
          const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
          maxWidth: contentW - 210,
        );

        final pageTagTp = layoutText(
          AppStrings.t(
            'Trang ${pageIndex + 1}/$totalPages',
            'Page ${pageIndex + 1}/$totalPages',
          ),
          const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          maxWidth: 160,
        );

        final projTp = layoutText(
          projectName,
          const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 30,
            fontWeight: FontWeight.w700,
            height: 1.2,
            letterSpacing: -0.4,
          ),
          maxWidth: contentW - 56,
          maxLines: 2,
          ellipsis: '…',
        );

        final dateStr = DateFormat('HH:mm • dd/MM/yyyy').format(generatedAt);
        final String integritySummary;
        if (tamperedCount > 0 && missingCount > 0) {
          integritySummary = AppStrings.t(
            'Cảnh báo SHA-256: $tamperedCount tệp sửa, $missingCount tệp bị thiếu',
            'SHA-256 warning: $tamperedCount altered, $missingCount missing',
          );
        } else if (tamperedCount > 0) {
          integritySummary = AppStrings.t(
            'Cảnh báo SHA-256: $tamperedCount tệp không khớp',
            'SHA-256 warning: $tamperedCount file mismatch',
          );
        } else if (missingCount > 0) {
          integritySummary = AppStrings.t(
            'Cảnh báo: $missingCount tệp bị thiếu trên thiết bị',
            'Warning: $missingCount missing files on device',
          );
        } else {
          integritySummary = AppStrings.t(
            'SHA-256: $verifiedCount/$totalItemsCount toàn vẹn',
            'SHA-256: $verifiedCount/$totalItemsCount verified',
          );
        }
        final metaLine = [
          AppStrings.t('Ngày xuất: $dateStr', 'Exported: $dateStr'),
          AppStrings.t('$totalItemsCount ảnh/video', '$totalItemsCount media'),
          if (totalItemsCount > 0) integritySummary,
          if (inspectorName.isNotEmpty)
            AppStrings.t(
              'Người thực hiện: $inspectorName',
              'Inspector: $inspectorName',
            ),
        ].join('   •   ');

        final metaTp = layoutText(
          metaLine,
          const TextStyle(
            color: Color(0xFF475569),
            fontSize: 17,
            fontWeight: FontWeight.w500,
            height: 1.25,
          ),
          maxWidth: contentW - 56,
          maxLines: 2,
          ellipsis: '…',
        );

        final metaRelY = math.max(140.0, 66.0 + projTp.height + 10.0);
        final headerH = math.max(204.0, metaRelY + metaTp.height + 20.0);

        final headerRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(marginX, cursorY, contentW, headerH),
          const Radius.circular(20),
        );
        canvas.drawRRect(headerRect, Paint()..color = Colors.white);
        canvas.drawRRect(
          headerRect,
          Paint()
            ..color = const Color(0x180F172A)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );

        kTp.paint(canvas, Offset(marginX + 28, cursorY + 26));
        pageTagTp.paint(
          canvas,
          Offset(marginX + contentW - pageTagTp.width - 28, cursorY + 26),
        );
        projTp.paint(canvas, Offset(marginX + 28, cursorY + 66));
        metaTp.paint(canvas, Offset(marginX + 28, cursorY + metaRelY));

        cursorY += headerH + 24.0;
      } else {
        // Continuation header
        final contRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(marginX, cursorY, contentW, 74),
          const Radius.circular(14),
        );
        canvas.drawRRect(contRect, Paint()..color = Colors.white);
        canvas.drawRRect(
          contRect,
          Paint()
            ..color = const Color(0x140F172A)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );

        final titleTp = layoutText(
          AppStrings.t(
            'BÁO CÁO HIỆN TRƯỜNG  •  $projectName',
            'FIELD REPORT  •  $projectName',
          ),
          const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 19,
            fontWeight: FontWeight.w700,
          ),
          maxWidth: contentW - 180,
          maxLines: 1,
          ellipsis: '…',
        );
        titleTp.paint(canvas, Offset(marginX + 24, cursorY + 24));

        final pageTagTp = layoutText(
          AppStrings.t(
            'Trang ${pageIndex + 1}/$totalPages',
            'Page ${pageIndex + 1}/$totalPages',
          ),
          const TextStyle(
            color: Color(0xFF475569),
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
          maxWidth: 140,
        );
        pageTagTp.paint(
          canvas,
          Offset(marginX + contentW - pageTagTp.width - 24, cursorY + 24),
        );

        cursorY += 98;
      }

      if (pageItems.isEmpty) {
        final emptyTp = layoutText(
          AppStrings.t(
            'Chưa có ảnh hoặc video nào được chọn.',
            'No photos or videos selected.',
          ),
          const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 22,
            fontWeight: FontWeight.w500,
          ),
          maxWidth: contentW,
        );
        emptyTp.paint(canvas, Offset(marginX, cursorY + 40));
      } else {
        const cardH = 248.0;
        const cardGap = 22.0;

        for (int i = 0; i < pageItems.length; i++) {
          final item = pageItems[i];
          final meta = item.metadata;
          final thumb = decodedThumbs[i];
          final itemNum = startNumber + i;
          final cardTop = cursorY + i * (cardH + cardGap);

          // Card surface
          final cardRRect = RRect.fromRectAndRadius(
            Rect.fromLTWH(marginX, cardTop, contentW, cardH),
            const Radius.circular(18),
          );
          canvas.drawRRect(cardRRect, Paint()..color = Colors.white);
          canvas.drawRRect(
            cardRRect,
            Paint()
              ..color = const Color(0x160F172A)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4,
          );

          // Left thumbnail box (204×204)
          const thumbSize = 204.0;
          final thumbRect = Rect.fromLTWH(
            marginX + 22,
            cardTop + 22,
            thumbSize,
            thumbSize,
          );
          final thumbRRect = RRect.fromRectAndRadius(
            thumbRect,
            const Radius.circular(14),
          );

          canvas.save();
          canvas.clipRRect(thumbRRect);
          canvas.drawRect(thumbRect, Paint()..color = const Color(0xFFF3F4F6));

          if (thumb != null && thumb.width > 0 && thumb.height > 0) {
            final imgW = thumb.width.toDouble();
            final imgH = thumb.height.toDouble();
            final scale = math.max(thumbSize / imgW, thumbSize / imgH);
            final srcW = thumbSize / scale;
            final srcH = thumbSize / scale;
            final srcRect = Rect.fromLTWH(
              (imgW - srcW) / 2.0,
              (imgH - srcH) / 2.0,
              srcW,
              srcH,
            );
            canvas.drawImageRect(
              thumb,
              srcRect,
              thumbRect,
              Paint()..filterQuality = FilterQuality.high,
            );
          } else {
            final isVid = item.isVideo || StorageService.isVideoFile(item.file);
            canvas.drawRect(
              thumbRect,
              Paint()..color = const Color(0xFF0F172A),
            );
            final placeholderTp = layoutText(
              isVid ? 'VIDEO\nMP4' : AppStrings.t('ẢNH', 'PHOTO'),
              const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
              maxWidth: thumbSize - 24,
              textAlign: TextAlign.center,
            );
            placeholderTp.paint(
              canvas,
              Offset(
                thumbRect.left + (thumbSize - placeholderTp.width) / 2.0,
                thumbRect.top + (thumbSize - placeholderTp.height) / 2.0,
              ),
            );
          }
          canvas.restore();

          // Right metadata column
          final textX = thumbRect.right + 24;
          final textMaxW = (marginX + contentW - 24) - textX;

          final addrStr = (meta?.address != null && meta!.address!.trim().isNotEmpty)
              ? meta.address!.trim()
              : AppStrings.t('Chưa có địa chỉ GPS', 'No GPS address');
          final titleTp = layoutText(
            '#$itemNum • $addrStr',
            const TextStyle(
              color: Color(0xFF0F172A),
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
            maxWidth: textMaxW,
            maxLines: 2,
            ellipsis: '…',
          );
          titleTp.paint(canvas, Offset(textX, cardTop + 24));
          final timeY = math.max(cardTop + 82, cardTop + 24 + titleTp.height + 6);

          final captureTime = fallbackTimestamps[i];
          final captureStr = DateFormat('HH:mm:ss • dd/MM/yyyy').format(captureTime);
          final timeTp = layoutText(
            AppStrings.t(
              'Thời gian ghi nhận: $captureStr',
              'Captured: $captureStr',
            ),
            const TextStyle(
              color: Color(0xFF475569),
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
            maxWidth: textMaxW,
            maxLines: 1,
            ellipsis: '…',
          );
          timeTp.paint(canvas, Offset(textX, timeY));
          final gpsY = math.max(cardTop + 112, timeY + timeTp.height + 8);

          // Coordinates + altitude + accuracy
          String coordLine =
              AppStrings.t('Chưa có tọa độ GPS', 'No GPS coordinates');
          if (meta?.latitude != null &&
              meta?.longitude != null &&
              meta!.latitude!.isFinite &&
              meta.longitude!.isFinite) {
            final fmt = CoordinateFormat.values.firstWhere(
              (f) => f.name == meta.coordinateFormat,
              orElse: () => CoordinateFormat.dec,
            );
            coordLine = LocationService.formatCoordinatesFromLatLngWithFormat(
              meta.latitude!,
              meta.longitude!,
              fmt,
            );
          }
          final accStr = (meta?.accuracy != null &&
                  meta!.accuracy!.isFinite &&
                  meta.accuracy! > 0)
              ? LocationService.formatAccuracy(meta.accuracy)
              : '';
          final extraTelemetry = <String>[
            coordLine,
            if (meta?.altitude != null && meta!.altitude!.isFinite)
              AppStrings.t(
                'Cao độ ${LocationService.formatAltitudeFromNum(meta.altitude!)}',
                'Altitude ${LocationService.formatAltitudeFromNum(meta.altitude!)}',
              ),
            if (accStr.isNotEmpty) accStr,
            if (meta != null &&
                meta.zoomLevel.isFinite &&
                meta.zoomLevel != 1.0)
              '${meta.zoomLevel.toStringAsFixed(1)}×',
          ];

          final gpsTp = layoutText(
            extraTelemetry.join('  •  '),
            const TextStyle(
              color: Color(0xFF1E293B),
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
            maxWidth: textMaxW,
            maxLines: 1,
            ellipsis: '…',
          );
          gpsTp.paint(canvas, Offset(textX, gpsY));
          final noteY = math.max(cardTop + 144, gpsY + gpsTp.height + 8);

          // Note line
          final noteStr = (meta?.customNote.trim().isNotEmpty ?? false)
              ? AppStrings.t(
                  'Ghi chú: ${meta!.customNote.trim()}',
                  'Note: ${meta.customNote.trim()}',
                )
              : AppStrings.t(
                  'Tệp: ${item.file.path.split(RegExp(r'[/\\]')).last}',
                  'File: ${item.file.path.split(RegExp(r'[/\\]')).last}',
                );
          final noteTp = layoutText(
            noteStr,
            const TextStyle(
              color: Color(0xFF334155),
              fontSize: 15.5,
              fontStyle: FontStyle.italic,
            ),
            maxWidth: textMaxW,
            maxLines: 1,
            ellipsis: '…',
          );
          noteTp.paint(canvas, Offset(textX, noteY));

          // SHA-256 verification strip at bottom of card
          final report = i < pageReports.length ? pageReports[i] : null;
          final effectiveHash = (report?.liveSha256 ??
                  report?.storedSha256 ??
                  meta?.sha256Hash ??
                  '')
              .trim();
          final hasHash = effectiveHash.isNotEmpty;
          final isTampered = report?.isTampered ?? false;
          final isMissing = report?.status == IntegrityStatus.missingFile;
          final isVerified = report?.isVerified ?? false;

          final Color stripBg;
          final Color stripFg;
          final String statusBadge;
          if (isMissing) {
            stripBg = const Color(0xFFFEF2F2);
            stripFg = const Color(0xFFDC2626);
            statusBadge = AppStrings.t(
              'CẢNH BÁO TỆP BỊ THIẾU',
              'WARNING: FILE MISSING',
            );
          } else if (isTampered) {
            stripBg = const Color(0xFFFEF2F2);
            stripFg = const Color(0xFFDC2626);
            statusBadge = report?.status == IntegrityStatus.metadataTampered
                ? AppStrings.t('CẢNH BÁO METADATA', 'METADATA WARNING')
                : AppStrings.t('CẢNH BÁO FILE SỬA', 'FILE TAMPERED');
          } else if (isVerified) {
            stripBg = const Color(0xFFECFDF5);
            stripFg = const Color(0xFF059669);
            statusBadge = report?.hasFullSeal == true
                ? AppStrings.t(
                    'KHỚP SHA-256 • NIÊM PHONG',
                    'SHA-256 MATCH • SEALED',
                  )
                : AppStrings.t('KHỚP SHA-256', 'SHA-256 MATCH');
          } else {
            stripBg = const Color(0xFFF1F5F9);
            stripFg = const Color(0xFF64748B);
            statusBadge = AppStrings.t('CHƯA NIÊM PHONG', 'UNSEALED');
          }

          final hashTop = math.max(cardTop + 174, noteY + noteTp.height + 8);
          final hashRect = RRect.fromRectAndRadius(
            Rect.fromLTWH(textX, hashTop, textMaxW, 50),
            const Radius.circular(10),
          );
          canvas.drawRRect(hashRect, Paint()..color = stripBg);
          final compactCode = hasHash
              ? StorageService.shortSha256(effectiveHash)
              : null;
          final hashText = hasHash
              ? '$statusBadge • $compactCode\nSHA-256: $effectiveHash'
              : '$statusBadge\nSHA-256: --';
          final hashTp = layoutText(
            hashText,
            TextStyle(
              color: stripFg,
              fontSize: 12.0,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
            maxWidth: textMaxW - 24,
          );
          hashTp.paint(
            canvas,
            Offset(textX + 12, hashRect.top + (50 - hashTp.height) / 2.0),
          );
        }
      }

      // Page footer
      canvas.drawLine(
        const Offset(marginX, h - 84),
        const Offset(w - marginX, h - 84),
        Paint()
          ..color = const Color(0x180F172A)
          ..strokeWidth = 1.2,
      );
      final footerLeftTp = layoutText(
        'FULOOK • Manifest ${StorageService.shortSha256(manifestSha256)}',
        const TextStyle(
          color: Color(0xFF64748B),
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        maxWidth: contentW - 180,
      );
      footerLeftTp.paint(canvas, const Offset(marginX, h - 64));

      final footerRightTp = layoutText(
        AppStrings.t(
          'Trang ${pageIndex + 1} / $totalPages',
          'Page ${pageIndex + 1} / $totalPages',
        ),
        const TextStyle(
          color: Color(0xFF475569),
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
        maxWidth: 160,
      );
      footerRightTp.paint(
        canvas,
        Offset(w - marginX - footerRightTp.width, h - 64),
      );

      picture = recorder.endRecording();
      final verifiedRgba = await WatermarkService.rasterizePictureVerified(
        picture,
        width: _pageWidth,
        height: _pageHeight,
        format: ui.ImageByteFormat.rawRgba,
        isTransparentOverlay: false,
      );
      if (verifiedRgba == null) {
        throw StateError(
          AppStrings.t(
            'Không thể đọc dữ liệu điểm ảnh trang báo cáo PDF.',
            'Unable to read PDF report page pixel data.',
          ),
        );
      }
      rgbaBytes = verifiedRgba;
    } finally {
      for (final tp in painters) {
        tp.dispose();
      }
      for (final imgItem in decodedThumbs) {
        imgItem?.dispose();
      }
      picture?.dispose();
    }

    return _encodeRgbaToJpeg(rgbaBytes);
  }

  Future<Uint8List> _encodeRgbaToJpeg(Uint8List rgbaBytes) async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final nativeBytes = await _imageEncodeChannel.invokeMethod<Uint8List>(
          'encodeRgbaToJpeg',
          {
            'rgbaBytes': rgbaBytes,
            'width': _pageWidth,
            'height': _pageHeight,
            'quality': _jpegQuality,
          },
        );
        if (nativeBytes != null && nativeBytes.isNotEmpty) {
          return nativeBytes;
        }
      } catch (_) {}
    }

    return compute(
      _encodePdfPageJpeg,
      _PdfPageJpegRequest(
        rgbaBytes: rgbaBytes,
        width: _pageWidth,
        height: _pageHeight,
        quality: _jpegQuality,
      ),
    );
  }

  /// Build a standards-compliant PDF 1.4 byte document embedding one JPEG
  /// (`/DCTDecode`) Image XObject per A4 page (`595.28 x 841.89` pt) with
  /// exact byte-offset `xref` entries.
  static Uint8List buildPdf14Document(
    List<({Uint8List jpegBytes, int width, int height})> pages,
  ) {
    if (pages.isEmpty) {
      throw ArgumentError('At least one page is required to build a PDF.');
    }
    final builder = BytesBuilder(copy: false);
    final offsets = <int>[0]; // index 0 = free object 0

    void writeAscii(String text) {
      builder.add(ascii.encode(text));
    }

    // PDF 1.4 binary header
    writeAscii('%PDF-1.4\n');
    builder.add(const [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

    final pageCount = pages.length;
    // Object ID allocation:
    // 1 = Catalog
    // 2 = Pages
    // For page i (0..pageCount-1):
    //   imgObj     = 3 + i * 3
    //   contentObj = 4 + i * 3
    //   pageObj    = 5 + i * 3
    final pageObjectIds = <int>[
      for (int i = 0; i < pageCount; i++) 5 + i * 3,
    ];

    void beginObj(int objId) {
      offsets.add(builder.length);
      writeAscii('$objId 0 obj\n');
    }

    void endObj() {
      writeAscii('\nendobj\n');
    }

    // 1. Catalog
    beginObj(1);
    writeAscii('<< /Type /Catalog /Pages 2 0 R >>');
    endObj();

    // 2. Pages tree
    beginObj(2);
    final kidsStr = pageObjectIds.map((id) => '$id 0 R').join(' ');
    writeAscii('<< /Type /Pages /Kids [ $kidsStr ] /Count $pageCount >>');
    endObj();

    // A4 dimensions in PDF points (72 dpi)
    const String ptWidth = '595.28';
    const String ptHeight = '841.89';

    for (int i = 0; i < pageCount; i++) {
      final page = pages[i];
      final imgObjId = 3 + i * 3;
      final contentObjId = 4 + i * 3;
      final pageObjId = 5 + i * 3;
      final imgName = '/Im$i';

      // Image XObject
      beginObj(imgObjId);
      writeAscii(
        '<< /Type /XObject /Subtype /Image '
        '/Width ${page.width} /Height ${page.height} '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
        '/Filter /DCTDecode /Length ${page.jpegBytes.length} >>\n'
        'stream\n',
      );
      builder.add(page.jpegBytes);
      writeAscii('\nendstream');
      endObj();

      // Page content stream drawing full-bleed JPEG onto A4 MediaBox
      final streamCmd = 'q $ptWidth 0 0 $ptHeight 0 0 cm $imgName Do Q\n';
      final streamBytes = ascii.encode(streamCmd);
      beginObj(contentObjId);
      writeAscii('<< /Length ${streamBytes.length} >>\nstream\n');
      builder.add(streamBytes);
      writeAscii('endstream');
      endObj();

      // Page dictionary
      beginObj(pageObjId);
      writeAscii(
        '<< /Type /Page /Parent 2 0 R '
        '/MediaBox [0 0 $ptWidth $ptHeight] '
        '/Resources << /XObject << $imgName $imgObjId 0 R >> >> '
        '/Contents $contentObjId 0 R >>',
      );
      endObj();
    }

    final totalObjects = offsets.length; // includes object 0
    final xrefOffset = builder.length;

    writeAscii('xref\n');
    writeAscii('0 $totalObjects\n');
    writeAscii('0000000000 65535 f \n');
    for (int i = 1; i < totalObjects; i++) {
      final offStr = offsets[i].toString().padLeft(10, '0');
      writeAscii('$offStr 00000 n \n');
    }

    writeAscii(
      'trailer\n'
      '<< /Size $totalObjects /Root 1 0 R >>\n'
      'startxref\n'
      '$xrefOffset\n'
      '%%EOF\n',
    );

    return builder.takeBytes();
  }
}
