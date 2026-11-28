import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fulook/models/settings_model.dart';

/// Clean, dedicated Settings screen separated from the camera view.
/// Allows customization of watermark overlays, position, and displays offline status.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsController _controller = SettingsController.instance;
  late TextEditingController _appNameController;
  final FocusNode _appNameFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _appNameController = TextEditingController(text: _controller.settings.appName);
    _controller.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onSettingsChanged);
    _appNameController.dispose();
    _appNameFocus.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (_appNameController.text != _controller.settings.appName) {
      _appNameController.text = _controller.settings.appName;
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
          'Settings',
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
            color: const Color(0xFF1F1F23),
            height: 1,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        children: [
          // Live Watermark Preview Section
          _buildSectionHeader('LIVE WATERMARK PREVIEW'),
          const SizedBox(height: 10),
          _buildWatermarkPreviewCard(settings),
          const SizedBox(height: 24),

          // Watermark Position Selector
          _buildSectionHeader('WATERMARK PLACEMENT'),
          const SizedBox(height: 10),
          _buildPositionSelector(settings),
          const SizedBox(height: 24),

          // Watermark Overlays Toggles
          _buildSectionHeader('WATERMARK OVERLAYS'),
          const SizedBox(height: 10),
          _buildOverlaysCard(settings),
          const SizedBox(height: 24),

          // 100% Offline & Privacy Section
          _buildSectionHeader('DATA PRIVACY & SYSTEM'),
          const SizedBox(height: 10),
          _buildOfflinePrivacyCard(),
          const SizedBox(height: 24),

          // App Information Footer
          _buildAppInfoFooter(),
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
          color: Color(0xFF8E8E93),
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  Widget _buildWatermarkPreviewCard(SettingsModel settings) {
    final now = DateTime.now();
    final formattedDate = DateFormat('yyyy-MM-dd HH:mm:ss').format(now);
    const sampleCoordinates = '10.7769° N, 106.7009° E';
    const sampleAltitude = 'Alt: 15m';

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

    final hasAnyOverlay = settings.showAppName ||
        settings.showDateTime ||
        settings.showCoordinates ||
        settings.showAltitude ||
        settings.showAddress;

    return Container(
      height: 170,
      decoration: BoxDecoration(
        color: const Color(0xFF141416),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF26262A), width: 1),
        gradient: const RadialGradient(
          center: Alignment(0, -0.3),
          radius: 1.2,
          colors: [
            Color(0xFF1F1F24),
            Color(0xFF0F0F12),
          ],
        ),
      ),
      child: Stack(
        children: [
          // Simulated camera view badge
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.white12),
              ),
              child: const Text(
                'PREVIEW',
                style: TextStyle(
                  color: Color(0xFF9E9EA4),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ),

          // Viewfinder corner marks
          Positioned.fill(
            child: CustomPaint(
              painter: _ViewfinderCornerPainter(),
            ),
          ),

          // Watermark text in active corner
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Align(
              alignment: alignment,
              child: hasAnyOverlay
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: crossAlign,
                        children: [
                          if (settings.showAppName && settings.appName.isNotEmpty)
                            Text(
                              settings.appName,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                                shadows: [
                                  Shadow(
                                    offset: Offset(1, 1),
                                    blurRadius: 2,
                                    color: Colors.black87,
                                  ),
                                ],
                              ),
                            ),
                          if (settings.showDateTime)
                            Text(
                              formattedDate,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.4,
                                shadows: [
                                  Shadow(
                                    offset: Offset(1, 1),
                                    blurRadius: 2,
                                    color: Colors.black87,
                                  ),
                                ],
                              ),
                            ),
                          if (settings.showCoordinates)
                            Text(
                              sampleCoordinates,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.4,
                                shadows: [
                                  Shadow(
                                    offset: Offset(1, 1),
                                    blurRadius: 2,
                                    color: Colors.black87,
                                  ),
                                ],
                              ),
                            ),
                          if (settings.showAltitude)
                            Text(
                              sampleAltitude,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.4,
                                shadows: [
                                  Shadow(
                                    offset: Offset(1, 1),
                                    blurRadius: 2,
                                    color: Colors.black87,
                                  ),
                                ],
                              ),
                            ),
                          if (settings.showAddress)
                            const Text(
                              '123 Đ. Nguyễn Huệ, Q. 1, TP. HCM',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.4,
                                shadows: [
                                  Shadow(
                                    offset: Offset(1, 1),
                                    blurRadius: 2,
                                    color: Colors.black87,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    )
                  : const Center(
                      child: Text(
                        'All watermarks disabled',
                        style: TextStyle(
                          color: Color(0xFF636366),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPositionSelector(SettingsModel settings) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF161618),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF26262A), width: 1),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Top Left',
                  position: WatermarkPosition.topLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topLeft,
                  icon: Icons.north_west_rounded,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPositionOption(
                  title: 'Top Right',
                  position: WatermarkPosition.topRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topRight,
                  icon: Icons.north_east_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Bottom Left',
                  position: WatermarkPosition.bottomLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomLeft,
                  icon: Icons.south_west_rounded,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPositionOption(
                  title: 'Bottom Right',
                  position: WatermarkPosition.bottomRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomRight,
                  icon: Icons.south_east_rounded,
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
    required IconData icon,
  }) {
    return GestureDetector(
      onTap: () {
        _updateSettings(watermarkPosition: position);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2C2C30) : const Color(0xFF1E1E22),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? Colors.white : const Color(0xFF333338),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? Colors.white : const Color(0xFF8E8E93),
            ),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFFAAAAAF),
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverlaysCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF161618),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF26262A), width: 1),
      ),
      child: Column(
        children: [
          // App Name Switch Tile
          _buildSwitchTile(
            title: 'App Name',
            subtitle: 'Embed brand or team label',
            value: settings.showAppName,
            icon: Icons.branding_watermark_outlined,
            onChanged: (val) {
              _updateSettings(showAppName: val);
            },
          ),
          if (settings.showAppName) ...[
            Padding(
              padding: const EdgeInsets.only(left: 56, right: 16, bottom: 14),
              child: TextField(
                controller: _appNameController,
                focusNode: _appNameFocus,
                textCapitalization: TextCapitalization.characters,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.0,
                ),
                decoration: InputDecoration(
                  labelText: 'Watermark Brand Text',
                  labelStyle: const TextStyle(color: Color(0xFF8E8E93), fontSize: 12),
                  hintText: 'e.g. FULOOK',
                  hintStyle: const TextStyle(color: Color(0xFF55555A)),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF222226),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF333338)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF333338)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.white70),
                  ),
                  suffixIcon: _appNameController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 16, color: Color(0xFF8E8E93)),
                          onPressed: () {
                            _appNameController.clear();
                            _updateSettings(appName: '');
                          },
                        )
                      : null,
                ),
                onChanged: (val) {
                  _updateSettings(appName: val.trim());
                },
              ),
            ),
          ],
          _buildDivider(),

          // Date & Time Switch Tile
          _buildSwitchTile(
            title: 'Date & Time Stamp',
            subtitle: 'Exact capture timestamp (YYYY-MM-DD HH:MM:SS)',
            value: settings.showDateTime,
            icon: Icons.access_time_rounded,
            onChanged: (val) {
              _updateSettings(showDateTime: val);
            },
          ),
          _buildDivider(),

          // GPS Coordinates Switch Tile
          _buildSwitchTile(
            title: 'GPS Coordinates',
            subtitle: 'Hardware latitude & longitude fix',
            value: settings.showCoordinates,
            icon: Icons.near_me_outlined,
            onChanged: (val) {
              _updateSettings(showCoordinates: val);
            },
          ),
          _buildDivider(),

          // Altitude Switch Tile
          _buildSwitchTile(
            title: 'Altitude Stamp',
            subtitle: 'Height above sea level (meters)',
            value: settings.showAltitude,
            icon: Icons.height_rounded,
            onChanged: (val) {
              _updateSettings(showAltitude: val);
            },
          ),
          _buildDivider(),

          // Address Switch Tile
          _buildSwitchTile(
            title: 'Đóng dấu Địa chỉ (Address)',
            subtitle: 'Số nhà, Tên đường, Phường/Xã, Quận/Huyện, Tỉnh',
            value: settings.showAddress,
            icon: Icons.location_on_outlined,
            onChanged: (val) {
              _updateSettings(showAddress: val);
            },
          ),
          _buildDivider(),

          // Compass Heading Switch Tile
          _buildSwitchTile(
            title: 'Hướng la bàn (Compass Heading)',
            subtitle: 'Góc phương vị & Hướng nhìn (Bắc, Nam, Đông, Tây)',
            value: settings.showHeading,
            icon: Icons.explore_outlined,
            onChanged: (val) {
              _updateSettings(showHeading: val);
            },
          ),
          _buildDivider(),

          // GPS Accuracy Switch Tile
          _buildSwitchTile(
            title: 'Độ chính xác GPS (Accuracy)',
            subtitle: 'Sai số định vị thực tế (±mét)',
            value: settings.showAccuracy,
            icon: Icons.gps_fixed_rounded,
            onChanged: (val) {
              _updateSettings(showAccuracy: val);
            },
          ),
          _buildDivider(),

          // Grid Lines Switch Tile
          _buildSwitchTile(
            title: 'Lưới bố cục 3x3 (Rule of Thirds)',
            subtitle: 'Căn chỉnh đường chân trời và công trình khi chụp',
            value: settings.showGrid,
            icon: Icons.grid_on_rounded,
            onChanged: (val) {
              _updateSettings(showGrid: val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSwitchTile({
    required String title,
    required String subtitle,
    required bool value,
    required IconData icon,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF242428),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeThumbColor: Colors.white,
            activeTrackColor: const Color(0xFF00E676),
            inactiveThumbColor: const Color(0xFF8E8E93),
            inactiveTrackColor: const Color(0xFF2C2C30),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildDivider() {
    return const Padding(
      padding: EdgeInsets.only(left: 56),
      child: Divider(color: Color(0xFF26262A), height: 1, thickness: 1),
    );
  }

  Widget _buildOfflinePrivacyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141915),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1F3D27), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D2816),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.shield_outlined,
                  color: Color(0xFF00E676),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '100% Offline Guarantee',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Zero server telemetry or external APIs',
                      style: TextStyle(
                        color: Color(0xFF00E676),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'All GPS positioning, pixel watermark rendering, and album storage run entirely on your hardware. No photos or location data ever leave your device.',
            style: TextStyle(
              color: Color(0xFFA6B3A8),
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppInfoFooter() {
    return Column(
      children: [
        const Text(
          'FULOOK v1.0.0',
          style: TextStyle(
            color: Color(0xFF55555A),
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.5,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Minimalist Field Camera with Physical Proof Stamping',
          style: TextStyle(
            color: Color(0xFF3F3F44),
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: () {
            HapticFeedback.mediumImpact();
            _controller.update(const SettingsModel());
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Settings restored to defaults'),
                duration: Duration(seconds: 2),
                backgroundColor: Color(0xFF2C2C30),
              ),
            );
          },
          child: const Text(
            'Reset to Defaults',
            style: TextStyle(
              color: Color(0xFF8E8E93),
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }
}

/// Custom painter for camera viewfinder corner marks inside the preview.
class _ViewfinderCornerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.15)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    const cornerLength = 12.0;

    // Top-left
    canvas.drawLine(const Offset(8, 8), const Offset(8 + cornerLength, 8), paint);
    canvas.drawLine(const Offset(8, 8), const Offset(8, 8 + cornerLength), paint);

    // Top-right
    canvas.drawLine(Offset(size.width - 8, 8), Offset(size.width - 8 - cornerLength, 8), paint);
    canvas.drawLine(Offset(size.width - 8, 8), Offset(size.width - 8, 8 + cornerLength), paint);

    // Bottom-left
    canvas.drawLine(Offset(8, size.height - 8), Offset(8 + cornerLength, size.height - 8), paint);
    canvas.drawLine(Offset(8, size.height - 8), Offset(8, size.height - 8 - cornerLength), paint);

    // Bottom-right
    canvas.drawLine(Offset(size.width - 8, size.height - 8), Offset(size.width - 8 - cornerLength, size.height - 8), paint);
    canvas.drawLine(Offset(size.width - 8, size.height - 8), Offset(size.width - 8, size.height - 8 - cornerLength), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
