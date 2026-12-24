import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class NativeCameraBindResult {
  const NativeCameraBindResult({
    required this.minZoom,
    required this.maxZoom,
    required this.appliedZoom,
    required this.minEvIndex,
    required this.maxEvIndex,
    required this.evStep,
    required this.previewWidth,
    required this.previewHeight,
    required this.hasFlash,
  });

  final double minZoom;
  final double maxZoom;
  final double appliedZoom;
  final int minEvIndex;
  final int maxEvIndex;
  final double evStep;
  final int previewWidth;
  final int previewHeight;
  final bool hasFlash;
}

/// Direct Kotlin CameraX `PreviewView` bridge so pinch/dial zoom runs natively
/// at 60–120Hz without Flutter Pigeon `ListenableFuture` round-trip stutter.
class NativeCameraService {
  NativeCameraService._();
  static final NativeCameraService instance = NativeCameraService._();

  static const MethodChannel _ch =
      MethodChannel('com.fulook.fulook/native_camera');

  void Function(double zoom)? onNativeZoomChanged;
  void Function(double minZoom, double maxZoom)? onZoomRangeChanged;
  void Function(String message)? onVideoRecordingError;
  VoidCallback? onShutterExposed;
  bool _handlerRegistered = false;

  // Single-flight latest-value coalescer for high-frequency zoom updates so
  // rapid 120–240Hz pinch/dial inputs never queue stale frames on the channel.
  bool _zoomInFlight = false;
  double? _pendingZoom;
  double? _lastSentZoom;
  int _zoomSessionGen = 0;

  // Single-flight latest-value coalescer for live EV slider drags.
  bool _evInFlight = false;
  int? _pendingEvIndex;
  int? _lastSentEvIndex;
  int _evSessionGen = 0;

  void _resetZoomState([double? appliedZoom]) {
    _zoomSessionGen++;
    _zoomInFlight = false;
    _pendingZoom = null;
    _lastSentZoom = appliedZoom;
  }

  void _resetEvState() {
    _evSessionGen++;
    _evInFlight = false;
    _pendingEvIndex = null;
    _lastSentEvIndex = null;
  }

  void ensureHandlerRegistered() {
    if (_handlerRegistered || !Platform.isAndroid) return;
    _handlerRegistered = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onNativeZoomChanged') {
        final z = call.arguments;
        if (z is num) {
          onNativeZoomChanged?.call(z.toDouble());
        }
      } else if (call.method == 'onZoomRangeChanged') {
        final args = call.arguments;
        if (args is Map) {
          final minZ = (args['minZoom'] as num?)?.toDouble();
          final maxZ = (args['maxZoom'] as num?)?.toDouble();
          if (minZ != null &&
              maxZ != null &&
              minZ.isFinite &&
              maxZ.isFinite &&
              minZ > 0) {
            onZoomRangeChanged?.call(minZ, maxZ);
          }
        }
      } else if (call.method == 'onVideoRecordingError') {
        final args = call.arguments;
        final msg = args is Map ? (args['error']?.toString() ?? 'Unknown error') : 'Unknown error';
        onVideoRecordingError?.call(msg);
      } else if (call.method == 'onShutterExposed') {
        onShutterExposed?.call();
      }
    });
  }

  Future<NativeCameraBindResult?> bindCamera({
    required String cameraId,
    required bool isVideoMode,
    required String quality,
    String photoQuality = 'balanced',
    int videoFps = 30,
    bool videoStabilization = true,
    double initialZoom = 1.0,
  }) async {
    ensureHandlerRegistered();
    _resetZoomState();
    _resetEvState();
    final raw = await _ch.invokeMapMethod<String, dynamic>('bindCamera', {
      'cameraId': cameraId,
      'isVideoMode': isVideoMode,
      'quality': quality,
      'photoQuality': photoQuality,
      'videoFps': videoFps,
      'videoStabilization': videoStabilization,
      'initialZoom': initialZoom,
    });
    if (raw == null) return null;
    final res = NativeCameraBindResult(
      minZoom: (raw['minZoom'] as num?)?.toDouble() ?? 1.0,
      maxZoom: (raw['maxZoom'] as num?)?.toDouble() ?? 1.0,
      appliedZoom: (raw['appliedZoom'] as num?)?.toDouble() ?? 1.0,
      minEvIndex: (raw['minEvIndex'] as num?)?.toInt() ?? 0,
      maxEvIndex: (raw['maxEvIndex'] as num?)?.toInt() ?? 0,
      evStep: (raw['evStep'] as num?)?.toDouble() ?? 0.33,
      previewWidth: (raw['previewWidth'] as num?)?.toInt() ?? 1280,
      previewHeight: (raw['previewHeight'] as num?)?.toInt() ?? 720,
      hasFlash: raw['hasFlash'] as bool? ?? false,
    );
    _resetZoomState(res.appliedZoom);
    return res;
  }

  /// Single-flight fire-and-forget zoom update directly to Kotlin CameraX
  /// `CameraControl.setZoomRatio`. Coalesces rapid calls to the latest target
  /// with zero `await` backlog and implicitly cancels any active `animateZoomTo`.
  void setZoomRatio(double zoom, {bool force = false}) {
    if (!zoom.isFinite) return;
    if (!force &&
        !_zoomInFlight &&
        _lastSentZoom != null &&
        (zoom - _lastSentZoom!).abs() < 0.0005) {
      return;
    }
    if (_zoomInFlight) {
      _pendingZoom = zoom;
      return;
    }
    _dispatchZoomRatio(zoom);
  }

  void _dispatchZoomRatio(double zoom) {
    final gen = _zoomSessionGen;
    _zoomInFlight = true;
    _lastSentZoom = zoom;
    unawaited(
      _ch.invokeMethod<void>('setZoomRatio', {'zoom': zoom}).then(
        (_) => _onZoomDispatched(gen),
        onError: (_) => _onZoomDispatched(gen),
      ),
    );
  }

  void _onZoomDispatched(int gen) {
    if (gen != _zoomSessionGen) return;
    _zoomInFlight = false;
    final next = _pendingZoom;
    _pendingZoom = null;
    if (next != null &&
        (_lastSentZoom == null || (next - _lastSentZoom!).abs() >= 0.0005)) {
      _dispatchZoomRatio(next);
    }
  }

  /// Smooth native Choreographer/ValueAnimator log-space zoom transition on
  /// Kotlin CameraX (for tap-to-zoom stops like 0.5x / 1x / 2x / 5x / 10x).
  /// Kotlin emits throttled `onNativeZoomChanged` updates to sync Flutter UI.
  void animateZoomTo(double zoom, {int durationMs = 220}) {
    if (!zoom.isFinite) return;
    _pendingZoom = null;
    _lastSentZoom = null;
    unawaited(
      _ch.invokeMethod<void>('animateZoomTo', {
        'zoom': zoom,
        'durationMs': durationMs,
      }).catchError((_) {}),
    );
  }

  /// Cancels any active native `animateZoomTo` animator immediately (e.g., on
  /// pinch or zoom-dial touch start before the first delta arrives).
  void cancelZoomAnimation() {
    _pendingZoom = null;
    _lastSentZoom = null;
    unawaited(
      _ch.invokeMethod<void>('cancelZoomAnimation').catchError((_) {}),
    );
  }

  Future<void> setFlashMode(String mode) async {
    try {
      await _ch.invokeMethod<void>('setFlashMode', {'mode': mode});
    } catch (_) {}
  }

  Future<void> setFocusPoint(double nx, double ny, {bool lock = false}) async {
    try {
      await _ch.invokeMethod<void>('setFocusPoint', {
        'nx': nx,
        'ny': ny,
        'lock': lock,
      });
    } catch (_) {}
  }

  Future<void> clearFocusPoint() async {
    try {
      await _ch.invokeMethod<void>('clearFocusPoint');
    } catch (_) {}
  }

  Future<void> setExposureOffsetIndex(int index) async {
    if (!_evInFlight && _lastSentEvIndex == index) return;
    if (_evInFlight) {
      _pendingEvIndex = index;
      return;
    }
    _dispatchExposureOffsetIndex(index);
  }

  void _dispatchExposureOffsetIndex(int index) {
    final gen = _evSessionGen;
    _evInFlight = true;
    _lastSentEvIndex = index;
    unawaited(
      _ch.invokeMethod<void>('setExposureOffset', {'index': index}).then(
        (_) => _onEvDispatched(gen),
        onError: (_) => _onEvDispatched(gen),
      ),
    );
  }

  void _onEvDispatched(int gen) {
    if (gen != _evSessionGen) return;
    _evInFlight = false;
    final next = _pendingEvIndex;
    _pendingEvIndex = null;
    if (next != null && next != _lastSentEvIndex) {
      _dispatchExposureOffsetIndex(next);
    }
  }

  Future<String?> takePicture() async {
    return _ch.invokeMethod<String>('takePicture');
  }

  int? _lastLockedVideoQuarterTurns;
  int? get lastLockedVideoQuarterTurns => _lastLockedVideoQuarterTurns;

  Future<bool> startVideoRecording({required bool enableAudio}) async {
    _lastLockedVideoQuarterTurns = null;
    final res = await _ch.invokeMethod<dynamic>('startVideoRecording', {
      'enableAudio': enableAudio,
    });
    if (res is Map) {
      final q = res['quarterTurns'];
      if (q is int) _lastLockedVideoQuarterTurns = q;
      return res['started'] == true;
    }
    return res == true;
  }

  Future<bool> pauseVideoRecording() async {
    final res = await _ch.invokeMethod<bool>('pauseVideoRecording');
    return res ?? false;
  }

  Future<bool> resumeVideoRecording() async {
    final res = await _ch.invokeMethod<bool>('resumeVideoRecording');
    return res ?? false;
  }

  Future<String?> stopVideoRecording() async {
    _lastLockedVideoQuarterTurns = null;
    return _ch.invokeMethod<String>('stopVideoRecording');
  }

  Future<void> unbindAll() async {
    _lastLockedVideoQuarterTurns = null;
    _resetZoomState();
    _resetEvState();
    try {
      await _ch.invokeMethod<void>('unbindAll');
    } catch (_) {}
  }
}
