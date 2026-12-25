import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/logo_picker.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/gallery/gallery_batch_audit_sheet.dart';

enum IntegrityVerifyTab { singleFile, fullLibrary }

String _computeExternalStrippedSha256Isolate(Uint8List bytes) {
  final stripped = StorageService.stripFulookEmbeddedMetadataFromBytes(bytes);
  return StorageService.computeBytesSha256(stripped ?? bytes);
}

String _integrityFileName(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.isNotEmpty ? parts.last : path;
}

class _ExternalInspectResult {
  final MediaMetadata? metadata;
  final String storedHash;
  final String? liveHash;
  final bool? hashMatches;
  final DateTime checkedAt;

  const _ExternalInspectResult({
    required this.metadata,
    required this.storedHash,
    required this.liveHash,
    required this.hashMatches,
    required this.checkedAt,
  });
}

/// Dedicated standalone Integrity Verification screen where users verify
/// single Fulook/external files or run a batch library SHA-256 audit.
class IntegrityVerifyScreen extends StatefulWidget {
  final List<File>? initialFiles;
  final File? initialFile;
  final IntegrityVerifyTab initialTab;

  const IntegrityVerifyScreen({
    super.key,
    this.initialFiles,
    this.initialFile,
    this.initialTab = IntegrityVerifyTab.singleFile,
  });

  @override
  State<IntegrityVerifyScreen> createState() => _IntegrityVerifyScreenState();
}

class _IntegrityVerifyScreenState extends State<IntegrityVerifyScreen> {
  late IntegrityVerifyTab _activeTab = widget.initialTab;

  List<File> _libraryFiles = const [];
  bool _loadingLibrary = true;

  File? _selectedFile;
  MediaMetadata? _selectedMeta;
  MediaIntegrityReport? _singleReport;
  bool _isVerifyingSingle = false;
  bool _isSealingSingle = false;

  _ExternalInspectResult? _externalResult;
  bool _isInspectingExternal = false;

  BatchIntegritySummary? _batchSummary;
  bool _isAuditingBatch = false;
  bool _isSealingBatch = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialFiles != null) {
      _libraryFiles = List<File>.from(widget.initialFiles!);
      _loadingLibrary = false;
    }
    unawaited(_loadLibraryFiles());
    if (widget.initialFile != null) {
      unawaited(_selectAndVerifyFile(widget.initialFile!));
    }
  }

  Future<void> _loadLibraryFiles() async {
    try {
      final files = await StorageService.instance.getSavedPhotos(
        includeDeviceMediaFolders: false,
      );
      if (!mounted) return;
      setState(() {
        _libraryFiles = files;
        _loadingLibrary = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingLibrary = false);
      }
    }
  }

  Rect _shareOriginRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.attached) {
      final origin = box.localToGlobal(Offset.zero);
      if (box.size.width > 0 && box.size.height > 0) {
        return Rect.fromCenter(
          center: origin + Offset(box.size.width * 0.5, box.size.height * 0.5),
          width: 2,
          height: 2,
        );
      }
    }
    final size = MediaQuery.maybeSizeOf(context);
    if (size != null && size.width > 0 && size.height > 0) {
      return Rect.fromLTWH(size.width * 0.5 - 1, size.height * 0.5 - 1, 2, 2);
    }
    return const Rect.fromLTWH(0, 0, 1, 1);
  }

  Future<void> _selectAndVerifyFile(
    File file, {
    MediaIntegrityReport? precomputedReport,
    bool showToast = false,
  }) async {
    HapticFeedback.selectionClick();
    setState(() {
      _activeTab = IntegrityVerifyTab.singleFile;
      _selectedFile = file;
      _externalResult = null;
      _singleReport = precomputedReport;
      _isVerifyingSingle = precomputedReport == null;
    });

    try {
      final meta = await StorageService.instance.loadMediaMetadata(file);
      final report =
          precomputedReport ??
          await StorageService.instance.verifyMediaIntegrity(file);
      if (!mounted || _selectedFile?.path != file.path) return;
      setState(() {
        _selectedMeta = meta;
        _singleReport = report;
        _isVerifyingSingle = false;
      });
      if (showToast) {
        final uiMeta = galleryIntegrityUiMeta(context.fulook, report.status);
        FulookFeedback.show(
          context,
          uiMeta.label,
          tone: report.isVerified
              ? FulookFeedbackTone.success
              : (report.isTampered
                    ? FulookFeedbackTone.error
                    : FulookFeedbackTone.info),
          duration: const Duration(seconds: 2),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isVerifyingSingle = false);
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t(
          'Không thể kiểm tra toàn vẹn tệp lúc này.',
          'Unable to verify file integrity right now.',
        ),
      );
    }
  }

  Future<void> _reverifySelectedFile() async {
    final file = _selectedFile;
    if (file == null || _isVerifyingSingle) return;
    await _selectAndVerifyFile(file, showToast: true);
  }

  Future<void> _sealSelectedFile() async {
    final file = _selectedFile;
    if (file == null || _isSealingSingle || _isVerifyingSingle) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSealingSingle = true);
    try {
      await StorageService.instance.sealExistingMedia(file);
      if (!mounted) return;
      setState(() => _isSealingSingle = false);
      await _selectAndVerifyFile(file, showToast: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSealingSingle = false);
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t(
          'Không thể niêm phong tệp lúc này.',
          'Unable to seal this file right now.',
        ),
      );
    }
  }

  Future<void> _copySha256Sum(File file, MediaIntegrityReport? report) async {
    final hash =
        report?.liveSha256 ?? report?.storedSha256 ?? _selectedMeta?.sha256Hash;
    if (hash == null || hash.trim().isEmpty) return;
    HapticFeedback.selectionClick();
    final line = StorageService.formatSha256SumLine(hash, file.path);
    await Clipboard.setData(ClipboardData(text: line));
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      AppStrings.t('Đã sao chép chuỗi sha256sum', 'Copied sha256sum string'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _exportProofCertificate(
    File file,
    MediaIntegrityReport? report,
  ) async {
    HapticFeedback.selectionClick();
    final effectiveReport =
        report ?? await StorageService.instance.verifyMediaIntegrity(file);
    if (!mounted) return;
    final jsonText = StorageService.instance.buildProofCertificateJson(
      file,
      _selectedMeta,
      effectiveReport,
    );
    try {
      final fileName = '${_integrityFileName(file.path)}.proof.json';
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(utf8.encode(jsonText)),
              mimeType: 'application/json',
              name: fileName,
            ),
          ],
          text: AppStrings.t(
            'Chứng thư SHA-256 FULOOK: ${_integrityFileName(file.path)}',
            'FULOOK SHA-256 Certificate: ${_integrityFileName(file.path)}',
          ),
          sharePositionOrigin: _shareOriginRect(),
        ),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: jsonText));
      if (!mounted) return;
      FulookFeedback.showSuccess(
        context,
        AppStrings.t(
          'Đã sao chép chứng thư SHA-256 JSON vào bộ nhớ tạm',
          'Copied SHA-256 JSON certificate to clipboard',
        ),
        duration: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _pickFulookMediaFile() async {
    HapticFeedback.selectionClick();
    if (_loadingLibrary) {
      await _loadLibraryFiles();
      if (!mounted) return;
    }
    final c = context.fulook;
    final chosen = await showModalBottomSheet<File>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final maxH = MediaQuery.sizeOf(sheetCtx).height * 0.76;
        return Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 680, maxHeight: maxH),
            child: Container(
              key: const ValueKey('integrity_fulook_picker_sheet'),
              decoration: BoxDecoration(
                color: c.bgCard,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              AppStrings.t(
                                'Chọn tệp trong thư viện Fulook',
                                'Select a Fulook Library File',
                              ),
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                            icon: Icon(
                              Icons.close_rounded,
                              color: c.ink2,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: c.hairline),
                    if (_libraryFiles.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 28,
                        ),
                        child: Text(
                          AppStrings.t(
                            'Chưa có ảnh hoặc video nào trong thư viện Fulook.',
                            'No photos or videos in your Fulook library yet.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.muted, fontSize: 13),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          itemCount: _libraryFiles.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: c.hairline,
                            indent: 72,
                            endIndent: 16,
                          ),
                          itemBuilder: (_, index) {
                            final f = _libraryFiles[index];
                            return _buildLibraryPickerRow(
                              c,
                              f,
                              key: ValueKey('integrity_picker_item_$index'),
                              onTap: () => Navigator.of(sheetCtx).pop(f),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    if (chosen != null && mounted) {
      await _selectAndVerifyFile(chosen);
    }
  }

  Future<void> _pickAndVerifyExternalPhoto() async {
    if (_isInspectingExternal) return;
    HapticFeedback.selectionClick();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Kiểm tra ảnh Fulook từ ngoài thiết bị',
        'Inspect external Fulook photo',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    final picked = await pickImageBytesDetailed(
      preserveMetadata: true,
      maxBytes: defaultMaxInspectPickerBytes,
    );
    if (!mounted) return;
    if (picked.tooLarge) {
      FulookFeedback.showError(
        context,
        AppStrings.t(
          'Ảnh vượt quá giới hạn 32 MB nên không thể kiểm tra metadata.',
          'Photo exceeds the 32 MB inspection limit.',
        ),
        duration: const Duration(seconds: 3),
      );
      return;
    }
    final bytes = picked.bytes;
    if (bytes == null || bytes.isEmpty) return;

    setState(() {
      _isInspectingExternal = true;
      _selectedFile = null;
      _selectedMeta = null;
      _singleReport = null;
    });

    try {
      final meta = StorageService.extractFulookMetadataFromImageBytes(bytes);
      bool? hashMatches;
      String? liveHash;
      final storedHash = meta?.sha256Hash?.trim() ?? '';
      if (meta != null && storedHash.isNotEmpty) {
        try {
          final computed = await compute(
            _computeExternalStrippedSha256Isolate,
            bytes,
          );
          liveHash = computed;
          hashMatches = computed.toLowerCase() == storedHash.toLowerCase();
        } catch (_) {
          hashMatches = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _externalResult = _ExternalInspectResult(
          metadata: meta,
          storedHash: storedHash,
          liveHash: liveHash,
          hashMatches: hashMatches,
          checkedAt: DateTime.now(),
        );
        _isInspectingExternal = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isInspectingExternal = false);
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t(
          'Không thể kiểm tra ảnh này lúc này.',
          'Unable to verify this photo right now.',
        ),
      );
    }
  }

  Future<void> _runBatchAudit() async {
    if (_isAuditingBatch || _isSealingBatch) return;
    HapticFeedback.selectionClick();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Kiểm định toàn vẹn SHA-256 hàng loạt',
        'Batch SHA-256 Integrity Audit',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _isAuditingBatch = true);
    try {
      final summary = await StorageService.instance.verifyAllMediaIntegrity(
        files: _libraryFiles.isNotEmpty ? _libraryFiles : null,
      );
      if (!mounted) return;
      setState(() {
        _batchSummary = summary;
        _isAuditingBatch = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isAuditingBatch = false);
      FulookFeedback.showError(
        context,
        e,
        fallback: AppStrings.t(
          'Không thể kiểm tra toàn vẹn thư viện lúc này.',
          'Unable to audit library integrity right now.',
        ),
      );
    }
  }

  Future<void> _sealAllUnsealed() async {
    final summary = _batchSummary;
    if (summary == null || _isSealingBatch || _isAuditingBatch) return;
    HapticFeedback.mediumImpact();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Niêm phong SHA-256 hàng loạt',
        'Batch SHA-256 sealing',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _isSealingBatch = true);
    try {
      for (final item in summary.items) {
        if (!mounted) break;
        if (item.report.status == IntegrityStatus.unsealed) {
          try {
            await StorageService.instance.sealExistingMedia(item.file);
          } catch (_) {}
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isSealingBatch = false);
        await _runBatchAudit();
      }
    }
  }

  Future<void> _copyBatchSha256Sums(BatchIntegritySummary summary) async {
    final lines = <String>[];
    for (final item in summary.items) {
      final hash =
          item.report.liveSha256 ??
          item.report.storedSha256 ??
          item.metadata?.sha256Hash;
      if (hash != null && hash.trim().isNotEmpty) {
        lines.add(StorageService.formatSha256SumLine(hash, item.file.path));
      }
    }
    if (lines.isEmpty) return;
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      AppStrings.t(
        'Đã sao chép ${lines.length} dòng sha256sum',
        'Copied ${lines.length} sha256sum entries',
      ),
      duration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final safePad = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isCompactBar = size.height < 460;
    final bottomPad = math.max(safePad.bottom, 16.0) + 16.0;

    return Scaffold(
      key: const ValueKey('integrity_verify_screen'),
      backgroundColor: c.bgChrome,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(c, compact: isCompactBar),
            _buildSegmentedTabs(c),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
                    children: [
                      if (_activeTab == IntegrityVerifyTab.singleFile)
                        ..._buildSingleFileTab(c)
                      else
                        ..._buildFullLibraryTab(c),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(FulookColors c, {bool compact = false}) {
    return Container(
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.8)),
      ),
      height: compact ? 44 : 48,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            height: 44,
            child: IconButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
              },
              tooltip: AppStrings.t('Quay lại', 'Back'),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: c.ink,
                size: 19,
              ),
            ),
          ),
          Expanded(
            child: Text(
              AppStrings.t('Kiểm tra tính toàn vẹn', 'Integrity Verification'),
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
          const SizedBox(width: 44),
        ],
      ),
    );
  }

  Widget _buildSegmentedTabs(FulookColors c) {
    Widget tabBtn({
      required Key key,
      required IntegrityVerifyTab tab,
      required IconData icon,
      required String label,
    }) {
      final active = _activeTab == tab;
      return Expanded(
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_activeTab == tab) return;
            HapticFeedback.selectionClick();
            setState(() => _activeTab = tab);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: active ? c.skyDeep : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: active ? c.onAccent : c.ink2,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: active ? c.onAccent : c.ink2,
                      fontSize: 12.5,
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

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.8)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.bgControl,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                tabBtn(
                  key: const ValueKey('integrity_tab_single'),
                  tab: IntegrityVerifyTab.singleFile,
                  icon: Icons.verified_user_outlined,
                  label: AppStrings.t('Kiểm tra 1 tệp', 'Single File'),
                ),
                const SizedBox(width: 4),
                tabBtn(
                  key: const ValueKey('integrity_tab_library'),
                  tab: IntegrityVerifyTab.fullLibrary,
                  icon: Icons.fact_check_outlined,
                  label: AppStrings.t('Toàn bộ thư viện', 'Full Library'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSingleFileTab(FulookColors c) {
    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.verified_user_rounded,
                    color: c.skyText,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(
                          'Xác thực tính nguyên bản',
                          'Verify Media Authenticity',
                        ),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        AppStrings.t(
                          'Kiểm tra mã SHA-256, chữ ký niêm phong và metadata của ảnh hoặc video.',
                          'Verify SHA-256 hash, seal signatures, and metadata of a photo or video.',
                        ),
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListenableBuilder(
              listenable: ProService.instance,
              builder: (context, _) {
                final isPro = ProService.instance.isPro;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    GestureDetector(
                      key: const ValueKey('integrity_pick_fulook_btn'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _pickFulookMediaFile,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 40),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: c.skyDeep,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.photo_library_outlined,
                              size: 16,
                              color: c.onAccent,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                AppStrings.t(
                                  'Chọn từ thư viện Fulook',
                                  'Pick from Fulook',
                                ),
                                softWrap: true,
                                style: TextStyle(
                                  color: c.onAccent,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    GestureDetector(
                      key: const ValueKey('integrity_pick_external_btn'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _isInspectingExternal
                          ? null
                          : _pickAndVerifyExternalPhoto,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 40),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: c.skyTint,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_isInspectingExternal)
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: c.skyText,
                                ),
                              )
                            else
                              Icon(
                                Icons.document_scanner_outlined,
                                size: 16,
                                color: c.skyText,
                              ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                AppStrings.t(
                                  'Chọn ảnh từ máy',
                                  'Import from Device',
                                ),
                                softWrap: true,
                                style: TextStyle(
                                  color: c.skyText,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (!isPro) ...[
                              const SizedBox(width: 6),
                              _proBadge(c),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
      if (_selectedFile != null) ...[
        const SizedBox(height: 12),
        _buildSingleFileResultCard(c, _selectedFile!),
      ] else if (_externalResult != null) ...[
        const SizedBox(height: 12),
        _buildExternalResultCard(c, _externalResult!),
      ],
      if (_libraryFiles.isNotEmpty) ...[
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            AppStrings.t('TỆP GẦN ĐÂY TRONG FULOOK', 'RECENT FULOOK FILES'),
            style: TextStyle(
              color: c.ink2,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: c.bgCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < math.min(6, _libraryFiles.length); i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    color: c.hairline,
                    indent: 68,
                    endIndent: 14,
                  ),
                _buildLibraryPickerRow(
                  c,
                  _libraryFiles[i],
                  key: ValueKey('integrity_recent_file_$i'),
                  selected: _selectedFile?.path == _libraryFiles[i].path,
                  onTap: () => _selectAndVerifyFile(_libraryFiles[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  Widget _buildLibraryPickerRow(
    FulookColors c,
    File file, {
    Key? key,
    bool selected = false,
    required VoidCallback onTap,
  }) {
    final isVideo = StorageService.isVideoFile(file);
    final cachedMeta = StorageService.instance.peekCachedMetadata(file.path);
    final name = _integrityFileName(file.path);
    final timeStr = cachedMeta != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(cachedMeta.timestamp)
        : (isVideo ? 'Video' : AppStrings.t('Ảnh', 'Photo'));

    return Material(
      color: selected ? c.skyTint.withValues(alpha: 0.55) : Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: isVideo
                      ? Container(
                          color: c.bgControl,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.videocam_rounded,
                            color: c.skyText,
                            size: 20,
                          ),
                        )
                      : Image.file(
                          file,
                          fit: BoxFit.cover,
                          cacheWidth: 128,
                          errorBuilder: (_, _, _) => Container(
                            color: c.bgControl,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.photo_outlined,
                              color: c.muted,
                              size: 20,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      timeStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.chevron_right_rounded,
                size: 18,
                color: selected ? c.skyText : c.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSingleFileResultCard(FulookColors c, File file) {
    final report = _singleReport;
    final uiMeta = galleryIntegrityUiMeta(c, report?.status);
    final displayHash =
        report?.liveSha256 ?? report?.storedSha256 ?? _selectedMeta?.sha256Hash;
    final hasAnyHash = displayHash != null && displayHash.trim().isNotEmpty;
    final hasMismatch =
        report?.storedSha256 != null &&
        report?.liveSha256 != null &&
        report!.storedSha256!.toUpperCase() !=
            report.liveSha256!.toUpperCase();
    final isVideo = StorageService.isVideoFile(file);

    return Container(
      key: const ValueKey('integrity_single_result_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: isVideo
                      ? Container(
                          color: c.bgControl,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.videocam_rounded,
                            color: c.skyText,
                            size: 20,
                          ),
                        )
                      : Image.file(
                          file,
                          fit: BoxFit.cover,
                          cacheWidth: 128,
                          errorBuilder: (_, _, _) => Container(
                            color: c.bgControl,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: c.muted,
                              size: 20,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _integrityFileName(file.path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _selectedMeta != null
                          ? DateFormat(
                              'HH:mm · dd/MM/yyyy',
                            ).format(_selectedMeta!.timestamp)
                          : (isVideo ? 'Video' : AppStrings.t('Ảnh', 'Photo')),
                      style: TextStyle(color: c.ink2, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('integrity_status_banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: uiMeta.bg,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              children: [
                if (_isVerifyingSingle)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: uiMeta.fg,
                    ),
                  )
                else
                  Icon(uiMeta.icon, size: 19, color: uiMeta.fg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isVerifyingSingle
                        ? AppStrings.t(
                            'Đang kiểm tra SHA-256...',
                            'Checking SHA-256...',
                          )
                        : uiMeta.label,
                    style: TextStyle(
                      color: uiMeta.fg,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (report != null &&
              (report.captureSealValid != null ||
                  report.metadataSealValid != null ||
                  report.hmacValid != null ||
                  report.chainValid != null ||
                  report.originalValid != null ||
                  report.watermarkSealValid != null)) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (report.captureSealValid != null)
                  _checkPill(
                    c,
                    AppStrings.t('Niêm phong chụp', 'Capture seal'),
                    report.captureSealValid,
                  ),
                if (report.metadataSealValid != null)
                  _checkPill(c, 'Metadata', report.metadataSealValid),
                if (report.hmacValid != null)
                  _checkPill(
                    c,
                    AppStrings.t('HMAC thiết bị', 'Device HMAC'),
                    report.hmacValid,
                  ),
                if (report.chainValid != null)
                  _checkPill(
                    c,
                    AppStrings.t('Chuỗi bằng chứng', 'Evidence chain'),
                    report.chainValid,
                  ),
                if (report.originalValid != null)
                  _checkPill(
                    c,
                    AppStrings.t('Ảnh gốc', 'Original'),
                    report.originalValid,
                  ),
                if (report.watermarkSealValid != null)
                  _checkPill(
                    c,
                    AppStrings.t('Tem ảnh', 'Stamp'),
                    report.watermarkSealValid,
                  ),
              ],
            ),
          ],
          if (hasAnyHash) ...[
            const SizedBox(height: 10),
            _hashBox(
              c,
              label: 'SHA-256',
              value: displayHash,
            ),
          ],
          if (hasMismatch) ...[
            const SizedBox(height: 8),
            _hashBox(
              c,
              label: AppStrings.t('Đã lưu lúc chụp', 'Saved at capture'),
              value: report.storedSha256!,
              valueColor: c.danger,
            ),
          ],
          if (report != null) ...[
            if (report.detail != null && report.detail!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                report.detail!,
                style: TextStyle(color: c.ink2, fontSize: 12, height: 1.35),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              AppStrings.t(
                'Kiểm tra lúc: ${DateFormat('HH:mm:ss dd/MM/yyyy').format(report.checkedAt)}',
                'Checked at: ${DateFormat('HH:mm:ss dd/MM/yyyy').format(report.checkedAt)}',
              ),
              style: TextStyle(color: c.muted, fontSize: 11),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _actionChip(
                c,
                key: const ValueKey('integrity_reverify_btn'),
                icon: Icons.refresh_rounded,
                label: AppStrings.t('Xác minh lại', 'Re-verify'),
                onTap: _isVerifyingSingle ? null : _reverifySelectedFile,
              ),
              if (hasAnyHash)
                _actionChip(
                  c,
                  key: const ValueKey('integrity_copy_sha256_btn'),
                  icon: Icons.copy_rounded,
                  label: AppStrings.t('Sao chép sha256sum', 'Copy sha256sum'),
                  onTap: () => _copySha256Sum(file, report),
                ),
              _actionChip(
                c,
                key: const ValueKey('integrity_export_proof_btn'),
                icon: Icons.article_outlined,
                label: AppStrings.t(
                  'Xuất chứng thư JSON',
                  'Export JSON Certificate',
                ),
                onTap: () => _exportProofCertificate(file, report),
              ),
              if (report?.status == IntegrityStatus.unsealed)
                _actionChip(
                  c,
                  key: const ValueKey('integrity_seal_now_btn'),
                  icon: Icons.lock_outline_rounded,
                  label: _isSealingSingle
                      ? AppStrings.t('Đang niêm phong...', 'Sealing...')
                      : AppStrings.t('Niêm phong ngay', 'Seal Now'),
                  primary: true,
                  onTap: _isSealingSingle ? null : _sealSelectedFile,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExternalResultCard(
    FulookColors c,
    _ExternalInspectResult res,
  ) {
    final meta = res.metadata;
    final Color fg;
    final Color bg;
    final IconData icon;
    final String statusText;

    if (meta == null) {
      fg = c.ink2;
      bg = c.bgControl;
      icon = Icons.info_outline_rounded;
      statusText = AppStrings.t(
        'Không thấy dữ liệu niêm phong Fulook',
        'No embedded Fulook seal found',
      );
    } else if (res.hashMatches == true) {
      fg = c.emerald;
      bg = c.emeraldTint;
      icon = Icons.verified_rounded;
      statusText = AppStrings.t(
        'SHA-256 hợp lệ · Ảnh nguyên bản',
        'SHA-256 verified · Unaltered pixels',
      );
    } else if (res.hashMatches == false) {
      fg = c.danger;
      bg = c.dangerTint;
      icon = Icons.gpp_bad_rounded;
      statusText = AppStrings.t(
        'Cảnh báo: SHA-256 không khớp — Ảnh đã bị chỉnh sửa hoặc nén lại!',
        'Warning: SHA-256 mismatch — Photo pixels were altered or re-encoded!',
      );
    } else {
      fg = c.skyText;
      bg = c.skyTint;
      icon = Icons.shield_outlined;
      statusText = AppStrings.t(
        'Đã đọc thông số Fulook từ ảnh ngoài',
        'Fulook metadata found in external photo',
      );
    }

    return Container(
      key: const ValueKey('integrity_external_result_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              children: [
                Icon(icon, size: 19, color: fg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    statusText,
                    style: TextStyle(
                      color: fg,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (meta == null)
            Text(
              AppStrings.t(
                'Ảnh này chưa có dữ liệu gốc nhúng của Fulook (có thể đã bị nén lại qua mạng xã hội hoặc chụp bằng ứng dụng khác).',
                'This photo has no embedded Fulook metadata (it may have been re-encoded by messaging apps or captured with another camera).',
              ),
              style: TextStyle(color: c.ink2, fontSize: 12.5, height: 1.4),
            )
          else ...[
            Text(
              AppStrings.t(
                'Thời gian: ${DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp)}',
                'Time: ${DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp)}',
              ),
              style: TextStyle(color: c.ink, fontSize: 12.5),
            ),
            if ((meta.address ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                AppStrings.t(
                  'Địa chỉ: ${meta.address!.trim()}',
                  'Address: ${meta.address!.trim()}',
                ),
                style: TextStyle(color: c.ink, fontSize: 12.5),
              ),
            ],
            if (meta.latitude != null && meta.longitude != null) ...[
              const SizedBox(height: 5),
              Text(
                AppStrings.t(
                  'Tọa độ: ${meta.latitude!.toStringAsFixed(6)}, ${meta.longitude!.toStringAsFixed(6)}',
                  'Coordinates: ${meta.latitude!.toStringAsFixed(6)}, ${meta.longitude!.toStringAsFixed(6)}',
                ),
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ],
            if (meta.projectName.trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                AppStrings.t(
                  'Dự án: ${meta.projectName.trim()}',
                  'Project: ${meta.projectName.trim()}',
                ),
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ],
            if (res.storedHash.isNotEmpty) ...[
              const SizedBox(height: 10),
              _hashBox(
                c,
                label: AppStrings.t('SHA-256 nhúng gốc', 'Embedded SHA-256'),
                value: res.storedHash,
              ),
            ],
            if (res.hashMatches == false &&
                res.liveHash != null &&
                res.liveHash!.isNotEmpty) ...[
              const SizedBox(height: 8),
              _hashBox(
                c,
                label: AppStrings.t('SHA-256 thực tế', 'Computed SHA-256'),
                value: res.liveHash!,
                valueColor: c.danger,
              ),
            ],
          ],
        ],
      ),
    );
  }

  List<Widget> _buildFullLibraryTab(FulookColors c) {
    final summary = _batchSummary;
    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.bgCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                'Kiểm định toàn bộ thư viện',
                'Full Library Integrity Audit',
              ),
              style: TextStyle(
                color: c.ink,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              summary == null
                  ? AppStrings.t(
                      'Quét dấu vân tay SHA-256 và chữ ký niêm phong cho toàn bộ ảnh và video Fulook trên thiết bị.',
                      'Scan SHA-256 fingerprints and seal signatures across all Fulook photos and videos on this device.',
                    )
                  : AppStrings.t(
                      'Đã quét ${summary.totalChecked} tệp trên thiết bị',
                      'Scanned ${summary.totalChecked} files on device',
                    ),
              style: TextStyle(color: c.ink2, fontSize: 12, height: 1.35),
            ),
            const SizedBox(height: 12),
            ListenableBuilder(
              listenable: ProService.instance,
              builder: (context, _) {
                final isPro = ProService.instance.isPro;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    GestureDetector(
                      key: const ValueKey('integrity_batch_audit_btn'),
                      behavior: HitTestBehavior.opaque,
                      onTap: (_isAuditingBatch || _isSealingBatch)
                          ? null
                          : _runBatchAudit,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 42),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: c.skyDeep,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_isAuditingBatch)
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.onAccent,
                                ),
                              )
                            else
                              Icon(
                                Icons.fact_check_outlined,
                                size: 16,
                                color: c.onAccent,
                              ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _isAuditingBatch
                                    ? AppStrings.t(
                                        'Đang quét SHA-256...',
                                        'Scanning SHA-256...',
                                      )
                                    : AppStrings.t(
                                        'Quét toàn bộ thư viện',
                                        'Audit Full Library',
                                      ),
                                softWrap: true,
                                style: TextStyle(
                                  color: c.onAccent,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (!isPro) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.onAccent.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'PRO',
                                  style: TextStyle(
                                    color: c.onAccent,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (summary != null && summary.unsealedCount > 0)
                      GestureDetector(
                        key: const ValueKey('integrity_batch_seal_all_btn'),
                        behavior: HitTestBehavior.opaque,
                        onTap: (_isSealingBatch || _isAuditingBatch)
                            ? null
                            : _sealAllUnsealed,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 42),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: c.skyTint,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 15,
                                color: c.skyText,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  _isSealingBatch
                                      ? AppStrings.t(
                                          'Đang niêm phong...',
                                          'Sealing...',
                                        )
                                      : AppStrings.t(
                                          'Niêm phong ${summary.unsealedCount} tệp',
                                          'Seal ${summary.unsealedCount} files',
                                        ),
                                  softWrap: true,
                                  style: TextStyle(
                                    color: c.skyText,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (summary != null) ...[
              const SizedBox(height: 12),
              if (summary.totalChecked == 0)
                Text(
                  AppStrings.t(
                    'Chưa có ảnh/video nào để kiểm tra.',
                    'No photos or videos to audit yet.',
                  ),
                  style: TextStyle(color: c.muted, fontSize: 12.5),
                )
              else ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _statPill(
                      AppStrings.t(
                        'Toàn vẹn: ${summary.verifiedCount}',
                        'Verified: ${summary.verifiedCount}',
                      ),
                      c.emerald,
                      c.emeraldTint,
                    ),
                    _statPill(
                      AppStrings.t(
                        'Bị sửa đổi: ${summary.tamperedCount}',
                        'Tampered: ${summary.tamperedCount}',
                      ),
                      summary.tamperedCount > 0 ? c.danger : c.ink2,
                      summary.tamperedCount > 0 ? c.dangerTint : c.bgControl,
                    ),
                    if (summary.missingCount > 0)
                      _statPill(
                        AppStrings.t(
                          'Thiếu tệp: ${summary.missingCount}',
                          'Missing: ${summary.missingCount}',
                        ),
                        c.danger,
                        c.dangerTint,
                      ),
                    _statPill(
                      AppStrings.t(
                        'Chưa ký: ${summary.unsealedCount}',
                        'Unsealed: ${summary.unsealedCount}',
                      ),
                      c.ink2,
                      c.bgControl,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _hashBox(
                  c,
                  label:
                      'Manifest SHA-256 (${StorageService.shortSha256(summary.manifestSha256)})',
                  value: summary.manifestSha256,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _actionChip(
                      c,
                      key: const ValueKey('integrity_batch_copy_manifest_btn'),
                      icon: Icons.copy_rounded,
                      label: AppStrings.t('Chép Manifest', 'Copy Manifest'),
                      onTap: () async {
                        await Clipboard.setData(
                          ClipboardData(text: summary.manifestSha256),
                        );
                        if (!mounted) return;
                        FulookFeedback.showSuccess(
                          context,
                          AppStrings.t(
                            'Đã sao chép Manifest SHA-256',
                            'SHA-256 Manifest copied',
                          ),
                          duration: const Duration(seconds: 2),
                        );
                      },
                    ),
                    _actionChip(
                      c,
                      key: const ValueKey('integrity_batch_copy_sha256sum_btn'),
                      icon: Icons.list_alt_rounded,
                      label: AppStrings.t(
                        'Chép sha256sum',
                        'Copy sha256sum',
                      ),
                      onTap: () => _copyBatchSha256Sums(summary),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
      if (summary != null && summary.items.isNotEmpty) ...[
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            AppStrings.t(
              'KẾT QUẢ TỪNG TỆP (${summary.items.length})',
              'PER-FILE RESULTS (${summary.items.length})',
            ),
            style: TextStyle(
              color: c.ink2,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          key: const ValueKey('integrity_batch_results_list'),
          decoration: BoxDecoration(
            color: c.bgCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < summary.items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    color: c.hairline,
                    indent: 44,
                    endIndent: 14,
                  ),
                Builder(
                  builder: (_) {
                    final item = summary.items[i];
                    final uiMeta = galleryIntegrityUiMeta(
                      c,
                      item.report.status,
                    );
                    return Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: ValueKey('integrity_batch_item_$i'),
                        onTap: () => _selectAndVerifyFile(
                          item.file,
                          precomputedReport: item.report,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Icon(uiMeta.icon, color: uiMeta.fg, size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _integrityFileName(item.file.path),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: c.ink,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 1.5),
                                    Text(
                                      uiMeta.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: uiMeta.fg,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: c.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  Widget _proBadge(FulookColors c) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: c.skyDeep,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'PRO',
        style: TextStyle(
          color: c.onAccent,
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  Widget _statPill(String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _checkPill(FulookColors c, String label, bool? ok) {
    final pass = ok == true;
    final fg = ok == null ? c.ink2 : (pass ? c.emerald : c.danger);
    final bg = ok == null
        ? c.bgControl
        : (pass ? c.emeraldTint : c.dangerTint);
    final icon = ok == null
        ? Icons.remove_circle_outline_rounded
        : (pass ? Icons.check_circle_rounded : Icons.cancel_rounded);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              softWrap: true,
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hashBox(
    FulookColors c, {
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: c.ink2,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          SelectableText(
            value,
            style: TextStyle(
              color: valueColor ?? c.ink,
              fontSize: 10.5,
              fontFamily: 'monospace',
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionChip(
    FulookColors c, {
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    bool primary = false,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7.5),
        decoration: BoxDecoration(
          color: primary ? c.skyDeep : c.skyTint,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14.5, color: primary ? c.onAccent : c.skyText),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                softWrap: true,
                style: TextStyle(
                  color: primary ? c.onAccent : c.skyText,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
