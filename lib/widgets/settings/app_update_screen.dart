import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/app_update_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';

/// Dedicated destination screen for app version, background Google Play Flexible
/// updates (Way 2), and native Store Auto-Update over Wi-Fi setup (Way 3).
class AppVersionUpdateScreen extends StatefulWidget {
  const AppVersionUpdateScreen({super.key});

  @override
  State<AppVersionUpdateScreen> createState() => _AppVersionUpdateScreenState();
}

class _AppVersionUpdateScreenState extends State<AppVersionUpdateScreen> {
  final AppUpdateService _service = AppUpdateService.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_service.init());
  }

  Future<void> _onPrimaryAction() async {
    HapticFeedback.selectionClick();
    switch (_service.status) {
      case AppUpdateStatus.downloaded:
        final ok = await _service.completeDownloadedUpdate();
        if (!ok && mounted) {
          FulookFeedback.showWarning(
            context,
            AppStrings.t(
              'Không thể hoàn tất cài đặt tự động. Vui lòng thử lại hoặc mở Google Play.',
              'Unable to complete installation automatically. Please retry or open Google Play.',
            ),
          );
        }
        return;
      case AppUpdateStatus.available:
      case AppUpdateStatus.storeOnly:
        await _service.startUpdate();
        return;
      case AppUpdateStatus.downloading:
      case AppUpdateStatus.installing:
      case AppUpdateStatus.checking:
        return;
      default:
        final res = await _service.checkForUpdate(background: false);
        if (!mounted) return;
        if (res == AppUpdateStatus.available && Platform.isAndroid) {
          await _service.startUpdate();
        }
        return;
    }
  }

  Future<void> _onOpenStore() async {
    HapticFeedback.selectionClick();
    final ok = await _service.openStoreListing();
    if (!ok && mounted) {
      FulookFeedback.showWarning(
        context,
        AppStrings.t(
          'Không thể mở cửa hàng ứng dụng trên thiết bị này.',
          'Unable to open the app store on this device.',
        ),
      );
    }
  }

  String _formatBytesMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  String _formatCheckedAt(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    return '$hh:$mm · $dd/$mo';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final isIos = Platform.isIOS;

    return Scaffold(
      key: const ValueKey('version_update_screen'),
      backgroundColor: c.bgChrome,
      appBar: AppBar(
        backgroundColor: c.bgChrome,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: c.ink, size: 19),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          AppStrings.t('Phiên bản & Cập nhật', 'Version & Updates'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.8),
          child: Container(height: 0.8, color: c.hairline),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListenableBuilder(
          listenable: _service,
          builder: (context, _) {
            final bottomPad = MediaQuery.paddingOf(context).bottom;
            return ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 32 + bottomPad),
              children: [
                _buildHeroCard(c, isIos: isIos),
                const SizedBox(height: 18),
                _buildSectionLabel(
                  c,
                  AppStrings.t('CẬP NHẬT TỰ ĐỘNG', 'AUTOMATIC UPDATES'),
                ),
                const SizedBox(height: 8),
                _buildAutoUpdateCard(c, isIos: isIos),
                const SizedBox(height: 18),
                _buildSectionLabel(
                  c,
                  AppStrings.t('ĐIỂM MỚI Ở PHIÊN BẢN NÀY', 'WHAT’S NEW'),
                ),
                const SizedBox(height: 8),
                _buildHighlightsCard(c),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSectionLabel(FulookColors c, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        title,
        style: TextStyle(
          color: c.muted,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
        ),
      ),
    );
  }

  Widget _buildHeroCard(FulookColors c, {required bool isIos}) {
    final st = _service.status;
    final progress = _service.downloadProgress;
    final storeName = isIos ? 'App Store' : 'Google Play';

    final ({
      IconData icon,
      Color accent,
      Color tint,
      String title,
      String subtitle,
    }) statusUi = switch (st) {
      AppUpdateStatus.checking => (
          icon: Icons.sync_rounded,
          accent: c.skyDeep,
          tint: c.skyTint,
          title: AppStrings.t('Đang kiểm tra bản mới...', 'Checking for updates...'),
          subtitle: AppStrings.t(
            'Đang kết nối tới $storeName để kiểm tra phiên bản mới nhất.',
            'Checking $storeName for the latest version.',
          ),
        ),
      AppUpdateStatus.upToDate => (
          icon: Icons.check_circle_rounded,
          accent: c.emerald,
          tint: c.emerald.withValues(alpha: 0.12),
          title: AppStrings.t('Đã là phiên bản mới nhất', 'Up to date'),
          subtitle: AppStrings.t(
            'Fulook v${_service.versionName} (Build ${_service.buildNumber}) đã sẵn sàng hoạt động ổn định.',
            'Fulook v${_service.versionName} (Build ${_service.buildNumber}) is up to date.',
          ),
        ),
      AppUpdateStatus.available => (
          icon: Icons.system_update_rounded,
          accent: c.skyDeep,
          tint: c.skyTint,
          title: AppStrings.t('Đã có phiên bản mới', 'Update available'),
          subtitle: AppStrings.t(
            'Bạn có thể tải ngầm ngay trong ứng dụng mà không gián đoạn việc chụp ảnh.',
            'Download quietly in the background without interrupting your camera.',
          ),
        ),
      AppUpdateStatus.downloading => (
          icon: Icons.downloading_rounded,
          accent: c.skyDeep,
          tint: c.skyTint,
          title: AppStrings.t('Đang tải ngầm bản cập nhật', 'Downloading update'),
          subtitle: progress != null && _service.totalBytesToDownload > 0
              ? '${_formatBytesMb(_service.bytesDownloaded)} / ${_formatBytesMb(_service.totalBytesToDownload)} · ${(progress * 100).round()}%'
              : AppStrings.t(
                  'Đang tải ở chế độ nền từ $storeName — bạn vẫn có thể dùng app bình thường.',
                  'Downloading in the background from $storeName — keep using Fulook normally.',
                ),
        ),
      AppUpdateStatus.downloaded => (
          icon: Icons.verified_rounded,
          accent: c.emerald,
          tint: c.emerald.withValues(alpha: 0.14),
          title: AppStrings.t('Bản mới đã sẵn sàng cài đặt', 'Update ready to install'),
          subtitle: AppStrings.t(
            'Bản cập nhật đã tải xong hoàn toàn. Chạm nút bên dưới để cài và khởi động lại ngay.',
            'Download complete. Tap below to install and restart Fulook.',
          ),
        ),
      AppUpdateStatus.installing => (
          icon: Icons.hourglass_top_rounded,
          accent: c.skyDeep,
          tint: c.skyTint,
          title: AppStrings.t('Đang cài đặt bản cập nhật...', 'Installing update...'),
          subtitle: AppStrings.t(
            'Ứng dụng sẽ tự khởi động lại ngay khi quá trình cài hoàn tất.',
            'Fulook will restart automatically once installation finishes.',
          ),
        ),
      AppUpdateStatus.storeOnly => (
          icon: Icons.new_releases_rounded,
          accent: c.skyDeep,
          tint: c.skyTint,
          title: _service.availableStoreVersion != null
              ? AppStrings.t(
                  'Có bản mới v${_service.availableStoreVersion} trên $storeName',
                  'New v${_service.availableStoreVersion} on $storeName',
                )
              : AppStrings.t(
                  'Đã có phiên bản mới trên $storeName',
                  'New version available on $storeName',
                ),
          subtitle: AppStrings.t(
            'Mở $storeName để cập nhật ngay lên phiên bản mới nhất.',
            'Open $storeName to update to the latest version.',
          ),
        ),
      AppUpdateStatus.offline => (
          icon: Icons.wifi_off_rounded,
          accent: c.muted,
          tint: c.bgControl,
          title: AppStrings.t('Không có kết nối mạng', 'No internet connection'),
          subtitle: AppStrings.t(
            'Kết nối Wi-Fi hoặc dữ liệu di động rồi thử kiểm tra cập nhật lại.',
            'Connect to Wi-Fi or mobile data and check again.',
          ),
        ),
      AppUpdateStatus.unavailable => (
          icon: Icons.info_outline_rounded,
          accent: c.muted,
          tint: c.bgControl,
          title: _service.isSideloadedAndroid
              ? AppStrings.t('Bản cài thử nghiệm ngoài CH Play', 'Installed outside Google Play')
              : AppStrings.t('Chưa kiểm tra trực tiếp được lúc này', 'Direct check unavailable'),
          subtitle: _service.isSideloadedAndroid
              ? AppStrings.t(
                  'Cập nhật ngầm trong app chỉ kích hoạt với bản tải từ Google Play. Mở Google Play để nhận cập nhật tự động.',
                  'In-app background updates work on Google Play installs. Open Google Play to enable automatic updates.',
                )
              : AppStrings.t(
                  'Bạn vẫn có thể kiểm tra và bật Tự động cập nhật trực tiếp trên $storeName.',
                  'You can still check and enable Auto-update directly on $storeName.',
                ),
        ),
      AppUpdateStatus.error => (
          icon: Icons.error_outline_rounded,
          accent: c.danger,
          tint: c.danger.withValues(alpha: 0.1),
          title: AppStrings.t('Tải bản cập nhật chưa hoàn tất', 'Update did not complete'),
          subtitle: AppStrings.t(
            'Kiểm tra kết nối mạng rồi bấm thử lại hoặc mở trực tiếp $storeName.',
            'Check your connection and retry, or open $storeName directly.',
          ),
        ),
      AppUpdateStatus.idle => (
          icon: Icons.verified_outlined,
          accent: c.skyDeep,
          tint: c.bgControl,
          title: AppStrings.t('Sẵn sàng kiểm tra cập nhật', 'Ready to check'),
          subtitle: AppStrings.t(
            'Chạm nút bên dưới để kiểm tra bản mới nhất từ $storeName.',
            'Tap below to check $storeName for the latest version.',
          ),
        ),
    };

    final Key primaryKey = switch (st) {
      AppUpdateStatus.downloaded => const ValueKey('version_install_update_btn'),
      AppUpdateStatus.available || AppUpdateStatus.storeOnly =>
        const ValueKey('version_start_update_btn'),
      _ => const ValueKey('version_check_update_btn'),
    };

    final String primaryLabel = switch (st) {
      AppUpdateStatus.checking => AppStrings.t('Đang kiểm tra...', 'Checking...'),
      AppUpdateStatus.downloading =>
        AppStrings.t('Đang tải ngầm...', 'Downloading...'),
      AppUpdateStatus.installing =>
        AppStrings.t('Đang cài đặt...', 'Installing...'),
      AppUpdateStatus.downloaded =>
        AppStrings.t('Khởi động lại & cài đặt', 'Restart & install'),
      AppUpdateStatus.available =>
        AppStrings.t('Tải ngầm bản cập nhật', 'Download update'),
      AppUpdateStatus.storeOnly =>
        AppStrings.t('Cập nhật trên $storeName', 'Update on $storeName'),
      _ => AppStrings.t('Kiểm tra cập nhật', 'Check for updates'),
    };

    final bool primaryBusy = st == AppUpdateStatus.checking ||
        st == AppUpdateStatus.downloading ||
        st == AppUpdateStatus.installing;

    final Color primaryBg =
        st == AppUpdateStatus.downloaded ? c.emerald : c.skyDeep;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.hairline, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: Image.asset(
                'assets/images/fulook_icon.png',
                width: 68,
                height: 68,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: c.skyTint,
                  child: Icon(
                    Icons.camera_alt_rounded,
                    color: c.skyDeep,
                    size: 32,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Fulook',
            style: TextStyle(
              color: c.ink,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
            decoration: BoxDecoration(
              color: c.skyTint,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'v${_service.versionName} · Build ${_service.buildNumber}',
              style: TextStyle(
                color: c.skyText,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 16),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: double.infinity,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: statusUi.tint,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        statusUi.icon,
                        color: statusUi.accent,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            statusUi.title,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            statusUi.subtitle,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12,
                              height: 1.38,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (st == AppUpdateStatus.downloading) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: c.hairline,
                      valueColor: AlwaysStoppedAnimation<Color>(c.skyDeep),
                    ),
                  ),
                ],
                if (_service.lastCheckedAt != null &&
                    st != AppUpdateStatus.checking &&
                    st != AppUpdateStatus.downloading) ...[
                  const SizedBox(height: 8),
                  Text(
                    AppStrings.t(
                      'Kiểm tra gần nhất: ${_formatCheckedAt(_service.lastCheckedAt!)}',
                      'Last checked: ${_formatCheckedAt(_service.lastCheckedAt!)}',
                    ),
                    style: TextStyle(
                      color: c.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              key: primaryKey,
              onPressed: primaryBusy ? null : _onPrimaryAction,
              style: FilledButton.styleFrom(
                backgroundColor: primaryBg,
                foregroundColor: c.onAccent,
                disabledBackgroundColor: primaryBg.withValues(alpha: 0.65),
                disabledForegroundColor: c.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: primaryBusy
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.onAccent,
                      ),
                    )
                  : Icon(
                      st == AppUpdateStatus.downloaded
                          ? Icons.restart_alt_rounded
                          : Icons.system_update_rounded,
                      size: 18,
                    ),
              label: Text(
                primaryLabel,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAutoUpdateCard(FulookColors c, {required bool isIos}) {
    final steps = isIos
        ? <String>[
            AppStrings.t(
              'Mở Cài đặt trên iPhone → chọn App Store.',
              'Open iPhone Settings → tap App Store.',
            ),
            AppStrings.t(
              'Bật mục Cập nhật ứng dụng để tự tải & cài ngầm qua Wi-Fi.',
              'Turn on App Updates to install automatically over Wi-Fi.',
            ),
          ]
        : <String>[
            AppStrings.t(
              'Mở trang Fulook trên Google Play bằng nút bên dưới.',
              'Open Fulook on Google Play using the button below.',
            ),
            AppStrings.t(
              'Chạm biểu tượng ⋮ ở góc trên bên phải màn hình.',
              'Tap the ⋮ menu icon in the top-right corner.',
            ),
            AppStrings.t(
              'Tích chọn Bật tính năng tự động cập nhật để máy tự cài ngầm qua Wi-Fi.',
              'Enable Auto-update so updates install quietly over Wi-Fi.',
            ),
          ];

    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(
                _service.setAutoDownloadUpdates(!_service.autoDownloadUpdates),
              );
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: _service.autoDownloadUpdates
                          ? c.skyTint
                          : c.bgElevated,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.downloading_rounded,
                      size: 19,
                      color:
                          _service.autoDownloadUpdates ? c.skyDeep : c.ink2,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t(
                            'Tự động tải ngầm khi có bản mới',
                            'Auto-download updates in background',
                          ),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2.5),
                        Text(
                          isIos
                              ? AppStrings.t(
                                  'Tự kiểm tra khi mở app và báo ngay khi có bản mới trên App Store.',
                                  'Automatically checks on launch and notifies when a new App Store build is ready.',
                                )
                              : AppStrings.t(
                                  'Tự tải ngầm từ Google Play không chặn camera; tải xong chỉ cần 1 chạm để cài.',
                                  'Downloads quietly from Google Play without blocking camera; 1 tap to install when ready.',
                                ),
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FulookIosSwitch(
                    key: const ValueKey('version_auto_update_switch'),
                    value: _service.autoDownloadUpdates,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      unawaited(_service.setAutoDownloadUpdates(v));
                    },
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 62, endIndent: 14, color: c.hairline),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: c.emerald.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.autorenew_rounded,
                        size: 19,
                        color: c.emerald,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isIos
                                ? AppStrings.t(
                                    'Tự cài ngầm qua App Store (Wi-Fi)',
                                    'Silent auto-updates via App Store',
                                  )
                                : AppStrings.t(
                                    'Tự cài ngầm qua Google Play (Wi-Fi)',
                                    'Silent auto-updates via Google Play',
                                  ),
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            AppStrings.t(
                              'Cài sẵn 1 lần để máy tự cập nhật hoàn toàn không cần mở cửa hàng.',
                              'Enable once so your device updates silently without opening the store.',
                            ),
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(
                    color: c.bgControl,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      for (int i = 0; i < steps.length; i++) ...[
                        if (i > 0) const SizedBox(height: 7),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 18,
                              height: 18,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: c.skyTint,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                '${i + 1}',
                                style: TextStyle(
                                  color: c.skyText,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                steps[i],
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 42,
                  child: OutlinedButton.icon(
                    key: const ValueKey('version_open_store_btn'),
                    onPressed: _onOpenStore,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.ink,
                      side: BorderSide(color: c.hairline),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: Icon(
                      isIos ? Icons.apple_rounded : Icons.shop_outlined,
                      size: 18,
                    ),
                    label: Text(
                      isIos
                          ? AppStrings.t('Mở trên App Store', 'Open on App Store')
                          : AppStrings.t(
                              'Mở Fulook trên Google Play',
                              'Open Fulook on Google Play',
                            ),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHighlightsCard(FulookColors c) {
    final items = <({IconData icon, String title, String subtitle})>[
      (
        icon: Icons.shutter_speed_rounded,
        title: AppStrings.t(
          'Chụp tức thì & chống rung sắc nét',
          'Instant sharp, blur-free capture',
        ),
        subtitle: AppStrings.t(
          'Lấy nét liên tục và phản hồi màn trập tức thì giúp giảm nhòe do rung tay và giữ đúng khung hình khi bấm chụp.',
          'Continuous autofocus and instant shutter response reduce hand-shake blur and preserve exact framing.',
        ),
      ),
      (
        icon: Icons.map_outlined,
        title: AppStrings.t(
          'Bản đồ mini linh hoạt & ghim tùy chỉnh',
          'Flexible Mini-Map & custom map pin',
        ),
        subtitle: AppStrings.t(
          'Chọn hình dạng bản đồ, đặt ở 3 góc trống không trùng tem và kéo ghim vị trí tùy ý (Pro).',
          'Pick map shape, place in any of the 3 free corners, and drag the map pin anywhere (Pro).',
        ),
      ),
      (
        icon: Icons.compare_rounded,
        title: AppStrings.t(
          'Đồng bộ Trước–Sau trong 1 chạm',
          '1-tap Before–After preset sync',
        ),
        subtitle: AppStrings.t(
          'Tự gợi ý áp dụng lại cấu hình tem & bản đồ của ảnh Trước khi chụp ảnh đối chiếu Sau.',
          'Subtly offers to restore the Before photo’s stamp & map setup when shooting the After photo.',
        ),
      ),
      (
        icon: Icons.system_update_alt_rounded,
        title: Platform.isIOS
            ? AppStrings.t(
                'Kiểm tra bản mới nhẹ nhàng',
                'Quiet App Store update checks',
              )
            : AppStrings.t(
                'Cập nhật ngầm mượt mà',
                'Seamless background updates',
              ),
        subtitle: Platform.isIOS
            ? AppStrings.t(
                'Tự kiểm tra phiên bản mới trên App Store mà không cản trở lúc chụp ảnh thực địa.',
                'Checks for new App Store releases quietly without interrupting field capture.',
              )
            : AppStrings.t(
                'Tự tải bản mới ở chế độ nền từ Google Play để không cản trở lúc chụp ảnh thực địa.',
                'Downloads Google Play updates quietly in the background without interrupting field capture.',
              ),
      ),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1, indent: 42, color: c.hairline),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(items[i].icon, size: 17, color: c.skyDeep),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        items[i].title,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        items[i].subtitle,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 11.5,
                          height: 1.38,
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
}
