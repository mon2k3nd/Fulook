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
import '../models/settings_model.dart';
import 'location_service.dart';
import 'storage_service.dart';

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

  /// Generate offline PDF 1.4 bytes and suggested filename (works on Android,
  /// Desktop, and Web with zero network calls).
  Future<({Uint8List bytes, String fileName})> generateFieldReportPdfBytes({
    required String projectName,
    required List<ReportEvidenceItem> items,
    String? inspectorName,
  }) async {
    final now = DateTime.now();
    final effectiveProject = projectName.trim().isNotEmpty
        ? projectName.trim()
        : 'Báo cáo hiện trường';
    final effectiveInspector = inspectorName?.trim() ?? '';

    final totalPages =
        items.isEmpty ? 1 : ((items.length + _itemsPerPage - 1) ~/ _itemsPerPage);
    final encodedPages = <({Uint8List jpegBytes, int width, int height})>[];

    for (int pageIndex = 0; pageIndex < totalPages; pageIndex++) {
      final start = pageIndex * _itemsPerPage;
      final end = math.min(items.length, start + _itemsPerPage);
      final pageItems =
          items.isEmpty ? const <ReportEvidenceItem>[] : items.sublist(start, end);

      final jpegBytes = await _renderAndEncodePage(
        pageIndex: pageIndex,
        totalPages: totalPages,
        startNumber: start + 1,
        totalItemsCount: items.length,
        projectName: effectiveProject,
        inspectorName: effectiveInspector,
        generatedAt: now,
        pageItems: pageItems,
      );

      encodedPages.add((
        jpegBytes: jpegBytes,
        width: _pageWidth,
        height: _pageHeight,
      ));
    }

    final pdfBytes = buildPdf14Document(encodedPages);
    final tsSlug = DateFormat('yyyyMMdd_HHmmss').format(now);
    return (bytes: pdfBytes, fileName: 'FULOOK_Report_$tsSlug.pdf');
  }

  /// Generate an offline PDF field report under `Fulook/Reports/` and return
  /// the created [File].
  Future<File> generateFieldReportPdf({
    required String projectName,
    required List<ReportEvidenceItem> items,
    String? inspectorName,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'Dùng generateFieldReportPdfBytes trên Web.',
      );
    }

    final generated = await generateFieldReportPdfBytes(
      projectName: projectName,
      items: items,
      inspectorName: inspectorName,
    );
    final now = DateTime.now();
    final reportsDir = await StorageService.instance.getReportsDirectory();
    var outPath = '${reportsDir.path}/${generated.fileName}';
    final baseSlug = generated.fileName.replaceAll('.pdf', '');
    var suffix = 2;
    while (await File(outPath).exists()) {
      outPath = '${reportsDir.path}/${baseSlug}_$suffix.pdf';
      suffix++;
    }
    final outFile = File(outPath);
    final tmpFile = File('$outPath.${now.microsecondsSinceEpoch}.tmp');
    try {
      await tmpFile.writeAsBytes(generated.bytes, flush: true);
      await tmpFile.rename(outFile.path);
    } catch (e) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      rethrow;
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
  }) async {
    final painters = <TextPainter>[];
    final decodedThumbs = <ui.Image?>[];
    final fallbackTimestamps = <DateTime>[];
    ui.Picture? picture;
    ui.Image? pageImage;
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
        final isWebItem = kIsWeb || item.file.path.startsWith('web://');
        DateTime itemTime = item.metadata?.timestamp ?? generatedAt;
        if (item.metadata == null && !isWebItem) {
          try {
            itemTime = await item.file.lastModified();
          } catch (_) {}
        }
        fallbackTimestamps.add(itemTime);

        if (!item.isVideo && !StorageService.isVideoFile(item.file)) {
          ui.Codec? codec;
          try {
            final Uint8List? raw = isWebItem
                ? StorageService.instance.peekWebPhotoBytes(item.file.path)
                : (await item.file.exists()
                    ? await item.file.readAsBytes()
                    : null);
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
          'BÁO CÁO HIỆN TRƯỜNG',
          const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
          maxWidth: contentW - 210,
        );

        final pageTagTp = layoutText(
          'Trang ${pageIndex + 1}/$totalPages',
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
        final metaLine = [
          'Ngày xuất: $dateStr',
          '$totalItemsCount ảnh/video',
          if (inspectorName.isNotEmpty) 'Người thực hiện: $inspectorName',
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
          'BÁO CÁO HIỆN TRƯỜNG  •  $projectName',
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
          'Trang ${pageIndex + 1}/$totalPages',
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
          'Chưa có ảnh hoặc video nào được chọn.',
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
              isVid ? 'VIDEO\nMP4' : 'ẢNH',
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
              : 'Chưa có địa chỉ GPS';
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
            'Thời gian ghi nhận: $captureStr',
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
          String coordLine = 'Chưa có tọa độ GPS';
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
              'Cao độ ${LocationService.formatAltitudeFromNum(meta.altitude!)}',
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
              ? 'Ghi chú: ${meta!.customNote.trim()}'
              : 'Tệp: ${item.file.path.split(RegExp(r'[/\\]')).last}';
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
          final fullHash = meta?.sha256Hash?.trim();
          final hasHash = fullHash != null && fullHash.isNotEmpty;
          final hashTop = math.max(cardTop + 178, noteY + noteTp.height + 10);
          final hashRect = RRect.fromRectAndRadius(
            Rect.fromLTWH(textX, hashTop, textMaxW, 44),
            const Radius.circular(10),
          );
          canvas.drawRRect(
            hashRect,
            Paint()
              ..color =
                  hasHash ? const Color(0xFFECFDF5) : const Color(0xFFF1F5F9),
          );
          final hashText = hasHash ? 'SHA-256: $fullHash' : 'SHA-256: --';
          final hashTp = layoutText(
            hashText,
            TextStyle(
              color: hasHash ? const Color(0xFF059669) : const Color(0xFF64748B),
              fontSize: 13.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
            ),
            maxWidth: textMaxW - 24,
            maxLines: 1,
            ellipsis: '…',
          );
          hashTp.paint(
            canvas,
            Offset(textX + 12, hashRect.top + (44 - hashTp.height) / 2.0),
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
        'FULOOK • Báo cáo hiện trường',
        const TextStyle(
          color: Color(0xFF64748B),
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        maxWidth: contentW - 180,
      );
      footerLeftTp.paint(canvas, const Offset(marginX, h - 64));

      final footerRightTp = layoutText(
        'Trang ${pageIndex + 1} / $totalPages',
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
      pageImage = await picture.toImage(_pageWidth, _pageHeight);
      final raw = await pageImage.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (raw == null) {
        throw StateError('Không thể đọc dữ liệu điểm ảnh trang báo cáo PDF.');
      }
      rgbaBytes = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    } finally {
      for (final tp in painters) {
        tp.dispose();
      }
      for (final imgItem in decodedThumbs) {
        imgItem?.dispose();
      }
      pageImage?.dispose();
      picture?.dispose();
    }

    if (!kIsWeb && Platform.isAndroid) {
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
