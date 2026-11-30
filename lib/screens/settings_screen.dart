import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/storage_service.dart';

const List<Shadow> _kWatermarkShadows = [
  Shadow(offset: Offset(1, 1), blurRadius: 2.5, color: Colors.black),
  Shadow(offset: Offset(-1, -1), blurRadius: 2.5, color: Colors.black),
  Shadow(offset: Offset(1, -1), blurRadius: 2.5, color: Colors.black),
  Shadow(offset: Offset(-1, 1), blurRadius: 2.5, color: Colors.black),
  Shadow(offset: Offset(0, 1.5), blurRadius: 4.0, color: Colors.black87),
];

/// Redesigned SettingsScreen matching Figma design system (Screen 25 & 11).
/// Features deep slate navy palette (#0A0F18), cards (#141C28, border #1E293B),
/// Electric Dodger Blue active accents (#2563EB), live glassmorphic watermark preview,
/// and full Vietnamese locale.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsController _controller = SettingsController.instance;
  late TextEditingController _appNameController;
  late TextEditingController _customNoteController;
  final FocusNode _appNameFocus = FocusNode();
  final FocusNode _customNoteFocus = FocusNode();

  int _savedMediaCount = 0;
  String _storageSizeStr = 'Đang tải...';

  @override
  void initState() {
    super.initState();
    _appNameController = TextEditingController(text: _controller.settings.appName);
    _customNoteController = TextEditingController(text: _controller.settings.customNote);
    _controller.addListener(_onSettingsChanged);
    _loadStorageStats();
  }

  @override
  void dispose() {
    _controller.removeListener(_onSettingsChanged);
    _appNameController.dispose();
    _customNoteController.dispose();
    _appNameFocus.dispose();
    _customNoteFocus.dispose();
    super.dispose();
  }

  Future<void> _loadStorageStats() async {
    try {
      final files = await StorageService.instance.getSavedPhotos();
      int totalBytes = 0;
      for (final f in files) {
        try {
          totalBytes += await f.length();
        } catch (_) {}
      }

      final mb = totalBytes / (1024 * 1024);
      final sizeFormatted = mb >= 1024
          ? '${(mb / 1024).toStringAsFixed(1)} GB'
          : '${mb.toStringAsFixed(1)} MB';

      if (mounted) {
        setState(() {
          _savedMediaCount = files.length;
          _storageSizeStr = sizeFormatted;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageSizeStr = 'Khả dụng';
        });
      }
    }
  }

  void _onSettingsChanged() {
    if (_appNameController.text != _controller.settings.appName) {
      _appNameController.text = _controller.settings.appName;
    }
    if (_customNoteController.text != _controller.settings.customNote) {
      _customNoteController.text = _controller.settings.customNote;
    }
    if (mounted) setState(() {});
  }

  void _updateSettings({
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    bool? showHeading,
    bool? showAccuracy,
    bool? showGrid,
    int? timerSeconds,
    bool? showCustomNote,
    String? customNote,
    WatermarkPosition? watermarkPosition,
    CameraAspectRatio? aspectRatio,
  }) {
    HapticFeedback.selectionClick();
    _controller.updateSettings(
      showAppName: showAppName,
      appName: appName,
      showDateTime: showDateTime,
      showCoordinates: showCoordinates,
      showAltitude: showAltitude,
      showAddress: showAddress,
      showHeading: showHeading,
      showAccuracy: showAccuracy,
      showGrid: showGrid,
      timerSeconds: timerSeconds,
      showCustomNote: showCustomNote,
      customNote: customNote,
      watermarkPosition: watermarkPosition,
      aspectRatio: aspectRatio,
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _controller.settings;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F18),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0F18),
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
          onPressed: () {
            HapticFeedback.lightImpact();
            Navigator.of(context).pop();
          },
        ),
        title: const Text(
          'Cài đặt',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            color: const Color(0xFF1E293B),
            height: 1,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        children: [
          // 1. Live Glassmorphic Watermark Preview Card
          _buildSectionHeader('XEM TRƯỚC ĐÓNG DẤU'),
          const SizedBox(height: 8),
          _buildPreviewCard(settings),
          const SizedBox(height: 24),

          // 2. VỊ TRÍ ĐÓNG DẤU (4 góc selector with blue highlight)
          _buildSectionHeader('VỊ TRÍ ĐÓNG DẤU'),
          const SizedBox(height: 8),
          _buildPositionSelector(settings),
          const SizedBox(height: 24),

          // 3. THÔNG TIN HIỂN THỊ
          _buildSectionHeader('THÔNG TIN HIỂN THỊ'),
          const SizedBox(height: 8),
          _buildDisplayInfoCard(settings),
          const SizedBox(height: 24),

          // 4. CÔNG CỤ KHUNG NGẮM
          _buildSectionHeader('CÔNG CỤ KHUNG NGẮM'),
          const SizedBox(height: 8),
          _buildCameraToolsCard(settings),
          const SizedBox(height: 24),

          // 5. DUNG LƯỢNG & BỘ NHỚ
          _buildSectionHeader('DUNG LƯỢNG & BỘ NHỚ'),
          const SizedBox(height: 8),
          _buildStorageCard(),
          const SizedBox(height: 24),

          // 6. BẢO MẬT & ZERO-SERVER
          _buildSectionHeader('BẢO MẬT & ZERO-SERVER'),
          const SizedBox(height: 8),
          _buildPrivacyCard(),
          const SizedBox(height: 24),

          // 7. THÔNG TIN ỨNG DỤNG
          _buildSectionHeader('THÔNG TIN ỨNG DỤNG'),
          const SizedBox(height: 8),
          _buildAppBrandCard(),
          const SizedBox(height: 24),

          // 8. Khôi phục mặc định
          _buildResetButton(),
          const SizedBox(height: 36),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Text(
        title,
        style: const TextStyle(
          color: Color(0xFF64748B),
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  /// Live Watermark Preview Card matching Figma Glassmorphism Card Style
  Widget _buildPreviewCard(SettingsModel settings) {
    final now = DateTime.now();
    final timeStr = DateFormat('HH:mm:ss').format(now);
    final dateStr = DateFormat('dd/MM/yyyy').format(now);

    Alignment alignment;
    CrossAxisAlignment crossAlign;
    switch (settings.watermarkPosition) {
      case WatermarkPosition.topLeft:
        alignment = Alignment.topLeft;
        crossAlign = CrossAxisAlignment.start;
        break;
      case WatermarkPosition.topRight:
        alignment = Alignment.topRight;
        crossAlign = CrossAxisAlignment.end;
        break;
      case WatermarkPosition.bottomLeft:
        alignment = Alignment.bottomLeft;
        crossAlign = CrossAxisAlignment.start;
        break;
      case WatermarkPosition.bottomRight:
        alignment = Alignment.bottomRight;
        crossAlign = CrossAxisAlignment.end;
        break;
    }

    final hasAny = settings.showAppName ||
        settings.showDateTime ||
        settings.showCoordinates ||
        settings.showAltitude ||
        settings.showAddress ||
        settings.showHeading ||
        settings.showAccuracy ||
        (settings.showCustomNote && settings.customNote.isNotEmpty);

    return Container(
      height: 210,
      decoration: BoxDecoration(
        color: const Color(0xFF0D131D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Viewfinder background corner ticks
          Positioned.fill(
            child: CustomPaint(
              painter: _ViewfinderMarksPainter(),
            ),
          ),

          // Direct floating watermark preview (matching camera viewfinder & stamped photo)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Align(
              alignment: alignment,
              child: hasAny
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: crossAlign,
                      children: [
                        if (settings.showAppName && settings.appName.trim().isNotEmpty) ...[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Image.asset(
                                'assets/images/fulook_icon.png',
                                width: 14,
                                height: 14,
                                fit: BoxFit.contain,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                settings.appName.trim().toUpperCase(),
                                style: const TextStyle(
                                  color: Color(0xFF38BDF8),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  shadows: _kWatermarkShadows,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                        ],
                        if (settings.showDateTime) ...[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                timeStr,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                  shadows: _kWatermarkShadows,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                dateStr,
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  shadows: _kWatermarkShadows,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                        ],
                        if (settings.showCoordinates) ...[
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.location_on,
                                color: Color(0xFFF97316),
                                size: 12,
                                shadows: _kWatermarkShadows,
                              ),
                              SizedBox(width: 4),
                              Text(
                                '21.0275° N, 105.8142° E',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  shadows: _kWatermarkShadows,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                        ],
                        if (settings.showAltitude || settings.showAccuracy) ...[
                          Text(
                            [
                              if (settings.showAltitude) 'Cao độ: 15m',
                              if (settings.showAccuracy) 'Sai số: ±3m',
                            ].join(' • '),
                            style: const TextStyle(
                              color: Color(0xFFE2E8F0),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              shadows: _kWatermarkShadows,
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        if (settings.showHeading) ...[
                          const Text(
                            'Hướng: 135° SE (Đông Nam)',
                            style: TextStyle(
                              color: Color(0xFFE2E8F0),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              shadows: _kWatermarkShadows,
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        if (settings.showCustomNote && settings.customNote.isNotEmpty) ...[
                          Text(
                            'Ghi chú: ${settings.customNote}',
                            style: const TextStyle(
                              color: Color(0xFFFDE047),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              shadows: _kWatermarkShadows,
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        if (settings.showAddress) ...[
                          const Text(
                            '123 Đ. Nguyễn Huệ, Quận 1, TP. HCM',
                            style: TextStyle(
                              color: Color(0xFFE2E8F0),
                              fontSize: 10,
                              fontWeight: FontWeight.w400,
                              shadows: _kWatermarkShadows,
                            ),
                          ),
                        ],
                      ],
                    )
                  : const Center(
                      child: Text(
                        'Đã tắt toàn bộ thông tin đóng dấu',
                        style: TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 13,
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// VỊ TRÍ ĐÓNG DẤU: 4 góc selector with blue highlight (#2563EB)
  Widget _buildPositionSelector(SettingsModel settings) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Trái trên',
                  icon: Icons.north_west_rounded,
                  position: WatermarkPosition.topLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topLeft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildPositionOption(
                  title: 'Phải trên',
                  icon: Icons.north_east_rounded,
                  position: WatermarkPosition.topRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topRight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Trái dưới (Mặc định)',
                  icon: Icons.south_west_rounded,
                  position: WatermarkPosition.bottomLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomLeft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildPositionOption(
                  title: 'Phải dưới',
                  icon: Icons.south_east_rounded,
                  position: WatermarkPosition.bottomRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomRight,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPositionOption({
    required String title,
    required IconData icon,
    required WatermarkPosition position,
    required bool isSelected,
  }) {
    return GestureDetector(
      onTap: () {
        _updateSettings(watermarkPosition: position);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? const Color(0xFF3B82F6) : const Color(0xFF1E293B),
            width: 1.2,
          ),
          boxShadow: isSelected
              ? const [
                  BoxShadow(
                    color: Color(0x592563EB),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? Colors.white : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// THÔNG TIN HIỂN THỊ (Switches with themed icons)
  Widget _buildDisplayInfoCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          // 1. Tên thương hiệu
          _buildSwitchRow(
            icon: Icons.branding_watermark_rounded,
            iconBg: const Color(0xFF1E3A8A),
            iconColor: const Color(0xFF38BDF8),
            title: 'Tên ứng dụng / Thương hiệu',
            subtitle: 'In chữ nhãn (mặc định FULOOK)',
            value: settings.showAppName,
            onChanged: (val) => _updateSettings(showAppName: val),
          ),
          if (settings.showAppName) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: TextField(
                controller: _appNameController,
                focusNode: _appNameFocus,
                textCapitalization: TextCapitalization.characters,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                ),
                decoration: InputDecoration(
                  hintText: 'Nhập tên nhãn (VD: FULOOK)',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                  ),
                ),
                onChanged: (val) => _updateSettings(appName: val.trim()),
              ),
            ),
          ],
          _buildDivider(),

          // 2. Ngày & Giờ
          _buildSwitchRow(
            icon: Icons.access_time_rounded,
            iconBg: const Color(0xFF065F46),
            iconColor: const Color(0xFF34D399),
            title: 'Ngày & Giờ chụp',
            subtitle: 'In thời gian chính xác từng giây',
            value: settings.showDateTime,
            onChanged: (val) => _updateSettings(showDateTime: val),
          ),
          _buildDivider(),

          // 3. Tọa độ GPS
          _buildSwitchRow(
            icon: Icons.location_on_rounded,
            iconBg: const Color(0xFF064E3B),
            iconColor: const Color(0xFF10B981),
            title: 'Tọa độ GPS',
            subtitle: 'Vĩ độ & Kinh độ định vị vệ tinh',
            value: settings.showCoordinates,
            onChanged: (val) => _updateSettings(showCoordinates: val),
          ),
          _buildDivider(),

          // 4. Địa chỉ chi tiết
          _buildSwitchRow(
            icon: Icons.home_work_rounded,
            iconBg: const Color(0xFF581C87),
            iconColor: const Color(0xFFA855F7),
            title: 'Địa chỉ thực tế',
            subtitle: 'Số nhà, Tên đường, Phường, Quận, Tỉnh/TP',
            value: settings.showAddress,
            onChanged: (val) => _updateSettings(showAddress: val),
          ),
          _buildDivider(),

          // 5. Độ cao địa hình
          _buildSwitchRow(
            icon: Icons.terrain_rounded,
            iconBg: const Color(0xFF78350F),
            iconColor: const Color(0xFFF59E0B),
            title: 'Độ cao địa hình',
            subtitle: 'Độ cao so với mực nước biển (mét)',
            value: settings.showAltitude,
            onChanged: (val) => _updateSettings(showAltitude: val),
          ),
          _buildDivider(),

          // 6. Hướng la bàn
          _buildSwitchRow(
            icon: Icons.explore_rounded,
            iconBg: const Color(0xFF831843),
            iconColor: const Color(0xFFEC4899),
            title: 'Hướng la bàn (Heading)',
            subtitle: 'Góc phương vị & Hướng nhìn (Bắc, Nam, Đông, Tây)',
            value: settings.showHeading,
            onChanged: (val) => _updateSettings(showHeading: val),
          ),
          _buildDivider(),

          // 7. Sai số GPS
          _buildSwitchRow(
            icon: Icons.gps_fixed_rounded,
            iconBg: const Color(0xFF134E4A),
            iconColor: const Color(0xFF2DD4BF),
            title: 'Độ chính xác vệ tinh (Accuracy)',
            subtitle: 'Sai số định vị thực tế (±mét)',
            value: settings.showAccuracy,
            onChanged: (val) => _updateSettings(showAccuracy: val),
          ),
          _buildDivider(),

          // 8. Ghi chú công việc
          _buildSwitchRow(
            icon: Icons.edit_note_rounded,
            iconBg: const Color(0xFF312E81),
            iconColor: const Color(0xFF818CF8),
            title: 'Ghi chú công việc / Tên dự án',
            subtitle: 'In thông tin công trình, mã số lên ảnh',
            value: settings.showCustomNote,
            onChanged: (val) => _updateSettings(showCustomNote: val),
          ),
          if (settings.showCustomNote) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: TextField(
                controller: _customNoteController,
                focusNode: _customNoteFocus,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'VD: Công trình A, Khảo sát cọc...',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                  ),
                ),
                onChanged: (val) => _updateSettings(customNote: val.trim()),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// CÔNG CỤ KHUNG NGẮM (Tỉ lệ khung hình, Lưới 3x3 & Hẹn giờ chụp)
  Widget _buildCameraToolsCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          // Tỉ lệ khung hình máy ảnh
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A8A),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.aspect_ratio_rounded,
                        color: Color(0xFF38BDF8),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tỉ lệ khung hình chụp',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Cắt khung kính ngắm và kích thước ảnh chụp',
                            style: TextStyle(
                              color: Color(0xFF64748B),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: CameraAspectRatio.values.map((ratio) {
                    final isSelected = settings.aspectRatio == ratio;
                    return Expanded(
                      child: GestureDetector(
                        onTap: () {
                          _updateSettings(aspectRatio: ratio);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected ? const Color(0xFF3B82F6) : const Color(0xFF1E293B),
                              width: 1.2,
                            ),
                            boxShadow: isSelected
                                ? const [
                                    BoxShadow(
                                      color: Color(0x592563EB),
                                      blurRadius: 6,
                                      offset: Offset(0, 2),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: Text(
                              ratio.displayName,
                              style: TextStyle(
                                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                                fontSize: 12,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          _buildDivider(),

          // Lưới 3x3
          _buildSwitchRow(
            icon: Icons.grid_3x3_rounded,
            iconBg: const Color(0xFF1E3A8A),
            iconColor: const Color(0xFF38BDF8),
            title: 'Lưới bố cục 3x3 (Rule of Thirds)',
            subtitle: 'Đường gióng quy tắc 1/3 cân bằng góc chụp',
            value: settings.showGrid,
            onChanged: (val) => _updateSettings(showGrid: val),
          ),
          _buildDivider(),

          // Hẹn giờ chụp
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF78350F),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.timer_rounded,
                        color: Color(0xFFF59E0B),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hẹn giờ chụp ảnh',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Thời gian đếm ngược trước khi chụp',
                            style: TextStyle(
                              color: Color(0xFF64748B),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _buildTimerOption('Tắt', 0, settings.timerSeconds == 0),
                    const SizedBox(width: 8),
                    _buildTimerOption('3 giây', 3, settings.timerSeconds == 3),
                    const SizedBox(width: 8),
                    _buildTimerOption('5 giây', 5, settings.timerSeconds == 5),
                    const SizedBox(width: 8),
                    _buildTimerOption('10 giây', 10, settings.timerSeconds == 10),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimerOption(String title, int seconds, bool isSelected) {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          _updateSettings(timerSeconds: seconds);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? const Color(0xFF3B82F6) : const Color(0xFF1E293B),
              width: 1.2,
            ),
            boxShadow: isSelected
                ? const [
                    BoxShadow(
                      color: Color(0x592563EB),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Text(
              title,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// DUNG LƯỢNG & BỘ NHỚ
  Widget _buildStorageCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E3A8A),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.folder_special_rounded,
                  color: Color(0xFF38BDF8),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Thư mục Fulook cục bộ',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Đồng bộ tức thì vào Thư viện Album thiết bị',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF1E293B)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Đã lưu',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$_savedMediaCount mục',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Container(width: 1, height: 28, color: const Color(0xFF1E293B)),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Dung lượng',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _storageSizeStr,
                      style: const TextStyle(
                        color: Color(0xFF38BDF8),
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Container(width: 1, height: 28, color: const Color(0xFF1E293B)),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Trạng thái',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Ngoại tuyến',
                      style: TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Switch row with colored leading icon & Figma toggle styling
  Widget _buildSwitchRow({
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: iconColor, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: const Color(0xFF2563EB),
            activeThumbColor: Colors.white,
            inactiveTrackColor: const Color(0xFF1E293B),
            inactiveThumbColor: const Color(0xFF64748B),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildDivider() {
    return const Divider(
      height: 1,
      thickness: 1,
      color: Color(0xFF1E293B),
      indent: 52,
      endIndent: 16,
    );
  }

  /// BẢO MẬT & ZERO-SERVER
  Widget _buildPrivacyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF064E3B),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.verified_user_rounded,
              color: Color(0xFF10B981),
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hoạt động ngoại tuyến 100% & Zero-Server',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Toàn bộ hình ảnh, video và tọa độ GPS chỉ được lưu trực tiếp trên thiết bị của bạn. Ứng dụng không yêu cầu tài khoản, không máy chủ thu thập dữ liệu, bảo mật quyền riêng tư tuyệt đối.',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBrandCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E3A8A).withValues(alpha: 0.6), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2563EB).withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Image.asset(
            'assets/images/fulook_full_logo.png',
            height: 64,
            fit: BoxFit.contain,
          ),
          const SizedBox(height: 14),
          const Text(
            'Máy ảnh khảo sát & Đóng dấu tọa độ GPS Chuyên nghiệp',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFE2E8F0),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Phiên bản 2.5.0 • 100% Offline-First • Chuẩn nhận diện Fulook',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF64748B),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResetButton() {
    return Center(
      child: TextButton.icon(
        onPressed: () {
          HapticFeedback.mediumImpact();
          _controller.update(const SettingsModel());
        },
        icon: const Icon(Icons.refresh_rounded, color: Color(0xFF64748B), size: 16),
        label: const Text(
          'Khôi phục cài đặt gốc',
          style: TextStyle(
            color: Color(0xFF64748B),
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ViewfinderMarksPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF243248)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    const length = 14.0;

    // Top-left
    canvas.drawLine(const Offset(10, 10), const Offset(10 + length, 10), paint);
    canvas.drawLine(const Offset(10, 10), const Offset(10, 10 + length), paint);

    // Top-right
    canvas.drawLine(Offset(size.width - 10, 10), Offset(size.width - 10 - length, 10), paint);
    canvas.drawLine(Offset(size.width - 10, 10), Offset(size.width - 10, 10 + length), paint);

    // Bottom-left
    canvas.drawLine(Offset(10, size.height - 10), Offset(10 + length, size.height - 10), paint);
    canvas.drawLine(Offset(10, size.height - 10), Offset(10, size.height - 10 - length), paint);

    // Bottom-right
    canvas.drawLine(Offset(size.width - 10, size.height - 10), Offset(size.width - 10 - length, size.height - 10), paint);
    canvas.drawLine(Offset(size.width - 10, size.height - 10), Offset(size.width - 10, size.height - 10 - length), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
