import 'dart:math' as math;
import 'dart:ui' show Offset;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../l10n/app_strings.dart';

/// Image enhancement modes applied after perspective rectification in
/// [ScanService.warpAndEnhanceDocument].
enum ScanEnhanceMode {
  /// Local illumination normalization + crisp document contrast while keeping
  /// signatures, stamps, and colors vivid on bright paper.
  colorEnhanced,

  /// High-contrast adaptive black-and-white document scan for text clarity.
  bwDocument,

  /// Perspective-rectified image without tone or threshold alterations.
  original,
}

/// Normalized (`[0..1]`) quadrilateral representing a scanned document's four
/// corners in top-left, top-right, bottom-right, bottom-left order.
@immutable
class ScanQuad {
  final Offset topLeft;
  final Offset topRight;
  final Offset bottomRight;
  final Offset bottomLeft;

  /// Whether a real document border contour was detected (`true`) or this is a
  /// safe default framing inset (`false`).
  final bool autoDetected;

  const ScanQuad({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
    this.autoDetected = false,
  });

  /// Clean fallback inset when no clear paper border is detected.
  static const ScanQuad defaultInset = ScanQuad(
    topLeft: Offset(0.08, 0.12),
    topRight: Offset(0.92, 0.12),
    bottomRight: Offset(0.92, 0.88),
    bottomLeft: Offset(0.08, 0.88),
    autoDetected: false,
  );

  /// Full-frame quadrilateral `[0,0] -> [1,1]`.
  static const ScanQuad fullFrame = ScanQuad(
    topLeft: Offset(0.0, 0.0),
    topRight: Offset(1.0, 0.0),
    bottomRight: Offset(1.0, 1.0),
    bottomLeft: Offset(0.0, 1.0),
    autoDetected: false,
  );

  List<Offset> get corners => <Offset>[
        topLeft,
        topRight,
        bottomRight,
        bottomLeft,
      ];

  /// Clamp all corner coordinates cleanly to `[0.0, 1.0]`.
  ScanQuad clamped() {
    Offset clampOffset(Offset o) => Offset(
          o.dx.isFinite ? o.dx.clamp(0.0, 1.0) : 0.0,
          o.dy.isFinite ? o.dy.clamp(0.0, 1.0) : 0.0,
        );
    return ScanQuad(
      topLeft: clampOffset(topLeft),
      topRight: clampOffset(topRight),
      bottomRight: clampOffset(bottomRight),
      bottomLeft: clampOffset(bottomLeft),
      autoDetected: autoDetected,
    );
  }

  /// Shoelace area in normalized `[0..1]^2` units.
  double get normalizedArea {
    final pts = corners;
    double sum = 0.0;
    for (int i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      sum += (a.dx * b.dy) - (b.dx * a.dy);
    }
    return sum.abs() * 0.5;
  }

  /// Whether the 4 vertices form a non-degenerate strictly convex quad.
  bool get isConvex {
    final pts = corners;
    double? sign;
    for (int i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      final c = pts[(i + 2) % 4];
      final abx = b.dx - a.dx;
      final aby = b.dy - a.dy;
      final bcx = c.dx - b.dx;
      final bcy = c.dy - b.dy;
      if ((abx * abx + aby * aby) < 1e-8) return false;
      final cross = abx * bcy - aby * bcx;
      if (cross.abs() < 1e-7) return false;
      if (sign == null) {
        sign = cross;
      } else if ((sign > 0 && cross < 0) || (sign < 0 && cross > 0)) {
        return false;
      }
    }
    return normalizedArea > 1e-4;
  }

  /// Linearly interpolate between [a] and [b] at fraction [t] in `[0..1]`.
  static ScanQuad lerp(ScanQuad a, ScanQuad b, double t) {
    final clampedT = t.isFinite ? t.clamp(0.0, 1.0) : 0.0;
    return ScanQuad(
      topLeft: Offset.lerp(a.topLeft, b.topLeft, clampedT)!,
      topRight: Offset.lerp(a.topRight, b.topRight, clampedT)!,
      bottomRight: Offset.lerp(a.bottomRight, b.bottomRight, clampedT)!,
      bottomLeft: Offset.lerp(a.bottomLeft, b.bottomLeft, clampedT)!,
      autoDetected: clampedT >= 0.5 ? b.autoDetected : a.autoDetected,
    ).clamped();
  }

  ScanQuad copyWith({
    Offset? topLeft,
    Offset? topRight,
    Offset? bottomRight,
    Offset? bottomLeft,
    bool? autoDetected,
  }) {
    return ScanQuad(
      topLeft: topLeft ?? this.topLeft,
      topRight: topRight ?? this.topRight,
      bottomRight: bottomRight ?? this.bottomRight,
      bottomLeft: bottomLeft ?? this.bottomLeft,
      autoDetected: autoDetected ?? this.autoDetected,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ScanQuad &&
        other.topLeft == topLeft &&
        other.topRight == topRight &&
        other.bottomRight == bottomRight &&
        other.bottomLeft == bottomLeft &&
        other.autoDetected == autoDetected;
  }

  @override
  int get hashCode =>
      Object.hash(topLeft, topRight, bottomRight, bottomLeft, autoDetected);

  @override
  String toString() =>
      'ScanQuad(TL=$topLeft, TR=$topRight, BR=$bottomRight, BL=$bottomLeft, auto=$autoDetected)';
}

class _LumaDetectRequest {
  final Uint8List lumaBytes;
  final int width;
  final int height;
  final int rotationDegrees;

  const _LumaDetectRequest({
    required this.lumaBytes,
    required this.width,
    required this.height,
    required this.rotationDegrees,
  });
}

class _WarpIsolateRequest {
  final Uint8List imageBytes;
  final List<double> quadCoords; // [tlx, tly, trx, try, brx, bry, blx, bly]
  final int modeIndex;
  final int quarterTurns;

  const _WarpIsolateRequest({
    required this.imageBytes,
    required this.quadCoords,
    required this.modeIndex,
    required this.quarterTurns,
  });
}

/// Result of 1-tap automatic document scan ([ScanService.autoScanDocument]).
@immutable
class ScanAutoResult {
  final Uint8List processedBytes;
  final ScanQuad quadUsed;
  final bool autoCropped;

  const ScanAutoResult({
    required this.processedBytes,
    required this.quadUsed,
    required this.autoCropped,
  });
}

/// Pure-Dart offline document detection, 3x3 perspective homography dewarping,
/// and contrast/illumination enhancement engine running in `compute(...)`
/// isolates so UI stays responsive at 60fps.
class ScanService {
  static final ScanService instance = ScanService._();
  ScanService._();

  factory ScanService() => instance;

  static const int _detectMaxDim = 280;
  static const int _lumaDetectMaxDim = 160;
  static const int _warpMaxDim = 1600;

  /// Minimum normalized area `[0..1]` accepted for an automatic document crop.
  static const double minAutoAreaRatio = 0.18;

  /// Check strict geometry invariants (`isConvex`, `area >= 0.18`, non-tiny
  /// edges, and interior angles within `35°..155°`) so uncertain or wild crops
  /// never slice off document content.
  static bool isConfidentDocumentQuad(ScanQuad quad) {
    final q = quad.clamped();
    if (!q.isConvex) return false;

    final area = q.normalizedArea;
    if (area < minAutoAreaRatio || area > 0.94) return false;

    final pts = q.corners;
    final edgeLens = List<double>.filled(4, 0.0);
    for (int i = 0; i < 4; i++) {
      final len = (pts[(i + 1) % 4] - pts[i]).distance;
      if (len < 0.20) return false;
      edgeLens[i] = len;
    }

    // Interior angle sanity: 35° (cos ~ 0.819) .. 155° (cos ~ -0.906)
    for (int i = 0; i < 4; i++) {
      final prev = pts[(i + 3) % 4];
      final curr = pts[i];
      final next = pts[(i + 1) % 4];
      final v1 = prev - curr;
      final v2 = next - curr;
      final denom = v1.distance * v2.distance;
      if (denom < 1e-6) return false;
      final cosAngle = (v1.dx * v2.dx + v1.dy * v2.dy) / denom;
      if (cosAngle > 0.82 || cosAngle < -0.907) return false;
    }

    final avgW = (edgeLens[0] + edgeLens[2]) * 0.5;
    final avgH = (edgeLens[1] + edgeLens[3]) * 0.5;
    final aspect = avgW / math.max(1e-4, avgH);
    return aspect >= 0.25 && aspect <= 4.0;
  }

  /// Detect document quadrilateral corners in normalized `[0..1]` image space.
  /// Falls back cleanly to [ScanQuad.fullFrame] (`autoDetected: false`)
  /// whenever the frame lacks clear paper borders so edge content is never cut.
  Future<ScanQuad> detectDocumentCorners(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) {
      return ScanQuad.fullFrame;
    }
    try {
      final result = await compute(_detectCornersWorker, imageBytes);
      return _quadFromWorkerResult(result);
    } catch (e) {
      debugPrint('ScanService.detectDocumentCorners fallback: $e');
      return ScanQuad.fullFrame;
    }
  }

  /// Fast live-preview document contour detection on already-downsampled
  /// single-channel Y/luma bytes (`width * height` bytes, ideally `<= 160px`
  /// on longest edge). Rotates detected coordinates by [rotationDegrees]
  /// (`0`, `90`, `180`, `270` CW) into portrait/display normalized `[0..1]`
  /// coordinates, returning [ScanQuad.fullFrame] (`autoDetected: false`)
  /// when no confident paper contour is present.
  Future<ScanQuad> detectDocumentCornersFromLuma({
    required Uint8List lumaBytes,
    required int width,
    required int height,
    int rotationDegrees = 0,
  }) async {
    if (lumaBytes.isEmpty ||
        width < 16 ||
        height < 16 ||
        lumaBytes.length < width * height) {
      return ScanQuad.fullFrame;
    }
    try {
      final result = await compute(
        _detectCornersFromLumaWorker,
        _LumaDetectRequest(
          lumaBytes: lumaBytes,
          width: width,
          height: height,
          rotationDegrees: rotationDegrees,
        ),
      );
      return _quadFromWorkerResult(result);
    } catch (e) {
      debugPrint('ScanService.detectDocumentCornersFromLuma fallback: $e');
      return ScanQuad.fullFrame;
    }
  }

  /// 1-tap automatic document scan: uses [hintedQuad] if confident (or detects
  /// high-res corners on [imageBytes]), dewarps when a real border is found or
  /// keeps full frame safely when uncertain, and applies [mode] enhancement.
  Future<ScanAutoResult> autoScanDocument({
    required Uint8List imageBytes,
    ScanQuad? hintedQuad,
    ScanEnhanceMode mode = ScanEnhanceMode.original,
    int quarterTurns = 0,
  }) async {
    if (imageBytes.isEmpty) {
      throw ArgumentError(
        AppStrings.t(
          'Dữ liệu ảnh quét không được rỗng.',
          'Scan image data cannot be empty.',
        ),
      );
    }

    ScanQuad candidate;
    if (hintedQuad != null &&
        hintedQuad.autoDetected &&
        isConfidentDocumentQuad(hintedQuad)) {
      candidate = hintedQuad.clamped();
    } else {
      candidate = await detectDocumentCorners(imageBytes);
    }

    final bool autoCropped =
        candidate.autoDetected && isConfidentDocumentQuad(candidate);
    final ScanQuad quadToUse = autoCropped ? candidate : ScanQuad.fullFrame;

    final processedBytes = await warpAndEnhanceDocument(
      imageBytes: imageBytes,
      quad: quadToUse,
      mode: mode,
      quarterTurns: quarterTurns,
    );

    return ScanAutoResult(
      processedBytes: processedBytes,
      quadUsed: quadToUse,
      autoCropped: autoCropped,
    );
  }

  static ScanQuad _quadFromWorkerResult(List<double> result) {
    if (result.length < 9) return ScanQuad.fullFrame;
    final quad = ScanQuad(
      topLeft: Offset(result[0], result[1]),
      topRight: Offset(result[2], result[3]),
      bottomRight: Offset(result[4], result[5]),
      bottomLeft: Offset(result[6], result[7]),
      autoDetected: result[8] >= 0.5,
    ).clamped();
    if (quad.autoDetected && !isConfidentDocumentQuad(quad)) {
      return ScanQuad.fullFrame;
    }
    return quad;
  }

  /// Apply 3x3 inverse perspective homography to dewarp [quad] into a flat
  /// document rectangle, rotate by [quarterTurns] * 90 degrees, enhance
  /// according to [mode], and encode a crisp JPEG.
  Future<Uint8List> warpAndEnhanceDocument({
    required Uint8List imageBytes,
    required ScanQuad quad,
    required ScanEnhanceMode mode,
    int quarterTurns = 0,
  }) async {
    if (imageBytes.isEmpty) {
      throw ArgumentError(
        AppStrings.t(
          'Dữ liệu ảnh quét không được rỗng.',
          'Scan image data cannot be empty.',
        ),
      );
    }
    final clean = quad.clamped();
    final req = _WarpIsolateRequest(
      imageBytes: imageBytes,
      quadCoords: <double>[
        clean.topLeft.dx,
        clean.topLeft.dy,
        clean.topRight.dx,
        clean.topRight.dy,
        clean.bottomRight.dx,
        clean.bottomRight.dy,
        clean.bottomLeft.dx,
        clean.bottomLeft.dy,
      ],
      modeIndex: mode.index,
      quarterTurns: quarterTurns,
    );
    return compute(_warpAndEnhanceWorker, req);
  }

  /// Compute realistic rectified output dimensions preserving the quad's
  /// edge aspect ratio while capping the longest edge at [maxDimension].
  static ({int width, int height}) computeTargetSize(
    ScanQuad quad,
    int srcWidth,
    int srcHeight, {
    int maxDimension = _warpMaxDim,
  }) {
    final safeSrcW = math.max(1, srcWidth);
    final safeSrcH = math.max(1, srcHeight);
    final q = quad.clamped();

    Offset px(Offset norm) => Offset(norm.dx * safeSrcW, norm.dy * safeSrcH);
    final tl = px(q.topLeft);
    final tr = px(q.topRight);
    final br = px(q.bottomRight);
    final bl = px(q.bottomLeft);

    final topW = (tr - tl).distance;
    final botW = (br - bl).distance;
    final leftH = (bl - tl).distance;
    final rightH = (br - tr).distance;

    double targetW = math.max(topW, botW);
    double targetH = math.max(leftH, rightH);

    if (!targetW.isFinite || !targetH.isFinite || targetW < 8 || targetH < 8) {
      targetW = safeSrcW.toDouble();
      targetH = safeSrcH.toDouble();
    }

    final longest = math.max(targetW, targetH);
    if (longest > maxDimension) {
      final scale = maxDimension / longest;
      targetW *= scale;
      targetH *= scale;
    }

    return (
      width: math.max(16, targetW.round()),
      height: math.max(16, targetH.round()),
    );
  }

  /// Solve the 3x3 perspective homography `H` (`[h0..h7, 1.0]`) mapping
  /// destination rectangle points [dstPts] to source image points [srcPts].
  /// Returns `null` if the configuration is singular/degenerate.
  static Float64List? solveHomographyMatrix(
    List<Offset> dstPts,
    List<Offset> srcPts,
  ) {
    if (dstPts.length != 4 || srcPts.length != 4) return null;

    // 8x9 augmented matrix for A * h = b
    final mat = List<Float64List>.generate(8, (_) => Float64List(9));
    for (int i = 0; i < 4; i++) {
      final u = dstPts[i].dx;
      final v = dstPts[i].dy;
      final x = srcPts[i].dx;
      final y = srcPts[i].dy;

      final r1 = mat[i * 2];
      r1[0] = u;
      r1[1] = v;
      r1[2] = 1.0;
      r1[3] = 0.0;
      r1[4] = 0.0;
      r1[5] = 0.0;
      r1[6] = -x * u;
      r1[7] = -x * v;
      r1[8] = x;

      final r2 = mat[i * 2 + 1];
      r2[0] = 0.0;
      r2[1] = 0.0;
      r2[2] = 0.0;
      r2[3] = u;
      r2[4] = v;
      r2[5] = 1.0;
      r2[6] = -y * u;
      r2[7] = -y * v;
      r2[8] = y;
    }

    // Gaussian elimination with partial pivoting
    for (int col = 0; col < 8; col++) {
      int pivotRow = col;
      double maxVal = mat[col][col].abs();
      for (int row = col + 1; row < 8; row++) {
        final v = mat[row][col].abs();
        if (v > maxVal) {
          maxVal = v;
          pivotRow = row;
        }
      }
      if (maxVal < 1e-10) return null;
      if (pivotRow != col) {
        final tmp = mat[col];
        mat[col] = mat[pivotRow];
        mat[pivotRow] = tmp;
      }

      final pivot = mat[col][col];
      final pivotInv = 1.0 / pivot;
      for (int j = col; j < 9; j++) {
        mat[col][j] *= pivotInv;
      }
      for (int row = 0; row < 8; row++) {
        if (row == col) continue;
        final factor = mat[row][col];
        if (factor == 0.0) continue;
        for (int j = col; j < 9; j++) {
          mat[row][j] -= factor * mat[col][j];
        }
      }
    }

    final h = Float64List(9);
    for (int i = 0; i < 8; i++) {
      final val = mat[i][8];
      if (!val.isFinite) return null;
      h[i] = val;
    }
    h[8] = 1.0;
    return h;
  }

  /// Order 4 unordered vertices into `[topLeft, topRight, bottomRight, bottomLeft]`.
  static ScanQuad orderCornersClockwise(
    List<Offset> points, {
    bool autoDetected = true,
  }) {
    if (points.length != 4) return ScanQuad.defaultInset;
    final pts = List<Offset>.of(points);

    Offset tl = pts[0];
    Offset br = pts[0];
    double minSum = pts[0].dx + pts[0].dy;
    double maxSum = minSum;
    for (final p in pts.skip(1)) {
      final s = p.dx + p.dy;
      if (s < minSum) {
        minSum = s;
        tl = p;
      }
      if (s > maxSum) {
        maxSum = s;
        br = p;
      }
    }

    final remaining = List<Offset>.of(pts)
      ..remove(tl)
      ..remove(br);
    if (remaining.length != 2) {
      // Fallback via centroid angle sort when points overlap
      final cx = pts.fold<double>(0.0, (s, p) => s + p.dx) / 4.0;
      final cy = pts.fold<double>(0.0, (s, p) => s + p.dy) / 4.0;
      pts.sort(
        (a, b) => math
            .atan2(a.dy - cy, a.dx - cx)
            .compareTo(math.atan2(b.dy - cy, b.dx - cx)),
      );
      return ScanQuad(
        topLeft: pts[0],
        topRight: pts[1],
        bottomRight: pts[2],
        bottomLeft: pts[3],
        autoDetected: autoDetected,
      ).clamped();
    }

    final pA = remaining[0];
    final pB = remaining[1];
    final diffA = pA.dx - pA.dy;
    final diffB = pB.dx - pB.dy;
    final tr = diffA >= diffB ? pA : pB;
    final bl = diffA >= diffB ? pB : pA;

    return ScanQuad(
      topLeft: tl,
      topRight: tr,
      bottomRight: br,
      bottomLeft: bl,
      autoDetected: autoDetected,
    ).clamped();
  }
}

// =============================================================================
// Isolate Workers (Top-level pure-Dart image processing)
// =============================================================================

List<double> _fullFrameResult() => const <double>[
      0.0,
      0.0,
      1.0,
      0.0,
      1.0,
      1.0,
      0.0,
      1.0,
      0.0,
    ];

List<double> _detectCornersWorker(Uint8List imageBytes) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) return _fullFrameResult();
  final oriented = img.bakeOrientation(decoded);
  if (oriented.width < 32 || oriented.height < 32) {
    return _fullFrameResult();
  }

  final maxSide = math.max(oriented.width, oriented.height);
  final img.Image work;
  if (maxSide > ScanService._detectMaxDim) {
    final scale = ScanService._detectMaxDim / maxSide;
    final w = math.max(32, (oriented.width * scale).round());
    final h = math.max(32, (oriented.height * scale).round());
    work = img.copyResize(
      oriented,
      width: w,
      height: h,
      interpolation: img.Interpolation.linear,
    );
  } else {
    work = oriented;
  }

  final w = work.width;
  final h = work.height;
  final lum = Float32List(w * h);
  int idx = 0;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final p = work.getPixel(x, y);
      lum[idx++] = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b) / 255.0;
    }
  }

  final detected = _detectQuadFromLuminanceGrid(
    lum,
    w,
    h,
    minDynamicRange: 0.08,
    strongEdgeFloor: 0.10,
    alignEdgeFloor: 0.07,
  );
  if (detected == null) return _fullFrameResult();
  return _encodeQuadResult(detected);
}

List<double> _detectCornersFromLumaWorker(_LumaDetectRequest req) {
  final srcW = req.width;
  final srcH = req.height;
  if (srcW < 16 || srcH < 16 || req.lumaBytes.length < srcW * srcH) {
    return _fullFrameResult();
  }

  final maxSide = math.max(srcW, srcH);
  final int w;
  final int h;
  final Float32List lum;

  if (maxSide > ScanService._lumaDetectMaxDim) {
    final scale = ScanService._lumaDetectMaxDim / maxSide;
    w = math.max(16, (srcW * scale).round());
    h = math.max(16, (srcH * scale).round());
    lum = Float32List(w * h);
    for (int y = 0; y < h; y++) {
      final sy = ((y * srcH) ~/ h).clamp(0, srcH - 1);
      final rowOff = sy * srcW;
      for (int x = 0; x < w; x++) {
        final sx = ((x * srcW) ~/ w).clamp(0, srcW - 1);
        lum[y * w + x] = req.lumaBytes[rowOff + sx] / 255.0;
      }
    }
  } else {
    w = srcW;
    h = srcH;
    final total = w * h;
    lum = Float32List(total);
    for (int i = 0; i < total; i++) {
      lum[i] = req.lumaBytes[i] / 255.0;
    }
  }

  final detected = _detectQuadFromLuminanceGrid(
    lum,
    w,
    h,
    minDynamicRange: 0.10,
    strongEdgeFloor: 0.15,
    alignEdgeFloor: 0.10,
  );
  if (detected == null) return _fullFrameResult();

  final rot = ((req.rotationDegrees % 360) + 360) % 360;
  if (rot == 0) return _encodeQuadResult(detected);

  Offset rotateNormCw(Offset p) {
    switch (rot) {
      case 90:
        return Offset(1.0 - p.dy, p.dx);
      case 180:
        return Offset(1.0 - p.dx, 1.0 - p.dy);
      case 270:
        return Offset(p.dy, 1.0 - p.dx);
      default:
        return p;
    }
  }

  final oriented = ScanService.orderCornersClockwise(
    <Offset>[
      rotateNormCw(detected.topLeft),
      rotateNormCw(detected.topRight),
      rotateNormCw(detected.bottomRight),
      rotateNormCw(detected.bottomLeft),
    ],
    autoDetected: true,
  );
  return _encodeQuadResult(oriented);
}

List<double> _encodeQuadResult(ScanQuad quad) => <double>[
      quad.topLeft.dx,
      quad.topLeft.dy,
      quad.topRight.dx,
      quad.topRight.dy,
      quad.bottomRight.dx,
      quad.bottomRight.dy,
      quad.bottomLeft.dx,
      quad.bottomLeft.dy,
      quad.autoDetected ? 1.0 : 0.0,
    ];

ScanQuad? _detectQuadFromLuminanceGrid(
  Float32List lum,
  int w,
  int h, {
  required double minDynamicRange,
  required double strongEdgeFloor,
  required double alignEdgeFloor,
}) {
  final total = w * h;
  double minLum = 1.0;
  double maxLum = 0.0;
  for (int i = 0; i < total; i++) {
    final l = lum[i];
    if (l < minLum) minLum = l;
    if (l > maxLum) maxLum = l;
  }
  if ((maxLum - minLum) < minDynamicRange) {
    return null;
  }

  // 3x3 Gaussian blur to suppress paper fiber / camera grain
  final smooth = Float32List(total);
  for (int y = 0; y < h; y++) {
    final ym = y > 0 ? y - 1 : 0;
    final yp = y + 1 < h ? y + 1 : h - 1;
    for (int x = 0; x < w; x++) {
      final xm = x > 0 ? x - 1 : 0;
      final xp = x + 1 < w ? x + 1 : w - 1;
      smooth[y * w + x] = (lum[ym * w + xm] +
              2.0 * lum[ym * w + x] +
              lum[ym * w + xp] +
              2.0 * lum[y * w + xm] +
              4.0 * lum[y * w + x] +
              2.0 * lum[y * w + xp] +
              lum[yp * w + xm] +
              2.0 * lum[yp * w + x] +
              lum[yp * w + xp]) /
          16.0;
    }
  }

  // Sobel gradients (gx, gy, magnitude) ignoring outermost 2px frame border
  final gx = Float32List(total);
  final gy = Float32List(total);
  final mag = Float32List(total);
  double sumMag = 0.0;
  double sumMagSq = 0.0;
  int interiorCount = 0;

  for (int y = 2; y < h - 2; y++) {
    for (int x = 2; x < w - 2; x++) {
      final tl = smooth[(y - 1) * w + (x - 1)];
      final tc = smooth[(y - 1) * w + x];
      final tr = smooth[(y - 1) * w + (x + 1)];
      final ml = smooth[y * w + (x - 1)];
      final mr = smooth[y * w + (x + 1)];
      final bl = smooth[(y + 1) * w + (x - 1)];
      final bc = smooth[(y + 1) * w + x];
      final br = smooth[(y + 1) * w + (x + 1)];

      final dx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
      final dy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr);
      final m = math.sqrt(dx * dx + dy * dy);
      final pos = y * w + x;
      gx[pos] = dx;
      gy[pos] = dy;
      mag[pos] = m;
      sumMag += m;
      sumMagSq += m * m;
      interiorCount++;
    }
  }

  if (interiorCount == 0) return null;
  final meanMag = sumMag / interiorCount;
  final varMag = math.max(0.0, (sumMagSq / interiorCount) - meanMag * meanMag);
  final stdMag = math.sqrt(varMag);
  final strongEdgeThresh = math.max(strongEdgeFloor, meanMag + 1.15 * stdMag);
  final alignEdgeThresh = math.max(alignEdgeFloor, meanMag + 0.60 * stdMag);

  final candidates = <ScanQuad>[];

  // Candidate generator A: Otsu thresholded foreground blob
  final otsuT = _computeOtsuThreshold(smooth);
  final borderVsCenter = _estimateBorderVsCenterContrast(smooth, w, h);

  final bool testBrightFirst = borderVsCenter >= 0;
  final maskA = _buildMorphClosedMask(
    smooth,
    w,
    h,
    otsuT,
    brightForeground: testBrightFirst,
  );
  _collectRegionQuadCandidates(maskA, w, h, candidates);

  if (borderVsCenter.abs() < 0.08) {
    final maskAlt = _buildMorphClosedMask(
      smooth,
      w,
      h,
      otsuT,
      brightForeground: !testBrightFirst,
    );
    _collectRegionQuadCandidates(maskAlt, w, h, candidates);
  }

  // Candidate generator B: Edge-enclosed interior component
  final enclosedMask = _buildEdgeEnclosedMask(mag, w, h, strongEdgeThresh);
  _collectRegionQuadCandidates(enclosedMask, w, h, candidates);

  ScanQuad? bestQuad;
  double bestScore = -1.0;

  for (final cand in candidates) {
    final score = _scoreCandidateQuad(
      cand,
      w: w,
      h: h,
      gx: gx,
      gy: gy,
      alignThresh: alignEdgeThresh,
    );
    if (score > bestScore) {
      bestScore = score;
      bestQuad = cand;
    }
  }

  if (bestQuad == null || bestScore <= 0.0) {
    return null;
  }
  return bestQuad;
}

double _computeOtsuThreshold(Float32List values) {
  final hist = Int32List(256);
  final n = values.length;
  for (int i = 0; i < n; i++) {
    final bin = (values[i].clamp(0.0, 1.0) * 255.0).round();
    hist[bin]++;
  }
  double sumAll = 0.0;
  for (int i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }
  double sumB = 0.0;
  int wB = 0;
  double maxBetween = -1.0;
  int bestT = 128;

  for (int t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = n - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (sumAll - sumB) / wF;
    final diff = mB - mF;
    final between = wB.toDouble() * wF.toDouble() * diff * diff;
    if (between > maxBetween) {
      maxBetween = between;
      bestT = t;
    }
  }
  return bestT / 255.0;
}

double _estimateBorderVsCenterContrast(Float32List smooth, int w, int h) {
  double borderSum = 0.0;
  int borderCount = 0;
  double centerSum = 0.0;
  int centerCount = 0;

  final bx0 = math.max(1, (w * 0.06).round());
  final bx1 = math.min(w - 1, (w * 0.94).round());
  final by0 = math.max(1, (h * 0.06).round());
  final by1 = math.min(h - 1, (h * 0.94).round());

  final cx0 = (w * 0.30).round();
  final cx1 = (w * 0.70).round();
  final cy0 = (h * 0.30).round();
  final cy1 = (h * 0.70).round();

  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final v = smooth[y * w + x];
      if (x < bx0 || x >= bx1 || y < by0 || y >= by1) {
        borderSum += v;
        borderCount++;
      } else if (x >= cx0 && x < cx1 && y >= cy0 && y < cy1) {
        centerSum += v;
        centerCount++;
      }
    }
  }
  if (borderCount == 0 || centerCount == 0) return 0.0;
  return (centerSum / centerCount) - (borderSum / borderCount);
}

Uint8List _buildMorphClosedMask(
  Float32List smooth,
  int w,
  int h,
  double threshold, {
  required bool brightForeground,
}) {
  final n = w * h;
  final raw = Uint8List(n);
  for (int i = 0; i < n; i++) {
    raw[i] = (brightForeground ? (smooth[i] >= threshold) : (smooth[i] <= threshold))
        ? 1
        : 0;
  }

  // Dilate 3x3
  final dilated = Uint8List(n);
  for (int y = 0; y < h; y++) {
    final y0 = math.max(0, y - 1);
    final y1 = math.min(h - 1, y + 1);
    for (int x = 0; x < w; x++) {
      final x0 = math.max(0, x - 1);
      final x1 = math.min(w - 1, x + 1);
      int on = 0;
      for (int yy = y0; yy <= y1 && on == 0; yy++) {
        for (int xx = x0; xx <= x1; xx++) {
          if (raw[yy * w + xx] != 0) {
            on = 1;
            break;
          }
        }
      }
      dilated[y * w + x] = on;
    }
  }

  // Erode 3x3
  final closed = Uint8List(n);
  for (int y = 0; y < h; y++) {
    final y0 = math.max(0, y - 1);
    final y1 = math.min(h - 1, y + 1);
    for (int x = 0; x < w; x++) {
      final x0 = math.max(0, x - 1);
      final x1 = math.min(w - 1, x + 1);
      int allOn = 1;
      for (int yy = y0; yy <= y1 && allOn == 1; yy++) {
        for (int xx = x0; xx <= x1; xx++) {
          if (dilated[yy * w + xx] == 0) {
            allOn = 0;
            break;
          }
        }
      }
      closed[y * w + x] = allOn;
    }
  }
  return closed;
}

Uint8List _buildEdgeEnclosedMask(
  Float32List mag,
  int w,
  int h,
  double strongEdgeThresh,
) {
  final n = w * h;
  final barrier = Uint8List(n);
  // Dilate strong edges by 1px to seal tiny contour breaks
  for (int y = 1; y < h - 1; y++) {
    for (int x = 1; x < w - 1; x++) {
      if (mag[y * w + x] >= strongEdgeThresh) {
        for (int dy = -1; dy <= 1; dy++) {
          for (int dx = -1; dx <= 1; dx++) {
            barrier[(y + dy) * w + (x + dx)] = 1;
          }
        }
      }
    }
  }

  // Flood-fill outside background starting from the 1px image perimeter
  final outside = Uint8List(n);
  final queue = Int32List(n);
  int head = 0;
  int tail = 0;

  void pushIfExterior(int pos) {
    if (outside[pos] == 0 && barrier[pos] == 0) {
      outside[pos] = 1;
      queue[tail++] = pos;
    }
  }

  for (int x = 0; x < w; x++) {
    pushIfExterior(x);
    pushIfExterior((h - 1) * w + x);
  }
  for (int y = 1; y < h - 1; y++) {
    pushIfExterior(y * w);
    pushIfExterior(y * w + (w - 1));
  }

  while (head < tail) {
    final pos = queue[head++];
    final x = pos % w;
    final y = pos ~/ w;
    if (x > 0) pushIfExterior(pos - 1);
    if (x + 1 < w) pushIfExterior(pos + 1);
    if (y > 0) pushIfExterior(pos - w);
    if (y + 1 < h) pushIfExterior(pos + w);
  }

  final enclosed = Uint8List(n);
  for (int i = 0; i < n; i++) {
    if (outside[i] == 0) {
      enclosed[i] = 1;
    }
  }
  return enclosed;
}

void _collectRegionQuadCandidates(
  Uint8List mask,
  int w,
  int h,
  List<ScanQuad> outCandidates,
) {
  final n = w * h;
  final visited = Uint8List(n);
  final queue = Int32List(n);
  final minArea = (n * ScanService.minAutoAreaRatio).round();
  final maxArea = (n * 0.93).round();

  List<Offset>? bestBoundary;
  int bestCompArea = 0;

  for (int start = 0; start < n; start++) {
    if (mask[start] == 0 || visited[start] != 0) continue;

    int head = 0;
    int tail = 0;
    visited[start] = 1;
    queue[tail++] = start;
    final boundary = <Offset>[];
    int borderHits = 0;

    while (head < tail) {
      final pos = queue[head++];
      final x = pos % w;
      final y = pos ~/ w;
      bool isBoundary = x == 0 || x == w - 1 || y == 0 || y == h - 1;
      if (isBoundary) borderHits++;

      if (x > 0) {
        final np = pos - 1;
        if (mask[np] == 0) {
          isBoundary = true;
        } else if (visited[np] == 0) {
          visited[np] = 1;
          queue[tail++] = np;
        }
      }
      if (x + 1 < w) {
        final np = pos + 1;
        if (mask[np] == 0) {
          isBoundary = true;
        } else if (visited[np] == 0) {
          visited[np] = 1;
          queue[tail++] = np;
        }
      }
      if (y > 0) {
        final np = pos - w;
        if (mask[np] == 0) {
          isBoundary = true;
        } else if (visited[np] == 0) {
          visited[np] = 1;
          queue[tail++] = np;
        }
      }
      if (y + 1 < h) {
        final np = pos + w;
        if (mask[np] == 0) {
          isBoundary = true;
        } else if (visited[np] == 0) {
          visited[np] = 1;
          queue[tail++] = np;
        }
      }

      if (isBoundary) {
        boundary.add(Offset((x + 0.5) / w, (y + 0.5) / h));
      }
    }

    // Reject tiny blobs and giant background regions covering almost full border
    if (tail < minArea || tail > maxArea) continue;
    if (borderHits > (w + h) * 1.4 && tail > n * 0.78) continue;

    if (tail > bestCompArea) {
      bestCompArea = tail;
      bestBoundary = boundary;
    }
  }

  if (bestBoundary == null || bestBoundary.length < 4) return;

  final hull = _convexHull(bestBoundary);
  if (hull.length < 4) return;

  final quadPts = _simplifyHullToQuad(hull);
  if (quadPts == null || quadPts.length != 4) return;

  final ordered = ScanService.orderCornersClockwise(quadPts, autoDetected: true);
  if (ordered.isConvex) {
    outCandidates.add(ordered);
  }
}

List<Offset> _convexHull(List<Offset> points) {
  if (points.length <= 3) return List<Offset>.of(points);
  final sorted = List<Offset>.of(points)
    ..sort((a, b) {
      final dx = a.dx.compareTo(b.dx);
      return dx != 0 ? dx : a.dy.compareTo(b.dy);
    });

  double cross(Offset o, Offset a, Offset b) =>
      (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);

  final lower = <Offset>[];
  for (final p in sorted) {
    while (lower.length >= 2 &&
        cross(lower[lower.length - 2], lower.last, p) <= 0) {
      lower.removeLast();
    }
    lower.add(p);
  }

  final upper = <Offset>[];
  for (final p in sorted.reversed) {
    while (upper.length >= 2 &&
        cross(upper[upper.length - 2], upper.last, p) <= 0) {
      upper.removeLast();
    }
    upper.add(p);
  }

  lower.removeLast();
  upper.removeLast();
  return <Offset>[...lower, ...upper];
}

List<Offset>? _simplifyHullToQuad(List<Offset> hull) {
  if (hull.length < 4) return null;
  final pts = List<Offset>.of(hull);

  // Visvalingam-Whyatt iterative area-preserving simplification down to 4 corners
  while (pts.length > 4) {
    final m = pts.length;
    int removeIdx = 0;
    double minArea = double.infinity;

    for (int i = 0; i < m; i++) {
      final prev = pts[(i - 1 + m) % m];
      final curr = pts[i];
      final next = pts[(i + 1) % m];
      final triArea = ((curr.dx - prev.dx) * (next.dy - prev.dy) -
                  (curr.dy - prev.dy) * (next.dx - prev.dx))
              .abs() *
          0.5;
      if (triArea < minArea) {
        minArea = triArea;
        removeIdx = i;
      }
    }
    pts.removeAt(removeIdx);
  }

  return pts;
}

double _scoreCandidateQuad(
  ScanQuad quad, {
  required int w,
  required int h,
  required Float32List gx,
  required Float32List gy,
  required double alignThresh,
}) {
  if (!ScanService.isConfidentDocumentQuad(quad)) return -1.0;

  final area = quad.normalizedArea;
  final pts = quad.corners;

  // Check directional Sobel edge alignment along all 4 edges
  const int samplesPerEdge = 20;
  double totalCoverage = 0.0;
  double totalStrength = 0.0;
  int strongEdgesCount = 0;

  for (int e = 0; e < 4; e++) {
    final a = Offset(pts[e].dx * w, pts[e].dy * h);
    final b = Offset(pts[(e + 1) % 4].dx * w, pts[(e + 1) % 4].dy * h);
    final ex = b.dx - a.dx;
    final ey = b.dy - a.dy;
    final eLen = math.sqrt(ex * ex + ey * ey);
    if (eLen < 8.0) return -1.0;
    final nx = -ey / eLen;
    final ny = ex / eLen;

    int hits = 0;
    double edgeSum = 0.0;
    for (int s = 0; s < samplesPerEdge; s++) {
      final t = 0.08 + 0.84 * (s / (samplesPerEdge - 1));
      final px = a.dx + ex * t;
      final py = a.dy + ey * t;

      double bestProj = 0.0;
      for (int off = -2; off <= 2; off++) {
        final sx = (px + nx * off).round();
        final sy = (py + ny * off).round();
        if (sx < 1 || sx >= w - 1 || sy < 1 || sy >= h - 1) continue;
        final pos = sy * w + sx;
        final proj = (gx[pos] * nx + gy[pos] * ny).abs();
        if (proj > bestProj) bestProj = proj;
      }
      if (bestProj >= alignThresh) hits++;
      edgeSum += bestProj;
    }

    final cov = hits / samplesPerEdge;
    if (cov < 0.30) return -1.0;
    if (cov >= 0.50) strongEdgesCount++;
    totalCoverage += cov;
    totalStrength += edgeSum / samplesPerEdge;
  }

  if (strongEdgesCount < 3) return -1.0;

  final avgCov = totalCoverage * 0.25;
  final avgStrength = totalStrength * 0.25;
  return (avgCov * 0.65 + math.min(1.0, avgStrength) * 0.35) *
      (0.65 + 0.35 * area);
}

bool _isApproximatelyFullFrame(ScanQuad q) {
  const eps = 1e-3;
  return q.topLeft.dx <= eps &&
      q.topLeft.dy <= eps &&
      (1.0 - q.topRight.dx) <= eps &&
      q.topRight.dy <= eps &&
      (1.0 - q.bottomRight.dx) <= eps &&
      (1.0 - q.bottomRight.dy) <= eps &&
      q.bottomLeft.dx <= eps &&
      (1.0 - q.bottomLeft.dy) <= eps;
}

Uint8List _warpAndEnhanceWorker(_WarpIsolateRequest req) {
  final decoded = img.decodeImage(req.imageBytes);
  if (decoded == null) {
    throw StateError('SCAN_IMAGE_DECODE_FAILED');
  }
  final src = img.bakeOrientation(decoded);
  final srcW = src.width;
  final srcH = src.height;

  final q = ScanQuad(
    topLeft: Offset(req.quadCoords[0], req.quadCoords[1]),
    topRight: Offset(req.quadCoords[2], req.quadCoords[3]),
    bottomRight: Offset(req.quadCoords[4], req.quadCoords[5]),
    bottomLeft: Offset(req.quadCoords[6], req.quadCoords[7]),
  ).clamped();

  final activeQuad =
      (q.isConvex && q.normalizedArea >= 0.01) ? q : ScanQuad.fullFrame;

  final target = ScanService.computeTargetSize(activeQuad, srcW, srcH);
  final outW = target.width;
  final outH = target.height;

  final img.Image warped;
  if (_isApproximatelyFullFrame(activeQuad)) {
    warped = (outW == srcW && outH == srcH)
        ? src
        : img.copyResize(
            src,
            width: outW,
            height: outH,
            interpolation: img.Interpolation.linear,
          );
  } else {
    final srcPts = <Offset>[
      Offset(activeQuad.topLeft.dx * (srcW - 1), activeQuad.topLeft.dy * (srcH - 1)),
      Offset(activeQuad.topRight.dx * (srcW - 1), activeQuad.topRight.dy * (srcH - 1)),
      Offset(
        activeQuad.bottomRight.dx * (srcW - 1),
        activeQuad.bottomRight.dy * (srcH - 1),
      ),
      Offset(
        activeQuad.bottomLeft.dx * (srcW - 1),
        activeQuad.bottomLeft.dy * (srcH - 1),
      ),
    ];
    final dstPts = <Offset>[
      const Offset(0, 0),
      Offset((outW - 1).toDouble(), 0),
      Offset((outW - 1).toDouble(), (outH - 1).toDouble()),
      Offset(0, (outH - 1).toDouble()),
    ];

    final hMat = ScanService.solveHomographyMatrix(dstPts, srcPts);
    if (hMat == null) {
      warped = img.copyResize(
        src,
        width: outW,
        height: outH,
        interpolation: img.Interpolation.linear,
      );
    } else {
      warped = _perspectiveWarpBilinear(src, outW, outH, hMat);
    }
  }

  final turns = ((req.quarterTurns % 4) + 4) % 4;
  final img.Image rotated =
      turns == 0 ? warped : img.copyRotate(warped, angle: turns * 90);

  final mode = ScanEnhanceMode.values[
      req.modeIndex.clamp(0, ScanEnhanceMode.values.length - 1)];

  final img.Image enhanced;
  switch (mode) {
    case ScanEnhanceMode.original:
      enhanced = rotated;
      break;
    case ScanEnhanceMode.colorEnhanced:
      enhanced = _applyColorDocumentEnhance(rotated);
      break;
    case ScanEnhanceMode.bwDocument:
      enhanced = _applyAdaptiveBwDocumentEnhance(rotated);
      break;
  }

  return Uint8List.fromList(img.encodeJpg(enhanced, quality: 92));
}

img.Image _perspectiveWarpBilinear(
  img.Image src,
  int outW,
  int outH,
  Float64List hMat,
) {
  final out = img.Image(width: outW, height: outH, numChannels: 3);
  final srcW = src.width;
  final srcH = src.height;
  final maxX = srcW - 1;
  final maxY = srcH - 1;

  final h0 = hMat[0];
  final h1 = hMat[1];
  final h2 = hMat[2];
  final h3 = hMat[3];
  final h4 = hMat[4];
  final h5 = hMat[5];
  final h6 = hMat[6];
  final h7 = hMat[7];

  for (int v = 0; v < outH; v++) {
    double numX = h1 * v + h2;
    double numY = h4 * v + h5;
    double den = h7 * v + 1.0;

    for (int u = 0; u < outW; u++) {
      final invDen = den.abs() > 1e-12 ? (1.0 / den) : 0.0;
      double sx = numX * invDen;
      double sy = numY * invDen;

      if (sx < 0.0) sx = 0.0;
      if (sx > maxX) sx = maxX.toDouble();
      if (sy < 0.0) sy = 0.0;
      if (sy > maxY) sy = maxY.toDouble();

      final x0 = sx.floor();
      final y0 = sy.floor();
      final x1 = x0 < maxX ? x0 + 1 : maxX;
      final y1 = y0 < maxY ? y0 + 1 : maxY;
      final fx = sx - x0;
      final fy = sy - y0;
      final fx1 = 1.0 - fx;
      final fy1 = 1.0 - fy;

      final w00 = fx1 * fy1;
      final w10 = fx * fy1;
      final w01 = fx1 * fy;
      final w11 = fx * fy;

      final p00 = src.getPixel(x0, y0);
      final p10 = src.getPixel(x1, y0);
      final p01 = src.getPixel(x0, y1);
      final p11 = src.getPixel(x1, y1);

      final r = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11)
          .round()
          .clamp(0, 255);
      final g = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11)
          .round()
          .clamp(0, 255);
      final b = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11)
          .round()
          .clamp(0, 255);

      out.setPixelRgb(u, v, r, g, b);

      numX += h0;
      numY += h3;
      den += h6;
    }
  }

  return out;
}

/// Color document enhancement ("Rõ nét" / Magic Color):
/// 1. Coarse page-scale luminance envelope (~48x48px cells) to flatten shadows
///    without shifting or washing out colored stamps/signatures/inks.
/// 2. Paper-white snap & strong S-curve contrast boost.
/// 3. Unsharp-mask luminance sharpening for crisp, readable document text.
img.Image _applyColorDocumentEnhance(img.Image src) {
  final w = src.width;
  final h = src.height;
  final gw = math.min(36, math.max(12, w ~/ 48));
  final gh = math.min(48, math.max(12, h ~/ 48));

  final gridL = Float32List(gw * gh);
  for (int gy = 0; gy < gh; gy++) {
    final yStart = (gy * h) ~/ gh;
    final yEnd = math.max(yStart + 1, ((gy + 1) * h) ~/ gh);
    for (int gx = 0; gx < gw; gx++) {
      final xStart = (gx * w) ~/ gw;
      final xEnd = math.max(xStart + 1, ((gx + 1) * w) ~/ gw);
      double maxLum = 40.0;
      for (int y = yStart; y < yEnd; y++) {
        for (int x = xStart; x < xEnd; x++) {
          final p = src.getPixel(x, y);
          final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
          if (l > maxLum) maxLum = l;
        }
      }
      gridL[gy * gw + gx] = maxLum;
    }
  }

  _boxBlurGrid(gridL, gw, gh, radius: 2);

  final n = w * h;
  final flatR = Uint8List(n);
  final flatG = Uint8List(n);
  final flatB = Uint8List(n);
  final scaleX = (gw - 1) / math.max(1, w - 1);
  final scaleY = (gh - 1) / math.max(1, h - 1);

  for (int y = 0; y < h; y++) {
    final gyf = y * scaleY;
    final gy0 = gyf.floor();
    final gy1 = math.min(gh - 1, gy0 + 1);
    final fy = gyf - gy0;

    for (int x = 0; x < w; x++) {
      final gxf = x * scaleX;
      final gx0 = gxf.floor();
      final gx1 = math.min(gw - 1, gx0 + 1);
      final fx = gxf - gx0;

      final i00 = gy0 * gw + gx0;
      final i10 = gy0 * gw + gx1;
      final i01 = gy1 * gw + gx0;
      final i11 = gy1 * gw + gx1;

      final bgLum = gridL[i00] * (1.0 - fx) * (1.0 - fy) +
          gridL[i10] * fx * (1.0 - fy) +
          gridL[i01] * (1.0 - fx) * fy +
          gridL[i11] * fx * fy;

      final gain = (240.0 / math.max(64.0, bgLum)).clamp(1.0, 1.55);
      final p = src.getPixel(x, y);
      final rN = (p.r * gain).clamp(0.0, 255.0);
      final gN = (p.g * gain).clamp(0.0, 255.0);
      final bN = (p.b * gain).clamp(0.0, 255.0);
      final lum = 0.299 * rN + 0.587 * gN + 0.114 * bN;

      int toneMap(double ch) {
        if (lum >= 232.0 && (rN - bN).abs() < 22 && (gN - bN).abs() < 22) {
          // Gently brighten only near-white paper without blowing out pale ink
          final t = ((lum - 232.0) / 23.0).clamp(0.0, 1.0);
          return (ch + (250.0 - ch) * (0.35 + 0.45 * t)).round().clamp(0, 255);
        }
        final x01 = ch / 255.0;
        final contrasted = ((x01 - 0.5) * 1.24 + 0.50).clamp(0.0, 1.0);
        return (contrasted * 255.0).round();
      }

      final idx = y * w + x;
      flatR[idx] = toneMap(rN);
      flatG[idx] = toneMap(gN);
      flatB[idx] = toneMap(bN);
    }
  }

  // Thresholded unsharp mask for crisp text edges without amplifying paper grain
  final out = img.Image(width: w, height: h, numChannels: 3);
  int sharpenChannel(int c, int avg) {
    final diff = c - avg;
    if (diff.abs() <= 3) return c;
    return (c + (diff * 0.75).round()).clamp(0, 255);
  }

  for (int y = 0; y < h; y++) {
    final ym = math.max(0, y - 1);
    final yp = math.min(h - 1, y + 1);
    for (int x = 0; x < w; x++) {
      final xm = math.max(0, x - 1);
      final xp = math.min(w - 1, x + 1);
      final idx = y * w + x;
      final top = ym * w + x;
      final bot = yp * w + x;
      final left = y * w + xm;
      final right = y * w + xp;

      final cr = flatR[idx];
      final avgR = (flatR[top] + flatR[bot] + flatR[left] + flatR[right]) >> 2;
      final sr = sharpenChannel(cr, avgR);

      final cg = flatG[idx];
      final avgG = (flatG[top] + flatG[bot] + flatG[left] + flatG[right]) >> 2;
      final sg = sharpenChannel(cg, avgG);

      final cb = flatB[idx];
      final avgB = (flatB[top] + flatB[bot] + flatB[left] + flatB[right]) >> 2;
      final sb = sharpenChannel(cb, avgB);

      out.setPixelRgb(x, y, sr, sg, sb);
    }
  }

  return out;
}

void _boxBlurGrid(Float32List grid, int gw, int gh, {int radius = 2}) {
  final tmp = Float32List(grid.length);
  for (int y = 0; y < gh; y++) {
    for (int x = 0; x < gw; x++) {
      double sum = 0.0;
      int cnt = 0;
      for (int dx = -radius; dx <= radius; dx++) {
        final xx = (x + dx).clamp(0, gw - 1);
        sum += grid[y * gw + xx];
        cnt++;
      }
      tmp[y * gw + x] = sum / cnt;
    }
  }
  for (int y = 0; y < gh; y++) {
    for (int x = 0; x < gw; x++) {
      double sum = 0.0;
      int cnt = 0;
      for (int dy = -radius; dy <= radius; dy++) {
        final yy = (y + dy).clamp(0, gh - 1);
        sum += tmp[yy * gw + x];
        cnt++;
      }
      grid[y * gw + x] = sum / cnt;
    }
  }
}

/// Crisp adaptive B&W scan with local illumination normalization + tight
/// Bradley-Roth local-mean thresholding and anti-aliased edge ramp.
img.Image _applyAdaptiveBwDocumentEnhance(img.Image src) {
  final w = src.width;
  final h = src.height;
  final n = w * h;
  final rawLum = Uint8List(n);

  for (int y = 0; y < h; y++) {
    final rowBase = y * w;
    for (int x = 0; x < w; x++) {
      final p = src.getPixel(x, y);
      rawLum[rowBase + x] =
          (0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255);
    }
  }

  // 1. Estimate local paper background illumination on a ~24x24 grid
  final gw = math.min(24, math.max(8, w ~/ 48));
  final gh = math.min(24, math.max(8, h ~/ 48));
  final gridL = Float32List(gw * gh);
  for (int gy = 0; gy < gh; gy++) {
    final yStart = (gy * h) ~/ gh;
    final yEnd = math.max(yStart + 1, ((gy + 1) * h) ~/ gh);
    for (int gx = 0; gx < gw; gx++) {
      final xStart = (gx * w) ~/ gw;
      final xEnd = math.max(xStart + 1, ((gx + 1) * w) ~/ gw);
      double maxLum = 48.0;
      for (int y = yStart; y < yEnd; y++) {
        final rowBase = y * w;
        for (int x = xStart; x < xEnd; x++) {
          final l = rawLum[rowBase + x].toDouble();
          if (l > maxLum) maxLum = l;
        }
      }
      gridL[gy * gw + gx] = maxLum;
    }
  }
  _boxBlurGrid(gridL, gw, gh, radius: 2);

  // 2. Flatten illumination + build integral image on normalized luminance
  final norm = Uint8List(n);
  final stride = w + 1;
  final integral = Int64List((h + 1) * stride);
  final scaleX = (gw - 1) / math.max(1, w - 1);
  final scaleY = (gh - 1) / math.max(1, h - 1);

  for (int y = 0; y < h; y++) {
    final gyf = y * scaleY;
    final gy0 = gyf.floor();
    final gy1 = math.min(gh - 1, gy0 + 1);
    final fy = gyf - gy0;
    final rowBase = y * w;
    final intCurr = (y + 1) * stride;
    final intPrev = y * stride;
    int rowSum = 0;

    for (int x = 0; x < w; x++) {
      final gxf = x * scaleX;
      final gx0 = gxf.floor();
      final gx1 = math.min(gw - 1, gx0 + 1);
      final fx = gxf - gx0;

      final i00 = gy0 * gw + gx0;
      final i10 = gy0 * gw + gx1;
      final i01 = gy1 * gw + gx0;
      final i11 = gy1 * gw + gx1;
      final bgLum = gridL[i00] * (1.0 - fx) * (1.0 - fy) +
          gridL[i10] * fx * (1.0 - fy) +
          gridL[i01] * (1.0 - fx) * fy +
          gridL[i11] * fx * fy;

      final v =
          ((rawLum[rowBase + x] * 255.0) / math.max(48.0, bgLum))
              .round()
              .clamp(0, 255);
      norm[rowBase + x] = v;
      rowSum += v;
      integral[intCurr + x + 1] = integral[intPrev + x + 1] + rowSum;
    }
  }

  // 3. Tight local adaptive threshold with crisp paper/ink bounds
  final radius = (math.min(w, h) / 48).round().clamp(12, 32);
  final out = img.Image(width: w, height: h, numChannels: 3);

  for (int y = 0; y < h; y++) {
    final y0 = math.max(0, y - radius);
    final y1 = math.min(h - 1, y + radius);
    final r0 = y0 * stride;
    final r1 = (y1 + 1) * stride;
    final rowBase = y * w;

    for (int x = 0; x < w; x++) {
      final v = norm[rowBase + x].toDouble();
      final int bw;
      if (v >= 220.0) {
        bw = 255;
      } else if (v <= 80.0) {
        bw = 0;
      } else {
        final x0 = math.max(0, x - radius);
        final x1 = math.min(w - 1, x + radius);
        final area = (x1 - x0 + 1) * (y1 - y0 + 1);
        final sum = integral[r1 + x1 + 1] -
            integral[r0 + x1 + 1] -
            integral[r1 + x0] +
            integral[r0 + x0];
        final localMean = sum / area;
        final thresh = (localMean * 0.88).clamp(95.0, 210.0);
        final diff = v - thresh;
        if (diff <= -10.0) {
          bw = 0;
        } else if (diff >= 10.0) {
          bw = 255;
        } else {
          bw = (((diff + 10.0) / 20.0) * 255.0).round().clamp(0, 255);
        }
      }
      out.setPixelRgb(x, y, bw, bw, bw);
    }
  }

  return out;
}
