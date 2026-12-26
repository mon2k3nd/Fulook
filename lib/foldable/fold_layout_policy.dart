import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Orientation of a physical fold or hinge reported by Jetpack WindowManager
/// or Flutter's [ui.DisplayFeature].
enum FoldFeatureOrientation {
  horizontal,
  vertical,
}

/// Posture state of a physical fold or hinge.
enum FoldFeatureState {
  flat,
  halfOpened,
}

/// Whether the hinge physically occludes pixels.
enum FoldFeatureOcclusion {
  none,
  full,
}

/// Normalized, platform-agnostic representation of a Jetpack `FoldingFeature`
/// or Flutter [ui.DisplayFeature] in logical dp coordinates relative to the
/// current window.
@immutable
class FoldFeatureData {
  const FoldFeatureData({
    required this.bounds,
    required this.orientation,
    required this.state,
    required this.isSeparating,
    required this.occlusionType,
  });

  final Rect bounds;
  final FoldFeatureOrientation orientation;
  final FoldFeatureState state;
  final bool isSeparating;
  final FoldFeatureOcclusion occlusionType;

  bool get isVertical => orientation == FoldFeatureOrientation.vertical;
  bool get isHorizontal => orientation == FoldFeatureOrientation.horizontal;
  bool get isHalfOpened => state == FoldFeatureState.halfOpened;
  bool get isOccluding => occlusionType == FoldFeatureOcclusion.full;

  /// True when the hinge MUST be treated as a real structural split boundary
  /// (half-opened, separating, or physically occluding).
  bool get requiresStructuralSplit =>
      isSeparating || isHalfOpened || isOccluding;

  /// Builds a list of [FoldFeatureData] from Flutter's [ui.DisplayFeature]s.
  static List<FoldFeatureData> fromDisplayFeatures(
    List<ui.DisplayFeature> features,
  ) {
    final result = <FoldFeatureData>[];
    for (final df in features) {
      if (df.type != ui.DisplayFeatureType.fold &&
          df.type != ui.DisplayFeatureType.hinge) {
        continue;
      }
      final bounds = df.bounds;
      if (bounds.isEmpty && bounds.width == 0 && bounds.height == 0) {
        // Zero-width/zero-height fold lines are valid if they lie inside the
        // window (either vertical line with height > 0 or horizontal line with width > 0).
        continue;
      }
      final orientation = bounds.height >= bounds.width
          ? FoldFeatureOrientation.vertical
          : FoldFeatureOrientation.horizontal;
      final state = df.state == ui.DisplayFeatureState.postureHalfOpened
          ? FoldFeatureState.halfOpened
          : FoldFeatureState.flat;
      final occlusion = df.type == ui.DisplayFeatureType.hinge
          ? FoldFeatureOcclusion.full
          : FoldFeatureOcclusion.none;
      final separating = state == FoldFeatureState.halfOpened ||
          occlusion == FoldFeatureOcclusion.full;
      result.add(
        FoldFeatureData(
          bounds: bounds,
          orientation: orientation,
          state: state,
          isSeparating: separating,
          occlusionType: occlusion,
        ),
      );
    }
    return result;
  }

  /// Parses native Android Jetpack WindowManager payload into [FoldFeatureData].
  static List<FoldFeatureData> fromNativeList(
    List<dynamic>? rawList, {
    required double devicePixelRatio,
  }) {
    if (rawList == null || rawList.isEmpty) return const [];
    final dpr = devicePixelRatio > 0 ? devicePixelRatio : 1.0;
    final out = <FoldFeatureData>[];
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final left = ((entry['left'] as num?)?.toDouble() ?? 0.0) / dpr;
      final top = ((entry['top'] as num?)?.toDouble() ?? 0.0) / dpr;
      final right = ((entry['right'] as num?)?.toDouble() ?? 0.0) / dpr;
      final bottom = ((entry['bottom'] as num?)?.toDouble() ?? 0.0) / dpr;
      final orientRaw = entry['orientation']?.toString().toLowerCase() ?? '';
      final orientation = orientRaw == 'horizontal'
          ? FoldFeatureOrientation.horizontal
          : FoldFeatureOrientation.vertical;
      final stateRaw = entry['state']?.toString().toLowerCase() ?? '';
      final state = stateRaw == 'half_opened'
          ? FoldFeatureState.halfOpened
          : FoldFeatureState.flat;
      final occRaw = entry['occlusionType']?.toString().toLowerCase() ?? '';
      final occlusion = occRaw == 'full'
          ? FoldFeatureOcclusion.full
          : FoldFeatureOcclusion.none;
      final isSeparating = entry['isSeparating'] == true ||
          state == FoldFeatureState.halfOpened ||
          occlusion == FoldFeatureOcclusion.full;
      out.add(
        FoldFeatureData(
          bounds: Rect.fromLTRB(left, top, right, bottom),
          orientation: orientation,
          state: state,
          isSeparating: isSeparating,
          occlusionType: occlusion,
        ),
      );
    }
    return out;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FoldFeatureData &&
            other.bounds == bounds &&
            other.orientation == orientation &&
            other.state == state &&
            other.isSeparating == isSeparating &&
            other.occlusionType == occlusionType;
  }

  @override
  int get hashCode =>
      Object.hash(bounds, orientation, state, isSeparating, occlusionType);
}

/// Which side the functional side panel occupies in side-by-side layouts.
enum FoldPanelSide {
  left,
  right;

  FoldPanelSide get flipped =>
      this == FoldPanelSide.left ? FoldPanelSide.right : FoldPanelSide.left;
}

/// Active tab inside the Fold V2 side panel.
enum FoldSidePanelTab {
  recent,
  quickSettings,
}

/// High-level adaptive layout mode resolved purely from real window metrics,
/// safe insets, folding features, and active WindowArea sessions.
enum FoldLayoutKind {
  /// Regular phone or closed cover portrait: preserves exact Fulook phone UI.
  phonePortrait,

  /// Narrow / cover landscape with shutter on right (normal landscape-right).
  coverLandscapeRight,

  /// Narrow / cover landscape with shutter on left (180° flipped landscape-left).
  coverLandscapeLeft,

  /// Wide unfolded flat landscape: resizable side panel + camera pane.
  unfoldedFlatLandscape,

  /// Wide unfolded flat portrait (e.g. Fold8 Ultra inner / 600×800):
  /// resizable side panel + portrait camera pane.
  unfoldedFlatPortrait,

  /// Book Mode: vertical separating/half-opened hinge splits panel & camera
  /// strictly at real hinge bounds with no divider drag across hinge.
  bookMode,

  /// Tabletop / Desk Mode: horizontal separating/half-opened hinge puts
  /// viewfinder + tools/zoom on top half and recent photo + controls on bottom.
  tabletopMode,

  /// Rear Camera Selfie (`OPERATION_TRANSFER_ACTIVITY_TO_AREA` active):
  /// simplified outer-screen interactive rear-camera experience.
  rearSelfieOuter,
}

/// Window size bucket used to persist user split-ratio preferences per window
/// class without leaking a narrow-window ratio onto a wide inner display.
enum FoldWindowSizeClass {
  compact,
  medium,
  expanded;

  static FoldWindowSizeClass fromWidth(double width) {
    if (width >= 840.0) return FoldWindowSizeClass.expanded;
    if (width >= 600.0) return FoldWindowSizeClass.medium;
    return FoldWindowSizeClass.compact;
  }
}

/// Pure input snapshot for [FoldLayoutPolicy.compute].
@immutable
class FoldLayoutInput {
  const FoldLayoutInput({
    required this.windowSize,
    this.viewPadding = EdgeInsets.zero,
    this.textScaleFactor = 1.0,
    this.textDirection = TextDirection.ltr,
    this.foldingFeatures = const [],
    this.preferredPanelSide = FoldPanelSide.right,
    this.savedPanelFraction,
    this.panelCollapsed = false,
    this.wasWideSplitActive = false,
    this.isRearSelfieTransferred = false,
    this.isLandscapeLeftHold = false,
    this.isKnownFoldableHardware = false,
  });

  final Size windowSize;
  final EdgeInsets viewPadding;
  final double textScaleFactor;
  final TextDirection textDirection;
  final List<FoldFeatureData> foldingFeatures;
  final FoldPanelSide preferredPanelSide;
  final double? savedPanelFraction;
  final bool panelCollapsed;
  final bool wasWideSplitActive;
  final bool isRearSelfieTransferred;
  final bool isLandscapeLeftHold;
  final bool isKnownFoldableHardware;
}

/// Immutable, geometry-checked output of [FoldLayoutPolicy.compute].
@immutable
class FoldLayoutDecision {
  const FoldLayoutDecision({
    required this.kind,
    required this.windowSize,
    required this.safeRect,
    required this.windowSizeClass,
    required this.panelSide,
    required this.panelCollapsed,
    required this.canDragDivider,
    required this.panelRect,
    required this.dividerRect,
    required this.dividerHitRect,
    required this.cameraRect,
    required this.topHalfRect,
    required this.bottomHalfRect,
    required this.bottomLeftRect,
    required this.bottomRightRect,
    required this.hingeAvoidRect,
    required this.effectivePanelFraction,
    required this.minPanelFraction,
    required this.maxPanelFraction,
    required this.quickPanelColumns,
    required this.useCompactStrip,
    required this.maxVisibleThumbs,
    required this.viewfinderUsesPortraitRatio,
    required this.hingeClearance,
  });

  final FoldLayoutKind kind;
  final Size windowSize;
  final Rect safeRect;
  final FoldWindowSizeClass windowSizeClass;
  final FoldPanelSide panelSide;
  final bool panelCollapsed;
  final bool canDragDivider;

  /// Non-empty for side-by-side layouts when [!panelCollapsed].
  final Rect panelRect;

  /// Visible hairline / handle rect between panel and camera.
  final Rect dividerRect;

  /// Full >=48dp touch hit target centered on [dividerRect] when [canDragDivider].
  final Rect dividerHitRect;

  /// Primary camera container rect (or full safe canvas when panel collapsed).
  final Rect cameraRect;

  /// Tabletop top half (viewfinder + tool/zoom strips).
  final Rect topHalfRect;

  /// Tabletop bottom half (split into [bottomLeftRect] and [bottomRightRect]).
  final Rect bottomHalfRect;

  /// Tabletop bottom-left recent preview area (35–42% of bottom half).
  final Rect bottomLeftRect;

  /// Tabletop bottom-right quick toggles + shutter + modes area (58–65%).
  final Rect bottomRightRect;

  /// Real hinge avoidance zone (with clearance) when a separating fold exists.
  final Rect? hingeAvoidRect;

  final double effectivePanelFraction;
  final double minPanelFraction;
  final double maxPanelFraction;

  /// Quick Settings grid columns (`2` normally, `1` when narrow or large font).
  final int quickPanelColumns;

  /// True in tabletop mode when bottom half is short and needs a compact strip.
  final bool useCompactStrip;

  /// Number of recent thumbnails cleanly shown in the horizontal strip (3..5).
  final int maxVisibleThumbs;

  /// Whether the camera viewfinder should use vertical orientation (e.g. 3:4)
  /// instead of horizontal (4:3) for the user's chosen aspect ratio.
  final bool viewfinderUsesPortraitRatio;

  final double hingeClearance;

  /// True when the regular phone portrait camera UI MUST remain untouched.
  bool get isRegularPhonePortrait => kind == FoldLayoutKind.phonePortrait;

  /// True when Fold V2 side-by-side split UI is active.
  bool get isSideBySide =>
      kind == FoldLayoutKind.unfoldedFlatLandscape ||
      kind == FoldLayoutKind.unfoldedFlatPortrait ||
      kind == FoldLayoutKind.bookMode;

  bool get isBookMode => kind == FoldLayoutKind.bookMode;
  bool get isTabletopMode => kind == FoldLayoutKind.tabletopMode;
  bool get isRearSelfieOuter => kind == FoldLayoutKind.rearSelfieOuter;
  bool get isCoverLandscape =>
      kind == FoldLayoutKind.coverLandscapeRight ||
      kind == FoldLayoutKind.coverLandscapeLeft;

  /// True whenever Fold V2 custom shell renders instead of regular phone shell.
  bool get usesFoldV2Shell =>
      isSideBySide || isTabletopMode || isRearSelfieOuter;

  /// Storage key suffix for persisting split fraction per window class.
  String get splitPreferenceKey =>
      'fold_v2_split_${windowSizeClass.name}_${windowSize.width >= windowSize.height ? 'land' : 'port'}';
}

/// Pure, OEM-independent adaptive layout engine for Fulook Fold V2.
///
/// Strictly driven by real window size, safe insets, text scale, and
/// Jetpack `FoldingFeature` bounds — never by device model names or hardcoded
/// 2/3 or 50/50 assumptions.
class FoldLayoutPolicy {
  FoldLayoutPolicy._();

  /// Minimum width to ENTER side-by-side split mode (logical dp).
  static const double enterWideSplitMinWidth = 600.0;

  /// Hysteresis band (16dp): once in wide split, stay in split until width
  /// drops below 584dp so windows hovering around 599/600/601dp do not jitter.
  static const double exitWideSplitMinWidth = 584.0;

  /// Minimum window height for side-by-side split to avoid cramped panels
  /// in landscape cover screens (e.g. 840×360 or 652×412).
  static const double sideBySideMinHeight = 460.0;

  /// Minimum side panel width when expanded in flat unfolded mode.
  static const double minPanelWidth = 232.0;

  /// Minimum camera pane width in flat unfolded mode so viewfinder + shutter
  /// never crowd or overlap.
  static const double minCameraWidth = 320.0;

  /// Structural gap between side panel and camera pane in flat mode.
  static const double flatDividerGap = 12.0;

  /// Accessible touch target width for the resizable split divider.
  static const double dividerTouchTargetWidth = 48.0;

  /// Safety clearance on each side of a physical hinge (12–16dp spec).
  static const double defaultHingeClearance = 14.0;

  /// TalkBack & quick-menu preset fractions.
  static const double presetOneThird = 1.0 / 3.0;
  static const double presetTwoFifths = 0.40;

  static FoldLayoutDecision compute(FoldLayoutInput input) {
    final w = math.max(1.0, input.windowSize.width);
    final h = math.max(1.0, input.windowSize.height);
    final safeLeft = input.viewPadding.left.clamp(0.0, w * 0.25);
    final safeRight = input.viewPadding.right.clamp(0.0, w * 0.25);
    final safeTop = input.viewPadding.top.clamp(0.0, h * 0.25);
    final safeBottom = input.viewPadding.bottom.clamp(0.0, h * 0.25);
    final safeRect = Rect.fromLTRB(
      safeLeft,
      safeTop,
      math.max(safeLeft + 1.0, w - safeRight),
      math.max(safeTop + 1.0, h - safeBottom),
    );
    final sizeClass = FoldWindowSizeClass.fromWidth(w);
    final side = input.preferredPanelSide;

    // 1. Rear Camera Selfie (`OPERATION_TRANSFER_ACTIVITY_TO_AREA`) always
    // owns the entire outer display with a clean, simplified single-pane UI.
    if (input.isRearSelfieTransferred) {
      return FoldLayoutDecision(
        kind: FoldLayoutKind.rearSelfieOuter,
        windowSize: Size(w, h),
        safeRect: safeRect,
        windowSizeClass: sizeClass,
        panelSide: side,
        panelCollapsed: true,
        canDragDivider: false,
        panelRect: Rect.zero,
        dividerRect: Rect.zero,
        dividerHitRect: Rect.zero,
        cameraRect: safeRect,
        topHalfRect: Rect.zero,
        bottomHalfRect: Rect.zero,
        bottomLeftRect: Rect.zero,
        bottomRightRect: Rect.zero,
        hingeAvoidRect: null,
        effectivePanelFraction: 0.0,
        minPanelFraction: 0.0,
        maxPanelFraction: 0.0,
        quickPanelColumns: 1,
        useCompactStrip: true,
        maxVisibleThumbs: 0,
        viewfinderUsesPortraitRatio: h >= w,
        hingeClearance: defaultHingeClearance,
      );
    }

    // Find the first valid separating/half-opened/occluding fold feature that
    // actually splits the visible window (ignoring degenerate out-of-bounds folds).
    final structuralFold = _selectStructuralFold(input.foldingFeatures, w, h);

    // 2. Tabletop / Flex Mode: horizontal separating/half-opened/occluding hinge.
    if (structuralFold != null && structuralFold.isHorizontal) {
      final hingeTop = structuralFold.bounds.top.clamp(0.0, h);
      final hingeBottom = structuralFold.bounds.bottom.clamp(hingeTop, h);
      final clearance = defaultHingeClearance;
      final topEnd = math.max(safeTop + 100.0, hingeTop - clearance);
      final bottomStart = math.min(h - safeBottom - 100.0, hingeBottom + clearance);
      final hasUsableTabletop =
          (topEnd - safeTop) >= 140.0 && (h - safeBottom - bottomStart) >= 160.0;

      if (hasUsableTabletop) {
        final topRect = Rect.fromLTRB(safeLeft, safeTop, safeRect.right, topEnd);
        final bottomRect =
            Rect.fromLTRB(safeLeft, bottomStart, safeRect.right, safeRect.bottom);
        final hingeAvoid = Rect.fromLTRB(
          0.0,
          math.max(0.0, hingeTop - clearance),
          w,
          math.min(h, hingeBottom + clearance),
        );

        // Bottom half split: 35%–42% recent photo + strip on left (or right if
        // user swapped panel side), 58%–65% quick toggles + shutter + modes.
        final bottomW = bottomRect.width;
        final recentFrac = (bottomW >= 640.0 ? 0.38 : 0.40).clamp(0.35, 0.42);
        final recentW = math.min(
          bottomW * 0.42,
          math.max(bottomW * recentFrac, math.min(184.0, bottomW * 0.42)),
        );
        const bottomGap = 10.0;
        final Rect bLeft;
        final Rect bRight;
        if (side == FoldPanelSide.left) {
          bLeft = Rect.fromLTWH(
            bottomRect.left,
            bottomRect.top,
            math.max(1.0, recentW),
            bottomRect.height,
          );
          bRight = Rect.fromLTRB(
            math.min(bottomRect.right - 1.0, bLeft.right + bottomGap),
            bottomRect.top,
            bottomRect.right,
            bottomRect.bottom,
          );
        } else {
          // Right-side recent pane (left-handed preference preserved)
          final controlsW = math.max(1.0, bottomW - recentW - bottomGap);
          bRight = Rect.fromLTWH(
            bottomRect.left,
            bottomRect.top,
            controlsW,
            bottomRect.height,
          );
          bLeft = Rect.fromLTRB(
            math.min(bottomRect.right - 1.0, bRight.right + bottomGap),
            bottomRect.top,
            bottomRect.right,
            bottomRect.bottom,
          );
        }
        final useCompactStrip = bottomRect.height < 245.0;
        final maxThumbs = bLeft.width >= 260.0
            ? 4
            : (bLeft.width >= 195.0 ? 3 : 2);

        return FoldLayoutDecision(
          kind: FoldLayoutKind.tabletopMode,
          windowSize: Size(w, h),
          safeRect: safeRect,
          windowSizeClass: sizeClass,
          panelSide: side,
          panelCollapsed: false,
          canDragDivider: false,
          panelRect: bLeft,
          dividerRect: hingeAvoid,
          dividerHitRect: Rect.zero,
          cameraRect: topRect,
          topHalfRect: topRect,
          bottomHalfRect: bottomRect,
          bottomLeftRect: bLeft,
          bottomRightRect: bRight,
          hingeAvoidRect: hingeAvoid,
          effectivePanelFraction: recentW / math.max(1.0, bottomW),
          minPanelFraction: 0.35,
          maxPanelFraction: 0.42,
          quickPanelColumns: 2,
          useCompactStrip: useCompactStrip,
          maxVisibleThumbs: maxThumbs,
          viewfinderUsesPortraitRatio: false,
          hingeClearance: clearance,
        );
      }
    }

    // 3. Book Mode: vertical separating/half-opened/occluding hinge.
    // Must split strictly at REAL hinge bounds (+12..16dp clearance per side)
    // and never span content across the hinge or allow dragging across it.
    if (structuralFold != null &&
        structuralFold.isVertical &&
        h >= sideBySideMinHeight * 0.85) {
      final hingeLeft = structuralFold.bounds.left.clamp(0.0, w);
      final hingeRight = structuralFold.bounds.right.clamp(hingeLeft, w);
      final clearance = defaultHingeClearance;
      final leftPaneRight = math.max(safeLeft + 1.0, hingeLeft - clearance);
      final rightPaneLeft =
          math.min(safeRect.right - 1.0, hingeRight + clearance);
      final leftPaneW = leftPaneRight - safeLeft;
      final rightPaneW = safeRect.right - rightPaneLeft;

      if (leftPaneW >= 180.0 && rightPaneW >= 200.0) {
        final leftRect =
            Rect.fromLTRB(safeLeft, safeTop, leftPaneRight, safeRect.bottom);
        final rightRect =
            Rect.fromLTRB(rightPaneLeft, safeTop, safeRect.right, safeRect.bottom);
        final hingeAvoid = Rect.fromLTRB(
          math.max(0.0, hingeLeft - clearance),
          0.0,
          math.min(w, hingeRight + clearance),
          h,
        );

        final Rect panelRect;
        final Rect cameraRect;
        if (side == FoldPanelSide.left) {
          panelRect = leftRect;
          cameraRect = rightRect;
        } else {
          cameraRect = leftRect;
          panelRect = rightRect;
        }
        final quickCols =
            (panelRect.width >= 248.0 && input.textScaleFactor <= 1.45) ? 2 : 1;
        final maxThumbs = _thumbCountForWidth(panelRect.width);

        return FoldLayoutDecision(
          kind: FoldLayoutKind.bookMode,
          windowSize: Size(w, h),
          safeRect: safeRect,
          windowSizeClass: sizeClass,
          panelSide: side,
          panelCollapsed: false,
          canDragDivider: false,
          panelRect: panelRect,
          dividerRect: hingeAvoid,
          dividerHitRect: Rect.zero,
          cameraRect: cameraRect,
          topHalfRect: Rect.zero,
          bottomHalfRect: Rect.zero,
          bottomLeftRect: Rect.zero,
          bottomRightRect: Rect.zero,
          hingeAvoidRect: hingeAvoid,
          effectivePanelFraction:
              panelRect.width / math.max(1.0, safeRect.width),
          minPanelFraction: panelRect.width / math.max(1.0, safeRect.width),
          maxPanelFraction: panelRect.width / math.max(1.0, safeRect.width),
          quickPanelColumns: quickCols,
          useCompactStrip: false,
          maxVisibleThumbs: maxThumbs,
          viewfinderUsesPortraitRatio: cameraRect.height > cameraRect.width,
          hingeClearance: clearance,
        );
      }
    }

    // 4. Flat Unfolded Wide Screen (with 16dp hysteresis around 600dp width).
    final double wideThreshold = input.wasWideSplitActive
        ? exitWideSplitMinWidth
        : enterWideSplitMinWidth;
    final double availW = safeRect.width;
    final bool canFitSideBySide =
        availW >= (minPanelWidth + minCameraWidth + flatDividerGap) &&
            h >= sideBySideMinHeight &&
            w >= wideThreshold;

    if (canFitSideBySide) {
      final isLandscape = w >= h;
      final kind = isLandscape
          ? FoldLayoutKind.unfoldedFlatLandscape
          : FoldLayoutKind.unfoldedFlatPortrait;

      final minFrac = (minPanelWidth / availW).clamp(0.24, 0.48);
      final maxFrac =
          ((availW - minCameraWidth - flatDividerGap) / availW).clamp(minFrac, 0.54);
      final defaultFrac = (isLandscape ? 0.44 : 0.43).clamp(minFrac, maxFrac);
      final chosenFrac = (input.savedPanelFraction ?? defaultFrac)
          .clamp(minFrac, maxFrac);

      if (input.panelCollapsed) {
        return FoldLayoutDecision(
          kind: kind,
          windowSize: Size(w, h),
          safeRect: safeRect,
          windowSizeClass: sizeClass,
          panelSide: side,
          panelCollapsed: true,
          canDragDivider: false,
          panelRect: Rect.zero,
          dividerRect: Rect.zero,
          dividerHitRect: Rect.zero,
          cameraRect: safeRect,
          topHalfRect: Rect.zero,
          bottomHalfRect: Rect.zero,
          bottomLeftRect: Rect.zero,
          bottomRightRect: Rect.zero,
          hingeAvoidRect: null,
          effectivePanelFraction: chosenFrac,
          minPanelFraction: minFrac,
          maxPanelFraction: maxFrac,
          quickPanelColumns: 2,
          useCompactStrip: false,
          maxVisibleThumbs: 4,
          viewfinderUsesPortraitRatio: !isLandscape,
          hingeClearance: defaultHingeClearance,
        );
      }

      final double panelW = (availW * chosenFrac).clamp(
        minPanelWidth,
        math.max(minPanelWidth, availW - minCameraWidth - flatDividerGap),
      ).toDouble();
      final Rect panelRect;
      final Rect dividerRect;
      final Rect cameraRect;

      if (side == FoldPanelSide.left) {
        panelRect = Rect.fromLTWH(
          safeRect.left,
          safeRect.top,
          panelW,
          safeRect.height,
        );
        dividerRect = Rect.fromLTWH(
          panelRect.right,
          safeRect.top,
          flatDividerGap,
          safeRect.height,
        );
        cameraRect = Rect.fromLTRB(
          dividerRect.right,
          safeRect.top,
          safeRect.right,
          safeRect.bottom,
        );
      } else {
        cameraRect = Rect.fromLTRB(
          safeRect.left,
          safeRect.top,
          safeRect.right - panelW - flatDividerGap,
          safeRect.bottom,
        );
        dividerRect = Rect.fromLTWH(
          cameraRect.right,
          safeRect.top,
          flatDividerGap,
          safeRect.height,
        );
        panelRect = Rect.fromLTRB(
          dividerRect.right,
          safeRect.top,
          safeRect.right,
          safeRect.bottom,
        );
      }

      final dividerCenterX = dividerRect.center.dx;
      final hitLeft = (dividerCenterX - dividerTouchTargetWidth / 2.0)
          .clamp(safeRect.left, safeRect.right - dividerTouchTargetWidth);
      final dividerHitRect = Rect.fromLTWH(
        hitLeft,
        safeRect.top,
        dividerTouchTargetWidth,
        safeRect.height,
      );

      final quickCols =
          (panelRect.width >= 248.0 && input.textScaleFactor <= 1.45) ? 2 : 1;
      final maxThumbs = _thumbCountForWidth(panelRect.width);

      return FoldLayoutDecision(
        kind: kind,
        windowSize: Size(w, h),
        safeRect: safeRect,
        windowSizeClass: sizeClass,
        panelSide: side,
        panelCollapsed: false,
        canDragDivider: true,
        panelRect: panelRect,
        dividerRect: dividerRect,
        dividerHitRect: dividerHitRect,
        cameraRect: cameraRect,
        topHalfRect: Rect.zero,
        bottomHalfRect: Rect.zero,
        bottomLeftRect: Rect.zero,
        bottomRightRect: Rect.zero,
        hingeAvoidRect: null,
        effectivePanelFraction: panelW / math.max(1.0, availW),
        minPanelFraction: minFrac,
        maxPanelFraction: maxFrac,
        quickPanelColumns: quickCols,
        useCompactStrip: false,
        maxVisibleThumbs: maxThumbs,
        viewfinderUsesPortraitRatio: !isLandscape,
        hingeClearance: defaultHingeClearance,
      );
    }

    // 5. Landscape cover / narrow landscape (e.g. 652×412, 840×360, 858×396).
    if (w > h) {
      final kind = input.isLandscapeLeftHold
          ? FoldLayoutKind.coverLandscapeLeft
          : FoldLayoutKind.coverLandscapeRight;
      return FoldLayoutDecision(
        kind: kind,
        windowSize: Size(w, h),
        safeRect: safeRect,
        windowSizeClass: sizeClass,
        panelSide: side,
        panelCollapsed: true,
        canDragDivider: false,
        panelRect: Rect.zero,
        dividerRect: Rect.zero,
        dividerHitRect: Rect.zero,
        cameraRect: safeRect,
        topHalfRect: Rect.zero,
        bottomHalfRect: Rect.zero,
        bottomLeftRect: Rect.zero,
        bottomRightRect: Rect.zero,
        hingeAvoidRect: null,
        effectivePanelFraction: 0.0,
        minPanelFraction: 0.0,
        maxPanelFraction: 0.0,
        quickPanelColumns: 1,
        useCompactStrip: true,
        maxVisibleThumbs: 0,
        viewfinderUsesPortraitRatio: false,
        hingeClearance: defaultHingeClearance,
      );
    }

    // 6. Regular Phone / Closed Cover Portrait: preserve exact Fulook phone UI!
    return FoldLayoutDecision(
      kind: FoldLayoutKind.phonePortrait,
      windowSize: Size(w, h),
      safeRect: safeRect,
      windowSizeClass: sizeClass,
      panelSide: side,
      panelCollapsed: true,
      canDragDivider: false,
      panelRect: Rect.zero,
      dividerRect: Rect.zero,
      dividerHitRect: Rect.zero,
      cameraRect: safeRect,
      topHalfRect: Rect.zero,
      bottomHalfRect: Rect.zero,
      bottomLeftRect: Rect.zero,
      bottomRightRect: Rect.zero,
      hingeAvoidRect: null,
      effectivePanelFraction: 0.0,
      minPanelFraction: 0.0,
      maxPanelFraction: 0.0,
      quickPanelColumns: 1,
      useCompactStrip: true,
      maxVisibleThumbs: 0,
      viewfinderUsesPortraitRatio: true,
      hingeClearance: defaultHingeClearance,
    );
  }

  static FoldFeatureData? _selectStructuralFold(
    List<FoldFeatureData> features,
    double w,
    double h,
  ) {
    for (final f in features) {
      if (!f.requiresStructuralSplit) continue;
      if (f.isVertical) {
        final centerX = (f.bounds.left + f.bounds.right) * 0.5;
        if (centerX > 64.0 && centerX < w - 64.0) {
          return f;
        }
      } else {
        final centerY = (f.bounds.top + f.bounds.bottom) * 0.5;
        if (centerY > 80.0 && centerY < h - 80.0) {
          return f;
        }
      }
    }
    return null;
  }

  static int _thumbCountForWidth(double panelWidth) {
    if (panelWidth >= 340.0) return 5;
    if (panelWidth >= 275.0) return 4;
    return 3;
  }
}
