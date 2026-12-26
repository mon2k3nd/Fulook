part of 'camera_screen.dart';

// =============================================================================
// Unified Landscape Rails
// =============================================================================

extension _CameraScreenLandscapeRails on _CameraScreenState {
  Widget _buildLandscapeLeftRail(
    FulookColors colors,
    SettingsModel settings,
    _CameraGeometry geo,
  ) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final slotSize = math.min(42.0, geo.leftRailW - 4.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (overlayT > 0.01)
          IgnorePointer(
            child: Opacity(
              opacity: overlayT,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withValues(alpha: 0.38),
                      Colors.black.withValues(alpha: 0.14),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(
            left: geo.safeLeft,
            top: geo.safeTop,
            bottom: geo.safeBottom,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: _buildTopActionSlots(
              colors,
              settings,
              0,
              overlayT: overlayT,
              slotSize: slotSize,
            ).map((w) => Flexible(child: w)).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildLandscapeBottomZoomBar(
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (overlayT > 0.01)
          IgnorePointer(
            child: Opacity(
              opacity: overlayT,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.42),
                      Colors.black.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(bottom: geo.safeBottom),
          child: _buildZoomDialRow(
            colors,
            0,
            height: geo.zoomRowH,
            overlayT: overlayT,
          ),
        ),
      ],
    );
  }

  Widget _buildLandscapeRightRail(
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    final compactModes = <(CameraMode, String)>[
      (CameraMode.photo, AppStrings.t('ẢNH', 'PHOTO')),
      (CameraMode.video, 'VIDEO'),
      (CameraMode.compare, AppStrings.t('T-SAU', 'B-A')),
      (CameraMode.scan, 'SCAN'),
    ];
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final thumbSide = (geo.shutterSize * 0.68).clamp(42.0, 48.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (overlayT > 0.01)
          IgnorePointer(
            child: Opacity(
              opacity: overlayT,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: [
                      Colors.black.withValues(alpha: 0.46),
                      Colors.black.withValues(alpha: 0.20),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(
            right: geo.safeRight,
            top: geo.safeTop,
            bottom: geo.safeBottom,
          ),
          child: LayoutBuilder(
            builder: (_, railC) => FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(1.0, railC.maxHeight),
                  minWidth: geo.rightRailW,
                  maxWidth: geo.rightRailW,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _isRecordingVideo
                          ? _buildPauseResumeVideoButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            )
                          : _buildThumbnailButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildShutterButton(
                            colors,
                            size: geo.shutterSize,
                            overlayT: overlayT,
                          ),
                          const SizedBox(height: 8),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: compactModes.map((e) {
                                final active = _cameraMode == e.$1;
                                return GestureDetector(
                                  onTap: _isRecordingVideo
                                      ? null
                                      : () => _switchCameraMode(e.$1),
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? Color.lerp(
                                              colors.skyTint,
                                              Colors.white
                                                  .withValues(alpha: 0.20),
                                              overlayT,
                                            )
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      e.$2,
                                      style: TextStyle(
                                        color: active
                                            ? Color.lerp(
                                                colors.skyText,
                                                colors.sky,
                                                overlayT,
                                              )
                                            : Color.lerp(
                                                colors.muted,
                                                Colors.white70,
                                                overlayT,
                                              ),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                      _isRecordingVideo
                          ? ((_hasFlash || !_isFrontCameraActive)
                              ? _buildVideoTorchRowButton(
                                  colors,
                                  0,
                                  size: thumbSide,
                                  overlayT: overlayT,
                                )
                              : SizedBox(
                                  width: thumbSide,
                                  height: thumbSide,
                                ))
                          : _buildFlipCameraButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// Responsive Camera Geometry Engine
// =============================================================================

@immutable
class _CameraGeometry {
  static const double wmMargin = 14.0;
  final bool isLandscape;
  final double screenW;
  final double screenH;
  final double safeTop;
  final double safeBottom;
  final double safeLeft;
  final double safeRight;
  final double topBarH;
  final double zoomRowH;
  final double modeRowH;
  final double shutterSize;
  final double shutterRowH;
  final double bottomPad;
  final double leftRailW;
  final double rightRailW;
  final double topChromeEnd;
  final double bottomDeckTotalH;
  final double bottomChromeStart;
  final double leftChromeEnd;
  final double rightRailTotalW;
  final double rightChromeStart;
  final Rect vfRect;
  final bool topOver;
  final bool bottomOver;
  final bool leftOver;
  final bool rightOver;
  final double topOverT;
  final double bottomOverT;
  final double leftOverT;
  final double rightOverT;
  final double vfInsetTop;
  final double vfInsetBottom;
  final double vfInsetLeft;
  final bool isFlexHalfOpened;
  final double vfInsetRight;

  bool get anyOver => topOver || bottomOver || leftOver || rightOver;
  double get anyOverT => math.max(
        math.max(topOverT, bottomOverT),
        math.max(leftOverT, rightOverT),
      );

  const _CameraGeometry({
    required this.isLandscape,
    required this.screenW,
    required this.screenH,
    required this.safeTop,
    required this.safeBottom,
    required this.safeLeft,
    required this.safeRight,
    required this.topBarH,
    required this.zoomRowH,
    required this.modeRowH,
    required this.shutterSize,
    required this.shutterRowH,
    required this.bottomPad,
    required this.leftRailW,
    required this.rightRailW,
    required this.topChromeEnd,
    required this.bottomDeckTotalH,
    required this.bottomChromeStart,
    required this.leftChromeEnd,
    required this.rightRailTotalW,
    required this.rightChromeStart,
    required this.vfRect,
    required this.topOver,
    required this.bottomOver,
    required this.leftOver,
    required this.rightOver,
    required this.topOverT,
    required this.bottomOverT,
    required this.leftOverT,
    required this.rightOverT,
    required this.vfInsetTop,
    required this.vfInsetBottom,
    required this.vfInsetLeft,
    required this.vfInsetRight,
    this.isFlexHalfOpened = false,
  });

  factory _CameraGeometry.lerp(
    _CameraGeometry a,
    _CameraGeometry b,
    double t,
  ) {
    final ct = t.clamp(0.0, 1.0);
    final topOverT = ui.lerpDouble(a.topOverT, b.topOverT, ct)!;
    final bottomOverT = ui.lerpDouble(a.bottomOverT, b.bottomOverT, ct)!;
    final leftOverT = ui.lerpDouble(a.leftOverT, b.leftOverT, ct)!;
    final rightOverT = ui.lerpDouble(a.rightOverT, b.rightOverT, ct)!;
    return _CameraGeometry(
      isLandscape: b.isLandscape,
      screenW: b.screenW,
      screenH: b.screenH,
      safeTop: b.safeTop,
      safeBottom: b.safeBottom,
      safeLeft: b.safeLeft,
      safeRight: b.safeRight,
      topBarH: b.topBarH,
      zoomRowH: b.zoomRowH,
      modeRowH: b.modeRowH,
      shutterSize: b.shutterSize,
      shutterRowH: b.shutterRowH,
      bottomPad: b.bottomPad,
      leftRailW: b.leftRailW,
      rightRailW: b.rightRailW,
      topChromeEnd: ui.lerpDouble(a.topChromeEnd, b.topChromeEnd, ct)!,
      bottomDeckTotalH:
          ui.lerpDouble(a.bottomDeckTotalH, b.bottomDeckTotalH, ct)!,
      bottomChromeStart:
          ui.lerpDouble(a.bottomChromeStart, b.bottomChromeStart, ct)!,
      leftChromeEnd: ui.lerpDouble(a.leftChromeEnd, b.leftChromeEnd, ct)!,
      rightRailTotalW:
          ui.lerpDouble(a.rightRailTotalW, b.rightRailTotalW, ct)!,
      rightChromeStart:
          ui.lerpDouble(a.rightChromeStart, b.rightChromeStart, ct)!,
      vfRect: Rect.lerp(a.vfRect, b.vfRect, ct)!,
      topOver: topOverT >= 0.5,
      bottomOver: bottomOverT >= 0.5,
      leftOver: leftOverT >= 0.5,
      rightOver: rightOverT >= 0.5,
      topOverT: topOverT,
      bottomOverT: bottomOverT,
      leftOverT: leftOverT,
      rightOverT: rightOverT,
      vfInsetTop: ui.lerpDouble(a.vfInsetTop, b.vfInsetTop, ct)!,
      vfInsetBottom: ui.lerpDouble(a.vfInsetBottom, b.vfInsetBottom, ct)!,
      vfInsetLeft: ui.lerpDouble(a.vfInsetLeft, b.vfInsetLeft, ct)!,
      vfInsetRight: ui.lerpDouble(a.vfInsetRight, b.vfInsetRight, ct)!,
      isFlexHalfOpened: b.isFlexHalfOpened,
    );
  }

  factory _CameraGeometry.compute({
    required BoxConstraints constraints,
    required EdgeInsets padding,
    required CameraAspectRatio aspectRatio,
    List<ui.DisplayFeature> displayFeatures = const [],
  }) {
    final screenW = math.max(1.0, constraints.maxWidth);
    final screenH = math.max(1.0, constraints.maxHeight);
    final isLandscape = screenW > screenH;
    final safeTop = padding.top;
    final safeBottom = padding.bottom;
    final safeLeft = padding.left;
    final safeRight = padding.right;

    if (!isLandscape) {
      final isCompactCover = screenH < 520.0;
      final t = ((screenH - 540.0) / (720.0 - 540.0)).clamp(0.0, 1.0);
      final topBarH = isCompactCover ? 38.0 : ui.lerpDouble(42.0, 46.0, t)!;
      final bool hasDedicatedZoomRow =
          aspectRatio != CameraAspectRatio.ratioFull &&
          aspectRatio != CameraAspectRatio.ratio16_9;
      final zoomRowH = hasDedicatedZoomRow
          ? (isCompactCover ? 32.0 : ui.lerpDouble(36.0, 42.0, t)!)
          : 0.0;
      final modeRowH = isCompactCover ? 26.0 : ui.lerpDouble(30.0, 34.0, t)!;
      final shutterSize =
          isCompactCover ? 52.0 : ui.lerpDouble(62.0, 72.0, t)!;
      final shutterRowH = shutterSize +
          (isCompactCover ? 6.0 : ui.lerpDouble(10.0, 14.0, t)!);
      final bottomPad = isCompactCover ? 4.0 : ui.lerpDouble(6.0, 8.0, t)!;
      final bottomContentH = zoomRowH + modeRowH + shutterRowH + bottomPad;

      final topChromeEnd = safeTop + topBarH;
      var bottomDeckTotalH = bottomContentH + safeBottom;
      final flexHinge = displayFeatures.where((df) {
        final isHingeType = df.type == ui.DisplayFeatureType.hinge ||
            df.type == ui.DisplayFeatureType.fold;
        return isHingeType &&
            df.state == ui.DisplayFeatureState.postureHalfOpened &&
            df.bounds.width > df.bounds.height &&
            df.bounds.top > topChromeEnd + 100.0 &&
            df.bounds.bottom < screenH - bottomContentH - safeBottom;
      }).firstOrNull;
      if (flexHinge != null) {
        bottomDeckTotalH =
            math.max(bottomDeckTotalH, screenH - flexHinge.bounds.bottom);
      }
      final bottomChromeStart = math.max(
        topChromeEnd + 1.0,
        flexHinge != null ? flexHinge.bounds.top : (screenH - bottomDeckTotalH),
      );
      final middleH = math.max(1.0, bottomChromeStart - topChromeEnd);

      final Rect vfRect;
      final portraitRatio = aspectRatio.portraitRatio;
      if (portraitRatio == null) {
        vfRect = Rect.fromLTWH(0.0, 0.0, screenW, screenH);
      } else if (aspectRatio == CameraAspectRatio.ratio16_9 &&
          flexHinge == null) {
        final rawH = screenW / portraitRatio;
        if (rawH <= screenH + 1.0) {
          final vfH = math.min(rawH, screenH);
          final vfTop = math.min(topChromeEnd, math.max(0.0, screenH - vfH));
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else {
          final vfH = screenH;
          final vfW = math.min(screenW, screenH * portraitRatio);
          final vfLeft = (screenW - vfW) / 2.0;
          vfRect = Rect.fromLTWH(vfLeft, 0.0, vfW, vfH);
        }
      } else {
        final rawH = screenW / portraitRatio;
        if (rawH <= middleH + 1.0) {
          final vfH = math.min(rawH, middleH);
          final vfTop = topChromeEnd + (middleH - vfH) / 2.0;
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else if (aspectRatio != CameraAspectRatio.ratio1_1 &&
            flexHinge == null &&
            rawH <= screenH + 1.0) {
          // Short, wider cover screens (e.g. Fold8 outer 416×657): keep the
          // live viewfinder 100% edge-to-edge full width with ZERO side borders,
          // letting translucent top/bottom chrome float cleanly over the edges.
          final vfH = math.min(rawH, screenH);
          final vfTop = math.min(topChromeEnd, math.max(0.0, screenH - vfH));
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else {
          final vfH = middleH;
          final vfW = math.min(screenW, middleH * portraitRatio);
          final vfLeft = (screenW - vfW) / 2.0;
          vfRect = Rect.fromLTWH(vfLeft, topChromeEnd, vfW, vfH);
        }
      }

      final topOver = vfRect.top < topChromeEnd - 0.5;
      final bottomOver = vfRect.bottom > bottomChromeStart + 0.5;
      final vfInsetTop =
          (vfRect.top < topChromeEnd ? (topChromeEnd - vfRect.top) : 0.0) +
              wmMargin;
      final vfInsetBottom = (vfRect.bottom > bottomChromeStart
              ? (vfRect.bottom - bottomChromeStart)
              : 0.0) +
          wmMargin;

      return _CameraGeometry(
        isLandscape: false,
        screenW: screenW,
        screenH: screenH,
        safeTop: safeTop,
        safeBottom: safeBottom,
        safeLeft: safeLeft,
        safeRight: safeRight,
        topBarH: topBarH,
        zoomRowH: zoomRowH,
        modeRowH: modeRowH,
        shutterSize: shutterSize,
        shutterRowH: shutterRowH,
        bottomPad: bottomPad,
        leftRailW: 0.0,
        rightRailW: 0.0,
        topChromeEnd: topChromeEnd,
        bottomDeckTotalH: bottomDeckTotalH,
        bottomChromeStart: bottomChromeStart,
        leftChromeEnd: 0.0,
        rightRailTotalW: 0.0,
        rightChromeStart: screenW,
        vfRect: vfRect,
        topOver: topOver,
        bottomOver: bottomOver,
        leftOver: false,
        rightOver: false,
        topOverT: topOver ? 1.0 : 0.0,
        bottomOverT: bottomOver ? 1.0 : 0.0,
        leftOverT: 0.0,
        rightOverT: 0.0,
        vfInsetTop: vfInsetTop,
        vfInsetBottom: vfInsetBottom,
        vfInsetLeft: wmMargin,
        vfInsetRight: wmMargin,
        isFlexHalfOpened: flexHinge != null,
      );
    }

    // Window-Landscape layout
    final isCompactH = screenH < 440.0;
    final leftRailW = isCompactH ? 46.0 : 54.0;
    final rightRailW = isCompactH ? 94.0 : 108.0;
    final zoomRowH = isCompactH ? 34.0 : 40.0;
    final shutterSize = isCompactH ? 62.0 : 72.0;

    final leftChromeEnd = safeLeft + leftRailW;
    final rightRailTotalW = safeRight + rightRailW;
    final rightChromeStart =
        math.max(leftChromeEnd + 1.0, screenW - rightRailTotalW);
    final topChromeEnd = safeTop;
    final bottomDeckTotalH = safeBottom + zoomRowH;
    final bottomChromeStart =
        math.max(topChromeEnd + 1.0, screenH - bottomDeckTotalH);
    final middleW = math.max(1.0, rightChromeStart - leftChromeEnd);
    final middleH = math.max(1.0, bottomChromeStart - topChromeEnd);

    final Rect vfRect;
    final portraitRatio = aspectRatio.portraitRatio;
    if (portraitRatio == null) {
      vfRect = Rect.fromLTWH(0.0, 0.0, screenW, screenH);
    } else {
      final landscapeRatio = 1.0 / portraitRatio;
      if (aspectRatio == CameraAspectRatio.ratio16_9) {
        final rawH = screenW / landscapeRatio;
        if (rawH <= screenH + 1.0) {
          final vfH = math.min(rawH, screenH);
          final vfTop = (screenH - vfH) / 2.0;
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else {
          final vfH = screenH;
          final vfW = math.min(screenW, screenH * landscapeRatio);
          final vfLeft = (screenW - vfW) / 2.0;
          vfRect = Rect.fromLTWH(vfLeft, 0.0, vfW, vfH);
        }
      } else {
        final rawW = middleH * landscapeRatio;
        if (rawW <= middleW + 1.0) {
          final vfW = math.min(rawW, middleW);
          final vfLeft = leftChromeEnd + (middleW - vfW) / 2.0;
          vfRect = Rect.fromLTWH(vfLeft, topChromeEnd, vfW, middleH);
        } else {
          final vfW = middleW;
          final vfH = math.min(middleH, middleW / landscapeRatio);
          final vfTop = topChromeEnd + (middleH - vfH) / 2.0;
          vfRect = Rect.fromLTWH(leftChromeEnd, vfTop, vfW, vfH);
        }
      }
    }

    final topOver = vfRect.top < topChromeEnd - 0.5;
    final bottomOver = vfRect.bottom > bottomChromeStart + 0.5;
    final leftOver = vfRect.left < leftChromeEnd - 0.5;
    final rightOver = vfRect.right > rightChromeStart + 0.5;
    final vfInsetTop =
        (vfRect.top < topChromeEnd ? (topChromeEnd - vfRect.top) : 0.0) +
            wmMargin;
    final vfInsetBottom = (vfRect.bottom > bottomChromeStart
            ? (vfRect.bottom - bottomChromeStart)
            : 0.0) +
        wmMargin;
    final vfInsetLeft =
        (vfRect.left < leftChromeEnd ? (leftChromeEnd - vfRect.left) : 0.0) +
            wmMargin;
    final vfInsetRight = (vfRect.right > rightChromeStart
            ? (vfRect.right - rightChromeStart)
            : 0.0) +
        wmMargin;

    return _CameraGeometry(
      isLandscape: true,
      screenW: screenW,
      screenH: screenH,
      safeTop: safeTop,
      safeBottom: safeBottom,
      safeLeft: safeLeft,
      safeRight: safeRight,
      topBarH: 0.0,
      zoomRowH: zoomRowH,
      modeRowH: 0.0,
      shutterSize: shutterSize,
      shutterRowH: shutterSize + 12.0,
      bottomPad: 0.0,
      leftRailW: leftRailW,
      rightRailW: rightRailW,
      topChromeEnd: topChromeEnd,
      bottomDeckTotalH: bottomDeckTotalH,
      bottomChromeStart: bottomChromeStart,
      leftChromeEnd: leftChromeEnd,
      rightRailTotalW: rightRailTotalW,
      rightChromeStart: rightChromeStart,
      vfRect: vfRect,
      topOver: topOver,
      bottomOver: bottomOver,
      leftOver: leftOver,
      rightOver: rightOver,
      topOverT: topOver ? 1.0 : 0.0,
      bottomOverT: bottomOver ? 1.0 : 0.0,
      leftOverT: leftOver ? 1.0 : 0.0,
      rightOverT: rightOver ? 1.0 : 0.0,
      vfInsetTop: vfInsetTop,
      vfInsetBottom: vfInsetBottom,
      vfInsetLeft: vfInsetLeft,
      vfInsetRight: vfInsetRight,
      isFlexHalfOpened: false,
    );
  }
}
