import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Opens the cryptographic integrity verification sheet for [file].
Future<void> showGalleryIntegritySheet(
  BuildContext context, {
  required File file,
  MediaMetadata? metadata,
  MediaIntegrityReport? initialReport,
  ValueChanged<MediaIntegrityReport>? onVerified,
  Future<void> Function()? onCopySha256,
  Future<void> Function(MediaIntegrityReport report)? onExportProof,
  Future<void> Function()? onSealNow,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => GalleryIntegritySheet(
      file: file,
      metadata: metadata,
      initialReport: initialReport,
      onVerified: onVerified,
      onCopySha256: onCopySha256,
      onExportProof: onExportProof,
      onSealNow: onSealNow,
    ),
  );
}

/// Bottom sheet displaying live SHA-256, HMAC, and chain verification details
/// for a single media file.
class GalleryIntegritySheet extends StatefulWidget {
  final File file;
  final MediaMetadata? metadata;
  final MediaIntegrityReport? initialReport;
  final ValueChanged<MediaIntegrityReport>? onVerified;
  final Future<void> Function()? onCopySha256;
  final Future<void> Function(MediaIntegrityReport report)? onExportProof;
  final Future<void> Function()? onSealNow;

  const GalleryIntegritySheet({
    super.key,
    required this.file,
    this.metadata,
    this.initialReport,
    this.onVerified,
    this.onCopySha256,
    this.onExportProof,
    this.onSealNow,
  });

  @override
  State<GalleryIntegritySheet> createState() => _GalleryIntegritySheetState();
}

class _GalleryIntegritySheetState extends State<GalleryIntegritySheet> {
  MediaIntegrityReport? _report;
  bool _isVerifying = true;
  bool _isSealing = false;

  @override
  void initState() {
    super.initState();
    _report = widget.initialReport;
    _runVerify();
  }

  Future<void> _runVerify() async {
    if (mounted) setState(() => _isVerifying = true);
    try {
      final report =
          await StorageService.instance.verifyMediaIntegrity(widget.file);
      if (!mounted) return;
      setState(() {
        _report = report;
        _isVerifying = false;
      });
      widget.onVerified?.call(report);
    } catch (_) {
      if (mounted) setState(() => _isVerifying = false);
    }
  }

  Future<void> _handleSealNow() async {
    if (_isSealing) return;
    setState(() => _isSealing = true);
    try {
      if (widget.onSealNow != null) {
        await widget.onSealNow!();
      } else {
        await StorageService.instance.sealExistingMedia(widget.file);
      }
      if (!mounted) return;
      await _runVerify();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.t(
                'Không thể niêm phong tệp lúc này.',
                'Unable to seal this file right now.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSealing = false);
    }
  }

  ({String title, String subtitle, IconData icon, Color fg, Color bg})
      _statusMeta(FulookColors c, IntegrityStatus status) {
    switch (status) {
      case IntegrityStatus.verified:
        return (
          title: AppStrings.t('Hợp lệ', 'Valid'),
          subtitle: AppStrings.t('Toàn vẹn • Khớp SHA-256 & chữ ký niêm phong', 'Intact • SHA-256 & seal signature match'),
          icon: Icons.verified_user_rounded,
          fg: c.emerald,
          bg: c.emeraldTint,
        );
      case IntegrityStatus.fileTampered:
        return (
          title: AppStrings.t('Bị chỉnh sửa', 'Modified'),
          subtitle: AppStrings.t('Tệp ảnh/video đã bị thay đổi so với SHA-256 gốc', 'Photo/video file differs from original SHA-256'),
          icon: Icons.gpp_bad_rounded,
          fg: c.danger,
          bg: c.dangerTint,
        );
      case IntegrityStatus.metadataTampered:
        return (
          title: AppStrings.t('Bị chỉnh sửa', 'Modified'),
          subtitle: AppStrings.t('Metadata hoặc chữ ký niêm phong không khớp', 'Metadata or seal signature mismatch'),
          icon: Icons.gpp_bad_rounded,
          fg: c.danger,
          bg: c.dangerTint,
        );
      case IntegrityStatus.unsealed:
        return (
          title: AppStrings.t('Chưa niêm phong', 'Unsealed'),
          subtitle: AppStrings.t('Tệp chưa có chữ ký SHA-256 / HMAC', 'File does not have a SHA-256 / HMAC seal yet'),
          icon: Icons.shield_outlined,
          fg: c.ink2,
          bg: c.bgControl,
        );
      case IntegrityStatus.missingFile:
        return (
          title: AppStrings.t('Không tìm thấy tệp', 'File not found'),
          subtitle: AppStrings.t('Tệp gốc không còn tồn tại trên thiết bị', 'Original file no longer exists on this device'),
          icon: Icons.error_outline_rounded,
          fg: c.danger,
          bg: c.dangerTint,
        );
    }
  }

  Widget _checkPill(FulookColors c, String label, bool? ok) {
    final bool pass = ok == true;
    final Color fg = ok == null ? c.ink2 : (pass ? c.emerald : c.danger);
    final Color bg =
        ok == null ? c.bgControl : (pass ? c.emeraldTint : c.dangerTint);
    final IconData icon = ok == null
        ? Icons.remove_circle_outline_rounded
        : (pass ? Icons.check_circle_rounded : Icons.cancel_rounded);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _hashBlock(
    FulookColors c, {
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Container(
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
              fontSize: 11,
              fontFamily: 'monospace',
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final report = _report;
    final displayHash =
        report?.liveSha256 ?? report?.storedSha256 ?? widget.metadata?.sha256Hash;
    final hasAnyHash = displayHash != null && displayHash.trim().isNotEmpty;
    final hasStoredMismatch = report?.storedSha256 != null &&
        report?.liveSha256 != null &&
        report!.storedSha256!.toUpperCase() !=
            report.liveSha256!.toUpperCase();
    final maxH = MediaQuery.sizeOf(context).height * 0.78;

    return Container(
      key: const ValueKey('gallery_integrity_sheet'),
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.verified_user_rounded, color: c.skyText, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      AppStrings.t('Kiểm tra tính toàn vẹn', 'Integrity Verification'),
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: c.ink2, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_isVerifying && report == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: c.skyDeep,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          AppStrings.t('Đang kiểm tra SHA-256 & HMAC...', 'Verifying SHA-256 & HMAC...'),
                          style: TextStyle(color: c.ink2, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                )
              else if (report == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: c.danger,
                          size: 28,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          AppStrings.t(
                            'Không thể kiểm tra toàn vẹn tệp lúc này.',
                            'Unable to verify file integrity right now.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.ink2, fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _runVerify,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(AppStrings.current.retry),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                Builder(
                  builder: (_) {
                    final meta = _statusMeta(c, report.status);
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: meta.bg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(meta.icon, color: meta.fg, size: 24),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  meta.title,
                                  style: TextStyle(
                                    color: meta.fg,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  meta.subtitle,
                                  style: TextStyle(
                                    color: meta.fg.withValues(alpha: 0.9),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_isVerifying)
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: meta.fg,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                if (report.captureSealValid != null ||
                    report.metadataSealValid != null ||
                    report.hmacValid != null ||
                    report.chainValid != null ||
                    report.originalValid != null ||
                    report.watermarkSealValid != null) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (report.captureSealValid != null)
                        _checkPill(c, AppStrings.t('Niêm phong chụp', 'Capture seal'), report.captureSealValid),
                      if (report.metadataSealValid != null)
                        _checkPill(c, 'Metadata', report.metadataSealValid),
                      if (report.hmacValid != null)
                        _checkPill(c, AppStrings.t('HMAC thiết bị', 'Device HMAC'), report.hmacValid),
                      if (report.chainValid != null)
                        _checkPill(c, AppStrings.t('Chuỗi bằng chứng', 'Evidence chain'), report.chainValid),
                      if (report.originalValid != null)
                        _checkPill(c, AppStrings.t('Ảnh gốc', 'Original'), report.originalValid),
                      if (report.watermarkSealValid != null)
                        _checkPill(c, AppStrings.t('Tem ảnh', 'Stamp'), report.watermarkSealValid),
                    ],
                  ),
                ],
                if (hasAnyHash) ...[
                  const SizedBox(height: 12),
                  _hashBlock(
                    c,
                    label: AppStrings.t('Mã xác thực hiện tại', 'Current Verification Code'),
                    value: StorageService.shortSha256(displayHash),
                  ),
                ],
                if (hasStoredMismatch) ...[
                  const SizedBox(height: 8),
                  _hashBlock(
                    c,
                    label: AppStrings.t('Mã xác thực lúc chụp', 'Saved Code at Capture'),
                    value: StorageService.shortSha256(report.storedSha256!),
                    valueColor: c.danger,
                  ),
                ],
                if (report.detail != null &&
                    report.detail!.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    report.detail!,
                    style: TextStyle(color: c.ink2, fontSize: 12, height: 1.35),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  AppStrings.t('Kiểm tra lúc: ${DateFormat('HH:mm:ss dd/MM/yyyy').format(report.checkedAt)}', 'Checked at: ${DateFormat('HH:mm:ss dd/MM/yyyy').format(report.checkedAt)}'),
                  style: TextStyle(color: c.ink2, fontSize: 11.5),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('gallery_integrity_reverify_btn'),
                      onPressed: _isVerifying
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              _runVerify();
                            },
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: Text(AppStrings.t('Kiểm tra lại', 'Re-verify')),
                    ),
                    if (hasAnyHash && widget.onCopySha256 != null)
                      OutlinedButton.icon(
                        key: const ValueKey('gallery_integrity_copy_btn'),
                        onPressed: () => widget.onCopySha256!(),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: Text(AppStrings.t('Sao chép SHA-256', 'Copy SHA-256')),
                      ),
                    if (widget.onExportProof != null)
                      OutlinedButton.icon(
                        key:
                            const ValueKey('gallery_integrity_export_proof_btn'),
                        onPressed: () => widget.onExportProof!(report),
                        icon: const Icon(Icons.article_outlined, size: 17),
                        label: Text(AppStrings.t('Xuất chứng thư JSON', 'Export JSON Certificate')),
                      ),
                    if (report.status == IntegrityStatus.unsealed)
                      FilledButton.icon(
                        key: const ValueKey('gallery_integrity_seal_btn'),
                        onPressed: _isSealing ? null : _handleSealNow,
                        style: FilledButton.styleFrom(
                          backgroundColor: c.skyDeep,
                          foregroundColor: c.onAccent,
                        ),
                        icon: const Icon(Icons.lock_outline_rounded, size: 17),
                        label: Text(
                          _isSealing ? AppStrings.t('Đang niêm phong...', 'Sealing...') : AppStrings.t('Niêm phong ngay', 'Seal Now'),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
