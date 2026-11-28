import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fulook/models/settings_model.dart';

/// Màn hình Cài đặt tối giản 100% tiếng Việt, thiết kế đơn sắc (Monochrome)
/// không màu mè, thanh lịch và trực quan.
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

  @override
  void initState() {
    super.initState();
    _appNameController = TextEditingController(text: _controller.settings.appName);
    _customNoteController = TextEditingController(text: _controller.settings.customNote);
    _controller.addListener(_onSettingsChanged);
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _controller.settings;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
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
            letterSpacing: 0.5,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            color: const Color(0xFF1C1C1E),
            height: 1,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        children: [
          // 1. Khung xem trước hình ảnh
          _buildSectionHeader('XEM TRƯỚC ĐÓNG DẤU'),
          const SizedBox(height: 8),
          _buildPreviewCard(settings),
          const SizedBox(height: 24),

          // 2. Vị trí đóng dấu trên ảnh
          _buildSectionHeader('VỊ TRÍ ĐÓNG DẤU'),
          const SizedBox(height: 8),
          _buildPositionSelector(settings),
          const SizedBox(height: 24),

          // 3. Thông tin đóng dấu trên ảnh
          _buildSectionHeader('THÔNG TIN ĐÓNG DẤU TRÊN ẢNH'),
          const SizedBox(height: 8),
          _buildOverlaysCard(settings),
          const SizedBox(height: 24),

          // 4. Công cụ máy ảnh
          _buildSectionHeader('CÔNG CỤ KHUNG NGẮM MÁY ẢNH'),
          const SizedBox(height: 8),
          _buildCameraToolsCard(settings),
          const SizedBox(height: 24),

          // 5. Bảo mật & Lưu trữ ngoại tuyến
          _buildSectionHeader('BẢO MẬT & BỘ NHỚ CỤC BỘ'),
          const SizedBox(height: 8),
          _buildPrivacyCard(),
          const SizedBox(height: 24),

          // 6. Nút khôi phục mặc định
          _buildResetButton(),
          const SizedBox(height: 32),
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
          color: Color(0xFF7C7C80),
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.0,
        ),
      ),
    );
  }

  /// Khung xem trước tối giản đơn sắc
  Widget _buildPreviewCard(SettingsModel settings) {
    final now = DateTime.now();
    final formattedDate = DateFormat('yyyy-MM-dd HH:mm:ss').format(now);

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
      height: 180,
      decoration: BoxDecoration(
        color: const Color(0xFF0C0C0E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF222224), width: 1),
      ),
      child: Stack(
        children: [
          // Thước đo góc ngắm tối giản
          Positioned.fill(
            child: CustomPaint(
              painter: _ViewfinderMarksPainter(),
            ),
          ),

          // Chữ đóng dấu xem trước
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Align(
              alignment: alignment,
              child: hasAny
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: crossAlign,
                      children: [
                        if (settings.showAppName && settings.appName.trim().isNotEmpty)
                          Text(
                            settings.appName.trim().toUpperCase(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                            ),
                          ),
                        if (settings.showDateTime)
                          Text(
                            formattedDate,
                            style: const TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.3,
                            ),
                          ),
                        if (settings.showCoordinates)
                          const Text(
                            '10.7769° N, 106.7009° E',
                            style: TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.3,
                            ),
                          ),
                        if (settings.showAltitude)
                          const Text(
                            'Độ cao: 15m',
                            style: TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        if (settings.showHeading)
                          const Text(
                            'Hướng: 135° SE (Đông Nam)',
                            style: TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        if (settings.showAccuracy)
                          const Text(
                            'Sai số: ±3m',
                            style: TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        if (settings.showCustomNote && settings.customNote.isNotEmpty)
                          Text(
                            'Ghi chú: ${settings.customNote}',
                            style: const TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        if (settings.showAddress)
                          const Text(
                            '123 Đ. Nguyễn Huệ, Quận 1, TP. HCM',
                            style: TextStyle(
                              color: Color(0xFFD0D0D4),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    )
                  : const Center(
                      child: Text(
                        'Đã tắt toàn bộ thông tin đóng dấu',
                        style: TextStyle(
                          color: Color(0xFF555558),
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

  /// Bảng chọn vị trí góc ảnh đơn sắc tối giản
  Widget _buildPositionSelector(SettingsModel settings) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF111113),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF222224), width: 1),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Trái trên',
                  position: WatermarkPosition.topLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topLeft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPositionOption(
                  title: 'Phải trên',
                  position: WatermarkPosition.topRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topRight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Trái dưới (Mặc định)',
                  position: WatermarkPosition.bottomLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomLeft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPositionOption(
                  title: 'Phải dưới',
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
    required WatermarkPosition position,
    required bool isSelected,
  }) {
    return GestureDetector(
      onTap: () {
        _updateSettings(watermarkPosition: position);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : const Color(0xFF18181A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? Colors.white : const Color(0xFF28282C),
            width: 1,
          ),
        ),
        child: Center(
          child: Text(
            title,
            style: TextStyle(
              color: isSelected ? Colors.black : const Color(0xFFAAAAAE),
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  /// Danh sách công tắc thông tin đóng dấu
  Widget _buildOverlaysCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF111113),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF222224), width: 1),
      ),
      child: Column(
        children: [
          // Tên thương hiệu
          _buildSwitchRow(
            title: 'Tên ứng dụng / Thương hiệu',
            subtitle: 'In chữ nhãn (mặc định FULOOK)',
            value: settings.showAppName,
            onChanged: (val) => _updateSettings(showAppName: val),
          ),
          if (settings.showAppName) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
                  hintStyle: const TextStyle(color: Color(0xFF555558), fontSize: 13),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF1A1A1D),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF28282C)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF28282C)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Colors.white70),
                  ),
                ),
                onChanged: (val) => _updateSettings(appName: val.trim()),
              ),
            ),
          ],
          _buildDivider(),

          // Ngày & Giờ
          _buildSwitchRow(
            title: 'Ngày & Giờ chụp',
            subtitle: 'In thời gian chính xác từng giây',
            value: settings.showDateTime,
            onChanged: (val) => _updateSettings(showDateTime: val),
          ),
          _buildDivider(),

          // Tọa độ GPS
          _buildSwitchRow(
            title: 'Tọa độ GPS',
            subtitle: 'Vĩ độ & Kinh độ định vị vệ tinh',
            value: settings.showCoordinates,
            onChanged: (val) => _updateSettings(showCoordinates: val),
          ),
          _buildDivider(),

          // Địa chỉ chi tiết
          _buildSwitchRow(
            title: 'Địa chỉ thực tế',
            subtitle: 'Số nhà, Tên đường, Phường, Quận, Tỉnh/TP',
            value: settings.showAddress,
            onChanged: (val) => _updateSettings(showAddress: val),
          ),
          _buildDivider(),

          // Độ cao địa hình
          _buildSwitchRow(
            title: 'Độ cao địa hình',
            subtitle: 'Độ cao so với mực nước biển (mét)',
            value: settings.showAltitude,
            onChanged: (val) => _updateSettings(showAltitude: val),
          ),
          _buildDivider(),

          // Hướng la bàn
          _buildSwitchRow(
            title: 'Hướng la bàn (Heading)',
            subtitle: 'Góc phương vị & Hướng nhìn (Bắc, Nam, Đông, Tây)',
            value: settings.showHeading,
            onChanged: (val) => _updateSettings(showHeading: val),
          ),
          _buildDivider(),

          // Sai số GPS
          _buildSwitchRow(
            title: 'Độ chính xác vệ tinh (Accuracy)',
            subtitle: 'Sai số định vị thực tế (±mét)',
            value: settings.showAccuracy,
            onChanged: (val) => _updateSettings(showAccuracy: val),
          ),
          _buildDivider(),

          // Ghi chú công việc
          _buildSwitchRow(
            title: 'Ghi chú công việc / Tên dự án',
            subtitle: 'In thông tin công trình, mã số lên ảnh',
            value: settings.showCustomNote,
            onChanged: (val) => _updateSettings(showCustomNote: val),
          ),
          if (settings.showCustomNote) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                controller: _customNoteController,
                focusNode: _customNoteFocus,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'VD: Công trình A, Khảo sát cọc...',
                  hintStyle: const TextStyle(color: Color(0xFF555558), fontSize: 13),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF1A1A1D),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF28282C)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF28282C)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Colors.white70),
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

  /// Công cụ máy ảnh (Hẹn giờ, Lưới 3x3)
  Widget _buildCameraToolsCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF111113),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF222224), width: 1),
      ),
      child: Column(
        children: [
          // Lưới 3x3
          _buildSwitchRow(
            title: 'Lưới bố cục 3x3 (Rule of Thirds)',
            subtitle: 'Đường gióng quy tắc 1/3 cân bằng góc chụp',
            value: settings.showGrid,
            onChanged: (val) => _updateSettings(showGrid: val),
          ),
          _buildDivider(),

          // Hẹn giờ chụp
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Hẹn giờ chụp ảnh',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Thời gian đếm ngược trước khi bấm máy',
                  style: TextStyle(
                    color: Color(0xFF7C7C80),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 10),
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
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xFF18181A),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isSelected ? Colors.white : const Color(0xFF28282C),
            ),
          ),
          child: Center(
            child: Text(
              title,
              style: TextStyle(
                color: isSelected ? Colors.black : const Color(0xFFAAAAAE),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Dòng chuyển đổi tối giản đơn sắc
  Widget _buildSwitchRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFF7C7C80),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: Colors.white,
            activeThumbColor: Colors.black,
            inactiveTrackColor: const Color(0xFF28282C),
            inactiveThumbColor: const Color(0xFF77777A),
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
      color: Color(0xFF1E1E22),
      indent: 16,
      endIndent: 16,
    );
  }

  /// Thẻ cam kết bảo mật & ngoại tuyến
  Widget _buildPrivacyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111113),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF222224), width: 1),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, color: Colors.white70, size: 20),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hoạt động ngoại tuyến 100%',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Toàn bộ hình ảnh và dữ liệu vị trí chỉ lưu trữ an toàn trực tiếp trên máy của bạn. Ứng dụng không yêu cầu tài khoản và không gửi bất kỳ dữ liệu nào ra bên ngoài.',
                  style: TextStyle(
                    color: Color(0xFF8E8E93),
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

  Widget _buildResetButton() {
    return Center(
      child: TextButton(
        onPressed: () {
          HapticFeedback.mediumImpact();
          _controller.update(const SettingsModel());
        },
        child: const Text(
          'Khôi phục cài đặt mặc định',
          style: TextStyle(
            color: Color(0xFF77777A),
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
      ..color = const Color(0xFF252528)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    const length = 14.0;

    // Top-left
    canvas.drawLine(const Offset(8, 8), const Offset(8 + length, 8), paint);
    canvas.drawLine(const Offset(8, 8), const Offset(8, 8 + length), paint);

    // Top-right
    canvas.drawLine(Offset(size.width - 8, 8), Offset(size.width - 8 - length, 8), paint);
    canvas.drawLine(Offset(size.width - 8, 8), Offset(size.width - 8, 8 + length), paint);

    // Bottom-left
    canvas.drawLine(Offset(8, size.height - 8), Offset(8 + length, size.height - 8), paint);
    canvas.drawLine(Offset(8, size.height - 8), Offset(8, size.height - 8 - length), paint);

    // Bottom-right
    canvas.drawLine(Offset(size.width - 8, size.height - 8), Offset(size.width - 8 - length, size.height - 8), paint);
    canvas.drawLine(Offset(size.width - 8, size.height - 8), Offset(size.width - 8, size.height - 8 - length), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
