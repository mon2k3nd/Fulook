part of 'camera_screen.dart';

extension _CameraScreenFoldV2 on _CameraScreenState {
  static const String _prefFoldPanelSideKey = 'fold_v2_panel_side';

  Future<void> _loadFoldV2Preferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSide = prefs.getString(_prefFoldPanelSideKey);
      if (savedSide == FoldPanelSide.right.name) {
        _foldPanelSide = FoldPanelSide.right;
      } else if (savedSide == FoldPanelSide.left.name) {
        _foldPanelSide = FoldPanelSide.left;
      }
      for (final key in prefs.getKeys()) {
        if (key.startsWith('fold_v2_split_')) {
          final v = prefs.getDouble(key);
          if (v != null && v.isFinite && v >= 0.20 && v <= 0.60) {
            _foldSplitFractionsByClass[key] = v;
          }
        }
      }
      if (mounted) _updateDeckState(() {});
    } catch (_) {}
  }

  Future<void> _persistFoldV2PanelSide(FoldPanelSide side) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefFoldPanelSideKey, side.name);
    } catch (_) {}
  }

  Future<void> _persistFoldV2SplitFraction(String key, double value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(key, value);
    } catch (_) {}
  }

  void _onFoldV2ExternalStateChanged() {
    if (!mounted) return;
    final err = _externalCoordinator.lastErrorCode;
    if (err != null) {
      _externalCoordinator.clearError();
      final msg = switch (err) {
        'recording_blocks_transfer' => AppStrings.t(
            'Dừng quay video trước khi chuyển sang màn ngoài.',
            'Stop video recording before switching to outer screen.',
          ),
        'present_unavailable' => AppStrings.t(
            'Mở rộng máy để bật xem trước trên màn hình ngoài.',
            'Unfold the device to enable outer screen preview.',
          ),
        'transfer_unavailable' => AppStrings.t(
            'Mở rộng máy để dùng tự chụp camera sau trên màn ngoài.',
            'Unfold the device to use rear camera selfie on outer screen.',
          ),
        'present_unsupported' || 'transfer_unsupported' => AppStrings.t(
            'Thiết bị không hỗ trợ hiển thị màn hình ngoài.',
            'This device does not support outer screen display.',
          ),
        'present_denied_or_failed' || 'present_failed' => AppStrings.t(
            'Không thể bật xem trước màn ngoài lúc này.',
            'Unable to start outer screen preview right now.',
          ),
        'transfer_denied_or_failed' || 'transfer_failed' => AppStrings.t(
            'Không thể chuyển giao diện sang màn hình ngoài.',
            'Unable to transfer view to the outer screen.',
          ),
        'dual_preview_ended' => AppStrings.t(
            'Đã tắt xem trước màn hình ngoài.',
            'Outer screen preview turned off.',
          ),
        'rear_selfie_ended' => AppStrings.t(
            'Đã trở về màn hình chính.',
            'Returned to main screen.',
          ),
        _ => null,
      };
      if (msg != null) _showMicroToast(msg);
    }
    _updateDeckState(() {});
  }

  void _onFoldV2SessionStoreChanged() {
    if (!mounted) return;
    final notice = _sessionReviewStore.lastReferenceNotice;
    if (notice != null) {
      _sessionReviewStore.clearReferenceNotice();
      if (notice == 'reference_deleted') {
        _showMicroToast(
          AppStrings.t(
            'Ảnh tham chiếu không còn tồn tại — đã tắt lớp phủ.',
            'Reference photo no longer exists — overlay disabled.',
          ),
        );
      }
    }
    _updateDeckState(() {});
  }

  List<FoldFeatureData> _mergedFoldingFeatures(BuildContext context) {
    final override = _debugFoldFeaturesOverride;
    if (override != null) return override;
    final native = _externalCoordinator.nativeFoldingFeatures;
    if (native.isNotEmpty) return native;
    return FoldFeatureData.fromDisplayFeatures(
      MediaQuery.displayFeaturesOf(context),
    );
  }

  FoldLayoutDecision _computeFoldV2Decision(
    BuildContext context,
    Size windowSize,
    EdgeInsets safePadding, {
    double featureOffsetY = 0.0,
  }) {
    final sizeClass = FoldWindowSizeClass.fromWidth(windowSize.width);
    final orientSuffix = windowSize.width >= windowSize.height ? 'land' : 'port';
    final splitKey = 'fold_v2_split_${sizeClass.name}_$orientSuffix';
    final rawFeatures = _mergedFoldingFeatures(context);
    // FoldingFeature bounds are reported in full-window coordinates; shift
    // vertically when a top ad banner offsets the LayoutBuilder subtree so the
    // physical horizontal hinge split stays exact.
    final features = featureOffsetY > 0.5
        ? rawFeatures.map((f) {
            final top = (f.bounds.top - featureOffsetY)
                .clamp(0.0, windowSize.height)
                .toDouble();
            final bottom = (f.bounds.bottom - featureOffsetY)
                .clamp(top, windowSize.height)
                .toDouble();
            return FoldFeatureData(
              bounds: Rect.fromLTRB(f.bounds.left, top, f.bounds.right, bottom),
              orientation: f.orientation,
              state: f.state,
              isSeparating: f.isSeparating,
              occlusionType: f.occlusionType,
            );
          }).toList(growable: false)
        : rawFeatures;
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final isLandLeft = _debugLandscapeLeftHoldOverride ??
        (_nativeQuarterTurns == 3);

    final decision = FoldLayoutPolicy.compute(
      FoldLayoutInput(
        windowSize: windowSize,
        viewPadding: safePadding,
        textScaleFactor: textScale,
        textDirection: Directionality.of(context),
        foldingFeatures: features,
        preferredPanelSide: _foldPanelSide,
        savedPanelFraction: _foldSplitFractionsByClass[splitKey],
        panelCollapsed: _foldPanelCollapsed,
        wasWideSplitActive: _wasFoldWideSplitActive,
        isRearSelfieTransferred: _externalCoordinator.isRearSelfieActive,
        isLandscapeLeftHold: isLandLeft,
        isKnownFoldableHardware: features.isNotEmpty ||
            _externalCoordinator.capabilities.hasRearDisplayArea,
      ),
    );
    _wasFoldWideSplitActive = decision.isSideBySide;
    _lastFoldDecision = decision;
    return decision;
  }

  bool _effectiveFoldCaptureIsLandscape(FoldLayoutDecision? decision) {
    final override = _foldCaptureLandscapeOverride;
    if (override != null) return override;
    if (decision == null) {
      return _aspectTargetGeo?.isLandscape ?? false;
    }
    if (decision.isRearSelfieOuter) {
      return decision.windowSize.width > decision.windowSize.height;
    }
    if (decision.isTabletopMode) return true;
    return !decision.viewfinderUsesPortraitRatio;
  }

  String _foldOrientationAspectLabel(
    SettingsModel settings,
    bool isLandscape,
  ) {
    return switch (settings.aspectRatio) {
      CameraAspectRatio.ratio1_1 => '1:1',
      CameraAspectRatio.ratio4_3 => isLandscape ? '4:3' : '3:4',
      CameraAspectRatio.ratio16_9 => isLandscape ? '16:9' : '9:16',
      CameraAspectRatio.ratioFull => 'Full',
    };
  }

  double _computeFoldViewfinderRatio(
    SettingsModel settings,
    FoldLayoutDecision? decision,
    Size slotSize,
  ) {
    final isLand = _effectiveFoldCaptureIsLandscape(decision);
    return switch (settings.aspectRatio) {
      CameraAspectRatio.ratio1_1 => 1.0,
      CameraAspectRatio.ratio4_3 => isLand ? (4.0 / 3.0) : (3.0 / 4.0),
      CameraAspectRatio.ratio16_9 => isLand ? (16.0 / 9.0) : (9.0 / 16.0),
      CameraAspectRatio.ratioFull =>
        (slotSize.width / math.max(1.0, slotSize.height)).clamp(0.45, 2.2),
    };
  }

  double? _computeExactFoldOutputAspectRatio(
    SettingsModel settings,
    Size vfSize,
  ) {
    final decision = _lastFoldDecision;
    if (decision == null || !decision.usesFoldV2Shell) {
      return null;
    }
    final isLand = _effectiveFoldCaptureIsLandscape(decision);
    return switch (settings.aspectRatio) {
      CameraAspectRatio.ratio1_1 => 1.0,
      CameraAspectRatio.ratio4_3 => isLand ? (4.0 / 3.0) : (3.0 / 4.0),
      CameraAspectRatio.ratio16_9 => isLand ? (16.0 / 9.0) : (9.0 / 16.0),
      CameraAspectRatio.ratioFull =>
        (vfSize.width / math.max(1.0, vfSize.height)).clamp(0.35, 2.8),
    };
  }

  void _setFoldCaptureLandscape(bool isLandscape) {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    _updateDeckState(() => _foldCaptureLandscapeOverride = isLandscape);
    final settings = SettingsController.instance.settings;
    final label = _foldOrientationAspectLabel(settings, isLandscape);
    _showMicroToast(
      isLandscape
          ? AppStrings.t('Ảnh ngang ($label)', 'Landscape photo ($label)')
          : AppStrings.t('Ảnh dọc ($label)', 'Portrait photo ($label)'),
    );
    _syncDualPreviewLiveState();
  }

  void _toggleFoldCaptureOrientation(FoldLayoutDecision? decision) {
    final nextLand = !_effectiveFoldCaptureIsLandscape(decision);
    _setFoldCaptureLandscape(nextLand);
  }

  void _closeFoldOverlayBars() {
    if (!_isRatioBarOpen &&
        !_isFlashBarOpen &&
        !_isFilterBarOpen &&
        !_isFoldOuterModeBarOpen) {
      return;
    }
    _updateDeckState(() {
      _isRatioBarOpen = false;
      _isFlashBarOpen = false;
      _isFilterBarOpen = false;
      _isFoldOuterModeBarOpen = false;
    });
  }

  void _toggleFoldOuterModeBar() {
    if (_isRecordingVideo) return;
    final ext = _externalCoordinator;
    final hasDual = ext.canShowDualPreviewControl;
    final hasSelfie = ext.canShowRearSelfieControl;
    if (!hasDual && !hasSelfie) return;
    if (hasDual && !hasSelfie) {
      unawaited(_toggleFoldV2DualPreview());
      return;
    }
    if (!hasDual && hasSelfie) {
      unawaited(_toggleFoldV2RearSelfie());
      return;
    }
    HapticFeedback.selectionClick();
    _updateDeckState(() {
      _isFoldOuterModeBarOpen = !_isFoldOuterModeBarOpen;
      if (_isFoldOuterModeBarOpen) {
        _isRatioBarOpen = false;
        _isFlashBarOpen = false;
        _isFilterBarOpen = false;
      }
    });
  }

  double _currentCaptureAspectValue(SettingsModel settings) {
    final isLand = _effectiveFoldCaptureIsLandscape(_lastFoldDecision);
    return switch (settings.aspectRatio) {
      CameraAspectRatio.ratio1_1 => 1.0,
      CameraAspectRatio.ratio4_3 => isLand ? (4.0 / 3.0) : (3.0 / 4.0),
      CameraAspectRatio.ratio16_9 => isLand ? (16.0 / 9.0) : (9.0 / 16.0),
      CameraAspectRatio.ratioFull => isLand ? (4.0 / 3.0) : (3.0 / 4.0),
    };
  }

  String _dualPreviewHeaderLabel(SettingsModel settings) {
    if (settings.aspectRatio == CameraAspectRatio.ratio1_1) {
      return AppStrings.t('FULOOK • XEM TRƯỚC • 1:1', 'FULOOK • PREVIEW • 1:1');
    }
    final isLand = _effectiveFoldCaptureIsLandscape(_lastFoldDecision);
    return isLand
        ? AppStrings.t('FULOOK • XEM TRƯỚC • NGANG', 'FULOOK • PREVIEW • LANDSCAPE')
        : AppStrings.t('FULOOK • XEM TRƯỚC • DỌC', 'FULOOK • PREVIEW • PORTRAIT');
  }

  void _syncDualPreviewLiveState() {
    if (!_externalCoordinator.isDualPreviewActive) return;
    final settings = SettingsController.instance.settings;
    unawaited(
      _externalCoordinator.updateDualPreviewState(
        countdownSeconds: _countdownRemaining,
        aspectRatio: _currentCaptureAspectValue(settings),
        headerLabel: _dualPreviewHeaderLabel(settings),
        promptLabel: AppStrings.t('Nhìn vào ống kính', 'Look at the lens'),
      ),
    );
  }

  Future<void> _toggleFoldV2DualPreview() async {
    if (_isRecordingVideo && !_externalCoordinator.isDualPreviewActive) {
      _showMicroToast(
        AppStrings.t(
          'Dừng quay video trước khi bật xem trước màn ngoài.',
          'Stop video recording before enabling outer preview.',
        ),
      );
      return;
    }
    final settings = SettingsController.instance.settings;
    await _externalCoordinator.toggleDualPreview(
      aspectRatio: _currentCaptureAspectValue(settings),
      countdownSeconds: _countdownRemaining,
      mirrored: true,
      headerLabel: _dualPreviewHeaderLabel(settings),
      promptLabel: AppStrings.t('Nhìn vào ống kính', 'Look at the lens'),
    );
  }

  Future<void> _toggleFoldV2RearSelfie() async {
    if (_externalCoordinator.isRearSelfieActive) {
      await _exitFoldV2RearSelfie();
      return;
    }
    if (_isRecordingVideo) {
      _showMicroToast(
        AppStrings.t(
          'Dừng quay video trước khi chuyển sang màn ngoài.',
          'Stop video recording before switching to outer screen.',
        ),
      );
      return;
    }
    final savedState = SavedCameraStateBeforeTransfer(
      wasFrontCamera: _isFrontCameraActive,
      zoomRatio: _currentZoomLevel,
      flashModeName: _currentFlashMode.name,
      cameraModeName: _cameraMode.name,
    );
    // Ensure photo mode is active on outer Rear Selfie so the selfie shutter
    // always captures a photo instead of recording video or scanning.
    if (_cameraMode != CameraMode.photo) {
      await _switchCameraMode(CameraMode.photo);
      if (!mounted) return;
    }
    // Switch to rear camera BEFORE transferring to outer screen so the user
    // immediately sees the high-resolution rear camera feed.
    if (_isFrontCameraActive &&
        !_isDemoMode &&
        _mainBackCameraIndex != null &&
        _cameras.isNotEmpty) {
      _selectedCameraIndex = _mainBackCameraIndex!;
      await _setupCameraController(_cameras[_selectedCameraIndex]);
      if (!mounted) return;
    }
    await _externalCoordinator.startRearSelfie(
      isRecordingVideo: _isRecordingVideo,
      currentCameraState: savedState,
    );
  }

  Future<void> _exitFoldV2RearSelfie() async {
    if (_countdownRemaining > 0) _cancelCountdown();
    final saved = await _externalCoordinator.stopRearSelfie();
    if (!mounted || saved == null) return;
    if (saved.wasFrontCamera &&
        !_isFrontCameraActive &&
        !_isDemoMode &&
        _frontCameraIndex != null &&
        _cameras.isNotEmpty) {
      _selectedCameraIndex = _frontCameraIndex!;
      await _setupCameraController(_cameras[_selectedCameraIndex]);
      if (!mounted) return;
    }
    final prevMode = CameraMode.values
        .where((m) => m.name == saved.cameraModeName)
        .firstOrNull;
    if (prevMode != null && prevMode != _cameraMode) {
      await _switchCameraMode(prevMode);
      if (!mounted) return;
    }
    // Restore previous flash mode and zoom ratio cleanly.
    final prevFlash = FlashMode.values
        .where((m) => m.name == saved.flashModeName)
        .firstOrNull;
    if (prevFlash != null && prevFlash != _currentFlashMode) {
      unawaited(_selectFlashMode(prevFlash));
    }
    if (saved.zoomRatio.isFinite &&
        (saved.zoomRatio - _currentZoomLevel).abs() > 0.02) {
      _animateZoomTo(saved.zoomRatio, expandDial: false, emitTick: false);
    }
  }

  void _swapFoldV2PanelSide() {
    final next = _foldPanelSide.flipped;
    _updateDeckState(() => _foldPanelSide = next);
    unawaited(_persistFoldV2PanelSide(next));
  }

  void _setFoldV2PanelCollapsed(bool collapsed) {
    if (_foldPanelCollapsed == collapsed) return;
    _updateDeckState(() => _foldPanelCollapsed = collapsed);
  }

  void _cycleFoldV2Flash() {
    if (!_hasFlash && !_isFrontCameraActive) return;
    if (_isFrontCameraActive && !_hasFlash) {
      _updateDeckState(() => _selfieFillLight = !_selfieFillLight);
      return;
    }
    final next = switch (_currentFlashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.always,
      FlashMode.always => FlashMode.torch,
      FlashMode.torch => FlashMode.off,
    };
    _selectFlashMode(next);
  }

  void _cycleFoldV2Filter() {
    final all = CameraFilterPreset.values;
    final cur = SettingsController.instance.settings.colorFilter;
    final next = all[(all.indexOf(cur) + 1) % all.length];
    SettingsController.instance.updateSettings(colorFilter: next);
    _showMicroToast('${AppStrings.t('Bộ lọc', 'Filter')}: ${next.displayName}');
  }

  void _applyFoldV2Exposure(double value) {
    final clamped = value.clamp(_effectiveEvMin, _effectiveEvMax);
    _updateDeckState(() => _evValue = clamped);
    unawaited(_applyExposureOffset(clamped));
  }

  String _extractFoldLocationTitle(String? address) {
    final clean = (address ?? '').trim();
    if (clean.isEmpty) return '';
    final parts = clean
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return clean;
    return parts.first;
  }

  String _extractFoldLocationSubtitle(String? address, DateTime ts) {
    final clean = (address ?? '').trim();
    final datePart = AppStrings.isVietnamese
        ? '${ts.day} tháng ${ts.month}'
        : '${ts.month}/${ts.day}';
    if (clean.isEmpty) return datePart;
    final parts = clean
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      return '${parts.last} · $datePart';
    }
    return datePart;
  }

  Future<void> _openFoldV2FullScreenItem(SessionMediaItem item) async {
    await _externalCoordinator.enterPrivacyCurtain();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      FulookTransitions.verticalSheetRoute<void>(
        page: FoldFullScreenMediaViewer(
          item: item,
          store: _sessionReviewStore,
          onShare: () => unawaited(_shareFoldV2Item(item)),
          onOpenGallery: () => unawaited(_openGallery()),
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_sessionReviewStore.verifyPersistedFiles());
  }

  Future<void> _shareFoldV2Item(SessionMediaItem item) async {
    final path = item.filePath;
    if (path == null || path.isEmpty) return;
    await _externalCoordinator.enterPrivacyCurtain();
    if (!mounted) return;
    try {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(path)]),
      );
    } catch (_) {}
  }

  Future<void> _pickFoldV2ExternalReference() async {
    await _externalCoordinator.enterPrivacyCurtain();
    if (!mounted) return;
    final path = await _pushRoute<String>(const GalleryScreen(), reloadMedia: true);
    if (!mounted || path == null || path.trim().isEmpty) return;
    if (StorageService.isVideo(path)) return;
    if (await File(path).exists()) {
      _sessionReviewStore.attachUserPickedReference(
        filePath: path,
        enableGhost: false,
      );
      _showMicroToast(
        AppStrings.t('Đã ghim ảnh tham chiếu', 'Pinned reference photo'),
      );
    }
  }

  Future<void> _deleteFoldV2Item(SessionMediaItem item) async {
    final c = context.fulook;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          AppStrings.t('Xóa ảnh khỏi phiên?', 'Delete photo from session?'),
          style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          item.id == _sessionReviewStore.pinnedId
              ? AppStrings.t(
                  'Ảnh này đang được ghim làm mẫu. Xóa sẽ tắt luôn lớp phủ căn lại.',
                  'This photo is currently pinned. Deleting it will also disable the align overlay.',
                )
              : AppStrings.t(
                  'Ảnh sẽ được bỏ khỏi danh sách vừa chụp.',
                  'This photo will be removed from the recent strip.',
                ),
          style: TextStyle(color: c.ink2, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppStrings.t('Hủy', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              AppStrings.t('Xóa', 'Delete'),
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (item.isFailed && item.filePath != null && item.filePath!.isNotEmpty) {
      unawaited(StorageService.instance.dequeuePendingCapture(item.filePath!));
      unawaited(_deleteQuietly(File(item.filePath!)));
    }
    _sessionReviewStore.removeById(item.id);
  }

  FoldQuickPanelCallbacks _buildFoldV2QuickCallbacks(SettingsModel settings) {
    final nextTimer = switch (settings.timerSeconds) {
      0 => 3,
      3 => 5,
      5 => 10,
      _ => 0,
    };
    final nextGrid = switch (settings.gridType) {
      GridOverlayType.none => GridOverlayType.thirds,
      GridOverlayType.thirds => GridOverlayType.crosshair,
      GridOverlayType.crosshair => GridOverlayType.none,
    };
    return FoldQuickPanelCallbacks(
      onCycleTimer: () => _setTimerSeconds(nextTimer),
      onCycleGrid: () => _setGridType(nextGrid),
      onToggleGpsStamp: () {
        final next = !settings.showWatermark;
        SettingsController.instance.updateSettings(showWatermark: next);
        _showMicroToast(
          next
              ? AppStrings.t('Dấu GPS: Bật', 'GPS Stamp: On')
              : AppStrings.t('Dấu GPS: Tắt', 'GPS Stamp: Off'),
        );
      },
      onAdjustExposure: _applyFoldV2Exposure,
      onToggleLevel: () {
        final next = !settings.showLevel;
        SettingsController.instance.updateSettings(showLevel: next);
        _showMicroToast(
          next
              ? AppStrings.t('Cân bằng: Bật', 'Level: On')
              : AppStrings.t('Cân bằng: Tắt', 'Level: Off'),
        );
      },
      onCycleFlash: _cycleFoldV2Flash,
      onToggleDualPreview: () => unawaited(_toggleFoldV2DualPreview()),
      onToggleRearSelfie: () => unawaited(_toggleFoldV2RearSelfie()),
      onCycleFilter: _cycleFoldV2Filter,
      onOpenStampStudio: () => unawaited(_openStampStudio()),
      onSwapPanelSide: _swapFoldV2PanelSide,
      onCollapsePanel: () => _setFoldV2PanelCollapsed(true),
    );
  }

  // ===========================================================================
  // Fold V2 Top-Level Adaptive Shells
  // ===========================================================================

  Widget _buildFoldV2TopToolBar(
    FulookColors colors,
    SettingsModel settings,
    FoldLayoutDecision decision, {
    bool vertical = false,
  }) {
    final ext = _externalCoordinator;
    final canOuterAny =
        ext.canShowDualPreviewControl || ext.canShowRearSelfieControl;
    final quickTabActive = !decision.panelCollapsed &&
        _sessionReviewStore.activeTab == FoldSidePanelTab.quickSettings &&
        decision.isSideBySide;
    final sageBg =
        colors.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);
    final isLand = _effectiveFoldCaptureIsLandscape(decision);
    final ratioLabel = _foldOrientationAspectLabel(settings, isLand);
    final nextTimer = switch (settings.timerSeconds) {
      0 => 3,
      3 => 5,
      5 => 10,
      _ => 0,
    };

    Widget toolBtn({
      Key? key,
      required String tooltip,
      required bool active,
      required Widget child,
      required VoidCallback? onTap,
    }) {
      return Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          toggled: active,
          label: tooltip,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onTap();
                  },
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: active ? sageBg : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(child: child),
            ),
          ),
        ),
      );
    }

    final slots = <Widget>[
      toolBtn(
        key: const ValueKey('fold_v2_top_quick_btn'),
        tooltip: AppStrings.t('Chỉnh nhanh', 'Quick settings'),
        active: quickTabActive || _isQuickToolsOpen,
        onTap: _isRecordingVideo
            ? null
            : () {
                if (decision.isSideBySide) {
                  if (decision.panelCollapsed) {
                    _setFoldV2PanelCollapsed(false);
                    _sessionReviewStore.setActiveTab(FoldSidePanelTab.quickSettings);
                  } else if (_sessionReviewStore.activeTab ==
                      FoldSidePanelTab.quickSettings) {
                    _sessionReviewStore.setActiveTab(FoldSidePanelTab.recent);
                  } else {
                    _sessionReviewStore.setActiveTab(FoldSidePanelTab.quickSettings);
                  }
                } else {
                  _toggleQuickTools();
                }
              },
        child: Icon(
          Icons.tune_rounded,
          size: 21,
          color: (quickTabActive || _isQuickToolsOpen) ? sageInk : colors.ink,
        ),
      ),
      toolBtn(
        key: const ValueKey('fold_v2_top_flash_btn'),
        tooltip: AppStrings.t('Đèn Flash', 'Flash'),
        active: _currentFlashMode != FlashMode.off,
        onTap: (_hasFlash || _isFrontCameraActive) ? _toggleFlash : null,
        child: SizedBox(
          width: 22,
          height: 20,
          child: CustomPaint(
            painter: FlashIconPainter(
              mode: _currentFlashMode,
              color: _currentFlashMode != FlashMode.off ? sageInk : colors.ink,
              badgeColor: sageInk,
            ),
          ),
        ),
      ),
      toolBtn(
        key: const ValueKey('fold_v2_top_timer_btn'),
        tooltip: AppStrings.t('Hẹn giờ', 'Timer'),
        active: settings.timerSeconds > 0,
        onTap: _isRecordingVideo ? null : () => _setTimerSeconds(nextTimer),
        child: settings.timerSeconds > 0
            ? Text(
                '${settings.timerSeconds}s',
                style: TextStyle(
                  color: sageInk,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              )
            : Icon(Icons.timer_outlined, size: 21, color: colors.ink),
      ),
      toolBtn(
        key: const ValueKey('fold_v2_top_ratio_btn'),
        tooltip: AppStrings.t('Tỷ lệ khung hình', 'Aspect ratio'),
        active: _isRatioBarOpen ||
            settings.aspectRatio != CameraAspectRatio.ratio4_3,
        onTap: _isRecordingVideo ? null : _toggleRatioBar,
        child: Text(
          ratioLabel,
          style: TextStyle(
            color: (_isRatioBarOpen ||
                    settings.aspectRatio != CameraAspectRatio.ratio4_3)
                ? sageInk
                : colors.ink,
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      if (canOuterAny)
        toolBtn(
          key: const ValueKey('fold_v2_top_dual_btn'),
          tooltip: AppStrings.t(
            'Chế độ màn hình ngoài (2 kiểu)',
            'Outer screen modes',
          ),
          active: ext.isDualPreviewActive || _isFoldOuterModeBarOpen,
          onTap: _toggleFoldOuterModeBar,
          child: Icon(
            Icons.devices_fold_outlined,
            size: 21,
            color: (ext.isDualPreviewActive || _isFoldOuterModeBarOpen)
                ? sageInk
                : colors.ink,
          ),
        ),
      toolBtn(
        key: const ValueKey('fold_v2_top_settings_btn'),
        tooltip: AppStrings.t('Cài đặt', 'Settings'),
        active: false,
        onTap: _isRecordingVideo ? null : () => unawaited(_openSettings()),
        child: Icon(Icons.settings_outlined, size: 21, color: colors.ink),
      ),
    ];

    if (vertical) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: slots,
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: slots,
    );
  }

  Widget _buildFoldV2OrientationBadge(
    FulookColors colors,
    SettingsModel settings,
    FoldLayoutDecision decision,
  ) {
    final isSquare = settings.aspectRatio == CameraAspectRatio.ratio1_1;
    final isLand = _effectiveFoldCaptureIsLandscape(decision);
    final aspectText = _foldOrientationAspectLabel(settings, isLand);
    final sageBg =
        colors.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);
    final String label = isSquare
        ? AppStrings.t('Ảnh vuông · 1:1', 'Square · 1:1')
        : (isLand
            ? AppStrings.t('Ảnh ngang · $aspectText', 'Landscape · $aspectText')
            : AppStrings.t('Ảnh dọc · $aspectText', 'Portrait · $aspectText'));
    final IconData icon = isSquare
        ? Icons.crop_square_rounded
        : (isLand ? Icons.crop_landscape_rounded : Icons.crop_portrait_rounded);

    return Tooltip(
      message: isSquare
          ? AppStrings.t('Đang chụp khung vuông 1:1', 'Square 1:1 frame')
          : AppStrings.t(
              'Chạm để đổi hướng Ảnh ngang / Ảnh dọc',
              'Tap to toggle Landscape / Portrait capture',
            ),
      child: Semantics(
        button: !isSquare,
        label: label,
        child: GestureDetector(
          key: const ValueKey('fold_v2_orient_toggle_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: (isSquare || _isRecordingVideo)
              ? null
              : () => _toggleFoldCaptureOrientation(decision),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: sageBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: sageInk.withValues(alpha: 0.25),
                width: 0.9,
              ),
            ),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: sageInk),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: sageInk,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (!isSquare) ...[
                    const SizedBox(width: 5),
                    Icon(
                      Icons.screen_rotation_alt_rounded,
                      size: 13.5,
                      color: sageInk,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFoldV2OuterModePopover(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final ext = _externalCoordinator;
    final sageBg =
        colors.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);

    Widget modeTile({
      required Key key,
      required IconData icon,
      required String title,
      required String subtitle,
      required bool active,
      required VoidCallback onTap,
    }) {
      return GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: active ? sageBg : colors.bgControl,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? sageInk.withValues(alpha: 0.45) : colors.hairline,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: active ? sageInk : colors.bgCard,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: active ? Colors.white : colors.ink,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? sageInk : colors.ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.ink2,
                        fontSize: 11,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              if (active)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: sageInk,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    AppStrings.t('Đang bật', 'On'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Column(
      key: const ValueKey('fold_v2_outer_mode_popover'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppStrings.t(
            'Chọn kiểu chụp màn hình ngoài',
            'Choose outer screen camera mode',
          ),
          style: TextStyle(
            color: colors.ink2,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (ext.canShowDualPreviewControl)
          modeTile(
            key: const ValueKey('fold_v2_outer_mode_dual_btn'),
            icon: Icons.devices_fold_outlined,
            title: AppStrings.t(
              'Chụp màn trong · Màn ngoài xem trước',
              'Shoot inside · Outer preview',
            ),
            subtitle: AppStrings.t(
              'Bạn căn & chụp ở màn trong, người mẫu xem khung ở màn ngoài',
              'Frame & shoot on inner screen while subject previews outside',
            ),
            active: ext.isDualPreviewActive,
            onTap: () {
              _closeFoldOverlayBars();
              unawaited(_toggleFoldV2DualPreview());
            },
          ),
        if (ext.canShowDualPreviewControl && ext.canShowRearSelfieControl)
          const SizedBox(height: 8),
        if (ext.canShowRearSelfieControl)
          modeTile(
            key: const ValueKey('fold_v2_outer_mode_selfie_btn'),
            icon: Icons.cameraswitch_outlined,
            title: AppStrings.t(
              'Chụp trực tiếp bằng màn ngoài',
              'Shoot directly on outer screen',
            ),
            subtitle: AppStrings.t(
              'Chuyển nút chụp sang màn ngoài để tự chụp bằng camera chính',
              'Move shutter to cover display for high-res rear camera selfie',
            ),
            active: ext.isRearSelfieActive,
            onTap: () {
              _closeFoldOverlayBars();
              unawaited(_toggleFoldV2RearSelfie());
            },
          ),
      ],
    );
  }

  /// Floating elevated popover rendered inside a Stack so opening Ratio, Flash,
  /// Filter, or Outer-Screen 2-Mode selector NEVER shifts or shrinks the live
  /// camera preview by even a single pixel.
  Widget? _buildFoldV2FloatingPickerCard(
    FulookColors colors,
    SettingsModel settings,
    FoldLayoutDecision decision,
  ) {
    if (_isRecordingVideo) return null;
    final bool hasAny = _isRatioBarOpen ||
        _isFlashBarOpen ||
        _isFilterBarOpen ||
        _isFoldOuterModeBarOpen;
    if (!hasAny) return null;

    final sageBg =
        colors.isDark ? const Color(0x2E10B981) : const Color(0xFFDCECE2);
    final sageInk =
        colors.isDark ? const Color(0xFF6EE7B7) : const Color(0xFF14533C);
    final isLand = _effectiveFoldCaptureIsLandscape(decision);

    Widget content;
    if (_isFoldOuterModeBarOpen) {
      content = _buildFoldV2OuterModePopover(colors, settings);
    } else if (_isRatioBarOpen) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildRatioPickerBar(settings, colors: colors, overVf: false),
          if (settings.aspectRatio != CameraAspectRatio.ratio1_1) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _setFoldCaptureLandscape(true),
                    child: Container(
                      height: 34,
                      decoration: BoxDecoration(
                        color: isLand ? sageBg : colors.bgControl,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isLand
                              ? sageInk.withValues(alpha: 0.45)
                              : colors.hairline,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.crop_landscape_rounded,
                            size: 16,
                            color: isLand ? sageInk : colors.ink2,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            AppStrings.t('Ảnh ngang', 'Landscape'),
                            style: TextStyle(
                              color: isLand ? sageInk : colors.ink,
                              fontSize: 12,
                              fontWeight:
                                  isLand ? FontWeight.w700 : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _setFoldCaptureLandscape(false),
                    child: Container(
                      height: 34,
                      decoration: BoxDecoration(
                        color: !isLand ? sageBg : colors.bgControl,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: !isLand
                              ? sageInk.withValues(alpha: 0.45)
                              : colors.hairline,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.crop_portrait_rounded,
                            size: 16,
                            color: !isLand ? sageInk : colors.ink2,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            AppStrings.t('Ảnh dọc', 'Portrait'),
                            style: TextStyle(
                              color: !isLand ? sageInk : colors.ink,
                              fontSize: 12,
                              fontWeight:
                                  !isLand ? FontWeight.w700 : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      );
    } else if (_isFlashBarOpen) {
      content = CameraFlashPickerBar(
        colors: colors,
        overVf: false,
        isFrontCameraActive: _isFrontCameraActive,
        hasFlash: _hasFlash,
        selfieFillLight: _selfieFillLight,
        isVideoMode: _cameraMode == CameraMode.video,
        isVideoTorchOn: _isVideoTorchOn,
        currentFlashMode: _currentFlashMode,
        onSelectSelfieFillLight: (val) {
          _updateDeckState(() {
            _selfieFillLight = val;
            _isFlashBarOpen = false;
          });
        },
        onSelectFlashMode: _selectFlashMode,
      );
    } else {
      content = _buildFilterPickerBar(
        settings,
        colors: colors,
        labelsOverVf: false,
        swatchesOverVf: false,
      );
    }

    return Material(
      key: const ValueKey('fold_v2_floating_picker_card'),
      color: colors.bgCard,
      elevation: colors.isDark ? 8 : 6,
      shadowColor: Colors.black.withValues(alpha: colors.isDark ? 0.45 : 0.16),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.hairline),
        ),
        child: content,
      ),
    );
  }

  Widget _buildFoldV2VerticalZoomColumn(FulookColors colors) {
    return ValueListenableBuilder<double>(
      valueListenable: _zoomNotifier,
      builder: (_, currentZoom, _) {
        final stops = _buildAvailableZoomStopsList();
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: stops.map((z) {
            final active = (currentZoom - z).abs() < (z < 1.0 ? 0.14 : 0.25);
            final label = z < 1.0
                ? z.toStringAsFixed(1)
                : (active ? '${z.round()}×' : '${z.round()}');
            return Padding(
              key: ValueKey('fold_v2_vzoom_$z'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _onZoomStopTapped(z),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 36,
                  height: 36,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: active ? colors.ink : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          color: active ? colors.bgChrome : colors.ink2,
                          fontSize: 12,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  List<double> _buildAvailableZoomStopsList() {
    final minZ = _dialMinZoom;
    final maxZ = _dialMaxZoom;
    final stops = <double>[];
    if (minZ < 0.85) stops.add(minZ);
    stops.add(1.0);
    for (final candidate in const [2.0, 3.0, 5.0]) {
      if (maxZ >= candidate - 0.1) stops.add(candidate);
    }
    return stops;
  }

  void _onZoomStopTapped(double target) {
    HapticFeedback.selectionClick();
    _animateZoomTo(target, expandDial: false);
  }

  /// Renders the Side-by-Side Unfolded Flat (`02`/`03`/`08`/`09`/`11`/`13`),
  /// Tablet Wide Landscape/Portrait, and Book Mode (`04`) shells.
  ///
  /// Default ergonomics (`FoldPanelSide.right`):
  /// - **LEFT half (`cameraRect`)**: Dedicated, full-height, rock-solid camera
  ///   viewfinder stage + crystal-clear `Ảnh ngang / Ảnh dọc` badge + zoom bar.
  ///   Opening Ratio / Flash / Filter / Outer Mode NEVER shifts or shrinks the
  ///   camera preview by even a single pixel.
  /// - **RIGHT half (`panelRect`)**: Ergonomic tablet/fold control workspace
  ///   combining Top Tool Bar (with floating overlay popovers), `Vừa chụp |
  ///   Chỉnh nhanh` panel, Mode switcher, and Right-thumb Shutter Deck.
  ///
  /// Left-handed users can tap `Đổi cạnh` anytime to swap Left ↔ Right cleanly.
  Widget _buildFoldV2SideBySideShell({
    required FulookColors colors,
    required SettingsModel settings,
    required FoldLayoutDecision decision,
  }) {
    final camRect = decision.cameraRect;
    final isCaptureLand = _effectiveFoldCaptureIsLandscape(decision);
    final isWidePanel = decision.panelRect.width >= 330.0;
    final double shutterSize = isWidePanel ? 64.0 : 58.0;
    final double thumbSide = isWidePanel ? 42.0 : 38.0;

    // Build an accurate local _CameraGeometry for the viewfinder stage so
    // watermark, compass, focus reticle, and level sit cleanly inside vfRect.
    final paneGeo = _CameraGeometry(
      isLandscape: isCaptureLand,
      screenW: camRect.width,
      screenH: camRect.height,
      safeTop: 0.0,
      safeBottom: 0.0,
      safeLeft: 0.0,
      safeRight: 0.0,
      topBarH: 38.0,
      zoomRowH: 36.0,
      modeRowH: 28.0,
      shutterSize: shutterSize,
      shutterRowH: 70.0,
      bottomPad: 4.0,
      leftRailW: 0.0,
      rightRailW: 0.0,
      topChromeEnd: 38.0,
      bottomDeckTotalH: 104.0,
      bottomChromeStart: math.max(80.0, camRect.height - 104.0),
      leftChromeEnd: 0.0,
      rightRailTotalW: 0.0,
      rightChromeStart: camRect.width,
      vfRect: Rect.fromLTWH(
        0,
        38.0,
        camRect.width,
        math.max(120.0, camRect.height - 84.0),
      ),
      topOver: false,
      bottomOver: false,
      leftOver: false,
      rightOver: false,
      topOverT: 0.0,
      bottomOverT: 0.0,
      leftOverT: 0.0,
      rightOverT: 0.0,
      vfInsetTop: _CameraGeometry.wmMargin,
      vfInsetBottom: _CameraGeometry.wmMargin,
      vfInsetLeft: _CameraGeometry.wmMargin,
      vfInsetRight: _CameraGeometry.wmMargin,
      isFlexHalfOpened: false,
    );

    final showCollapseExpandBtn = !decision.isBookMode;
    final floatingPicker =
        _buildFoldV2FloatingPickerCard(colors, settings, decision);

    Widget buildShutterControlsRow() {
      return SizedBox(
        height: 68.0,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _isRecordingVideo
                ? _buildPauseResumeVideoButton(colors, 0.0, size: thumbSide)
                : _buildThumbnailButton(colors, 0.0, size: thumbSide),
            if (_countdownRemaining > 0)
              GestureDetector(
                key: const ValueKey('fold_v2_cancel_countdown_btn'),
                onTap: _cancelCountdown,
                child: Container(
                  width: shutterSize,
                  height: shutterSize,
                  decoration: BoxDecoration(
                    color: colors.danger,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(
                      AppStrings.t('Hủy', 'Stop'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              )
            else
              _buildShutterButton(colors, size: shutterSize),
            _isRecordingVideo
                ? ((_hasFlash || !_isFrontCameraActive)
                    ? _buildVideoTorchRowButton(colors, 0.0, size: thumbSide)
                    : SizedBox(width: thumbSide, height: thumbSide))
                : _buildFlipCameraButton(colors, 0.0, size: thumbSide),
          ],
        ),
      );
    }

    Widget buildCollapseButton() {
      return Semantics(
        button: true,
        label: decision.panelCollapsed
            ? AppStrings.t('Mở bảng điều khiển', 'Expand control panel')
            : AppStrings.t('Thu gọn bảng bên', 'Collapse side panel'),
        child: GestureDetector(
          key: const ValueKey('fold_v2_toggle_collapse_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            _setFoldV2PanelCollapsed(!decision.panelCollapsed);
          },
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: colors.bgControl,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.hairline),
            ),
            child: Center(
              child: Icon(
                decision.panelCollapsed
                    ? Icons.view_sidebar_rounded
                    : Icons.fullscreen_rounded,
                size: 18,
                color: colors.ink2,
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      key: _stageStackKey,
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: ColoredBox(color: colors.bgChrome)),

        // Dedicated, full-height Camera Preview region (LEFT half by default)
        Positioned.fromRect(
          rect: camRect,
          child: decision.panelCollapsed
              // Collapsed full-screen camera mode: spacious viewfinder on left +
              // slim vertical right-hand shooting rail so preview never shifts.
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
                            child: Column(
                              children: [
                                SizedBox(
                                  height: 38,
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: _buildFoldV2OrientationBadge(
                                          colors,
                                          settings,
                                          decision,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 2,
                                        child: _buildFoldV2TopToolBar(
                                          colors,
                                          settings,
                                          decision,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (_, slotC) {
                                      final vfRatio =
                                          _computeFoldViewfinderRatio(
                                        settings,
                                        decision,
                                        slotC.biggest,
                                      );
                                      return Center(
                                        child: AspectRatio(
                                          aspectRatio: vfRatio.clamp(0.45, 2.2),
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            child: _buildViewfinderStage(
                                              colors: colors,
                                              settings: settings,
                                              geo: paneGeo,
                                              quarterTurns: 0,
                                              iconTurns: 0.0,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(height: 6),
                                RepaintBoundary(
                                  child: _buildZoomDialRow(
                                    colors,
                                    0.0,
                                    height: 34.0,
                                    overlayT: 0.0,
                                    geo: paneGeo,
                                  ),
                                ),
                                _buildModeSwitcherRow(colors, height: 28.0),
                              ],
                            ),
                          ),
                        ),
                        Container(
                          width: 92,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 8,
                          ),
                          decoration: BoxDecoration(
                            color: colors.bgChrome,
                            border: Border(
                              left: BorderSide(color: colors.hairline),
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              if (showCollapseExpandBtn) buildCollapseButton(),
                              _isRecordingVideo
                                  ? ((_hasFlash || !_isFrontCameraActive)
                                      ? _buildVideoTorchRowButton(
                                          colors,
                                          0.0,
                                          size: 42,
                                        )
                                      : const SizedBox(width: 42, height: 42))
                                  : _buildFlipCameraButton(
                                      colors,
                                      0.0,
                                      size: 42,
                                    ),
                              if (_countdownRemaining > 0)
                                GestureDetector(
                                  key: const ValueKey(
                                    'fold_v2_cancel_countdown_btn',
                                  ),
                                  onTap: _cancelCountdown,
                                  child: Container(
                                    width: 66,
                                    height: 66,
                                    decoration: BoxDecoration(
                                      color: colors.danger,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: Text(
                                        AppStrings.t('Hủy', 'Stop'),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                _buildShutterButton(colors, size: 66),
                              _isRecordingVideo
                                  ? _buildPauseResumeVideoButton(
                                      colors,
                                      0.0,
                                      size: 42,
                                    )
                                  : _buildThumbnailButton(
                                      colors,
                                      0.0,
                                      size: 42,
                                    ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (floatingPicker != null) ...[
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _closeFoldOverlayBars,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned(
                        top: 50,
                        right: 102,
                        width: math.min(340.0, camRect.width - 120.0),
                        child: floatingPicker,
                      ),
                    ],
                  ],
                )
              // Expanded side-by-side mode: PURE fixed-size Camera Preview stage!
              // Zero pickers or shutter rows ever push or shrink this viewfinder.
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 36,
                        child: Row(
                          children: [
                            Flexible(
                              child: _buildFoldV2OrientationBadge(
                                colors,
                                settings,
                                decision,
                              ),
                            ),
                            const Spacer(),
                            if (showCollapseExpandBtn) buildCollapseButton(),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (_, slotC) {
                            final vfRatio = _computeFoldViewfinderRatio(
                              settings,
                              decision,
                              slotC.biggest,
                            );
                            return Center(
                              child: AspectRatio(
                                aspectRatio: vfRatio.clamp(0.45, 2.2),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: _buildViewfinderStage(
                                    colors: colors,
                                    settings: settings,
                                    geo: paneGeo,
                                    quarterTurns: 0,
                                    iconTurns: 0.0,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 6),
                      RepaintBoundary(
                        child: _buildZoomDialRow(
                          colors,
                          0.0,
                          height: 36.0,
                          overlayT: 0.0,
                          geo: paneGeo,
                        ),
                      ),
                    ],
                  ),
                ),
        ),

        // Book mode physical hinge subtle gutter (strictly empty, zero overlap)
        if (decision.isBookMode && decision.hingeAvoidRect != null)
          Positioned.fromRect(
            rect: decision.hingeAvoidRect!,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 1.0,
                  color: colors.hairline,
                ),
              ),
            ),
          ),

        // Control + Review/Quick Workspace (RIGHT half by default, swappable via Đổi cạnh)
        if (!decision.panelCollapsed && !decision.panelRect.isEmpty)
          Positioned.fromRect(
            rect: decision.panelRect,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Column(
                  children: [
                    // Fixed top tool bar (Ratio, Flash, Timer, 2-Mode Outer Screen, Settings)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 6, 8, 2),
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: SizedBox(
                          height: 42,
                          child: _buildFoldV2TopToolBar(
                            colors,
                            settings,
                            decision,
                          ),
                        ),
                      ),
                    ),
                    // Session Review (`Vừa chụp`) & Quick Settings (`Chỉnh nhanh`)
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: _recordingSecondsNotifier,
                        builder: (_, recSecs, _) => FoldSidePanel(
                          decision: decision,
                          store: _sessionReviewStore,
                          externalCoordinator: _externalCoordinator,
                          settings: settings,
                          flashMode: _currentFlashMode,
                          hasFlash: _hasFlash,
                          isFrontCamera: _isFrontCameraActive,
                          currentEv: _evValue,
                          minEv: _effectiveEvMin,
                          maxEv: _effectiveEvMax,
                          isRecordingVideo: _isRecordingVideo,
                          recordingSeconds: recSecs,
                          isVideoAudioMuted: _isVideoAudioMuted,
                          pendingScanPagesCount: _pendingScanPages.length,
                          callbacks: _buildFoldV2QuickCallbacks(settings),
                          onOpenFullScreenItem: (item) =>
                              unawaited(_openFoldV2FullScreenItem(item)),
                          onOpenGallery: () => unawaited(_openGallery()),
                          onShareItem: (item) =>
                              unawaited(_shareFoldV2Item(item)),
                          onDeleteItem: (item) =>
                              unawaited(_deleteFoldV2Item(item)),
                          onPickExternalReference: () =>
                              unawaited(_pickFoldV2ExternalReference()),
                          onOpenPendingScanReview: () =>
                              unawaited(_openPendingScanBatchReview()),
                          videoThumbCache: _videoThumbCache,
                        ),
                      ),
                    ),
                    // Right-thumb Shooting Deck (Shutter + Mode Switcher / Compare Picker)
                    Container(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                      decoration: BoxDecoration(
                        color: colors.bgChrome,
                        border: Border(
                          top: BorderSide(color: colors.hairline),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isComparePickingActive)
                            SizedBox(
                              height: 68.0,
                              width: double.infinity,
                              child: Center(
                                child: _buildComparePhotoPickerStrip(
                                  colors,
                                  paneGeo,
                                ),
                              ),
                            )
                          else
                            buildShutterControlsRow(),
                          const SizedBox(height: 2),
                          MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.15,
                            child: SizedBox(
                              height: 28.0,
                              width: double.infinity,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SizedBox(
                                  width: math.max(
                                    296.0,
                                    decision.panelRect.width - 16.0,
                                  ),
                                  child: _buildModeSwitcherRow(
                                    colors,
                                    height: 28.0,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                // Floating overlay pickers inside the Right Control Panel:
                // ZERO movement or resize of the Camera Preview on the left!
                if (floatingPicker != null) ...[
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _closeFoldOverlayBars,
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Positioned(
                    top: 50,
                    left: 8,
                    right: 8,
                    child: floatingPicker,
                  ),
                ],
              ],
            ),
          ),

        // Resizable split divider (48dp hit target, disabled in Book Mode)
        if (decision.canDragDivider && !decision.dividerHitRect.isEmpty)
          Positioned.fromRect(
            rect: decision.dividerHitRect,
            child: FoldSplitDivider(
              decision: decision,
              onFractionChanged: (next) {
                _updateDeckState(() {
                  _foldSplitFractionsByClass[decision.splitPreferenceKey] = next;
                });
              },
              onFractionCommitted: (finalFrac) {
                unawaited(
                  _persistFoldV2SplitFraction(
                    decision.splitPreferenceKey,
                    finalFrac,
                  ),
                );
              },
              onCollapse: () => _setFoldV2PanelCollapsed(true),
              onSwapSide: _swapFoldV2PanelSide,
            ),
          ),

        if (_flyingThumbs.isNotEmpty) _buildFlyingThumbnailsOverlay(),
      ],
    );
  }

  /// Renders Tabletop / Desk Mode (`05`) split cleanly across the horizontal hinge.
  Widget _buildFoldV2TabletopShell({
    required FulookColors colors,
    required SettingsModel settings,
    required FoldLayoutDecision decision,
  }) {
    final topRect = decision.topHalfRect;
    final bottomRect = decision.bottomHalfRect;
    final nextTimer = switch (settings.timerSeconds) {
      0 => 3,
      3 => 5,
      5 => 10,
      _ => 0,
    };
    final nextGrid = switch (settings.gridType) {
      GridOverlayType.none => GridOverlayType.thirds,
      GridOverlayType.thirds => GridOverlayType.crosshair,
      GridOverlayType.crosshair => GridOverlayType.none,
    };
    final topVfGeo = _CameraGeometry(
      isLandscape: true,
      screenW: math.max(120.0, topRect.width - 116.0),
      screenH: topRect.height,
      safeTop: 0,
      safeBottom: 0,
      safeLeft: 0,
      safeRight: 0,
      topBarH: 0,
      zoomRowH: 0,
      modeRowH: 0,
      shutterSize: 64,
      shutterRowH: 72,
      bottomPad: 0,
      leftRailW: 0,
      rightRailW: 0,
      topChromeEnd: 0,
      bottomDeckTotalH: 0,
      bottomChromeStart: topRect.height,
      leftChromeEnd: 0,
      rightRailTotalW: 0,
      rightChromeStart: math.max(120.0, topRect.width - 116.0),
      vfRect: Rect.fromLTWH(0, 0, math.max(120.0, topRect.width - 116.0), topRect.height),
      topOver: false,
      bottomOver: false,
      leftOver: false,
      rightOver: false,
      topOverT: 0,
      bottomOverT: 0,
      leftOverT: 0,
      rightOverT: 0,
      vfInsetTop: _CameraGeometry.wmMargin,
      vfInsetBottom: _CameraGeometry.wmMargin,
      vfInsetLeft: _CameraGeometry.wmMargin,
      vfInsetRight: _CameraGeometry.wmMargin,
      isFlexHalfOpened: true,
    );

    final double tabletopRatio = _computeFoldViewfinderRatio(
      settings,
      decision,
      Size(
        math.max(120.0, topRect.width - 116.0),
        math.max(1.0, topRect.height - 12.0),
      ),
    );
    final floatingPicker =
        _buildFoldV2FloatingPickerCard(colors, settings, decision);

    return Stack(
      key: _stageStackKey,
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: ColoredBox(color: colors.bgChrome)),

        // Top half: Left tool rail + centered rounded viewfinder + right zoom rail
        Positioned.fromRect(
          rect: topRect,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  child: _buildFoldV2TopToolBar(
                    colors,
                    settings,
                    decision,
                    vertical: true,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: tabletopRatio.clamp(0.55, 2.2),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: _buildViewfinderStage(
                          colors: colors,
                          settings: settings,
                          geo: topVfGeo,
                          quarterTurns: 0,
                          iconTurns: 0.0,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 48,
                  child: _buildFoldV2VerticalZoomColumn(colors),
                ),
              ],
            ),
          ),
        ),

        // Horizontal hinge band (empty subtle line, zero overlap)
        if (decision.hingeAvoidRect != null)
          Positioned.fromRect(
            rect: decision.hingeAvoidRect!,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  height: 1.0,
                  color: colors.hairline,
                ),
              ),
            ),
          ),

        // Bottom half: recent preview (35-42%) + controls/shutter/modes (58-65%)
        Positioned.fromRect(
          rect: bottomRect,
          child: FoldTabletopBottomDeck(
            decision: decision,
            store: _sessionReviewStore,
            externalCoordinator: _externalCoordinator,
            settings: settings,
            countdownRemaining: _countdownRemaining,
            onCancelCountdown: _cancelCountdown,
            onCycleTimer: () => _setTimerSeconds(nextTimer),
            onCycleGrid: () => _setGridType(nextGrid),
            onToggleGpsStamp: () => SettingsController.instance
                .updateSettings(showWatermark: !settings.showWatermark),
            onToggleDualPreview: () => unawaited(_toggleFoldV2DualPreview()),
            onCycleFilter: _cycleFoldV2Filter,
            onOpenFullScreenItem: (item) =>
                unawaited(_openFoldV2FullScreenItem(item)),
            thumbButton: _buildThumbnailButton(colors, 0.0, size: 44),
            shutterButton: _buildShutterButton(colors, size: 66),
            flipButton: _buildFlipCameraButton(colors, 0.0, size: 44),
            modeSwitcher: _buildModeSwitcherRow(colors, height: 30),
            videoThumbCache: _videoThumbCache,
          ),
        ),
        if (floatingPicker != null) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _closeFoldOverlayBars,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            top: bottomRect.top + 8,
            left: bottomRect.left + 16,
            right: bottomRect.left + 16,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: floatingPicker,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Renders Rear Camera Selfie (`07`) when `OPERATION_TRANSFER_ACTIVITY_TO_AREA`
  /// is active on the outer screen.
  Widget _buildFoldV2RearSelfieShell({
    required FulookColors colors,
    required SettingsModel settings,
    required EdgeInsets safePadding,
    required _CameraGeometry baseGeo,
    required FoldLayoutDecision decision,
  }) {
    final nextTimer = switch (settings.timerSeconds) {
      0 => 3,
      3 => 5,
      5 => 10,
      _ => 0,
    };
    final isLand = _effectiveFoldCaptureIsLandscape(decision);
    final aspectLabel = _foldOrientationAspectLabel(settings, isLand);
    final vfAspect = _computeFoldViewfinderRatio(
      settings,
      decision,
      baseGeo.vfRect.size,
    );
    return FoldRearSelfieShell(
      safePadding: safePadding,
      flashMode: _currentFlashMode,
      hasFlash: _hasFlash,
      timerSeconds: settings.timerSeconds,
      countdownRemaining: _countdownRemaining,
      mirroredPreview: _externalCoordinator.rearSelfieMirrored,
      showWatermarkNotice: settings.showWatermark,
      viewfinderAspectRatio: vfAspect,
      isCaptureLandscape: isLand,
      aspectLabel: aspectLabel,
      onToggleCaptureOrientation: settings.aspectRatio == CameraAspectRatio.ratio1_1
          ? null
          : () => _toggleFoldCaptureOrientation(decision),
      viewfinderWidget: _buildLiveCameraFeed(
        colors,
        baseGeo.vfRect.size,
        isLand,
      ),
      zoomRowWidget: _buildZoomDialRow(
        colors,
        0.0,
        height: 36.0,
        overlayT: 0.0,
        geo: baseGeo,
      ),
      shutterButton: _buildShutterButton(colors, size: 70.0),
      onClose: () => unawaited(_exitFoldV2RearSelfie()),
      onCycleFlash: _cycleFoldV2Flash,
      onCycleTimer: () => _setTimerSeconds(nextTimer),
      onCancelCountdown: _cancelCountdown,
      onToggleMirror: _externalCoordinator.toggleRearSelfieMirror,
      onTapFocus: (pt, sz) => unawaited(
        _setFocusPoint(pt, sz, isLand, lockAeAf: false),
      ),
      onLongPressFocus: (pt, sz) => unawaited(
        _setFocusPoint(pt, sz, isLand, lockAeAf: true),
      ),
      onScaleStart: _handleViewfinderScaleStart,
      onScaleUpdate: _handleViewfinderScaleUpdate,
      onScaleEnd: _handleViewfinderScaleEnd,
    );
  }

  /// Renders Closed Cover Landscape Left (`12`, 180° flipped hold) with
  /// shutter rail on the left and tools + vertical zoom on the right, using an
  /// accurately mirrored `vfRect` so zero pixels overlap either rail.
  Widget _buildCoverLandscapeLeftShell({
    required FulookColors colors,
    required SettingsModel settings,
    required _CameraGeometry geo,
  }) {
    final leftW = geo.rightRailTotalW;
    final rightW = geo.leftChromeEnd;
    final middleW = math.max(1.0, geo.screenW - leftW - rightW);
    final middleH = math.max(1.0, geo.bottomChromeStart - geo.topChromeEnd);
    final portraitRatio = settings.aspectRatio.portraitRatio;
    final Rect mirroredVfRect;
    if (portraitRatio == null) {
      mirroredVfRect = Rect.fromLTWH(0, 0, geo.screenW, geo.screenH);
    } else {
      final landscapeRatio = 1.0 / portraitRatio;
      final rawW = middleH * landscapeRatio;
      if (rawW <= middleW + 1.0) {
        final vfW = math.min(rawW, middleW);
        final vfLeft = leftW + (middleW - vfW) / 2.0;
        mirroredVfRect = Rect.fromLTWH(vfLeft, geo.topChromeEnd, vfW, middleH);
      } else {
        final vfW = middleW;
        final vfH = math.min(middleH, middleW / landscapeRatio);
        final vfTop = geo.topChromeEnd + (middleH - vfH) / 2.0;
        mirroredVfRect = Rect.fromLTWH(leftW, vfTop, vfW, vfH);
      }
    }
    final mirroredGeo = _CameraGeometry(
      isLandscape: true,
      screenW: geo.screenW,
      screenH: geo.screenH,
      safeTop: geo.safeTop,
      safeBottom: geo.safeBottom,
      safeLeft: geo.safeLeft,
      safeRight: geo.safeRight,
      topBarH: geo.topBarH,
      zoomRowH: geo.zoomRowH,
      modeRowH: geo.modeRowH,
      shutterSize: geo.shutterSize,
      shutterRowH: geo.shutterRowH,
      bottomPad: geo.bottomPad,
      leftRailW: geo.rightRailW,
      rightRailW: geo.leftRailW,
      topChromeEnd: geo.topChromeEnd,
      bottomDeckTotalH: geo.bottomDeckTotalH,
      bottomChromeStart: geo.bottomChromeStart,
      leftChromeEnd: leftW,
      rightRailTotalW: rightW,
      rightChromeStart: math.max(leftW + 1.0, geo.screenW - rightW),
      vfRect: mirroredVfRect,
      topOver: mirroredVfRect.top < geo.topChromeEnd - 0.5,
      bottomOver: mirroredVfRect.bottom > geo.bottomChromeStart + 0.5,
      leftOver: mirroredVfRect.left < leftW - 0.5,
      rightOver: mirroredVfRect.right > (geo.screenW - rightW) + 0.5,
      topOverT: mirroredVfRect.top < geo.topChromeEnd - 0.5 ? 1.0 : 0.0,
      bottomOverT: mirroredVfRect.bottom > geo.bottomChromeStart + 0.5 ? 1.0 : 0.0,
      leftOverT: mirroredVfRect.left < leftW - 0.5 ? 1.0 : 0.0,
      rightOverT: mirroredVfRect.right > (geo.screenW - rightW) + 0.5 ? 1.0 : 0.0,
      vfInsetTop: geo.vfInsetTop,
      vfInsetBottom: geo.vfInsetBottom,
      vfInsetLeft: _CameraGeometry.wmMargin,
      vfInsetRight: _CameraGeometry.wmMargin,
      isFlexHalfOpened: false,
    );

    return Stack(
      key: _stageStackKey,
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: Color.lerp(
              colors.bgChrome,
              const Color(0xFF0A0E14),
              mirroredGeo.anyOverT,
            )!,
          ),
        ),
        Positioned.fromRect(
          rect: mirroredGeo.vfRect,
          child: _buildViewfinderStage(
            colors: colors,
            settings: settings,
            geo: mirroredGeo,
            quarterTurns: 0,
            iconTurns: 0.0,
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: 0,
          width: leftW,
          child: _buildLandscapeRightRail(colors, geo),
        ),
        Positioned(
          left: leftW,
          right: rightW,
          bottom: 0,
          height: geo.bottomDeckTotalH,
          child: RepaintBoundary(
            child: _buildLandscapeBottomZoomBar(colors, geo),
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: rightW,
          child: _buildLandscapeLeftRail(colors, settings, geo),
        ),
        if (_flyingThumbs.isNotEmpty) _buildFlyingThumbnailsOverlay(),
      ],
    );
  }
}
