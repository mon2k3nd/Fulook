import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Maps an [IntegrityStatus] to display label, icon, and theme-aware colors.
({String label, IconData icon, Color fg, Color bg}) galleryIntegrityUiMeta(
  FulookColors c,
  IntegrityStatus? status,
) {
  switch (status) {
    case IntegrityStatus.verified:
      return (
        label: AppStrings.t('Toàn vẹn • Khớp SHA-256', 'Verified • SHA-256 match'),
        icon: Icons.verified_user_rounded,
        fg: c.emerald,
        bg: c.emeraldTint,
      );
    case IntegrityStatus.fileTampered:
      return (
        label: AppStrings.t('Cảnh báo: File đã bị sửa đổi!', 'Warning: File has been modified!'),
        icon: Icons.gpp_bad_rounded,
        fg: c.danger,
        bg: c.dangerTint,
      );
    case IntegrityStatus.metadataTampered:
      return (
        label: AppStrings.t('Cảnh báo: Metadata không khớp', 'Warning: Metadata mismatch'),
        icon: Icons.warning_amber_rounded,
        fg: c.warning,
        bg: c.dangerTint,
      );
    case IntegrityStatus.unsealed:
      return (
        label: AppStrings.t('Chưa niêm phong SHA-256', 'Not SHA-256 sealed'),
        icon: Icons.shield_outlined,
        fg: c.ink2,
        bg: c.bgChrome,
      );
    case IntegrityStatus.missingFile:
      return (
        label: AppStrings.t('Thiếu tệp trên thiết bị', 'File missing on device'),
        icon: Icons.broken_image_outlined,
        fg: c.danger,
        bg: c.dangerTint,
      );
    case null:
      return (
        label: AppStrings.t('Đang kiểm tra SHA-256...', 'Checking SHA-256...'),
        icon: Icons.shield_outlined,
        fg: c.ink2,
        bg: c.bgChrome,
      );
  }
}

String _extractFileName(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.isNotEmpty ? parts.last : path;
}

/// Modal sheet displaying batch SHA-256 integrity audit results and allowing
/// unsealed media files to be sealed.
class BatchIntegrityAuditSheet extends StatefulWidget {
  final List<File> files;

  const BatchIntegrityAuditSheet({super.key, required this.files});

  @override
  State<BatchIntegrityAuditSheet> createState() =>
      _BatchIntegrityAuditSheetState();
}

class _BatchIntegrityAuditSheetState extends State<BatchIntegrityAuditSheet> {
  BatchIntegritySummary? _summary;
  bool _isScanning = true;
  bool _isSealing = false;

  @override
  void initState() {
    super.initState();
    _runAudit();
  }

  Future<void> _runAudit() async {
    if (mounted) setState(() => _isScanning = true);
    try {
      final summary = await StorageService.instance.verifyAllMediaIntegrity(
        files: widget.files,
      );
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _isScanning = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isScanning = false);
    }
  }

  Future<void> _sealUnsealed() async {
    final summary = _summary;
    if (summary == null || _isSealing) return;
    setState(() => _isSealing = true);
    try {
      for (final item in summary.items) {
        if (!mounted) return;
        if (item.report.status == IntegrityStatus.unsealed) {
          try {
            await StorageService.instance.sealExistingMedia(item.file);
          } catch (_) {}
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isSealing = false);
        await _runAudit();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final summary = _summary;
    final maxH = MediaQuery.sizeOf(context).height * 0.78;
    return Container(
      key: const ValueKey('batch_integrity_audit_sheet'),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.verified_user_rounded, color: c.skyDeep, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        AppStrings.t('Kiểm tra toàn vẹn SHA-256', 'SHA-256 Integrity Audit'),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('batch_audit_rescan_btn'),
                      tooltip: AppStrings.t('Quét lại', 'Rescan'),
                      onPressed: (_isScanning || _isSealing) ? null : _runAudit,
                      icon: Icon(Icons.refresh_rounded, color: c.ink2, size: 20),
                    ),
                    IconButton(
                      tooltip: AppStrings.t('Đóng', 'Close'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded, color: c.ink2, size: 20),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              if (_isScanning)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: c.skyDeep,
                    ),
                  ),
                )
              else if (summary == null || summary.totalChecked == 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    AppStrings.t('Chưa có ảnh/video nào để kiểm tra.', 'No photos or videos to audit yet.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.muted, fontSize: 13),
                  ),
                )
              else ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _statPill(
                      c,
                      AppStrings.t('Toàn vẹn: ${summary.verifiedCount}', 'Verified: ${summary.verifiedCount}'),
                      c.emerald,
                      c.emeraldTint,
                    ),
                    _statPill(
                      c,
                      AppStrings.t('Bị sửa đổi: ${summary.tamperedCount}', 'Tampered: ${summary.tamperedCount}'),
                      summary.tamperedCount > 0 ? c.danger : c.ink2,
                      summary.tamperedCount > 0 ? c.dangerTint : c.bgChrome,
                    ),
                    if (summary.missingCount > 0)
                      _statPill(
                        c,
                        AppStrings.t('Thiếu tệp: ${summary.missingCount}', 'Missing: ${summary.missingCount}'),
                        c.danger,
                        c.dangerTint,
                      ),
                    _statPill(
                      c,
                      AppStrings.t('Chưa ký: ${summary.unsealedCount}', 'Unsealed: ${summary.unsealedCount}'),
                      c.ink2,
                      c.bgChrome,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Manifest SHA-256: ${StorageService.shortSha256(summary.manifestSha256)}',
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('batch_audit_copy_manifest_btn'),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: summary.manifestSha256),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context)
                          ..clearSnackBars()
                          ..showSnackBar(
                            SnackBar(
                              content: Text(AppStrings.t('Đã sao chép Manifest SHA-256', 'SHA-256 Manifest copied')),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                      },
                      child: Text(
                        AppStrings.t('Chép Manifest', 'Copy Manifest'),
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (summary.unsealedCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ElevatedButton.icon(
                      key: const ValueKey('batch_audit_seal_all_btn'),
                      onPressed: _isSealing ? null : _sealUnsealed,
                      icon: const Icon(Icons.lock_outline_rounded, size: 16),
                      label: Text(
                        _isSealing
                            ? AppStrings.t('Đang niêm phong...', 'Sealing...')
                            : AppStrings.t('Niêm phong ${summary.unsealedCount} tệp chưa ký', 'Seal ${summary.unsealedCount} unsealed files'),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.skyDeep,
                        foregroundColor: c.onAccent,
                        elevation: 0,
                      ),
                    ),
                  ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: summary.items.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: c.hairline),
                    itemBuilder: (_, idx) {
                      final item = summary.items[idx];
                      final uiMeta = galleryIntegrityUiMeta(
                        c,
                        item.report.status,
                      );
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Icon(uiMeta.icon, color: uiMeta.fg, size: 17),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _extractFileName(item.file.path),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.ink,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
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
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _statPill(FulookColors c, String text, Color fg, Color bg) {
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
}
