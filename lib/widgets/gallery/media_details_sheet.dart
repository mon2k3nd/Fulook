import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';

String _detailsFileName(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  return parts.isNotEmpty ? parts.last : path;
}

String _detailsFormatSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}

String _detailsFormatDuration(Duration duration) {
  if (duration.inMilliseconds <= 0) return '00:00';
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

/// Presents a crisp, tidy Photo / Video Details modal bottom sheet.
Future<void> showMediaDetailsSheet(
  BuildContext context, {
  required File file,
  required bool isVideo,
  MediaMetadata? metadata,
  DateTime? timestamp,
  int? fileSizeBytes,
  Duration? videoDuration,
  Size? videoResolution,
  Uint8List? videoThumbnailBytes,
  required CoordinateFormat coordinateFormat,
  VoidCallback? onShare,
  VoidCallback? onEditNote,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => MediaDetailsSheet(
      file: file,
      isVideo: isVideo,
      metadata: metadata,
      timestamp: timestamp,
      fileSizeBytes: fileSizeBytes,
      videoDuration: videoDuration,
      videoResolution: videoResolution,
      videoThumbnailBytes: videoThumbnailBytes,
      coordinateFormat: coordinateFormat,
      onShare: onShare,
      onEditNote: onEditNote,
    ),
  );
}

/// Concise, well-organized Photo & Video Details sheet without integrity clutter.
class MediaDetailsSheet extends StatefulWidget {
  final File file;
  final bool isVideo;
  final MediaMetadata? metadata;
  final DateTime? timestamp;
  final int? fileSizeBytes;
  final Duration? videoDuration;
  final Size? videoResolution;
  final Uint8List? videoThumbnailBytes;
  final CoordinateFormat coordinateFormat;
  final VoidCallback? onShare;
  final VoidCallback? onEditNote;

  const MediaDetailsSheet({
    super.key,
    required this.file,
    required this.isVideo,
    this.metadata,
    this.timestamp,
    this.fileSizeBytes,
    this.videoDuration,
    this.videoResolution,
    this.videoThumbnailBytes,
    required this.coordinateFormat,
    this.onShare,
    this.onEditNote,
  });

  @override
  State<MediaDetailsSheet> createState() => _MediaDetailsSheetState();
}

class _MediaDetailsSheetState extends State<MediaDetailsSheet> {
  Size? _probedPhotoResolution;
  int? _probedFileSize;

  @override
  void initState() {
    super.initState();
    _probedFileSize = widget.fileSizeBytes;
    _probeMediaDimensionsAndSize();
  }

  Future<void> _probeMediaDimensionsAndSize() async {
    if (_probedFileSize == null || _probedFileSize! <= 0) {
      try {
        if (await widget.file.exists()) {
          final len = await widget.file.length();
          if (mounted && len > 0) {
            setState(() => _probedFileSize = len);
          }
        }
      } catch (_) {}
    }

    if (!widget.isVideo) {
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? descriptor;
      try {
        if (await widget.file.exists()) {
          buffer = await ui.ImmutableBuffer.fromFilePath(widget.file.path);
          descriptor = await ui.ImageDescriptor.encoded(buffer);
          if (mounted && descriptor.width > 0 && descriptor.height > 0) {
            setState(() {
              _probedPhotoResolution = Size(
                descriptor!.width.toDouble(),
                descriptor.height.toDouble(),
              );
            });
          }
        }
      } catch (_) {
      } finally {
        descriptor?.dispose();
        buffer?.dispose();
      }
    }
  }

  Future<void> _copyText(String value, String feedback) async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    FulookFeedback.showSuccess(
      context,
      feedback,
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _openInMaps(double lat, double lng, String label) async {
    HapticFeedback.selectionClick();
    final ok = await LocationService.instance.openCoordinatesInMapApp(
      lat,
      lng,
      label: label,
    );
    if (!ok && mounted) {
      FulookFeedback.showWarning(
        context,
        AppStrings.t(
          'Không thể mở ứng dụng Bản đồ trên thiết bị này',
          'Unable to open Maps app on this device',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final safePad = mq.padding;
    final isLandscape = size.width > size.height;

    final meta = widget.metadata;
    final fileName = _detailsFileName(widget.file.path);
    final effectiveTimestamp = widget.timestamp ?? meta?.timestamp;
    final formattedTime = effectiveTimestamp != null
        ? DateFormat('HH:mm · dd/MM/yyyy').format(effectiveTimestamp)
        : null;

    final resolution = widget.isVideo
        ? widget.videoResolution
        : _probedPhotoResolution;
    final hasResolution =
        resolution != null && resolution.width > 0 && resolution.height > 0;
    final hasDuration =
        widget.isVideo &&
        widget.videoDuration != null &&
        widget.videoDuration!.inMilliseconds > 0;
    final fileSize = _probedFileSize ?? 0;

    final String? lensSummary;
    if (meta != null) {
      final zoom = meta.zoomLevel.isFinite && meta.zoomLevel > 0
          ? meta.zoomLevel
          : 1.0;
      final ratio = meta.aspectRatio.trim();
      final zoomText = '${zoom.toStringAsFixed(1)}×';
      lensSummary = ratio.isNotEmpty ? '$zoomText · $ratio' : zoomText;
    } else {
      lensSummary = null;
    }

    final captureMetrics = <({IconData icon, String label, String value})>[
      if (formattedTime != null)
        (
          icon: Icons.schedule_rounded,
          label: AppStrings.t('Thời gian', 'Captured'),
          value: formattedTime,
        ),
      if (hasResolution)
        (
          icon: Icons.aspect_ratio_rounded,
          label: AppStrings.t('Độ phân giải', 'Resolution'),
          value: '${resolution.width.round()} × ${resolution.height.round()}',
        ),
      if (hasDuration)
        (
          icon: Icons.timer_outlined,
          label: AppStrings.t('Thời lượng', 'Duration'),
          value: _detailsFormatDuration(widget.videoDuration!),
        ),
      if (fileSize > 0)
        (
          icon: Icons.sd_storage_outlined,
          label: AppStrings.t('Dung lượng', 'Size'),
          value: _detailsFormatSize(fileSize),
        ),
      if (lensSummary != null)
        (
          icon: Icons.camera_outlined,
          label: AppStrings.t('Chế độ / Zoom', 'Mode / Zoom'),
          value: lensSummary,
        ),
    ];

    final address = meta?.address?.trim() ?? '';
    final hasAddress = address.isNotEmpty;
    final hasCoords =
        meta?.latitude != null &&
        meta?.longitude != null &&
        meta!.latitude!.isFinite &&
        meta.longitude!.isFinite;
    final formattedCoords = hasCoords
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            meta.latitude!,
            meta.longitude!,
            widget.coordinateFormat,
          )
        : null;

    final hasAltitude = meta?.altitude != null && meta!.altitude!.isFinite;
    final hasHeading =
        meta?.heading != null && meta!.heading!.isFinite && meta.heading! >= 0;
    final hasAccuracy =
        meta?.accuracy != null &&
        meta!.accuracy!.isFinite &&
        meta.accuracy! > 0;
    final showLocationCard = hasAddress || hasCoords;

    final projectName = meta?.projectName.trim() ?? '';
    final inspectorName = meta?.inspectorName.trim() ?? '';
    final customNote = meta?.customNote.trim() ?? '';
    final showProjectNoteCard =
        projectName.isNotEmpty ||
        inspectorName.isNotEmpty ||
        customNote.isNotEmpty;

    final maxHeight = size.height * (isLandscape ? 0.88 : 0.78);

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 680, maxHeight: maxHeight),
        child: Container(
          key: const ValueKey('media_details_sheet'),
          decoration: BoxDecoration(
            color: c.bgChrome,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border(
              top: BorderSide(color: c.hairline, width: 0.9),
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
                  padding: EdgeInsets.fromLTRB(
                    math.max(safePad.left, 16),
                    12,
                    math.max(safePad.right, 12),
                    10,
                  ),
                  child: _buildHeader(
                    c,
                    fileName: fileName,
                    formattedTime: formattedTime,
                  ),
                ),
                Divider(height: 1, thickness: 0.7, color: c.hairline),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      math.max(safePad.left, 16),
                      12,
                      math.max(safePad.right, 16),
                      math.max(safePad.bottom, 12) + 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (captureMetrics.isNotEmpty) ...[
                          _buildSectionHeader(
                            c,
                            AppStrings.t('TỆP & GHI HÌNH', 'FILE & CAPTURE'),
                          ),
                          const SizedBox(height: 6),
                          _buildMetricsCard(c, captureMetrics),
                        ],
                        if (showLocationCard) ...[
                          const SizedBox(height: 14),
                          _buildSectionHeader(
                            c,
                            AppStrings.t('VỊ TRÍ', 'LOCATION'),
                          ),
                          const SizedBox(height: 6),
                          _buildLocationCard(
                            c,
                            address: address,
                            hasAddress: hasAddress,
                            hasCoords: hasCoords,
                            formattedCoords: formattedCoords,
                            lat: meta?.latitude,
                            lng: meta?.longitude,
                            mapLabel: hasAddress ? address : fileName,
                            altitude: hasAltitude ? meta.altitude : null,
                            heading: hasHeading ? meta.heading : null,
                            accuracy: hasAccuracy ? meta.accuracy : null,
                          ),
                        ],
                        if (showProjectNoteCard) ...[
                          const SizedBox(height: 14),
                          _buildSectionHeader(
                            c,
                            AppStrings.t('DỰ ÁN & GHI CHÚ', 'PROJECT & NOTES'),
                            trailing: widget.onEditNote != null
                                ? GestureDetector(
                                    key: const ValueKey(
                                      'details_edit_note_btn',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      Navigator.of(context).pop();
                                      widget.onEditNote!();
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.edit_outlined,
                                            size: 13.5,
                                            color: c.skyText,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            AppStrings.t(
                                              'Sửa ghi chú',
                                              'Edit note',
                                            ),
                                            style: TextStyle(
                                              color: c.skyText,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(height: 6),
                          _buildProjectNoteCard(
                            c,
                            projectName: projectName,
                            inspectorName: inspectorName,
                            customNote: customNote,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    FulookColors c, {
    required String fileName,
    required String? formattedTime,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: SizedBox(
            width: 50,
            height: 50,
            child: _buildThumbnail(c),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.isVideo
                              ? Icons.videocam_rounded
                              : Icons.photo_outlined,
                          size: 12,
                          color: c.skyText,
                        ),
                        const SizedBox(width: 3.5),
                        Text(
                          widget.isVideo
                              ? 'Video'
                              : AppStrings.t('Ảnh', 'Photo'),
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (formattedTime != null) ...[
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        formattedTime,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.1,
                ),
              ),
            ],
          ),
        ),
        if (widget.onShare != null)
          SizedBox(
            width: 38,
            height: 38,
            child: IconButton(
              key: const ValueKey('details_share_btn'),
              tooltip: AppStrings.t('Chia sẻ', 'Share'),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.ios_share_rounded, color: c.ink, size: 19),
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
                widget.onShare!();
              },
            ),
          ),
        SizedBox(
          width: 38,
          height: 38,
          child: IconButton(
            key: const ValueKey('details_close_btn'),
            tooltip: AppStrings.t('Đóng', 'Close'),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.close_rounded, color: c.ink2, size: 20),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }

  Widget _buildThumbnail(FulookColors c) {
    if (widget.isVideo) {
      final vThumb = widget.videoThumbnailBytes;
      if (vThumb != null && vThumb.isNotEmpty) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(vThumb, fit: BoxFit.cover, cacheWidth: 160),
            Center(
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.56),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 14,
                ),
              ),
            ),
          ],
        );
      }
      return Container(
        color: c.bgControl,
        alignment: Alignment.center,
        child: Icon(Icons.videocam_rounded, color: c.skyText, size: 24),
      );
    }

    return Image.file(
      widget.file,
      fit: BoxFit.cover,
      width: 50,
      height: 50,
      cacheWidth: 160,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Container(
        color: c.bgControl,
        alignment: Alignment.center,
        child: Icon(Icons.photo_outlined, color: c.muted, size: 22),
      ),
    );
  }

  Widget _buildSectionHeader(
    FulookColors c,
    String title, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink2,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing,
          ],
        ],
      ),
    );
  }

  Widget _buildMetricsCard(
    FulookColors c,
    List<({IconData icon, String label, String value})> metrics,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 10.0;
          final twoColumns = constraints.maxWidth >= 240;
          final itemWidth = twoColumns
              ? (constraints.maxWidth - gap) / 2
              : constraints.maxWidth;
          return Wrap(
            spacing: gap,
            runSpacing: 10,
            children: [
              for (final item in metrics)
                SizedBox(
                  width: itemWidth,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: c.bgControl,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(item.icon, size: 15, color: c.skyText),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink2,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 1.5),
                            Text(
                              item.value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLocationCard(
    FulookColors c, {
    required String address,
    required bool hasAddress,
    required bool hasCoords,
    required String? formattedCoords,
    required double? lat,
    required double? lng,
    required String mapLabel,
    required double? altitude,
    required double? heading,
    required double? accuracy,
  }) {
    final telemetryPills = <({IconData icon, String text})>[
      if (altitude != null)
        (
          icon: Icons.terrain_outlined,
          text: AppStrings.t(
            'Cao độ ${LocationService.formatAltitudeFromNum(altitude)}',
            'Alt ${LocationService.formatAltitudeFromNum(altitude)}',
          ),
        ),
      if (heading != null)
        (
          icon: Icons.explore_outlined,
          text: AppStrings.t(
            'La bàn ${LocationService.formatHeading(heading)}',
            'Compass ${LocationService.formatHeading(heading)}',
          ),
        ),
      if (accuracy != null)
        (
          icon: Icons.gps_fixed_rounded,
          text: AppStrings.t(
            'Sai số ${LocationService.formatAccuracy(accuracy)}',
            'Acc ${LocationService.formatAccuracy(accuracy)}',
          ),
        ),
    ];

    return Container(
      key: const ValueKey('details_location_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasAddress)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.location_on_outlined,
                    size: 16,
                    color: c.skyText,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    address,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          if (hasAddress && hasCoords) ...[
            const SizedBox(height: 10),
            Divider(height: 1, thickness: 0.7, color: c.hairline),
            const SizedBox(height: 10),
          ],
          if (hasCoords && formattedCoords != null) ...[
            Text(
              formattedCoords,
              style: TextStyle(
                color: c.skyText,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _buildActionChip(
                  c,
                  key: const ValueKey('details_copy_coords_btn'),
                  icon: Icons.copy_rounded,
                  label: AppStrings.t('Sao chép', 'Copy'),
                  onTap: () => _copyText(
                    formattedCoords,
                    AppStrings.t(
                      'Đã sao chép: $formattedCoords',
                      'Copied: $formattedCoords',
                    ),
                  ),
                ),
                if (lat != null && lng != null)
                  _buildActionChip(
                    c,
                    key: const ValueKey('details_open_map_btn'),
                    icon: Icons.map_outlined,
                    label: AppStrings.t('Mở Bản đồ', 'Open Maps'),
                    primary: true,
                    onTap: () => _openInMaps(lat, lng, mapLabel),
                  ),
              ],
            ),
          ],
          if (telemetryPills.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final pill in telemetryPills)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(pill.icon, size: 12.5, color: c.ink2),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            pill.text,
                            softWrap: true,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProjectNoteCard(
    FulookColors c, {
    required String projectName,
    required String inspectorName,
    required String customNote,
  }) {
    final rows = <({IconData icon, String label, String value, bool italic})>[
      if (projectName.isNotEmpty)
        (
          icon: Icons.folder_outlined,
          label: AppStrings.t('Dự án', 'Project'),
          value: projectName,
          italic: false,
        ),
      if (inspectorName.isNotEmpty)
        (
          icon: Icons.person_outline_rounded,
          label: AppStrings.t('Người chụp', 'Inspector'),
          value: inspectorName,
          italic: false,
        ),
      if (customNote.isNotEmpty)
        (
          icon: Icons.sticky_note_2_outlined,
          label: AppStrings.t('Ghi chú', 'Note'),
          value: customNote,
          italic: true,
        ),
    ];

    return Container(
      key: const ValueKey('details_project_note_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(height: 9),
              Divider(height: 1, thickness: 0.7, color: c.hairline),
              const SizedBox(height: 9),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(rows[i].icon, size: 15.5, color: c.ink2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rows[i].label,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        rows[i].value,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 13,
                          fontWeight: rows[i].italic
                              ? FontWeight.w500
                              : FontWeight.w600,
                          fontStyle: rows[i].italic
                              ? FontStyle.italic
                              : FontStyle.normal,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionChip(
    FulookColors c, {
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool primary = false,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: primary ? c.skyDeep : c.skyTint,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: primary ? c.onAccent : c.skyText),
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
