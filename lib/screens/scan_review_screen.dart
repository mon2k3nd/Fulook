import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/scan_service.dart';
import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

/// Outcome returned from [ScanReviewScreen] back to [CameraScreen].
enum ScanReviewOutcome { cancelled, addMorePages, savedImages, exportedPdf }

/// Result payload emitted when [ScanReviewScreen] pops.
@immutable
class ScanReviewResult {
  final ScanReviewOutcome outcome;
  final List<Uint8List> scannedPages;
  final List<File> savedFiles;
  final String? pdfPath;
  final String? pdfSha256;

  const ScanReviewResult({
    required this.outcome,
    this.scannedPages = const [],
    this.savedFiles = const [],
    this.pdfPath,
    this.pdfSha256,
  });
}

class _ScanPageEntry {
  final Uint8List? rawBytes;
  ScanQuad quad;
  ScanEnhanceMode mode;
  int quarterTurns;
  Uint8List? processedBytes;
  Size? rawImageSize;
  bool isCropping;

  _ScanPageEntry({
    this.rawBytes,
    this.quad = ScanQuad.defaultInset,
    this.mode = ScanEnhanceMode.original,
    this.quarterTurns = 0,
    this.processedBytes,
    this.rawImageSize,
    this.isCropping = false,
  });

  Uint8List? get displayProcessedOrRaw => processedBytes ?? rawBytes;
}

/// Interactive Document Scan Crop, Perspective Dewarp, Enhancement & Multi-Page Review.
class ScanReviewScreen extends StatefulWidget {
  final Uint8List initialImageBytes;
  final List<Uint8List> existingPages;
  final ScanQuad? initialQuad;
  final Uint8List? preProcessedBytes;
  final ScanEnhanceMode initialEnhanceMode;
  final File? existingSavedFile;
  final Position? position;
  final String? address;
  final double? compassHeading;
  final GnssSnapshot? gnss;
  final EnvironmentData? env;

  const ScanReviewScreen({
    super.key,
    required this.initialImageBytes,
    this.existingPages = const [],
    this.initialQuad,
    this.preProcessedBytes,
    this.initialEnhanceMode = ScanEnhanceMode.original,
    this.existingSavedFile,
    this.position,
    this.address,
    this.compassHeading,
    this.gnss,
    this.env,
  });

  @override
  State<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

class _ScanReviewScreenState extends State<ScanReviewScreen> {
  final List<_ScanPageEntry> _pages = [];
  int _activeIndex = 0;
  bool _isDetectingCorners = true;
  bool _isProcessing = false;
  bool _isExporting = false;
  bool _attachGpsStamp = false;
  bool _hasUserAdjustedQuad = false;
  bool _showLandscapeAutoRotateHint = false;
  int _activeDragCorner = -1; // 0..3 corners, 4..7 edge midpoints, -1 none
  OverlayEntry? _coachMarksEntry;
  final GlobalKey _coachEnhanceKey = GlobalKey(debugLabel: 'scan_coach_enhance');
  final GlobalKey _coachBottomBarKey = GlobalKey(debugLabel: 'scan_coach_bottom');

  _ScanPageEntry get _activePage => _pages[_activeIndex];

  @override
  void initState() {
    super.initState();
    _attachGpsStamp = SettingsController.instance.settings.showWatermark;
    for (final existing in widget.existingPages) {
      if (existing.isEmpty) continue;
      _pages.add(
        _ScanPageEntry(
          rawBytes: existing,
          processedBytes: existing,
          rawImageSize: _decodeImageDimensionsSync(existing),
          isCropping: false,
        ),
      );
    }
    final hasPreProcessed =
        widget.preProcessedBytes != null && widget.preProcessedBytes!.isNotEmpty;
    final seededQuad = (widget.initialQuad != null && widget.initialQuad!.autoDetected)
        ? widget.initialQuad!.clamped()
        : ScanQuad.fullFrame;
    final rawSize = _decodeImageDimensionsSync(widget.initialImageBytes);
    final autoRotateLandscape =
        !hasPreProcessed && rawSize != null && rawSize.width > rawSize.height;
    _showLandscapeAutoRotateHint = autoRotateLandscape;
    _pages.add(
      _ScanPageEntry(
        rawBytes: widget.initialImageBytes,
        quad: seededQuad,
        mode: widget.initialEnhanceMode,
        quarterTurns: autoRotateLandscape ? 1 : 0,
        processedBytes: hasPreProcessed ? widget.preProcessedBytes : null,
        rawImageSize: rawSize,
        isCropping: false,
      ),
    );
    _activeIndex = _pages.length - 1;
    _isDetectingCorners = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!hasPreProcessed &&
          widget.initialEnhanceMode != ScanEnhanceMode.original) {
        unawaited(_processPage(_activeIndex));
      }
      unawaited(_maybeShowCoachMarks());
    });
  }

  Future<void> _maybeShowCoachMarks() async {
    if (!mounted || _coachMarksEntry != null) return;
    if (!(await FulookCoachMarksOverlay.shouldShowForScreen('scan_review'))) {
      return;
    }
    if (!mounted ||
        _coachMarksEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    await FulookCoachMarksOverlay.markScreenSeen('scan_review');
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    late final OverlayEntry entry;
    void close() {
      if (_coachMarksEntry == entry) {
        entry.remove();
        _coachMarksEntry = null;
      }
    }

    entry = OverlayEntry(
      builder: (_) => SizedBox.expand(
        child: FulookCoachMarksOverlay(
          steps: [
            CoachMarkStep(
              targetKey: _coachEnhanceKey,
              title: AppStrings.t('Chế độ xử lý tài liệu', 'Document Processing Mode'),
              description: AppStrings.t('Chọn Rõ nét, Đen trắng hoặc Gốc, và xoay 90° hay chỉnh góc tài liệu.', 'Choose Clear, B&W, or Original, rotate 90°, or adjust document corners.'),
            ),
            CoachMarkStep(
              targetKey: _coachBottomBarKey,
              title: AppStrings.t('Lưu ảnh & Xuất PDF', 'Save Photo & Export PDF'),
              description: AppStrings.t('Thêm trang mới, lưu ảnh tài liệu hoặc xuất PDF nhiều trang.', 'Add new pages, save scanned photos, or export a multi-page PDF.'),
            ),
          ],
          onFinish: close,
        ),
      ),
    );
    _coachMarksEntry = entry;
    overlay.insert(entry);
  }

  @override
  void dispose() {
    _coachMarksEntry?.remove();
    _coachMarksEntry = null;
    super.dispose();
  }

  Future<void> _initCurrentPageCrop(
    int index, {
    bool userRequested = false,
  }) async {
    if (index < 0 || index >= _pages.length) return;
    if (_isDetectingCorners || _isProcessing || _isExporting) return;
    final entry = _pages[index];
    final raw = entry.rawBytes;
    if (raw == null || raw.isEmpty) {
      if (mounted) setState(() => _isDetectingCorners = false);
      return;
    }

    if (!userRequested && (!entry.isCropping || entry.quad.autoDetected)) {
      entry.rawImageSize ??= _decodeImageDimensionsSync(raw);
      if (mounted) setState(() => _isDetectingCorners = false);
      return;
    }

    if (userRequested) _hasUserAdjustedQuad = false;
    setState(() => _isDetectingCorners = true);
    final syncSize = entry.rawImageSize ?? _decodeImageDimensionsSync(raw);
    final sizeFuture = syncSize != null
        ? Future<Size?>.value(syncSize)
        : _decodeImageDimensions(raw);
    ScanQuad detected = ScanQuad.defaultInset;
    try {
      detected = await ScanService.instance.detectDocumentCorners(raw);
    } catch (_) {
      detected = ScanQuad.defaultInset;
    }
    final decodedSize = await sizeFuture;
    if (!mounted) return;
    final curIdx = _pages.indexOf(entry);
    if (curIdx < 0) {
      setState(() => _isDetectingCorners = false);
      return;
    }
    setState(() {
      _pages[curIdx].rawImageSize = decodedSize;
      if (userRequested || (!_hasUserAdjustedQuad && detected.autoDetected)) {
        _pages[curIdx].quad =
            detected.autoDetected ? detected : ScanQuad.defaultInset;
        if (userRequested || _pages[curIdx].isCropping) {
          _pages[curIdx].processedBytes = null;
        }
      }
      _isDetectingCorners = false;
    });
  }

  Size? _decodeImageDimensionsSync(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    try {
      final decoder = img.findDecoderForData(bytes);
      final info = decoder?.startDecode(bytes);
      if (info == null || info.width <= 0 || info.height <= 0) return null;
      int w = info.width;
      int h = info.height;
      if (decoder is img.JpegDecoder) {
        final exif = img.decodeJpgExif(bytes);
        final orientation = exif?.imageIfd.orientation;
        if (orientation != null && orientation >= 5 && orientation <= 8) {
          final tmp = w;
          w = h;
          h = tmp;
        }
      }
      return Size(w.toDouble(), h.toDouble());
    } catch (_) {
      return null;
    }
  }

  Future<Size?> _decodeImageDimensions(Uint8List bytes) async {
    final completer = Completer<Size?>();
    try {
      ui.decodeImageFromList(bytes, (ui.Image image) {
        final sz = Size(image.width.toDouble(), image.height.toDouble());
        image.dispose();
        if (!completer.isCompleted) completer.complete(sz);
      });
      return await completer.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> _processPage(
    int index, {
    bool switchToPreview = true,
    bool allowDuringExport = false,
  }) async {
    if (index < 0 || index >= _pages.length) return false;
    if (_isProcessing || (!allowDuringExport && _isExporting)) return false;
    final entry = _pages[index];
    final raw = entry.rawBytes;
    if (raw == null || raw.isEmpty) {
      if (switchToPreview && mounted) {
        setState(() => entry.isCropping = false);
      }
      return entry.processedBytes != null;
    }

    if (mounted) setState(() => _isProcessing = true);
    try {
      final warped = await ScanService.instance.warpAndEnhanceDocument(
        imageBytes: raw,
        quad: entry.quad,
        mode: entry.mode,
        quarterTurns: entry.quarterTurns,
      );
      if (!mounted || index >= _pages.length) return false;
      setState(() {
        entry.processedBytes = warped;
        if (switchToPreview) entry.isCropping = false;
        _isProcessing = false;
      });
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        _showSnack(
        FulookFeedback.friendlyError(
          e,
          fallback: AppStrings.t('Không thể xử lý trang quét, vui lòng thử lại.', 'Unable to process scan page, please try again.'),
        ),
        tone: FulookFeedbackTone.error,
      );
      }
      return false;
    }
  }

  Future<List<Uint8List>?> _ensureAllPagesProcessed() async {
    for (int i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      if (page.processedBytes == null && page.rawBytes != null) {
        final needsWarpOrFilter = page.quad != ScanQuad.fullFrame ||
            page.quarterTurns != 0 ||
            page.mode != ScanEnhanceMode.original;
        if (needsWarpOrFilter) {
          final ok = await _processPage(
            i,
            switchToPreview: true,
            allowDuringExport: true,
          );
          if (!ok) return null;
        }
      }
    }
    return [
      for (final p in _pages)
        if (p.displayProcessedOrRaw != null && p.displayProcessedOrRaw!.isNotEmpty)
          p.displayProcessedOrRaw!,
    ];
  }

  Future<void> _onAddMorePages() async {
    if (_isProcessing || _isExporting) return;
    HapticFeedback.selectionClick();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Quét tài liệu nhiều trang',
        'Multi-page document scan',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    final pages = await _ensureAllPagesProcessed();
    if (!mounted || pages == null) return;
    Navigator.of(context).pop(
      ScanReviewResult(
        outcome: ScanReviewOutcome.addMorePages,
        scannedPages: pages,
      ),
    );
  }

  Future<void> _onSaveImages() async {
    if (_isProcessing || _isExporting) return;
    HapticFeedback.mediumImpact();
    if (!ProService.instance.isPro && (!_attachGpsStamp || _pages.length > 1)) {
      final featureTitle = !_attachGpsStamp
          ? AppStrings.t(
              'Lưu tài liệu quét không có tem GPS',
              'Save scanned document without GPS stamp',
            )
          : AppStrings.t(
              'Lưu tài liệu quét nhiều trang',
              'Save multi-page scanned document',
            );
      final unlocked = await ProService.requirePro(
        context,
        featureTitle: featureTitle,
        onSwitchToFree: _pages.length <= 1
            ? () {
                if (mounted) {
                  setState(() => _attachGpsStamp = true);
                }
              }
            : null,
        switchToFreeLabel: AppStrings.t(
          'Bật lại tem GPS để lưu Miễn phí',
          'Re-enable GPS stamp to save Free',
        ),
      );
      if (!unlocked || !mounted) return;
    }
    setState(() => _isExporting = true);
    try {
      final pages = await _ensureAllPagesProcessed();
      if (!mounted || pages == null || pages.isEmpty) return;

      final settings = SettingsController.instance.settings;
      final savedFiles = <File>[];
      final loc = LocationService.instance;
      final pos = widget.position ?? loc.currentPosition;
      final addr = widget.address ?? loc.currentAddress;
      final heading = widget.compassHeading ?? loc.effectiveHeading(pos);

      for (int i = 0; i < pages.length; i++) {
        Uint8List finalBytes = pages[i];
        final now = DateTime.now();
        final resolvedAddr = (addr ?? '').trim();
        final rawScanSha256 = StorageService.computeBytesSha256(pages[i]);
        final scanShortHash = StorageService.shortSha256(rawScanSha256);

        if (_attachGpsStamp) {
          final footerBytes =
              await WatermarkService.instance.applyScanFooterToBytes(
            finalBytes,
            settings: settings,
            timestamp: now,
            position: pos,
            address: resolvedAddr,
            compassHeading: heading,
            shortHash: scanShortHash,
            projectName: settings.projectName,
            inspectorName: settings.inspectorName,
            forceFooter: true,
          );
          if (footerBytes.isNotEmpty) {
            finalBytes = footerBytes;
          }
        }

        final metadata = MediaMetadata(
          timestamp: now,
          latitude: pos?.latitude,
          longitude: pos?.longitude,
          altitude: LocationService.effectiveAltitude(pos),
          accuracy: pos?.accuracy,
          heading: heading,
          address: resolvedAddr.isNotEmpty ? resolvedAddr : null,
          showAppName: _attachGpsStamp && settings.showAppName,
          customNote: settings.customNote,
          showCustomNote: _attachGpsStamp && settings.showCustomNote,
          watermarkPosition: settings.watermarkPosition,
          burnedIn: _attachGpsStamp,
          projectName: settings.projectName,
          inspectorName: settings.inspectorName,
          aspectRatio: 'SCAN',
          coordinateFormat: settings.coordinateFormat.name,
        );

        final saved = await StorageService.instance.saveScannedPhotoBytes(
          finalBytes,
          metadata: metadata,
          originalRawBytes: pages[i],
          rawSha256: rawScanSha256,
          watermarkSealCode: _attachGpsStamp ? scanShortHash : null,
        );
        savedFiles.add(saved);
      }

      final prevSaved = widget.existingSavedFile;
      if (prevSaved != null &&
          savedFiles.isNotEmpty &&
          !savedFiles.any((f) => f.path == prevSaved.path)) {
        try {
          await StorageService.instance.deletePhoto(prevSaved);
        } catch (_) {}
      }

      if (!mounted) return;
      Navigator.of(context).pop(
        ScanReviewResult(
          outcome: ScanReviewOutcome.savedImages,
          scannedPages: pages,
          savedFiles: savedFiles,
        ),
      );
    } catch (e) {
      if (mounted) {
        _showSnack(
        FulookFeedback.friendlyError(
          e,
          fallback: AppStrings.t('Không lưu được ảnh quét, vui lòng kiểm tra bộ nhớ.', 'Unable to save scanned image, please check storage.'),
        ),
        tone: FulookFeedbackTone.error,
      );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<String?> _promptScanPdfName(String defaultName) {
    return showDialog<String>(
      context: context,
      builder: (_) => _ScanPdfNameDialog(defaultName: defaultName),
    );
  }

  Future<void> _onExportPdf() async {
    if (_isProcessing || _isExporting) return;
    HapticFeedback.mediumImpact();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Xuất PDF tài liệu quét',
        'Export scanned document PDF',
      ),
    )) {
      return;
    }
    if (!mounted) return;

    final project = SettingsController.instance.settings.projectName.trim();
    final now = DateTime.now();
    final nowSlug = '${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}';
    final defaultFileName = project.isNotEmpty
        ? '${project}_$nowSlug'
        : 'FULOOK_Scan_$nowSlug';
    final chosenName = await _promptScanPdfName(defaultFileName);
    if (!mounted || chosenName == null) return;

    setState(() => _isExporting = true);
    try {
      final pages = await _ensureAllPagesProcessed();
      if (!mounted || pages == null || pages.isEmpty) return;

      final loc = LocationService.instance;
      final pos = widget.position ?? loc.currentPosition;
      final addr = (widget.address ?? loc.currentAddress)?.trim();
      final effectiveName =
          chosenName.isEmpty ? defaultFileName : chosenName;

      final bundle = await OfflinePdfService.instance
          .generateScannedDocumentPdf(
        pageBytes: pages,
        title: effectiveName,
        customFileName: effectiveName,
        address: (_attachGpsStamp && addr != null && addr.isNotEmpty)
            ? addr
            : null,
        latitude: _attachGpsStamp ? pos?.latitude : null,
        longitude: _attachGpsStamp ? pos?.longitude : null,
        saveToDisk: true,
      );

      if (!mounted) return;
      setState(() => _isExporting = false);
      await _showPdfExportSuccessSheet(bundle, pages);
    } catch (e) {
      if (mounted) {
        setState(() => _isExporting = false);
        _showSnack(
        FulookFeedback.friendlyError(
          e,
          fallback: AppStrings.t('Không xuất được tệp PDF, vui lòng thử lại.', 'Unable to export PDF, please try again.'),
        ),
        tone: FulookFeedbackTone.error,
      );
      }
    } finally {
      if (mounted && _isExporting) {
        setState(() => _isExporting = false);
      }
    }
  }

  Future<void> _showPdfExportSuccessSheet(
    GeneratedReportBundle bundle,
    List<Uint8List> pages,
  ) async {
    final c = context.fulook;
    final donePressed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return SafeArea(
          top: false,
          child: Container(
            key: const ValueKey('scan_pdf_success_sheet'),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            decoration: BoxDecoration(
              color: c.bgCard,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(22),
              ),
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: c.emeraldTint,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.picture_as_pdf_rounded,
                        color: c.emerald,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.t('Đã xuất PDF (${pages.length} trang)', 'Exported PDF (${pages.length} pages)'),
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            bundle.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.ink2, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: c.bgControl,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 16,
                        color: c.skyText,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppStrings.t('PDF SHA-256 (chống chỉnh sửa)', 'PDF SHA-256 (tamper-evident)'),
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              StorageService.shortSha256(bundle.pdfSha256),
                              softWrap: true,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                fontFamily: 'monospace',
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              bundle.pdfSha256,
                              key: const ValueKey('scan_pdf_sha256_text'),
                              softWrap: true,
                              style: TextStyle(
                                color: c.ink2,
                                fontSize: 10,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: AppStrings.t('Sao chép SHA-256', 'Copy SHA-256'),
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: bundle.pdfSha256),
                          );
                          if (sheetCtx.mounted) {
                            _showSnack(AppStrings.t('Đã sao chép PDF SHA-256', 'PDF SHA-256 copied'));
                          }
                        },
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 17,
                          color: c.skyText,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('scan_pdf_share_btn'),
                        onPressed: () async {
                          try {
                            final f = bundle.file;
                            final box =
                                context.findRenderObject() as RenderBox?;
                            final origin = box != null && box.hasSize
                                ? (box.localToGlobal(Offset.zero) & box.size)
                                : const Rect.fromLTWH(0, 0, 1, 1);
                            if (f != null) {
                              await SharePlus.instance.share(
                                ShareParams(
                                  files: [XFile(f.path)],
                                  text: bundle.fileName,
                                  sharePositionOrigin: origin,
                                ),
                              );
                            } else {
                              await SharePlus.instance.share(
                                ShareParams(
                                  files: [
                                    XFile.fromData(
                                      bundle.bytes,
                                      mimeType: 'application/pdf',
                                      name: bundle.fileName,
                                    ),
                                  ],
                                  text: bundle.fileName,
                                  sharePositionOrigin: origin,
                                ),
                              );
                            }
                          } catch (e) {
                            _showSnack(
        FulookFeedback.friendlyError(
          e,
          fallback: AppStrings.t('Không thể chia sẻ tệp PDF lúc này.', 'Unable to share PDF file right now.'),
        ),
        tone: FulookFeedbackTone.error,
      );
                          }
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.skyText,
                          side: BorderSide(color: c.hairline),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: const Icon(Icons.share_rounded, size: 17),
                        label: Text(AppStrings.t('Chia sẻ', 'Share')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const ValueKey('scan_pdf_done_btn'),
                        onPressed: () => Navigator.of(sheetCtx).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: c.skyDeep,
                          foregroundColor: c.onAccent,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: const Icon(Icons.check_rounded, size: 17),
                        label: Text(AppStrings.current.done),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (donePressed == true && mounted) {
      Navigator.of(context).pop(
        ScanReviewResult(
          outcome: ScanReviewOutcome.exportedPdf,
          scannedPages: pages,
          pdfPath: bundle.file?.path,
          pdfSha256: bundle.pdfSha256,
        ),
      );
    }
  }

  void _showSnack(
    String message, {
    FulookFeedbackTone tone = FulookFeedbackTone.info,
  }) {
    if (!mounted) return;
    FulookFeedback.show(
      context,
      message,
      tone: tone,
      duration: const Duration(seconds: 2),
    );
  }

  void _rotateActivePage() {
    if (_isProcessing || _isExporting) return;
    HapticFeedback.selectionClick();
    _showLandscapeAutoRotateHint = false;
    final page = _activePage;
    page.quarterTurns = (page.quarterTurns + 1) % 4;
    if (page.rawBytes != null) {
      unawaited(_processPage(_activeIndex, switchToPreview: true));
    } else {
      setState(() {});
    }
  }

  void _selectEnhanceMode(ScanEnhanceMode mode) {
    if (_isProcessing || _isExporting) return;
    HapticFeedback.selectionClick();
    final page = _activePage;
    if (page.mode == mode && !page.isCropping && page.processedBytes != null) {
      return;
    }
    page.mode = mode;
    if (page.rawBytes != null) {
      unawaited(_processPage(_activeIndex, switchToPreview: true));
    } else {
      setState(() {});
    }
  }

  void _removePage(int index) {
    if (_pages.length <= 1 ||
        _isProcessing ||
        _isExporting ||
        _isDetectingCorners) {
      return;
    }
    if (index < 0 || index >= _pages.length) return;
    HapticFeedback.selectionClick();
    final removedEntry = _pages[index];
    final prevActive = _activeIndex;
    setState(() {
      _pages.removeAt(index);
      if (_activeIndex >= _pages.length) {
        _activeIndex = _pages.length - 1;
      } else if (_activeIndex > index) {
        _activeIndex--;
      }
    });
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(AppStrings.t('Đã xóa trang ${index + 1}', 'Deleted page ${index + 1}')),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: AppStrings.t('Hoàn tác', 'Undo'),
            onPressed: () {
              if (!mounted ||
                  _isProcessing ||
                  _isExporting ||
                  _isDetectingCorners) {
                return;
              }
              setState(() {
                final insertAt = index.clamp(0, _pages.length);
                _pages.insert(insertAt, removedEntry);
                _activeIndex = prevActive.clamp(0, _pages.length - 1);
              });
            },
          ),
        ),
      );
  }

  bool _hasUnsavedEdits = false;

  Future<void> _handleBackOrCancel() async {
    if (_isExporting || !mounted) return;
    final shouldConfirm = _hasUnsavedEdits || _pages.length > 1;
    if (shouldConfirm) {
      final c = context.fulook;
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: c.bgCard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            AppStrings.t('Hủy bản quét hiện tại?', 'Discard current scan?'),
            style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700),
          ),
          content: Text(
            AppStrings.t(
              'Các chỉnh sửa góc và trang chưa lưu sẽ bị mất.',
              'Unsaved corner adjustments and scanned pages will be lost.',
            ),
            style: TextStyle(color: c.ink2, fontSize: 13.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(AppStrings.t('Ở lại', 'Stay'), style: TextStyle(color: c.ink2)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                AppStrings.t('Hủy bỏ', 'Discard'),
                style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    Navigator.of(context).pop(
      const ScanReviewResult(outcome: ScanReviewOutcome.cancelled),
    );
  }

  void _movePage(int index, int delta) {
    if (_isProcessing || _isExporting || _isDetectingCorners) return;
    final target = index + delta;
    if (target < 0 || target >= _pages.length) return;
    HapticFeedback.selectionClick();
    setState(() {
      _hasUnsavedEdits = true;
      final item = _pages.removeAt(index);
      _pages.insert(target, item);
      _activeIndex = target;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final page = _activePage;
    final canCrop = page.rawBytes != null;

    return PopScope(
      canPop: !kIsWeb && Platform.isIOS && !_hasUnsavedEdits && !_isExporting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isExporting && mounted) {
          unawaited(_handleBackOrCancel());
        }
      },
      child: Scaffold(
        backgroundColor: c.bgChrome,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
            children: [
              _buildHeader(c),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  child: Column(
                    children: [
                      _buildStatusHint(c, page),
                      if (_showLandscapeAutoRotateHint) ...[
                        const SizedBox(height: 6),
                        Container(
                          key: const ValueKey('scan_auto_rotate_hint'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: c.skyTint,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: c.skyDeep.withValues(alpha: 0.35),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.rotate_right_rounded,
                                size: 15,
                                color: c.skyText,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  AppStrings.t('Đã tự xoay 90° cho ảnh ngang — Bấm Xoay để chỉnh lại', 'Auto-rotated 90° for landscape — Tap Rotate to adjust'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.skyText,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: () => setState(
                                  () => _showLandscapeAutoRotateHint = false,
                                ),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                  color: c.skyText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: (canCrop && page.isCropping)
                              ? _buildCropViewport(c, page)
                              : _buildProcessedViewport(c, page),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _buildToolStrip(c, page, canCrop),
              if (_pages.length > 1) _buildMultiPageTray(c),
              _buildBottomActionsBar(c),
            ],
          ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(FulookColors c) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.8)),
      ),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('scan_back_btn'),
            tooltip: AppStrings.t('Hủy quét', 'Cancel scan'),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: _isExporting
                ? null
                : () {
                    HapticFeedback.lightImpact();
                    unawaited(_handleBackOrCancel());
                  },
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              color: c.ink,
              size: 19,
            ),
          ),
          Expanded(
            child: Text(
              AppStrings.t('Quét tài liệu • Trang ${_activeIndex + 1}/${_pages.length}', 'Document Scan • Page ${_activeIndex + 1}/${_pages.length}'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          GestureDetector(
            key: const ValueKey('scan_toggle_gps_stamp_btn'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              final next = !_attachGpsStamp;
              setState(() => _attachGpsStamp = next);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: _attachGpsStamp ? c.skyTint : c.bgControl,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Center(
                  widthFactor: 1.0,
                  heightFactor: 1.0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _attachGpsStamp
                            ? Icons.gps_fixed_rounded
                            : Icons.gps_not_fixed_rounded,
                        size: 14,
                        color: _attachGpsStamp ? c.skyText : c.muted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        AppStrings.t('Tem GPS', 'GPS Stamp'),
                        style: TextStyle(
                          color: _attachGpsStamp ? c.skyText : c.ink2,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (!_attachGpsStamp && !ProService.instance.isPro) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: c.skyDeep,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'PRO',
                            style: TextStyle(
                              color: c.onAccent,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusHint(FulookColors c, _ScanPageEntry page) {
    final String text;
    if (_isDetectingCorners && page.isCropping) {
      text = page.quad.autoDetected
          ? AppStrings.t('Đang tinh chỉnh 4 góc từ ảnh gốc...', 'Refining 4 corners from original...')
          : AppStrings.t('Đang nhận diện 4 góc tài liệu...', 'Detecting document corners...');
    } else if (_isProcessing) {
      text = AppStrings.t('Đang căn phẳng & tối ưu chữ tài liệu...', 'Flattening & enhancing document text...');
    } else if (page.isCropping) {
      text = page.quad.autoDetected
          ? AppStrings.t('Đã tự nhận diện 4 góc', 'Auto-detected 4 corners')
          : AppStrings.t('Kéo 4 góc để căn tài liệu', 'Drag 4 corners to align document');
    } else {
      final modeLabel = switch (page.mode) {
        ScanEnhanceMode.colorEnhanced => AppStrings.t('Rõ nét', 'Clear'),
        ScanEnhanceMode.bwDocument => AppStrings.t('Đen trắng', 'B&W'),
        ScanEnhanceMode.original => AppStrings.t('Ảnh gốc đã căn phẳng', 'Flattened original'),
      };
      text = AppStrings.t('Chế độ: $modeLabel', 'Mode: $modeLabel');
    }

    final showAutoBadge = page.isCropping && !_isDetectingCorners && !_isProcessing;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.hairline, width: 0.7),
      ),
      child: Row(
        children: [
          if (_isDetectingCorners || _isProcessing) ...[
            SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: c.skyDeep,
              ),
            ),
            const SizedBox(width: 8),
          ] else ...[
            Icon(
              page.isCropping && page.quad.autoDetected
                  ? Icons.auto_fix_high_rounded
                  : Icons.document_scanner_outlined,
              size: 15,
              color: page.isCropping && page.quad.autoDetected
                  ? c.emerald
                  : c.skyText,
            ),
            const SizedBox(width: 7),
          ],
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink2,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (showAutoBadge) ...[
            const SizedBox(width: 8),
            Container(
              key: const ValueKey('scan_detection_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: page.quad.autoDetected ? c.emeraldTint : c.bgControl,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                page.quad.autoDetected ? AppStrings.t('Đã nhận diện', 'Auto-detected') : AppStrings.t('Thủ công', 'Manual'),
                style: TextStyle(
                  color: page.quad.autoDetected ? c.emerald : c.ink2,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCropViewport(FulookColors c, _ScanPageEntry page) {
    final raw = page.rawBytes!;
    return Container(
      key: ValueKey('scan_crop_view_$_activeIndex'),
      decoration: BoxDecoration(
        color: const Color(0xFF0E141B),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final containerSize = Size(
            constraints.maxWidth,
            constraints.maxHeight,
          );
          final imgSize = page.rawImageSize ?? containerSize;
          final fitted = applyBoxFit(BoxFit.contain, imgSize, containerSize);
          final dx = (containerSize.width - fitted.destination.width) / 2.0;
          final dy = (containerSize.height - fitted.destination.height) / 2.0;
          final fittedRect = Rect.fromLTWH(
            dx,
            dy,
            math.max(1.0, fitted.destination.width),
            math.max(1.0, fitted.destination.height),
          );

          Offset toCanvas(Offset norm) => Offset(
                fittedRect.left + norm.dx * fittedRect.width,
                fittedRect.top + norm.dy * fittedRect.height,
              );

          final corners = page.quad.corners.map(toCanvas).toList();
          final midpoints = [
            Offset.lerp(corners[0], corners[1], 0.5)!,
            Offset.lerp(corners[1], corners[2], 0.5)!,
            Offset.lerp(corners[2], corners[3], 0.5)!,
            Offset.lerp(corners[3], corners[0], 0.5)!,
          ];

          return Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(
                raw,
                fit: BoxFit.contain,
                cacheWidth: 1600,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.document_scanner_outlined,
                    size: 48,
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _ScanQuadPainter(
                      corners: corners,
                      midpoints: midpoints,
                      accentColor: c.sky,
                      activeIndex: _activeDragCorner,
                    ),
                  ),
                ),
              ),
              for (int i = 0; i < 4; i++)
                _buildQuadDragHandle(
                  index: i,
                  center: corners[i],
                  hitSize: 44,
                  fittedRect: fittedRect,
                  page: page,
                ),
              for (int i = 0; i < 4; i++)
                _buildQuadDragHandle(
                  index: i + 4,
                  center: midpoints[i],
                  hitSize: 44,
                  fittedRect: fittedRect,
                  page: page,
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildQuadDragHandle({
    required int index,
    required Offset center,
    required double hitSize,
    required Rect fittedRect,
    required _ScanPageEntry page,
  }) {
    return Positioned(
      left: center.dx - hitSize / 2,
      top: center.dy - hitSize / 2,
      width: hitSize,
      height: hitSize,
      child: GestureDetector(
        key: ValueKey('scan_handle_$index'),
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) {
          HapticFeedback.selectionClick();
          setState(() {
            _activeDragCorner = index;
            _hasUserAdjustedQuad = true;
          });
        },
        onPanUpdate: (details) {
          if (!fittedRect.width.isFinite ||
              fittedRect.width <= 0 ||
              !fittedRect.height.isFinite ||
              fittedRect.height <= 0) {
            return;
          }
          final ndx = details.delta.dx / fittedRect.width;
          final ndy = details.delta.dy / fittedRect.height;
          if (!ndx.isFinite || !ndy.isFinite) return;
          _applyHandleDrag(page, index, ndx, ndy);
        },
        onPanEnd: (_) => setState(() => _activeDragCorner = -1),
        onPanCancel: () => setState(() => _activeDragCorner = -1),
        child: const SizedBox.expand(),
      ),
    );
  }

  void _applyHandleDrag(
    _ScanPageEntry page,
    int handleIndex,
    double ndx,
    double ndy,
  ) {
    final q = page.quad;
    Offset move(Offset o, double dx, double dy) => Offset(
          (o.dx + dx).clamp(0.0, 1.0),
          (o.dy + dy).clamp(0.0, 1.0),
        );

    final ScanQuad candidate;
    if (handleIndex == 0) {
      candidate = q.copyWith(topLeft: move(q.topLeft, ndx, ndy), autoDetected: false);
    } else if (handleIndex == 1) {
      candidate = q.copyWith(topRight: move(q.topRight, ndx, ndy), autoDetected: false);
    } else if (handleIndex == 2) {
      candidate = q.copyWith(bottomRight: move(q.bottomRight, ndx, ndy), autoDetected: false);
    } else if (handleIndex == 3) {
      candidate = q.copyWith(bottomLeft: move(q.bottomLeft, ndx, ndy), autoDetected: false);
    } else if (handleIndex == 4) {
      candidate = q.copyWith(
        topLeft: move(q.topLeft, 0, ndy),
        topRight: move(q.topRight, 0, ndy),
        autoDetected: false,
      );
    } else if (handleIndex == 5) {
      candidate = q.copyWith(
        topRight: move(q.topRight, ndx, 0),
        bottomRight: move(q.bottomRight, ndx, 0),
        autoDetected: false,
      );
    } else if (handleIndex == 6) {
      candidate = q.copyWith(
        bottomLeft: move(q.bottomLeft, 0, ndy),
        bottomRight: move(q.bottomRight, 0, ndy),
        autoDetected: false,
      );
    } else {
      candidate = q.copyWith(
        topLeft: move(q.topLeft, ndx, 0),
        bottomLeft: move(q.bottomLeft, ndx, 0),
        autoDetected: false,
      );
    }

    if (candidate.isConvex && candidate.normalizedArea >= 0.02) {
      setState(() {
        page.quad = candidate;
        page.processedBytes = null;
      });
    }
  }

  Widget _buildProcessedViewport(FulookColors c, _ScanPageEntry page) {
    final bytes = page.displayProcessedOrRaw;
    return Container(
      key: ValueKey(
        'scan_processed_view_${_activeIndex}_${page.mode.name}_${page.quarterTurns}',
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF0E141B),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              Expanded(
                child: (bytes != null && bytes.isNotEmpty)
                    ? InteractiveViewer(
                        minScale: 1.0,
                        maxScale: 4.0,
                        child: Center(
                          child: RotatedBox(
                            quarterTurns: page.processedBytes == null
                                ? page.quarterTurns
                                : 0,
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              cacheWidth: 1600,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => Center(
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: c.muted,
                                  size: 36,
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: CircularProgressIndicator(color: c.skyDeep),
                      ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: _attachGpsStamp
                    ? _buildScanFooterPreviewStrip(c)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          if (_isProcessing)
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.42),
              ),
              child: Center(
                child: CircularProgressIndicator(color: c.sky),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildScanFooterPreviewStrip(FulookColors c) {
    final settings = SettingsController.instance.settings;
    final loc = LocationService.instance;
    final pos = widget.position ?? loc.currentPosition;
    final addr = (widget.address ?? loc.currentAddress ?? '').trim();
    final now = DateTime.now();
    final timeStr =
        '${FulookWatermarkFormatter.formatTime(now, settings)} • ${FulookWatermarkFormatter.formatShortDate(now)}';
    final coordStr = (settings.showCoordinates &&
            pos != null &&
            pos.latitude.isFinite &&
            pos.longitude.isFinite)
        ? LocationService.formatCoordinatesWithFormat(
            pos,
            settings.coordinateFormat,
          )
        : '';
    final detailParts = <String>[
      if (settings.showAddress && addr.isNotEmpty) addr,
      if (coordStr.isNotEmpty) coordStr,
      if (settings.showProject && settings.projectName.trim().isNotEmpty)
        settings.projectName.trim(),
      if (settings.showInspector && settings.inspectorName.trim().isNotEmpty)
        settings.inspectorName.trim(),
    ];

    return Container(
      key: const ValueKey('scan_footer_preview'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0), width: 1.0)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Image.asset(
                      SeasonalIconService.instance.activeInAppAssetPath,
                      key: const ValueKey('scan_footer_logo'),
                      width: 22,
                      height: 22,
                      cacheWidth: 80,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.document_scanner_rounded,
                        size: 16,
                        color: Color(0xFF0284C7),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        timeStr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF334155),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (detailParts.isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    detailParts.join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF475569),
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0xFFA7F3D0), width: 0.8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.verified_user_rounded,
                  size: 11,
                  color: Color(0xFF047857),
                ),
                const SizedBox(width: 4),
                Text(
                  settings.showHash ? 'SHA-256' : 'VERIFIED SCAN',
                  style: const TextStyle(
                    color: Color(0xFF047857),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolStrip(FulookColors c, _ScanPageEntry page, bool canCrop) {
    return Container(
      key: _coachEnhanceKey,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(top: BorderSide(color: c.hairline, width: 0.8)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: page.isCropping && canCrop
            ? [
                _toolChip(
                  c,
                  key: const ValueKey('scan_auto_detect_btn'),
                  icon: Icons.auto_fix_high_rounded,
                  label: AppStrings.t('Quét lại góc', 'Re-detect'),
                  onTap: () => unawaited(
                    _initCurrentPageCrop(_activeIndex, userRequested: true),
                  ),
                ),
                _toolChip(
                  c,
                  key: const ValueKey('scan_full_frame_btn'),
                  icon: Icons.crop_free_rounded,
                  label: AppStrings.t('Toàn khung', 'Full frame'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _hasUserAdjustedQuad = true;
                      page.quad = ScanQuad.fullFrame;
                      page.processedBytes = null;
                    });
                  },
                ),
                _toolChip(
                  c,
                  key: const ValueKey('scan_apply_crop_btn'),
                  icon: Icons.check_circle_outline_rounded,
                  label: AppStrings.t('Cắt & Xử lý', 'Crop & Enhance'),
                  active: true,
                  onTap: () => unawaited(
                    _processPage(_activeIndex, switchToPreview: true),
                  ),
                ),
              ]
            : [
                _toolChip(
                  c,
                  key: const ValueKey('scan_mode_color_btn'),
                  icon: Icons.auto_awesome_rounded,
                  label: AppStrings.t('Rõ nét', 'Clear'),
                  active: page.mode == ScanEnhanceMode.colorEnhanced,
                  onTap: () => _selectEnhanceMode(ScanEnhanceMode.colorEnhanced),
                ),
                _toolChip(
                  c,
                  key: const ValueKey('scan_mode_bw_btn'),
                  icon: Icons.contrast_rounded,
                  label: AppStrings.t('Đen trắng', 'B&W'),
                  active: page.mode == ScanEnhanceMode.bwDocument,
                  onTap: () => _selectEnhanceMode(ScanEnhanceMode.bwDocument),
                ),
                _toolChip(
                  c,
                  key: const ValueKey('scan_mode_original_btn'),
                  icon: Icons.image_outlined,
                  label: AppStrings.t('Gốc', 'Original'),
                  active: page.mode == ScanEnhanceMode.original,
                  onTap: () => _selectEnhanceMode(ScanEnhanceMode.original),
                ),
                _toolChip(
                  c,
                  key: const ValueKey('scan_rotate_btn'),
                  icon: Icons.rotate_right_rounded,
                  label: AppStrings.t('Xoay 90°', 'Rotate 90°'),
                  onTap: _rotateActivePage,
                ),
                if (canCrop)
                  _toolChip(
                    c,
                    key: const ValueKey('scan_edit_crop_btn'),
                    icon: Icons.crop_rounded,
                    label: AppStrings.t('Chỉnh góc', 'Adjust corners'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      final shouldAutoDetect = !page.quad.autoDetected &&
                          page.quad == ScanQuad.fullFrame &&
                          page.rawBytes != null;
                      setState(() {
                        page.isCropping = true;
                        _hasUnsavedEdits = true;
                      });
                      if (shouldAutoDetect) {
                        unawaited(_initCurrentPageCrop(_activeIndex));
                      }
                    },
                  ),
              ],
      ),
    );
  }

  Widget _toolChip(
    FulookColors c, {
    Key? key,
    required IconData icon,
    required String label,
    bool active = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: active ? c.skyDeep : c.bgControl,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: active ? c.onAccent : c.ink2),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: active ? c.onAccent : c.ink,
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMultiPageTray(FulookColors c) {
    return Container(
      height: 84,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: c.bgCard,
        border: Border(top: BorderSide(color: c.hairline, width: 0.7)),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _pages.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final entry = _pages[index];
          final selected = index == _activeIndex;
          final thumbBytes = entry.displayProcessedOrRaw;
          return GestureDetector(
            key: ValueKey('scan_page_thumb_$index'),
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _activeIndex = index);
            },
            child: Container(
              width: 76,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: selected ? c.skyDeep : c.hairline,
                  width: selected ? 2.0 : 1.0,
                ),
                color: c.bgControl,
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumbBytes != null && thumbBytes.isNotEmpty)
                    Image.memory(
                      thumbBytes,
                      fit: BoxFit.cover,
                      cacheWidth: 150,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: c.bgControl,
                        child: Icon(
                          Icons.broken_image_outlined,
                          size: 18,
                          color: c.muted,
                        ),
                      ),
                    ),
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  if (_pages.length > 1)
                    Positioned(
                      right: 2,
                      top: 2,
                      child: GestureDetector(
                        key: ValueKey('scan_remove_page_$index'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _removePage(index),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.76),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  if (selected && _pages.length > 1)
                    Positioned(
                      right: 2,
                      bottom: 2,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (index > 0)
                            GestureDetector(
                              key: ValueKey('scan_move_page_left_$index'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _movePage(index, -1),
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: c.skyDeep,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.arrow_back_rounded,
                                  size: 12,
                                  color: c.onAccent,
                                ),
                              ),
                            ),
                          if (index > 0 && index < _pages.length - 1)
                            const SizedBox(width: 3),
                          if (index < _pages.length - 1)
                            GestureDetector(
                              key: ValueKey('scan_move_page_$index'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _movePage(index, 1),
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: c.skyDeep,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 12,
                                  color: c.onAccent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomActionsBar(FulookColors c) {
    return MediaQuery.withNoTextScaling(
      child: Container(
        key: _coachBottomBarKey,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(top: BorderSide(color: c.hairline, width: 0.8)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: ListenableBuilder(
              listenable: ProService.instance,
              builder: (context, _) {
                final isPro = ProService.instance.isPro;
                return OutlinedButton.icon(
                  key: const ValueKey('scan_add_page_btn'),
                  onPressed:
                      _isExporting || _isProcessing ? null : _onAddMorePages,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.ink,
                    side: BorderSide(color: c.hairline),
                    minimumSize: const Size(0, 44),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  icon: const Icon(Icons.add_a_photo_outlined, size: 15),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      isPro
                          ? AppStrings.t('+ Thêm trang', '+ Add page')
                          : AppStrings.t('+ Trang PRO', '+ Page PRO'),
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: ElevatedButton.icon(
              key: const ValueKey('scan_save_images_btn'),
              onPressed: _isExporting || _isProcessing ? null : _onSaveImages,
              style: ElevatedButton.styleFrom(
                backgroundColor: c.bgControl,
                foregroundColor: c.ink,
                elevation: 0,
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              icon: const Icon(Icons.save_alt_rounded, size: 15),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  AppStrings.t('Lưu ảnh quét', 'Save scan'),
                  maxLines: 1,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: ListenableBuilder(
              listenable: ProService.instance,
              builder: (context, _) {
                final isPro = ProService.instance.isPro;
                return ElevatedButton.icon(
                  key: const ValueKey('scan_export_pdf_btn'),
                  onPressed:
                      _isExporting || _isProcessing ? null : _onExportPdf,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: c.skyDeep,
                    foregroundColor: c.onAccent,
                    elevation: 0,
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  icon: _isExporting
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: c.onAccent,
                          ),
                        )
                      : const Icon(Icons.picture_as_pdf_rounded, size: 15),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isPro
                              ? AppStrings.t('Xuất PDF', 'Export PDF')
                              : AppStrings.t('Xuất PDF PRO', 'Export PDF PRO'),
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _ScanQuadPainter extends CustomPainter {
  final List<Offset> corners;
  final List<Offset> midpoints;
  final Color accentColor;
  final int activeIndex;

  const _ScanQuadPainter({
    required this.corners,
    required this.midpoints,
    required this.accentColor,
    required this.activeIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.length != 4) return;
    final quadPath = Path()..addPolygon(corners, true);
    final outerPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final scrimPath = Path.combine(
      PathOperation.difference,
      outerPath,
      quadPath,
    );

    canvas.drawPath(
      scrimPath,
      Paint()..color = const Color(0x880B1320),
    );

    canvas.drawPath(
      quadPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = accentColor,
    );

    for (int i = 0; i < 4; i++) {
      final isSelected = activeIndex == i + 4;
      final pt = midpoints[i];
      canvas.drawCircle(
        pt,
        isSelected ? 6.5 : 5.0,
        Paint()..color = accentColor,
      );
      canvas.drawCircle(
        pt,
        isSelected ? 4.0 : 2.8,
        Paint()..color = Colors.white,
      );
    }

    for (int i = 0; i < 4; i++) {
      final isSelected = activeIndex == i;
      final pt = corners[i];
      canvas.drawCircle(
        pt,
        isSelected ? 13.0 : 10.5,
        Paint()..color = accentColor.withValues(alpha: 0.28),
      );
      canvas.drawCircle(
        pt,
        isSelected ? 7.5 : 6.5,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        pt,
        isSelected ? 7.5 : 6.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..color = accentColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScanQuadPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor ||
      oldDelegate.activeIndex != activeIndex ||
      !listEquals(oldDelegate.corners, corners);
}

class _ScanPdfNameDialog extends StatefulWidget {
  final String defaultName;

  const _ScanPdfNameDialog({required this.defaultName});

  @override
  State<_ScanPdfNameDialog> createState() => _ScanPdfNameDialogState();
}

class _ScanPdfNameDialogState extends State<_ScanPdfNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.defaultName);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.defaultName.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return AlertDialog(
      key: const ValueKey('scan_pdf_name_dialog'),
      backgroundColor: c.bgCard,
      title: Text(
        AppStrings.t('Đặt tên file PDF', 'Name PDF file'),
        style: TextStyle(
          color: c.ink,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: TextField(
        key: const ValueKey('scan_pdf_name_field'),
        controller: _controller,
        autofocus: true,
        style: TextStyle(color: c.ink, fontSize: 14),
        decoration: InputDecoration(
          hintText: AppStrings.t('Nhập tên tài liệu PDF...', 'Enter PDF document name...'),
          hintStyle: TextStyle(color: c.muted),
          suffixText: '.pdf',
          suffixStyle: TextStyle(color: c.muted),
          filled: true,
          fillColor: c.bgControl,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: c.hairline),
          ),
        ),
        onSubmitted: (val) => Navigator.of(context).pop(val.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.muted)),
        ),
        FilledButton(
          key: const ValueKey('scan_pdf_name_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          style: FilledButton.styleFrom(backgroundColor: c.skyDeep),
          child: Text(AppStrings.t('Xuất PDF', 'Export PDF'), style: TextStyle(color: c.onAccent)),
        ),
      ],
    );
  }
}
