import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Presents [OfflineReportModal] as a fast slide-up modal. Returns the generated PDF [File] if saved.
Future<File?> showOfflineReportModal(
  BuildContext context, {
  required String projectName,
  required List<ReportEvidenceItem> items,
  String? inspectorName,
}) {
  return Navigator.of(context).push<File?>(
    PageRouteBuilder<File?>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 180),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (context, animation, secondaryAnimation) {
        return OfflineReportModal(
          projectName: projectName,
          items: items,
          inspectorName: inspectorName,
        );
      },
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.15),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
    ),
  );
}

/// Offline Field Report preview & PDF 1.4 export modal.
class OfflineReportModal extends StatefulWidget {
  final String projectName;
  final List<ReportEvidenceItem> items;
  final String? inspectorName;

  const OfflineReportModal({
    super.key,
    required this.projectName,
    required this.items,
    this.inspectorName,
  });

  @override
  State<OfflineReportModal> createState() => _OfflineReportModalState();
}

class _OfflineReportModalState extends State<OfflineReportModal> {
  late List<ReportEvidenceItem> _resolvedItems;
  final Map<String, DateTime> _fileDateCache = {};
  bool _isGenerating = false;
  File? _savedPdfFile;
  Uint8List? _savedPdfBytes;
  String? _savedPdfName;
  GeneratedReportBundle? _generatedBundle;
  String? _errorMessage;
  late final DateTime _openedAt;

  @override
  void initState() {
    super.initState();
    _openedAt = DateTime.now();
    _resolvedItems = List<ReportEvidenceItem>.from(widget.items);
    _hydrateMissingMetadata();
  }

  Future<void> _hydrateMissingMetadata() async {
    if (_resolvedItems.isEmpty) return;

    final updated = List<ReportEvidenceItem>.from(_resolvedItems);
    bool changed = false;

    await Future.wait(
      List.generate(updated.length, (index) async {
        final item = updated[index];
        final isWebItem = kIsWeb || item.file.path.startsWith('web://');
        if (!isWebItem) {
          try {
            if (await item.file.exists()) {
              _fileDateCache[item.file.path] = await item.file.lastModified();
            }
          } catch (_) {}
        }

        if (item.metadata == null) {
          try {
            final loaded = await StorageService.instance.loadMediaMetadata(
              item.file,
            );
            if (loaded != null) {
              updated[index] = ReportEvidenceItem(
                file: item.file,
                metadata: loaded,
                isVideo: item.isVideo,
              );
              changed = true;
            }
          } catch (_) {}
        }
      }),
    );

    if (mounted && (changed || _fileDateCache.isNotEmpty)) {
      setState(() => _resolvedItems = updated);
    }
  }

  String get _displayProjectName {
    final trimmed = widget.projectName.trim();
    return trimmed.isNotEmpty ? trimmed : 'Báo cáo hiện trường';
  }

  String get _effectiveInspectorName {
    final explicit = widget.inspectorName?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return SettingsController.instance.settings.inspectorName.trim();
  }

  Future<void> _exportPdf() async {
    if (_isGenerating || _resolvedItems.isEmpty) return;
    HapticFeedback.mediumImpact();

    setState(() {
      _isGenerating = true;
      _savedPdfFile = null;
      _savedPdfBytes = null;
      _savedPdfName = null;
      _generatedBundle = null;
      _errorMessage = null;
    });

    try {
      final bundle = await OfflinePdfService.instance.generateVerifiedFieldReport(
        projectName: _displayProjectName,
        items: _resolvedItems,
        inspectorName: _effectiveInspectorName.isNotEmpty
            ? _effectiveInspectorName
            : null,
        saveToDisk: !kIsWeb,
      );
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() {
        _generatedBundle = bundle;
        _savedPdfFile = bundle.file;
        _savedPdfBytes = kIsWeb ? bundle.bytes : null;
        _savedPdfName = bundle.fileName;
        _isGenerating = false;
      });
    } on UnsupportedError catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message ?? 'Không hỗ trợ xuất PDF trên nền tảng này.';
        _isGenerating = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Không thể xuất PDF: $e';
        _isGenerating = false;
      });
    }
  }

  Future<void> _sharePdf() async {
    final pdfFile = _savedPdfFile;
    final pdfBytes = _savedPdfBytes;
    if (pdfFile == null && pdfBytes == null) return;
    HapticFeedback.lightImpact();
    try {
      if (pdfFile != null) {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(pdfFile.path)], text: _displayProjectName),
        );
      } else if (pdfBytes != null) {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                pdfBytes,
                mimeType: 'application/pdf',
                name: _savedPdfName ?? 'FULOOK_Report.pdf',
              ),
            ],
            text: _displayProjectName,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text('Lỗi chia sẻ PDF: $e'),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  static String _extractFileName(String path) {
    final parts = path.split(RegExp(r'[/\\]'));
    return parts.isNotEmpty ? parts.last : path;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = SettingsController.instance.settings;
    final padding = MediaQuery.paddingOf(context);
    final isCompactBar = MediaQuery.sizeOf(context).height < 460;
    final videoCount = _resolvedItems.where((e) => e.isVideo).length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_savedPdfFile);
      },
      child: Scaffold(
        backgroundColor: c.bgChrome,
        body: Column(
          children: [
            _buildHeader(c, padding, compact: isCompactBar),
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(
                        padding.left + 16,
                        10,
                        padding.right + 16,
                        padding.bottom + 24,
                      ),
                      children: [
                        AnimatedSize(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_savedPdfFile != null || _savedPdfBytes != null) ...[
                                _buildSuccessBanner(c),
                                const SizedBox(height: 12),
                              ],
                              if (_errorMessage != null) ...[
                                _buildErrorBanner(c),
                                const SizedBox(height: 12),
                              ],
                            ],
                          ),
                        ),
                        _buildSummaryCard(
                          c: c,
                          videoCount: videoCount,
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 0,
                          color: c.hairline,
                        ),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'DANH SÁCH (${_resolvedItems.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.muted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ),
                              Text(
                                settings.coordinateFormat.tag,
                                style: TextStyle(
                                  color: c.skyText,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (_resolvedItems.isEmpty)
                          _buildEmptyCard(c)
                        else
                          for (int i = 0; i < _resolvedItems.length; i++) ...[
                            _buildEvidenceCard(
                              c: c,
                              index: i,
                              item: _resolvedItems[i],
                              coordFormat: settings.coordinateFormat,
                            ),
                            if (i < _resolvedItems.length - 1)
                              Divider(
                                height: 1,
                                thickness: 1,
                                indent: 0,
                                color: c.hairline,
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
      ),
    );
  }

  Widget _buildHeader(
    FulookColors c,
    EdgeInsets padding, {
    bool compact = false,
  }) {
    return Container(
      padding: EdgeInsets.only(top: padding.top),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 0.8),
        ),
      ),
      child: SizedBox(
        height: compact ? 44 : 48,
        child: Padding(
          padding: EdgeInsets.only(
            left: padding.left + 6,
            right: padding.right + 8,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: IconButton(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    Navigator.of(context).pop(_savedPdfFile);
                  },
                  tooltip: 'Đóng',
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.close_rounded, color: c.ink, size: 21),
                ),
              ),
              Expanded(
                child: Text(
                  'Báo cáo Hiện trường',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              _isGenerating
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: c.skyDeep,
                        ),
                      ),
                    )
                  : TextButton(
                      onPressed: _resolvedItems.isEmpty ? null : _exportPdf,
                      style: TextButton.styleFrom(
                        foregroundColor: c.skyDeep,
                        disabledForegroundColor: c.muted,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(56, 40),
                      ),
                      child: Text(
                        kIsWeb ? 'Tạo PDF' : 'Lưu PDF',
                        style: TextStyle(
                          color: _resolvedItems.isEmpty ? c.muted : c.skyDeep,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuccessBanner(FulookColors c) {
    final kb = ((_savedPdfBytes?.length ?? 0) / 1024).ceil();
    final isWebBytesOnly = _savedPdfFile == null && _savedPdfBytes != null;
    final displayPath = _savedPdfFile?.path ??
        '${_savedPdfName ?? 'FULOOK_Report.pdf'} ($kb KB)';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.emeraldTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: c.emerald, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isWebBytesOnly ? 'Đã tạo tệp PDF' : 'Đã lưu tệp PDF',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            displayPath,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.ink2,
              fontSize: 11,
              fontFamily: 'monospace',
              height: 1.35,
            ),
          ),
          if (_generatedBundle != null) ...[
            const SizedBox(height: 8),
            Container(
              key: const ValueKey('report_bundle_integrity_box'),
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: c.bgCard.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _generatedBundle!.tamperedCount > 0
                        ? 'Cảnh báo: ${_generatedBundle!.tamperedCount}/${_generatedBundle!.totalCount} tệp không khớp SHA-256'
                        : 'SHA-256: ${_generatedBundle!.verifiedCount}/${_generatedBundle!.totalCount} tệp đã xác minh',
                    style: TextStyle(
                      color: _generatedBundle!.tamperedCount > 0
                          ? c.danger
                          : c.emerald,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'PDF SHA-256: ${_generatedBundle!.pdfSha256}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                  Text(
                    'Manifest: ${_generatedBundle!.manifestSha256}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      GestureDetector(
                        key: const ValueKey('report_copy_pdf_sha_btn'),
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _generatedBundle!.pdfSha256),
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              const SnackBar(
                                content: Text('Đã sao chép PDF SHA-256'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                        },
                        child: Text(
                          'Chép PDF SHA-256',
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      GestureDetector(
                        key: const ValueKey('report_copy_manifest_sha_btn'),
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(
                              text: _generatedBundle!.manifestSha256,
                            ),
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              const SnackBar(
                                content: Text('Đã sao chép Manifest SHA-256'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                        },
                        child: Text(
                          'Chép Manifest',
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: _sharePdf,
                icon: Icon(
                  isWebBytesOnly
                      ? Icons.download_rounded
                      : Icons.ios_share_rounded,
                  size: 16,
                ),
                label: Text(
                  isWebBytesOnly ? 'Tải xuống / Chia sẻ PDF' : 'Chia sẻ PDF',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.skyDeep,
                  foregroundColor: c.onAccent,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              if (_savedPdfFile != null)
                TextButton.icon(
                  onPressed: () async {
                    final path = _savedPdfFile?.path;
                    if (path == null) return;
                    await Clipboard.setData(ClipboardData(text: path));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('Đã sao chép đường dẫn PDF'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                  },
                  icon: Icon(Icons.copy_rounded, size: 15, color: c.ink2),
                  label: Text(
                    'Sao chép đường dẫn',
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  style: TextButton.styleFrom(
                  backgroundColor: c.bgControl,
                  foregroundColor: c.ink2,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(FulookColors c) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.dangerTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: c.danger, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _errorMessage!,
              style: TextStyle(color: c.ink, fontSize: 12.5, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard({
    required FulookColors c,
    required int videoCount,
  }) {
    final photoCount = _resolvedItems.length - videoCount;
    final String evidenceBreakdown;
    if (videoCount > 0 && photoCount > 0) {
      evidenceBreakdown = '$photoCount ảnh • $videoCount video';
    } else if (videoCount > 0) {
      evidenceBreakdown = '$videoCount video';
    } else {
      evidenceBreakdown = '$photoCount ảnh';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _displayProjectName,
            style: TextStyle(
              color: c.ink,
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            evidenceBreakdown,
            style: TextStyle(
              color: c.ink2,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _metaPill(
                c,
                Icons.schedule_rounded,
                DateFormat('HH:mm · dd/MM/yyyy').format(_openedAt),
              ),
              if (_effectiveInspectorName.isNotEmpty)
                _metaPill(c, Icons.badge_outlined, _effectiveInspectorName),
              _buildPreExportIntegrityPill(c),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreExportIntegrityPill(FulookColors c) {
    final total = _resolvedItems.length;
    final hashedCount = _resolvedItems
        .where((it) => (it.metadata?.sha256Hash?.trim().isNotEmpty ?? false))
        .length;
    final sealedCount = _resolvedItems
        .where(
          (it) =>
              (it.metadata?.captureSealSha256?.trim().isNotEmpty ?? false) ||
              (it.metadata?.metadataSealSha256?.trim().isNotEmpty ?? false),
        )
        .length;
    final label = total == 0
        ? 'SHA-256: 0 tệp'
        : (sealedCount == total
              ? 'Niêm phong SHA-256 ($sealedCount/$total)'
              : 'SHA-256 ($hashedCount/$total tệp)');
    return Container(
      key: const ValueKey('report_integrity_summary'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: sealedCount > 0 ? c.emeraldTint : c.bgControl,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            sealedCount > 0
                ? Icons.verified_user_outlined
                : Icons.shield_outlined,
            size: 12.5,
            color: sealedCount > 0 ? c.emerald : c.ink2,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: sealedCount > 0 ? c.emerald : c.ink2,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaPill(FulookColors c, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: c.ink2),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink2,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyCard(FulookColors c) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
      child: Column(
        children: [
          Icon(Icons.description_outlined, color: c.muted, size: 30),
          const SizedBox(height: 10),
          Text(
            'Chưa có tệp nào được chọn',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEvidenceCard({
    required FulookColors c,
    required int index,
    required ReportEvidenceItem item,
    required CoordinateFormat coordFormat,
  }) {
    final meta = item.metadata;
    final locationTitle =
        (meta?.address != null && meta!.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : _extractFileName(item.file.path);

    final timestamp = meta?.timestamp ?? _fileDateCache[item.file.path];
    final timeStr = timestamp != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(timestamp)
        : 'Không rõ thời gian';

    final hasCoords =
        meta?.latitude != null &&
        meta?.longitude != null &&
        meta!.latitude!.isFinite &&
        meta.longitude!.isFinite;
    final coordsStr = hasCoords
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            meta.latitude!,
            meta.longitude!,
            coordFormat,
          )
        : null;

    final note = meta?.customNote.trim() ?? '';

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 60,
              height: 60,
              child: item.isVideo
                  ? Container(
                      color: const Color(0xFF0F172A),
                      child: const Icon(
                        Icons.play_circle_filled_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    )
                  : _buildEvidencePhotoThumb(c, item.file),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '#${index + 1} • $locationTitle',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.28,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  timeStr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.ink2, fontSize: 11.5),
                ),
                if (coordsStr != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    coordsStr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.skyText,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    note,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11.5,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
                if (meta?.sha256Hash != null &&
                    meta!.sha256Hash!.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    StorageService.shortSha256(meta.sha256Hash!),
                    key: ValueKey('report_item_sha_$index'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: (meta.captureSealSha256?.isNotEmpty ?? false)
                          ? c.emerald
                          : c.ink2,
                      fontSize: 10,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }

  Widget _buildEvidencePhotoThumb(FulookColors c, File file) {
    final fallback = Container(
      color: c.bgControl,
      child: Icon(
        Icons.image_not_supported_outlined,
        color: c.muted,
        size: 20,
      ),
    );
    Widget fadeFrameBuilder(
      BuildContext context,
      Widget child,
      int? frame,
      bool wasSynchronouslyLoaded,
    ) {
      if (wasSynchronouslyLoaded) return child;
      return AnimatedOpacity(
        opacity: frame == null ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: child,
      );
    }

    final webBytes = StorageService.instance.peekWebPhotoBytes(file.path);
    if (webBytes != null) {
      return Image.memory(
        webBytes,
        width: 60,
        height: 60,
        fit: BoxFit.cover,
        cacheWidth: 160,
        gaplessPlayback: true,
        frameBuilder: fadeFrameBuilder,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (kIsWeb || file.path.startsWith('web://')) {
      return Container(
        color: c.bgControl,
        child: Icon(Icons.photo_outlined, color: c.muted, size: 22),
      );
    }
    return Image.file(
      file,
      width: 60,
      height: 60,
      fit: BoxFit.cover,
      cacheWidth: 160,
      gaplessPlayback: true,
      frameBuilder: fadeFrameBuilder,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
