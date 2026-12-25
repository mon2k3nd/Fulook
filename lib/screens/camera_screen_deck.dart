part of 'camera_screen.dart';

extension _CameraScreenDeck on _CameraScreenState {
  // ===========================================================================
  // Band C: Bottom Control Deck & Responsive Landscape Rails
  // ===========================================================================

  Widget _buildBottomControlDeck({
    required FulookColors colors,
    required _CameraGeometry geo,
    required double iconTurns,
  }) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final thumbSide = (geo.shutterSize * 0.68).clamp(42.0, 48.0);
    return Stack(
      children: [
        if (overlayT > 0.01)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: geo.bottomDeckTotalH + 26.0,
            child: IgnorePointer(
              child: Opacity(
                opacity: overlayT,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.24),
                        Colors.black.withValues(alpha: 0.10),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.68, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(bottom: geo.safeBottom),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: geo.screenW >= 680.0
                    ? 520.0
                    : (geo.screenW >= 600.0 ? 480.0 : double.infinity),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
            children: [
              if (_shouldShowFoldRecentPane(context, geo))
                _buildFoldRecentPreviewPane(
                  colors,
                  geo,
                  vertical: false,
                ),
              if (_isComparePickingActive) ...[
                SizedBox(
                  height: geo.zoomRowH + geo.shutterRowH,
                  width: double.infinity,
                  child: Center(
                    child: _buildComparePhotoPickerStrip(colors, geo),
                  ),
                ),
                _buildModeSwitcherRow(
                  colors,
                  height: geo.modeRowH,
                  overlayT: overlayT,
                ),
              ] else ...[
                if (geo.zoomRowH > 0.5)
                  RepaintBoundary(
                    child: KeyedSubtree(
                      key: _coachZoomKey,
                      child: _buildZoomDialRow(
                        colors,
                        iconTurns,
                        height: geo.zoomRowH,
                        overlayT: overlayT,
                        quickButtonRightPad: geo.screenW < 340 ? 8.0 : 14.0,
                        geo: geo,
                      ),
                    ),
                  ),
                AnimatedBuilder(
                animation: _bottomQuickMenuCurve,
                builder: (context, child) {
                  final openT = _bottomQuickMenuCurve.value.clamp(0.0, 1.0);
                  final shutterOpacity = (1.0 - openT * 1.45).clamp(0.0, 1.0);
                  final panelH = geo.shutterRowH + geo.modeRowH;
                  return SizedBox(
                    height: panelH,
                    width: double.infinity,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (shutterOpacity > 0.01)
                          IgnorePointer(
                            ignoring: _isBottomQuickMenuOpen,
                            child: Opacity(
                              opacity: shutterOpacity,
                              child: Transform.translate(
                                offset: Offset(0, 16.0 * openT),
                                child: child,
                              ),
                            ),
                          ),
                        if (openT > 0.005)
                          Positioned.fill(
                            child: IgnorePointer(
                              ignoring: !_isBottomQuickMenuOpen,
                              child: Opacity(
                                opacity: openT,
                                child: Transform.translate(
                                  offset: Offset(0, 18.0 * (1.0 - openT)),
                                  child: RepaintBoundary(
                                    child: _buildQuickMenuTwoRowPanel(
                                      colors,
                                      SettingsController.instance.settings,
                                      geo,
                                      iconTurns: iconTurns,
                                      overlayT: overlayT,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: geo.shutterRowH,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: geo.screenW < 340 ? 20.0 : 32.0,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _isRecordingVideo
                                ? _buildPauseResumeVideoButton(
                                    colors,
                                    iconTurns,
                                    size: thumbSide,
                                    overlayT: overlayT,
                                  )
                                : KeyedSubtree(
                                    key: _coachGalleryKey,
                                    child: _buildThumbnailButton(
                                      colors,
                                      iconTurns,
                                      size: thumbSide,
                                      overlayT: overlayT,
                                    ),
                                  ),
                            KeyedSubtree(
                              key: _coachShutterKey,
                              child: _buildShutterButton(
                                colors,
                                size: geo.shutterSize,
                                overlayT: overlayT,
                              ),
                            ),
                            _isRecordingVideo
                                ? ((_hasFlash || !_isFrontCameraActive)
                                    ? _buildVideoTorchRowButton(
                                        colors,
                                        iconTurns,
                                        size: thumbSide,
                                        overlayT: overlayT,
                                      )
                                    : SizedBox(
                                        width: thumbSide,
                                        height: thumbSide,
                                      ))
                                : _buildFlipCameraButton(
                                    colors,
                                    iconTurns,
                                    size: thumbSide,
                                    overlayT: overlayT,
                                  ),
                          ],
                        ),
                      ),
                    ),
                    KeyedSubtree(
                      key: _coachModeKey,
                      child: _buildModeSwitcherRow(
                        colors,
                        height: geo.modeRowH,
                        overlayT: overlayT,
                      ),
                    ),
                  ],
                ),
              ),
              ],
              SizedBox(height: geo.bottomPad),
            ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildZoomDialRow(
    FulookColors colors,
    double iconTurns, {
    required double height,
    double overlayT = 0.0,
    double? quickButtonRightPad,
    _CameraGeometry? geo,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final btnColor = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final showQuickBtn = quickButtonRightPad != null && !_isRecordingVideo;
    final canScrubZoom = _canZoom && !_isQuickToolsOpen;
    final Widget compactZoomControl = RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: _zoomNotifier,
        builder: (_, z, _) => _buildCompactZoomStops(
          colors,
          iconTurns,
          currentZoom: z,
          overlayT: overlayT,
        ),
      ),
    );

    return SizedBox(
      height: height,
      width: double.infinity,
      child: GestureDetector(
        behavior: canScrubZoom
            ? HitTestBehavior.opaque
            : HitTestBehavior.translucent,
        onHorizontalDragStart: canScrubZoom ? _handleZoomDialDragStart : null,
        onHorizontalDragUpdate: canScrubZoom ? _handleZoomDialDragUpdate : null,
        onHorizontalDragEnd: canScrubZoom ? _handleZoomDialDragEnd : null,
        onHorizontalDragCancel: canScrubZoom ? _handleZoomDialDragCancel : null,
        child: ValueListenableBuilder<bool>(
          valueListenable: _zoomDialExpandedNotifier,
          builder: (_, isExpanded, _) {
            final hideCompact = isExpanded && _canZoom && !_isQuickToolsOpen;
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
                  child: child,
                ),
              ),
              child: hideCompact
                  ? _buildExpandedArcZoomDial(
                      colors,
                      geo: geo,
                      height: height,
                      overlayT: overlayT,
                    )
                  : Stack(
                      key: const ValueKey('compact_zoom_stops'),
                      alignment: Alignment.center,
                      children: [
                        compactZoomControl,
                        if (_cameraMode == CameraMode.compare &&
                            !_isRecordingVideo &&
                            _ghostPhotoPath != null &&
                            _ghostPhotoPath!.isNotEmpty)
                          Positioned(
                            left: quickButtonRightPad ?? 14.0,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: GestureDetector(
                                key: const ValueKey('compare_change_ref_pill'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  _updateDeckState(() => _isComparePickerOpen = true);
                                  unawaited(_loadCompareRecentPhotos());
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: t > 0.3
                                        ? Colors.black.withValues(alpha: 0.45)
                                        : colors.bgControl,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: t > 0.3
                                          ? Colors.white.withValues(alpha: 0.24)
                                          : colors.hairline,
                                    ),
                                  ),
                                  child: Text(
                                    AppStrings.t('Đổi ảnh', 'Change'),
                                    style: TextStyle(
                                      color: btnColor,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (showQuickBtn)
                          Positioned(
                            right: quickButtonRightPad,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: TactilePressScale(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _toggleBottomQuickMenu,
                                  child: Semantics(
                                    button: true,
                                    toggled: _isBottomQuickMenuOpen,
                                    label: AppStrings.t('Chức năng nhanh', 'Quick Actions'),
                                    child: SizedBox(
                                      key: const ValueKey('zoom_row_quick_btn'),
                                      width: 34,
                                      height: 32,
                                      child: Center(
                                        child: AnimatedRotation(
                                          turns:
                                              _isBottomQuickMenuOpen ? 0.5 : 0.0,
                                          duration: const Duration(
                                            milliseconds: 240,
                                          ),
                                          curve: Curves.easeOutCubic,
                                          child: Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 22,
                                            color: _isBottomQuickMenuOpen
                                                ? (t > 0.3
                                                    ? Colors.white
                                                    : colors.skyDeep)
                                                : btnColor.withValues(
                                                    alpha: 0.88,
                                                  ),
                                            shadows: t > 0.3
                                                ? const [
                                                    Shadow(
                                                      color: Color(0x99000000),
                                                      blurRadius: 6,
                                                      offset: Offset(0, 1),
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildQuickMenuTwoRowPanel(
    FulookColors colors,
    SettingsModel settings,
    _CameraGeometry geo, {
    double iconTurns = 0.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final labelInk = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final inactiveIconInk = Color.lerp(
      colors.isDark ? Colors.white70 : colors.ink2,
      Colors.white.withValues(alpha: 0.88),
      t,
    )!;
    final List<Shadow>? hudShadows = t > 0.3
        ? const [
            Shadow(
              color: Color(0x99000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ]
        : null;

    Widget quickTile({
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
      bool isPrimaryAction = false,
      bool showProBadge = false,
      Key? key,
    }) {
      final Color iconColor = isPrimaryAction
          ? (t > 0.3 ? Colors.white : colors.skyDeep)
          : (active
              ? (t > 0.3 ? Colors.white : colors.skyDeep)
              : inactiveIconInk.withValues(alpha: 0.82));
      final Color textColor = isPrimaryAction
          ? (t > 0.3 ? Colors.white : colors.skyDeep)
          : (active ? labelInk : labelInk.withValues(alpha: 0.72));

      return Expanded(
        child: TactilePressScale(
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Semantics(
              button: true,
              toggled: active,
              label: label,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                child: AnimatedRotation(
                  turns: iconTurns,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        height: 26,
                        child: Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              icon,
                              size: 21,
                              color: iconColor,
                              shadows: hudShadows,
                            ),
                            if (showProBadge)
                              Positioned(
                                top: -2,
                                right: -12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3.5,
                                    vertical: 0.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF59E0B),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    'PRO',
                                    style: TextStyle(
                                      color: Colors.black,
                                      fontSize: 6.5,
                                      fontWeight: FontWeight.w900,
                                      height: 1.1,
                                    ),
                                  ),
                                ),
                              )
                            else if (active && !isPrimaryAction)
                              Positioned(
                                top: -1,
                                right: -5,
                                child: Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: t > 0.3
                                        ? Colors.white
                                        : colors.skyDeep,
                                    boxShadow: t > 0.3
                                        ? const [
                                            BoxShadow(
                                              color: Color(0x99000000),
                                              blurRadius: 6,
                                              offset: Offset(0, 1),
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 10.5,
                          fontWeight: (active || isPrimaryAction)
                              ? FontWeight.w700
                              : FontWeight.w500,
                          height: 1.1,
                          shadows: hudShadows,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final nextGrid = switch (settings.gridType) {
      GridOverlayType.none => GridOverlayType.thirds,
      GridOverlayType.thirds => GridOverlayType.crosshair,
      GridOverlayType.crosshair => GridOverlayType.none,
    };
    final nextTimer = switch (settings.timerSeconds) {
      0 => 3,
      3 => 5,
      5 => 10,
      _ => 0,
    };

    final (row1Tiles, row2Tiles) = switch (_cameraMode) {
      CameraMode.video => (
          <Widget>[
            quickTile(
              icon: Icons.hd_outlined,
              label: settings.videoQuality.displayName,
              active: settings.videoQuality == VideoQualityPreset.uhd4k,
              onTap: () {
                const cycle = [
                  VideoQualityPreset.hd720,
                  VideoQualityPreset.fhd1080,
                  VideoQualityPreset.uhd4k,
                ];
                final supported = cycle
                    .where(SettingsController.instance.isVideoQualitySupported)
                    .toList();
                if (supported.isEmpty) return;
                final idx = supported.indexOf(settings.videoQuality);
                final next = supported[(idx + 1) % supported.length];
                unawaited(_setVideoQuality(next));
              },
            ),
            quickTile(
              icon: Icons.speed_rounded,
              label: '${settings.videoFps} fps',
              active: settings.videoFps == 60,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = settings.videoFps == 60 ? 30 : 60;
                SettingsController.instance.updateSettings(videoFps: next);
                _showMicroToast(AppStrings.t('Khung hình Video: $next fps', 'Video FPS: $next fps'));
              },
            ),
            quickTile(
              icon: Icons.vibration_rounded,
              label: AppStrings.t('Chống rung', 'Stabilize'),
              active: settings.videoStabilization,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.videoStabilization;
                SettingsController.instance
                    .updateSettings(videoStabilization: next);
                _showMicroToast(
                  next
                      ? AppStrings.t('Chống rung video: Bật', 'Video Stabilization: On')
                      : AppStrings.t('Chống rung video: Tắt', 'Video Stabilization: Off'),
                );
              },
            ),
            quickTile(
              icon: _isVideoAudioMuted
                  ? Icons.mic_off_rounded
                  : Icons.mic_rounded,
              label: _isVideoAudioMuted ? AppStrings.t('Tắt mic', 'Muted') : AppStrings.t('Thu âm', 'Mic'),
              active: !_isVideoAudioMuted,
              onTap: () {
                HapticFeedback.selectionClick();
                _updateDeckState(() => _isVideoAudioMuted = !_isVideoAudioMuted);
                _showMicroToast(
                  _isVideoAudioMuted ? AppStrings.t('Đã tắt thu âm', 'Audio muted') : AppStrings.t('Thu âm Video: Bật', 'Video audio: On'),
                );
                if (!_useNativeAndroidCamera &&
                    _cameraMode == CameraMode.video &&
                    !_isRecordingVideo &&
                    !_isInitializingCamera &&
                    _cameras.isNotEmpty) {
                  _pendingLensSwitchZoom = _currentZoomLevel;
                  unawaited(
                    _setupCameraController(
                      _cameras[_selectedCameraIndex],
                      forceEnableAudio:
                          !_isVideoAudioMuted && (_cachedMicGranted ?? false),
                      softReinit: true,
                    ),
                  );
                }
              },
            ),
          ],
          <Widget>[
            quickTile(
              icon: settings.gridType == GridOverlayType.crosshair
                  ? Icons.center_focus_weak_rounded
                  : (settings.gridType == GridOverlayType.thirds
                      ? Icons.grid_3x3_rounded
                      : Icons.grid_off_rounded),
              label: AppStrings.t('Lưới', 'Grid'),
              active: settings.gridType != GridOverlayType.none,
              onTap: () => _setGridType(nextGrid),
            ),
            quickTile(
              icon: Icons.straighten_rounded,
              label: AppStrings.t('Cân bằng', 'Level'),
              active: settings.showLevel,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.showLevel;
                SettingsController.instance.updateSettings(showLevel: next);
                _showMicroToast(
                  next ? AppStrings.t('Thước cân bằng: Bật', 'Spirit level: On') : AppStrings.t('Thước cân bằng: Tắt', 'Spirit level: Off'),
                );
              },
            ),
            quickTile(
              icon: Icons.edit_note_rounded,
              label: AppStrings.t('Ghi chú', 'Note'),
              active: settings.showCustomNote &&
                  settings.customNote.trim().isNotEmpty,
              onTap: () {
                _closeBottomQuickMenu();
                unawaited(_openQuickSurveyNoteSheet());
              },
            ),
            quickTile(
              key: const ValueKey('bottom_quick_menu_more_btn'),
              icon: Icons.tune_rounded,
              label: AppStrings.t('Thêm', 'More'),
              active: true,
              isPrimaryAction: true,
              onTap: () {
                _closeBottomQuickMenu();
                _toggleQuickTools();
              },
            ),
          ],
        ),
      CameraMode.compare => (
          <Widget>[
            quickTile(
              icon: settings.gridType == GridOverlayType.crosshair
                  ? Icons.center_focus_weak_rounded
                  : (settings.gridType == GridOverlayType.thirds
                      ? Icons.grid_3x3_rounded
                      : Icons.grid_off_rounded),
              label: AppStrings.t('Lưới', 'Grid'),
              active: settings.gridType != GridOverlayType.none,
              onTap: () => _setGridType(nextGrid),
            ),
            quickTile(
              icon: _compareSplitMode
                  ? Icons.vertical_split_rounded
                  : Icons.layers_outlined,
              label: _compareSplitMode ? AppStrings.t('Chia đôi', 'Split') : AppStrings.t('Lớp phủ', 'Overlay'),
              active: _compareSplitMode,
              onTap: () {
                HapticFeedback.selectionClick();
                _updateDeckState(() => _compareSplitMode = !_compareSplitMode);
                _showMicroToast(
                  _compareSplitMode
                      ? AppStrings.t('Đối chiếu: Chia đôi', 'Compare: Split')
                      : AppStrings.t('Đối chiếu: Lớp phủ mờ', 'Compare: Opacity overlay'),
                );
              },
            ),
            quickTile(
              icon: Icons.opacity_rounded,
              label: AppStrings.t('Mờ ${(_ghostOpacity * 100).round()}%', 'Opacity ${(_ghostOpacity * 100).round()}%'),
              active: _ghostOpacity >= 0.45,
              onTap: () {
                HapticFeedback.selectionClick();
                _updateDeckState(() {
                  if (_ghostOpacity < 0.35) {
                    _ghostOpacity = 0.50;
                  } else if (_ghostOpacity < 0.60) {
                    _ghostOpacity = 0.70;
                  } else {
                    _ghostOpacity = 0.25;
                  }
                });
              },
            ),
            quickTile(
              icon: Icons.photo_library_outlined,
              label: AppStrings.t('Chọn ảnh', 'Select photo'),
              active: _ghostPhotoPath != null,
              onTap: () {
                _closeBottomQuickMenu();
                unawaited(_openGallery());
              },
            ),
          ],
          <Widget>[
            quickTile(
              icon: settings.timerSeconds > 0
                  ? Icons.timer_rounded
                  : Icons.timer_off_outlined,
              label: settings.timerSeconds > 0
                  ? AppStrings.t('Hẹn ${settings.timerSeconds}s', 'Timer ${settings.timerSeconds}s')
                  : AppStrings.t('Hẹn giờ', 'Timer'),
              active: settings.timerSeconds > 0,
              onTap: () => _setTimerSeconds(nextTimer),
            ),
            quickTile(
              icon: Icons.straighten_rounded,
              label: AppStrings.t('Cân bằng', 'Level'),
              active: settings.showLevel,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.showLevel;
                SettingsController.instance.updateSettings(showLevel: next);
                _showMicroToast(
                  next ? AppStrings.t('Thước cân bằng: Bật', 'Spirit level: On') : AppStrings.t('Thước cân bằng: Tắt', 'Spirit level: Off'),
                );
              },
            ),
            quickTile(
              icon: Icons.edit_note_rounded,
              label: AppStrings.t('Ghi chú', 'Note'),
              active: settings.showCustomNote &&
                  settings.customNote.trim().isNotEmpty,
              onTap: () {
                _closeBottomQuickMenu();
                unawaited(_openQuickSurveyNoteSheet());
              },
            ),
            quickTile(
              key: const ValueKey('bottom_quick_menu_more_btn'),
              icon: Icons.tune_rounded,
              label: AppStrings.t('Thêm', 'More'),
              active: true,
              isPrimaryAction: true,
              onTap: () {
                _closeBottomQuickMenu();
                _toggleQuickTools();
              },
            ),
          ],
        ),
      CameraMode.scan => (
          <Widget>[
            quickTile(
              icon: Icons.document_scanner_outlined,
              label: switch (_defaultScanEnhanceMode) {
                ScanEnhanceMode.colorEnhanced => AppStrings.t('Rõ nét', 'Clear'),
                ScanEnhanceMode.bwDocument => AppStrings.t('Đen trắng', 'B&W'),
                ScanEnhanceMode.original => AppStrings.t('Ảnh gốc', 'Original'),
              },
              active: _defaultScanEnhanceMode != ScanEnhanceMode.original,
              onTap: () {
                HapticFeedback.selectionClick();
                _updateDeckState(() {
                  _defaultScanEnhanceMode = switch (_defaultScanEnhanceMode) {
                    ScanEnhanceMode.colorEnhanced => ScanEnhanceMode.bwDocument,
                    ScanEnhanceMode.bwDocument => ScanEnhanceMode.original,
                    ScanEnhanceMode.original => ScanEnhanceMode.colorEnhanced,
                  };
                });
                final label = switch (_defaultScanEnhanceMode) {
                  ScanEnhanceMode.original => AppStrings.t('Ảnh gốc (Mặc định)', 'Original (Default)'),
                  ScanEnhanceMode.colorEnhanced => AppStrings.t('Rõ nét', 'Clear'),
                  ScanEnhanceMode.bwDocument => AppStrings.t('Đen trắng', 'B&W'),
                };
                _showMicroToast(AppStrings.t('Chế độ Scan: $label', 'Scan Mode: $label'));
              },
            ),
            quickTile(
              icon: settings.gridType == GridOverlayType.crosshair
                  ? Icons.center_focus_weak_rounded
                  : (settings.gridType == GridOverlayType.thirds
                      ? Icons.grid_3x3_rounded
                      : Icons.grid_off_rounded),
              label: AppStrings.t('Lưới', 'Grid'),
              active: settings.gridType != GridOverlayType.none,
              onTap: () => _setGridType(nextGrid),
            ),
            quickTile(
              icon: Icons.straighten_rounded,
              label: AppStrings.t('Cân bằng', 'Level'),
              active: settings.showLevel,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.showLevel;
                SettingsController.instance.updateSettings(showLevel: next);
                _showMicroToast(
                  next ? AppStrings.t('Thước cân bằng: Bật', 'Spirit level: On') : AppStrings.t('Thước cân bằng: Tắt', 'Spirit level: Off'),
                );
              },
            ),
            quickTile(
              icon: settings.timerSeconds > 0
                  ? Icons.timer_rounded
                  : Icons.timer_off_outlined,
              label: settings.timerSeconds > 0
                  ? AppStrings.t('Hẹn ${settings.timerSeconds}s', 'Timer ${settings.timerSeconds}s')
                  : AppStrings.t('Hẹn giờ', 'Timer'),
              active: settings.timerSeconds > 0,
              onTap: () => _setTimerSeconds(nextTimer),
            ),
          ],
          <Widget>[
            quickTile(
              icon: Icons.picture_as_pdf_outlined,
              label: _pendingScanPages.isEmpty
                  ? AppStrings.t('Lô trang', 'Batch')
                  : AppStrings.t('Duyệt (${_pendingScanPages.length})', 'Review (${_pendingScanPages.length})'),
              active: _pendingScanPages.isNotEmpty,
              onTap: () {
                if (_pendingScanPages.isEmpty) {
                  _showMicroToast(AppStrings.t('Chụp ít nhất 1 trang để duyệt & xuất PDF', 'Capture at least 1 page to review & export PDF'));
                  return;
                }
                _closeBottomQuickMenu();
                unawaited(_openPendingScanBatchReview());
              },
            ),
            quickTile(
              icon: Icons.delete_sweep_outlined,
              label: AppStrings.t('Xóa lô', 'Clear batch'),
              active: false,
              onTap: () {
                if (_pendingScanPages.isEmpty) {
                  _showMicroToast(AppStrings.t('Chưa có trang nào trong lô Scan', 'No pages in Scan batch yet'));
                  return;
                }
                _closeBottomQuickMenu();
                unawaited(_confirmClearScanBatch());
              },
            ),
            quickTile(
              icon: Icons.edit_note_rounded,
              label: AppStrings.t('Ghi chú', 'Note'),
              active: settings.showCustomNote &&
                  settings.customNote.trim().isNotEmpty,
              onTap: () {
                _closeBottomQuickMenu();
                unawaited(_openQuickSurveyNoteSheet());
              },
            ),
            quickTile(
              key: const ValueKey('bottom_quick_menu_more_btn'),
              icon: Icons.tune_rounded,
              label: AppStrings.t('Thêm', 'More'),
              active: true,
              isPrimaryAction: true,
              onTap: () {
                _closeBottomQuickMenu();
                _toggleQuickTools();
              },
            ),
          ],
        ),
      CameraMode.photo => (
          <Widget>[
            quickTile(
              icon: settings.gridType == GridOverlayType.crosshair
                  ? Icons.center_focus_weak_rounded
                  : (settings.gridType == GridOverlayType.thirds
                      ? Icons.grid_3x3_rounded
                      : Icons.grid_off_rounded),
              label: AppStrings.t('Lưới', 'Grid'),
              active: settings.gridType != GridOverlayType.none,
              onTap: () => _setGridType(nextGrid),
            ),
            quickTile(
              icon: settings.timerSeconds > 0
                  ? Icons.timer_rounded
                  : Icons.timer_off_outlined,
              label: settings.timerSeconds > 0
                  ? AppStrings.t('Hẹn ${settings.timerSeconds}s', 'Timer ${settings.timerSeconds}s')
                  : AppStrings.t('Hẹn giờ', 'Timer'),
              active: settings.timerSeconds > 0,
              onTap: () => _setTimerSeconds(nextTimer),
            ),
            quickTile(
              icon: Icons.burst_mode_outlined,
              label: AppStrings.t('Chụp 3×', 'Burst 3×'),
              active: settings.burstMode,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.burstMode;
                SettingsController.instance.updateSettings(burstMode: next);
                _showMicroToast(next ? AppStrings.t('Chụp 3×: Bật', 'Burst 3×: On') : AppStrings.t('Chụp 3×: Tắt', 'Burst 3×: Off'));
              },
            ),
            quickTile(
              icon: Icons.straighten_rounded,
              label: AppStrings.t('Cân bằng', 'Level'),
              active: settings.showLevel,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.showLevel;
                SettingsController.instance.updateSettings(showLevel: next);
                _showMicroToast(
                  next ? AppStrings.t('Thước cân bằng: Bật', 'Spirit level: On') : AppStrings.t('Thước cân bằng: Tắt', 'Spirit level: Off'),
                );
              },
            ),
          ],
          <Widget>[
            quickTile(
              icon: settings.showWatermark
                  ? Icons.location_on_rounded
                  : Icons.location_off_outlined,
              label: AppStrings.t('Tem GPS', 'GPS Stamp'),
              active: settings.showWatermark,
              showProBadge: !ProService.instance.isPro,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.showWatermark;
                SettingsController.instance
                    .updateSettings(showWatermark: next);
                _showMicroToast(
                  next
                      ? AppStrings.t('Tem GPS: Bật', 'GPS Stamp: On')
                      : (!ProService.instance.isPro
                          ? AppStrings.t(
                              'Xem thử ẩn tem GPS (yêu cầu Pro khi chụp)',
                              'Previewing hidden GPS stamp (Pro required to capture)',
                            )
                          : AppStrings.t('Tem GPS: Tắt', 'GPS Stamp: Off')),
                );
              },
            ),
            quickTile(
              icon: settings.showCompassHud
                  ? Icons.explore_rounded
                  : Icons.explore_off_outlined,
              label: AppStrings.t('La bàn', 'Compass'),
              active: settings.showCompassHud,
              onTap: () {
                HapticFeedback.selectionClick();
                final next = !settings.showCompassHud;
                SettingsController.instance
                    .updateSettings(showCompassHud: next);
                _showMicroToast(next ? AppStrings.t('La bàn: Bật', 'Compass: On') : AppStrings.t('La bàn: Tắt', 'Compass: Off'));
              },
            ),
            quickTile(
              icon: Icons.edit_note_rounded,
              label: AppStrings.t('Ghi chú', 'Note'),
              active: settings.showCustomNote &&
                  settings.customNote.trim().isNotEmpty,
              onTap: () {
                _closeBottomQuickMenu();
                unawaited(_openQuickSurveyNoteSheet());
              },
            ),
            quickTile(
              key: const ValueKey('bottom_quick_menu_more_btn'),
              icon: Icons.tune_rounded,
              label: AppStrings.t('Thêm', 'More'),
              active: true,
              isPrimaryAction: true,
              onTap: () {
                _closeBottomQuickMenu();
                _toggleQuickTools();
              },
            ),
          ],
        ),
    };

    return MediaQuery.withNoTextScaling(
      key: const ValueKey('bottom_quick_menu_panel'),
      child: LayoutBuilder(
        builder: (_, box) => SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: geo.screenW < 340 ? 10.0 : 18.0,
                vertical: 4,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Row(children: row1Tiles),
                  Row(children: row2Tiles),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactZoomStops(
    FulookColors colors,
    double iconTurns, {
    required double currentZoom,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final stops = _getQuickZoomStops();
    final activeIdx = _nearestQuickStopIndex(stops, currentZoom);
    final gloveMode = SettingsController.instance.settings.fieldGloveMode;
    final double itemW = gloveMode ? 48.0 : 40.0;
    final double rowH = gloveMode ? 38.0 : 32.0;
    final activeColor = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final inactiveColor = Color.lerp(
      colors.ink2.withValues(alpha: 0.72),
      Colors.white.withValues(alpha: 0.62),
      t,
    )!;
    final List<Shadow>? labelShadows = t > 0.3
        ? const [
            Shadow(
              color: Color(0x88000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ]
        : null;

    return Center(
      key: const ValueKey('compact_zoom'),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: stops.length * itemW,
          height: rowH,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(stops.length, (i) {
              final stop = stops[i];
              final active = i == activeIdx;
              final isExactStop = (currentZoom - stop).abs() <= 0.08;
              final z = active && !isExactStop ? currentZoom : stop;
              final label =
                  '${(z - z.roundToDouble()).abs() < 0.05 ? z.round() : z.toStringAsFixed(1)}${active ? '×' : ''}';
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!_canZoom) return;
                  if (active && isExactStop) {
                    HapticFeedback.selectionClick();
                    _isZoomDialExpanded = true;
                    _scheduleZoomDialCollapse();
                  } else {
                    _animateZoomTo(stop, expandDial: false, emitTick: true);
                  }
                },
                onLongPress: _canZoom
                    ? () {
                        HapticFeedback.selectionClick();
                        _isZoomDialExpanded = true;
                        _scheduleZoomDialCollapse();
                      }
                    : null,
                child: SizedBox(
                  width: itemW,
                  height: rowH,
                  child: Center(
                    child: AnimatedRotation(
                      turns: iconTurns,
                      duration: _CameraScreenState._snapDur,
                      curve: _CameraScreenState._snapCurve,
                      child: SizedBox(
                        width: itemW - 2.0,
                        height: 30,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                color: active ? activeColor : inactiveColor,
                                fontSize: active ? 13.0 : 12.0,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w600,
                                letterSpacing: -0.2,
                                shadows: labelShadows,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            if (active)
                              Positioned(
                                bottom: 2,
                                child: Container(
                                  width: 3.5,
                                  height: 3.5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: activeColor,
                                    boxShadow: t > 0.3
                                        ? const [
                                            BoxShadow(
                                              color: Color(0x88000000),
                                              blurRadius: 6,
                                              offset: Offset(0, 1),
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedArcZoomDial(
    FulookColors colors, {
    _CameraGeometry? geo,
    required double height,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final availW = geo != null
        ? (geo.isLandscape
            ? math.max(200.0, geo.rightChromeStart - geo.leftChromeEnd - 16.0)
            : math.max(220.0, geo.screenW - 24.0))
        : 300.0;
    final dialW = math.min(332.0, availW);
    final wheelInk = (t > 0.35 || colors.isDark) ? Colors.white : colors.ink;
    final wheelShadows = t > 0.35 ? _CameraScreenState._compareHudShadows : null;
    final stops = _getQuickZoomStops();
    final wheelH = math.max(24.0, height - 13.0);

    return Center(
      key: const ValueKey('expanded_vernier'),
      child: SizedBox(
        width: dialW,
        height: height,
        child: Column(
          mainAxisSize: MainAxisSize.max,
          children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  _collapseZoomDialNow();
                },
                child: SizedBox(
                  height: 13.0,
                  child: RepaintBoundary(
                    child: ValueListenableBuilder<double>(
                      valueListenable: _zoomNotifier,
                      builder: (_, z, _) => Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            '${z.toStringAsFixed(1)}×',
                            style: TextStyle(
                              color: wheelInk,
                              fontSize: 11.0,
                              height: 1.0,
                              fontWeight: FontWeight.w800,
                              shadows: wheelShadows,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            ' · ${(_CameraScreenState._baseFocalMm * z).round()}mm',
                            style: TextStyle(
                              color: wheelInk.withValues(alpha: 0.70),
                              fontSize: 10.0,
                              height: 1.0,
                              fontWeight: FontWeight.w600,
                              shadows: wheelShadows,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: dialW,
                height: wheelH,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: ArcZoomWheelPainter(
                      zoomListenable: _zoomNotifier,
                      minZoom: _dialMinZoom,
                      maxZoom: _dialMaxZoom,
                      bandThickness: math.max(20.0, wheelH - 4.0),
                      anchorStops: stops,
                      domeColor: Colors.transparent,
                      rimColor: Colors.transparent,
                      majorTickColor: wheelInk.withValues(alpha: 0.94),
                      minorTickColor: wheelInk.withValues(alpha: 0.45),
                      needleColor: wheelInk,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeSwitcherRow(
    FulookColors colors, {
    required double height,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final tabs = <(CameraMode, String, double)>[
      (CameraMode.photo, AppStrings.t('ẢNH', 'PHOTO'), 58.0),
      (CameraMode.video, 'VIDEO', 66.0),
      (CameraMode.compare, AppStrings.t('TRƯỚC-SAU', 'BEFORE-AFTER'), 110.0),
      (CameraMode.scan, 'SCAN', 66.0),
    ];
    final activeIndex = tabs.indexWhere((tab) => tab.$1 == _cameraMode);
    const double trackW = 300.0;
    double activeLeft = 0.0;
    for (int i = 0; i < activeIndex; i++) {
      activeLeft += tabs[i].$3;
    }
    final activeTabW = activeIndex >= 0 ? tabs[activeIndex].$3 : 58.0;
    final activeInk = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final inactiveInk = Color.lerp(
      colors.ink2.withValues(alpha: 0.72),
      Colors.white.withValues(alpha: 0.54),
      t,
    )!;
    final List<Shadow>? textShadows = t > 0.3
        ? const [
            Shadow(
              color: Color(0x88000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ]
        : null;

    return SizedBox(
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _modeBarDragDx = 0.0,
        onHorizontalDragUpdate: (d) => _modeBarDragDx += d.delta.dx,
        onHorizontalDragEnd: (d) {
          if (_isRecordingVideo || _isCapturing || _isBurstRunning) return;
          final vx = d.velocity.pixelsPerSecond.dx;
          if (_modeBarDragDx.abs() >= 22.0) {
            unawaited(_stepCameraMode(_modeBarDragDx < 0 ? 1 : -1));
          } else if (vx.abs() >= 260.0) {
            unawaited(_stepCameraMode(vx < 0 ? 1 : -1));
          }
          _modeBarDragDx = 0.0;
        },
        onHorizontalDragCancel: () => _modeBarDragDx = 0.0,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedOpacity(
              opacity: _isRecordingVideo ? 0.45 : 1.0,
              duration: _CameraScreenState._snapDur,
              child: SizedBox(
                width: trackW,
                height: math.max(24.0, height - 2.0),
                child: Stack(
                  children: [
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      left: activeLeft + (activeTabW - 18.0) / 2.0,
                      bottom: 1.5,
                      width: 18.0,
                      height: 2.2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: activeInk,
                          borderRadius: BorderRadius.circular(2.0),
                          boxShadow: textShadows != null
                              ? const [
                                  BoxShadow(
                                    color: Color(0x80000000),
                                    blurRadius: 4,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                    Row(
                      children: List.generate(tabs.length, (i) {
                        final (mode, label, tabW) = tabs[i];
                        final selected = i == activeIndex;
                        return SizedBox(
                          width: tabW,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _isRecordingVideo
                                ? null
                                : () => _switchCameraMode(mode),
                            child: TactilePressScale(
                              enabled: !_isRecordingVideo,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 4.0),
                                child: Center(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      color: selected ? activeInk : inactiveInk,
                                      fontSize: 11.2,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      letterSpacing: 0.65,
                                      shadows: textShadows,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVideoDeckCircleButton({
    required FulookColors colors,
    required double iconTurns,
    required String tooltip,
    required IconData icon,
    required bool active,
    required VoidCallback? onTap,
    bool enabled = true,
    double iconSize = 24,
    double size = 48.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final fg = Color.lerp(
      active ? colors.ink : colors.ink2,
      active ? Colors.white : Colors.white.withValues(alpha: 0.78),
      t,
    );

    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: enabled ? onTap : null,
        radius: 26,
        highlightShape: BoxShape.circle,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: AnimatedOpacity(
              opacity: enabled ? 1.0 : 0.35,
              duration: _CameraScreenState._snapDur,
              child: AnimatedRotation(
                turns: iconTurns,
                duration: _CameraScreenState._snapDur,
                curve: _CameraScreenState._snapCurve,
                child: Icon(
                  icon,
                  size: iconSize,
                  color: fg,
                  shadows: t > 0.25
                      ? const [
                          Shadow(
                            color: Color(0x88000000),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPauseResumeVideoButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) =>
      _buildVideoDeckCircleButton(
        colors: colors,
        iconTurns: iconTurns,
        tooltip: _isVideoPaused ? AppStrings.t('Tiếp tục quay', 'Resume recording') : AppStrings.t('Tạm dừng quay', 'Pause recording'),
        icon: _isVideoPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
        active: _isVideoPaused,
        onTap: _togglePauseVideoRecording,
        iconSize: 24,
        size: size,
        overlayT: overlayT,
      );

  Widget _buildVideoTorchRowButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) =>
      _buildVideoDeckCircleButton(
        colors: colors,
        iconTurns: iconTurns,
        tooltip: AppStrings.t('Đèn trợ sáng', 'Torch'),
        icon: _isVideoTorchOn
            ? Icons.flashlight_on_rounded
            : Icons.flashlight_off_rounded,
        active: _isVideoTorchOn,
        enabled: _hasFlash,
        onTap: _toggleVideoTorch,
        iconSize: 22,
        size: size,
        overlayT: overlayT,
      );

  Widget _buildThumbnailButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final isVideoThumb = _latestThumbnailPath != null &&
        StorageService.isVideo(_latestThumbnailPath!);
    final boxSide = size + 6.0;
    final placeholderIconColor = Color.lerp(colors.muted, Colors.white70, t);
    if (isVideoThumb && _hasValidThumbnail && _latestThumbnailPath != null) {
      if (!_videoThumbCache.containsKey(_latestThumbnailPath!)) {
        unawaited(_ensureVideoThumbCached(_latestThumbnailPath!));
      }
    }
    final videoThumbBytes = (isVideoThumb && _latestThumbnailPath != null)
        ? _videoThumbCache[_latestThumbnailPath!]
        : null;
    final Widget thumbCore = _hasValidThumbnail && _latestThumbnailPath != null
        ? (isVideoThumb
            ? Stack(
                fit: StackFit.expand,
                children: [
                  if (videoThumbBytes != null)
                    Image.memory(
                      videoThumbBytes,
                      fit: BoxFit.cover,
                      cacheWidth: 144,
                      gaplessPlayback: true,
                    )
                  else
                    const ColoredBox(color: Color(0xFF1B2633)),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.48),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ],
              )
            : Image.file(
                File(_latestThumbnailPath!),
                fit: BoxFit.cover,
                cacheWidth: 144,
                errorBuilder: (_, _, _) => Icon(
                  Icons.photo_outlined,
                  color: placeholderIconColor,
                  size: 22,
                ),
              ))
        : Icon(
            Icons.photo_library_outlined,
            color: placeholderIconColor,
            size: 22,
          );
    final Widget heroThumbCore = (_hasValidThumbnail &&
            _latestThumbnailPath != null &&
            !isVideoThumb &&
            _latestThumbnailPath!.isNotEmpty)
        ? Hero(
            tag: FulookHeroTags.photoHeroTag(_latestThumbnailPath!),
            child: Material(
              type: MaterialType.transparency,
              child: thumbCore,
            ),
          )
        : thumbCore;

    return GestureDetector(
      key: _galleryThumbKey,
      onTap: _isRecordingVideo ? null : _openGallery,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        opacity: _isRecordingVideo ? 0.35 : 1.0,
        duration: _CameraScreenState._snapDur,
        child: ScaleTransition(
          scale: _thumbPopScale,
          child: TactilePressScale(
            enabled: !_isRecordingVideo,
            child: SizedBox(
              width: boxSide,
              height: boxSide,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  AnimatedRotation(
                    turns: iconTurns,
                    duration: _CameraScreenState._snapDur,
                    curve: _CameraScreenState._snapCurve,
                    child: Container(
                      width: size,
                      height: size,
                      decoration: _hasValidThumbnail &&
                              _latestThumbnailPath != null
                          ? BoxDecoration(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(13),
                            )
                          : null,
                      clipBehavior: _hasValidThumbnail &&
                              _latestThumbnailPath != null
                          ? Clip.antiAlias
                          : Clip.none,
                      child: heroThumbCore,
                    ),
                  ),
                  if (_sessionUnseenCaptures > 0)
                    Positioned(
                      key: const ValueKey('gallery_unseen_badge'),
                      top: -2,
                      right: -2,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 19),
                        height: 19,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: Color.lerp(colors.skyDeep, Colors.white, t),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Color.lerp(
                              colors.bgChrome,
                              const Color(0xCC0F172A),
                              t,
                            )!,
                            width: 1.5,
                          ),
                        ),
                        child: Center(
                          child: Text(
                            _sessionUnseenCaptures > 99
                                ? '99+'
                                : '$_sessionUnseenCaptures',
                            style: TextStyle(
                              color: (t > 0.5 || colors.isDark)
                                  ? const Color(0xFF0E141B)
                                  : Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              height: 1.0,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlyingThumbnailsOverlay() {
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final flight in _flyingThumbs)
              AnimatedBuilder(
                key: ValueKey('flying_thumb_${flight.id}'),
                animation: flight.controller,
                builder: (context, child) {
                  final rawT = flight.controller.value.clamp(0.0, 1.0);
                  final t = Curves.easeInOutCubic.transform(rawT);
                  final startC = flight.startRect.center;
                  final endC = flight.endRect.center;
                  final ctrlPt = Offset(
                    math.min(startC.dx, endC.dx) - 22.0,
                    (startC.dy + endC.dy) * 0.5 - 32.0,
                  );
                  final inv = 1.0 - t;
                  final center = Offset(
                    inv * inv * startC.dx +
                        2 * inv * t * ctrlPt.dx +
                        t * t * endC.dx,
                    inv * inv * startC.dy +
                        2 * inv * t * ctrlPt.dy +
                        t * t * endC.dy,
                  );
                  final w = ui.lerpDouble(
                      flight.startRect.width, flight.endRect.width, t)!;
                  final h = ui.lerpDouble(
                      flight.startRect.height, flight.endRect.height, t)!;
                  final radius = ui.lerpDouble(16.0, 13.0, t)!;
                  final opacity =
                      rawT <= 0.80 ? 1.0 : (1.0 - (rawT - 0.80) / 0.20);
                  return Positioned(
                    left: center.dx - w / 2.0,
                    top: center.dy - h / 2.0,
                    width: w,
                    height: h,
                    child: Opacity(
                      opacity: opacity.clamp(0.0, 1.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.92),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.36),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            math.max(2.0, radius - 1.0),
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  );
                },
                child: flight.memoryBytes != null
                    ? Image.memory(
                        flight.memoryBytes!,
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                      )
                    : (flight.imagePath != null && !flight.isDemo
                        ? Image.file(
                            File(flight.imagePath!),
                            fit: BoxFit.cover,
                            cacheWidth: 180,
                            errorBuilder: (_, _, _) => const ColoredBox(
                              color: Color(0xFF1E293B),
                              child: Icon(
                                Icons.photo_outlined,
                                color: Colors.white70,
                              ),
                            ),
                          )
                        : const ColoredBox(
                            color: Color(0xFF1E293B),
                            child: Center(
                              child: Icon(
                                Icons.photo_camera_outlined,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          )),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildShutterButton(
    FulookColors colors, {
    double size = 72.0,
    double overlayT = 0.0,
  }) {
    final gloveMode = SettingsController.instance.settings.fieldGloveMode;
    final effectiveSize = gloveMode ? (size + 8.0).clamp(56.0, 84.0) : size;
    final t = overlayT.clamp(0.0, 1.0);
    final isVideo = _cameraMode == CameraMode.video;
    final isStopSquare = _isRecordingVideo;
    final coreSize = isStopSquare
        ? (effectiveSize * 0.34).roundToDouble()
        : (effectiveSize - 13.0);
    void startHoldBurst() {
      unawaited(_startHoldBurstCapture());
    }

    void endHoldBurst() {
      _stopHoldBurstCapture();
    }

    return GestureDetector(
      key: const ValueKey('camera_shutter_btn'),
      onTap: _onShutterPressed,
      onLongPressStart: (_) => startHoldBurst(),
      onLongPressEnd: (_) => endHoldBurst(),
      onLongPressCancel: endHoldBurst,
      child: TactilePressScale(
        child: Container(
          width: effectiveSize,
          height: effectiveSize,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Color.lerp(colors.ink, Colors.white, t)!,
              width: 2.5,
            ),
          ),
          child: Center(
            child: AnimatedContainer(
              duration: _CameraScreenState._drawerDur,
              curve: _CameraScreenState._snapCurve,
              width: coreSize,
              height: coreSize,
              decoration: BoxDecoration(
                color: (isVideo || _isRecordingVideo)
                    ? const Color(0xFFEF4444)
                    : Color.lerp(
                        colors.shutterCore,
                        Colors.white.withValues(alpha: 0.94),
                        t,
                      ),
                borderRadius: BorderRadius.circular(
                  isStopSquare ? 6 : effectiveSize / 2,
                ),
                border: isVideo
                    ? null
                    : Border.all(
                        color: Color.lerp(colors.shutterBorder, Colors.white, t)!,
                        width: 1.5,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlipCameraButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final canFlip =
        !_isRecordingVideo && (_isDemoMode || _cameras.length >= 2);
    return Tooltip(
      message: AppStrings.t('Đổi camera trước/sau', 'Switch front/rear camera'),
      child: InkResponse(
        onTap: canFlip ? _switchCamera : null,
        radius: 26,
        highlightShape: BoxShape.circle,
        child: TactilePressScale(
          enabled: canFlip,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: AnimatedOpacity(
                opacity: canFlip ? 1.0 : 0.35,
                duration: _CameraScreenState._snapDur,
                child: AnimatedRotation(
                  turns: _flipIconTurns + iconTurns,
                  duration: const Duration(milliseconds: 120),
                  curve: _CameraScreenState._snapCurve,
                  child: Icon(
                    Icons.cameraswitch_outlined,
                    size: 26,
                    color: Color.lerp(colors.ink, Colors.white, t),
                    shadows: t > 0.25
                        ? const [
                            Shadow(
                              color: Color(0x88000000),
                              blurRadius: 6,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // Unified Landscape Rails & Permission Recovery
  // ===========================================================================

  Widget _buildPermissionRecoveryView(
    FulookColors colors,
    SettingsModel settings,
  ) =>
      Scaffold(
        backgroundColor: colors.bgChrome,
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: fulookSystemUiOverlay(settings.themeMode),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: _openStampStudio,
                        tooltip: AppStrings.t('Studio Chỉnh sửa Ghim', 'Stamp Studio'),
                        icon: Icon(Icons.style_outlined, color: colors.ink2),
                      ),
                      IconButton(
                        onPressed: _openGallery,
                        tooltip: AppStrings.t('Thư viện', 'Gallery'),
                        icon: Icon(
                          Icons.photo_library_outlined,
                          color: colors.ink2,
                        ),
                      ),
                      IconButton(
                        onPressed: _openSettings,
                        tooltip: AppStrings.t('Cài đặt', 'Settings'),
                        icon:
                            Icon(Icons.settings_outlined, color: colors.ink2),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(28, 12, 28, 32),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: colors.bgControl,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Icon(
                                Icons.camera_alt_outlined,
                                size: 34,
                                color: colors.skyDeep,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              AppStrings.t('Cấp quyền máy ảnh', 'Grant Camera Permission'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.ink,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _cameraErrorMessage ??
                                  AppStrings.t('Ứng dụng cần quyền máy ảnh để chụp ảnh và quay video.', 'The app needs camera permission to take photos and record video.'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.ink2,
                                fontSize: 14,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 22),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton(
                                onPressed: () async {
                                  if ((await Permission.camera.status)
                                      .isPermanentlyDenied) {
                                    await openAppSettings();
                                    return;
                                  }
                                  if (!mounted) return;
                                  _updateDeckState(() => _cameraErrorMessage = null);
                                  final status =
                                      await Permission.camera.request();
                                  if (status.isGranted) {
                                    await _initCameras();
                                  } else if (status.isPermanentlyDenied) {
                                    await openAppSettings();
                                  } else if (mounted) {
                                    _updateDeckState(() => _cameraErrorMessage =
                                        AppStrings.t('Quyền máy ảnh chưa được cấp.', 'Camera permission has not been granted.'));
                                  }
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: colors.skyDeep,
                                  foregroundColor: colors.onAccent,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  elevation: 0,
                                ),
                                child: Text(
                                  AppStrings.t('Cấp quyền máy ảnh', 'Grant Camera Permission'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: TextButton(
                                onPressed: openAppSettings,
                                style: TextButton.styleFrom(
                                  backgroundColor: colors.bgControl,
                                  foregroundColor: colors.ink2,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: Text(AppStrings.t('Mở Cài đặt thiết bị', 'Open Device Settings')),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
