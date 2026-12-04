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

/// Presents [OfflineReportModal] as a clean full-height slide-up modal matching
/// the FULOOK Offline Pro design system. Returns the generated PDF [File] if saved.
Future<File?> showOfflineReportModal(
  BuildContext context, {
  required String projectName,
  required List<ReportEvidenceItem> items,
  String? inspectorName,
}) {
  return Navigator.of(context).push<File?>(
    PageRouteBuilder<File?>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 340),
      reverseTransitionDuration: const Duration(milliseconds: 280),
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
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    ),
  );
}

/// Instant Offline Field Report preview & real PDF 1.4 export modal.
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
    if (_resolvedItems.isEmpty || kIsWeb) return;

    final updated = List<ReportEvidenceItem>.from(_resolvedItems);
    bool changed = false;

    await Future.wait(
      List.generate(updated.length, (index) async {
        final item = updated[index];
        try {
          if (await item.file.exists()) {
            _fileDateCache[item.file.path] = await item.file.lastModified();
          }
        } catch (_) {}

        if (item.metadata == null) {
          try {
            final loaded = await StorageService.instance.loadMediaMetadata(item.file);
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
      setState(() {
        _resolvedItems = updated;
      });
    }
  }

  String get _displayProjectName {
    final trimmed = widget.projectName.trim();
    return trimmed.isNotEmpty ? trimmed : 'Dự án FULOOK Offline';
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
      _errorMessage = null;
    });

    try {
      final pdfFile = await OfflinePdfService.instance.generateFieldReportPdf(
        projectName: _displayProjectName,
        items: _resolvedItems,
        inspectorName:
            _effectiveInspectorName.isNotEmpty ? _effectiveInspectorName : null,
      );
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() {
        _savedPdfFile = pdfFile;
        _isGenerating = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Không thể xuất PDF Offline: $e';
        _isGenerating = false;
      });
    }
  }

  Future<void> _sharePdf() async {
    final pdfFile = _savedPdfFile;
    if (pdfFile == null) return;
    HapticFeedback.lightImpact();
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(pdfFile.path)],
          text: 'Báo cáo Hiện trường Offline — $_displayProjectName',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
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
    final videoCount = _resolvedItems.where((e) => e.isVideo).length;
    final verifiedCount = _resolvedItems
        .where((e) => (e.metadata?.sha256Hash?.isNotEmpty ?? false))
        .length;

    final emeraldColor = c.isDark
        ? const Color(0xFF34D399)
        : const Color(0xFF059669);
    final emeraldBg = const Color(0xFF10B981).withValues(
      alpha: c.isDark ? 0.16 : 0.11,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_savedPdfFile);
        }
      },
      child: Scaffold(
        backgroundColor: c.bgChrome,
        body: Column(
        children: [
          // Header (48px below SafeArea top, t-chrome)
          Container(
            padding: EdgeInsets.only(top: padding.top),
            decoration: BoxDecoration(
              color: c.bgChrome,
              border: Border(bottom: BorderSide(color: c.hairline, width: 1)),
            ),
            child: SizedBox(
              height: 48,
              child: Padding(
                padding: EdgeInsets.only(
                  left: padding.left + 8,
                  right: padding.right + 8,
                ),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        Navigator.of(context).pop(_savedPdfFile);
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: c.ink2,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(48, 40),
                      ),
                      child: Text(
                        'Đóng',
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        'Báo cáo Hiện trường Offline',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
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
                              'Lưu PDF',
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
          ),

          // Body (t-elevated)
          Expanded(
            child: Container(
              color: c.bgElevated,
              width: double.infinity,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      padding.left + 16,
                      14,
                      padding.right + 16,
                      padding.bottom + 24,
                    ),
                    children: [
                      if (_savedPdfFile != null) ...[
                        _buildSuccessBanner(c, emeraldColor, emeraldBg),
                        const SizedBox(height: 12),
                      ],
                      if (_errorMessage != null) ...[
                        _buildErrorBanner(c),
                        const SizedBox(height: 12),
                      ],
                      _buildSummaryCard(
                        c: c,
                        emeraldColor: emeraldColor,
                        emeraldBg: emeraldBg,
                        videoCount: videoCount,
                        verifiedCount: verifiedCount,
                      ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'DANH SÁCH CHỨNG CỨ (${_resolvedItems.length})',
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
                              'Định dạng ${settings.coordinateFormat.tag}',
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
                            emeraldColor: emeraldColor,
                          ),
                          if (i < _resolvedItems.length - 1)
                            const SizedBox(height: 10),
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

  Widget _buildSuccessBanner(
    FulookColors c,
    Color emeraldColor,
    Color emeraldBg,
  ) {
    final pdfFile = _savedPdfFile!;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: emeraldBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFF10B981).withValues(alpha: 0.45),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: emeraldColor, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã lưu báo cáo PDF Offline',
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
            pdfFile.path,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.ink2,
              fontSize: 11,
              fontFamily: 'monospace',
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: _sharePdf,
                icon: const Icon(Icons.ios_share_rounded, size: 16),
                label: const Text(
                  'Chia sẻ PDF',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.skyDeep,
                  foregroundColor: Colors.white,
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
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: pdfFile.path));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Đã sao chép đường dẫn tệp PDF'),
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
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: c.hairline),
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
        color: const Color(0xFFEF4444).withValues(alpha: c.isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFEF4444).withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: Color(0xFFEF4444),
            size: 19,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _errorMessage!,
              style: TextStyle(
                color: c.ink,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard({
    required FulookColors c,
    required Color emeraldColor,
    required Color emeraldBg,
    required int videoCount,
    required int verifiedCount,
  }) {
    final photoCount = _resolvedItems.length - videoCount;
    final String evidenceBreakdown;
    if (videoCount > 0 && photoCount > 0) {
      evidenceBreakdown = '$photoCount ảnh • $videoCount video chứng cứ';
    } else if (videoCount > 0) {
      evidenceBreakdown = '$videoCount video chứng cứ';
    } else {
      evidenceBreakdown = '$photoCount ảnh chứng cứ';
    }
    final countSubtitle = 'Xuất cục bộ không cần mạng • $evidenceBreakdown';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
        boxShadow: c.isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
              Text(
                'BÁO CÁO HIỆN TRƯỜNG OFFLINE',
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.7,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: emeraldBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.35),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  '✓ Đã xác thực GNSS',
                  style: TextStyle(
                    color: emeraldColor,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _displayProjectName,
            style: TextStyle(
              color: c.ink,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            countSubtitle,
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
              _buildMetaPill(
                c: c,
                icon: Icons.schedule_rounded,
                label: DateFormat('HH:mm · dd/MM/yyyy').format(_openedAt),
              ),
              if (_effectiveInspectorName.isNotEmpty)
                _buildMetaPill(
                  c: c,
                  icon: Icons.badge_outlined,
                  label: _effectiveInspectorName,
                ),
              if (verifiedCount > 0)
                _buildMetaPill(
                  c: c,
                  icon: Icons.verified_user_outlined,
                  label: '$verifiedCount/${_resolvedItems.length} SHA-256',
                  accentColor: emeraldColor,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetaPill({
    required FulookColors c,
    required IconData icon,
    required String label,
    Color? accentColor,
  }) {
    final color = accentColor ?? c.ink2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        children: [
          Icon(Icons.description_outlined, color: c.muted, size: 32),
          const SizedBox(height: 10),
          Text(
            'Chưa có chứng cứ nào được chọn',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Hãy chọn ảnh hoặc video trong thư viện để tạo báo cáo PDF hiện trường hoàn toàn ngoại tuyến.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.ink2,
              fontSize: 12.5,
              height: 1.4,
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
    required Color emeraldColor,
  }) {
    final meta = item.metadata;
    final locationTitle = (meta?.address != null && meta!.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : _extractFileName(item.file.path);

    final timestamp = meta?.timestamp ?? _fileDateCache[item.file.path];
    final timeStr = timestamp != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(timestamp)
        : 'Không rõ thời gian';

    final hasCoords = meta?.latitude != null && meta?.longitude != null;
    final coordsStr = hasCoords
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            meta!.latitude!,
            meta.longitude!,
            coordFormat,
          )
        : null;

    final note = meta?.customNote.trim() ?? '';
    final hash = meta?.sha256Hash?.trim() ?? '';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 64x64 rounded thumbnail
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 64,
              height: 64,
              child: item.isVideo
                  ? Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
                        ),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.play_circle_filled_rounded,
                            color: Color(0xFF38BDF8),
                            size: 26,
                          ),
                          SizedBox(height: 2),
                          Text(
                            'VIDEO',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                    )
                  : kIsWeb
                      ? Container(
                          color: c.bgControl,
                          child: Icon(
                            Icons.photo_outlined,
                            color: c.muted,
                            size: 22,
                          ),
                        )
                      : Image.file(
                          item.file,
                      width: 64,
                      height: 64,
                      fit: BoxFit.cover,
                      cacheWidth: 180,
                      errorBuilder: (context, error, stackTrace) {
                        return Container(
                          color: c.bgControl,
                          child: Icon(
                            Icons.image_not_supported_outlined,
                            color: c.muted,
                            size: 22,
                          ),
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(width: 12),

          // Evidence Details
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
                  style: TextStyle(
                    color: c.ink2,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (coordsStr != null) ...[
                  const SizedBox(height: 3),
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
                  const SizedBox(height: 4),
                  Text(
                    'Ghi chú: $note',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11.5,
                      fontStyle: FontStyle.italic,
                      height: 1.3,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  hash.isNotEmpty
                      ? '✓ ${StorageService.shortSha256(hash)}'
                      : 'Ảnh cũ • Chưa có dấu SHA-256',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: hash.isNotEmpty ? emeraldColor : c.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
