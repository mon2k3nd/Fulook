import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'fold_layout_policy.dart';

/// Real-time status of a Jetpack WindowManager `WindowAreaCapability`.
enum WindowAreaCapabilityStatus {
  unsupported,
  unavailable,
  available,
  active;

  static WindowAreaCapabilityStatus fromWire(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'available':
        return WindowAreaCapabilityStatus.available;
      case 'active':
        return WindowAreaCapabilityStatus.active;
      case 'unavailable':
        return WindowAreaCapabilityStatus.unavailable;
      default:
        return WindowAreaCapabilityStatus.unsupported;
    }
  }

  bool get isSupported => this != WindowAreaCapabilityStatus.unsupported;
  bool get isUsableNow =>
      this == WindowAreaCapabilityStatus.available ||
      this == WindowAreaCapabilityStatus.active;
}

/// Independent capabilities for both Jetpack WindowArea operations.
@immutable
class WindowAreaCapabilities {
  const WindowAreaCapabilities({
    this.presentOnArea = WindowAreaCapabilityStatus.unsupported,
    this.transferToArea = WindowAreaCapabilityStatus.unsupported,
    this.rearDisplayWidthPx = 0,
    this.rearDisplayHeightPx = 0,
    this.hasRearDisplayArea = false,
  });

  static const WindowAreaCapabilities unsupportedAll = WindowAreaCapabilities();

  /// `WindowAreaCapability.Operation.OPERATION_PRESENT_ON_AREA`
  final WindowAreaCapabilityStatus presentOnArea;

  /// `WindowAreaCapability.Operation.OPERATION_TRANSFER_ACTIVITY_TO_AREA`
  final WindowAreaCapabilityStatus transferToArea;

  final int rearDisplayWidthPx;
  final int rearDisplayHeightPx;
  final bool hasRearDisplayArea;

  bool get canPresentDualPreview => presentOnArea.isUsableNow;
  bool get canTransferRearSelfie => transferToArea.isUsableNow;
  bool get hasAnyUsableExternalDisplay =>
      canPresentDualPreview || canTransferRearSelfie;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is WindowAreaCapabilities &&
            other.presentOnArea == presentOnArea &&
            other.transferToArea == transferToArea &&
            other.rearDisplayWidthPx == rearDisplayWidthPx &&
            other.rearDisplayHeightPx == rearDisplayHeightPx &&
            other.hasRearDisplayArea == hasRearDisplayArea;
  }

  @override
  int get hashCode => Object.hash(
        presentOnArea,
        transferToArea,
        rearDisplayWidthPx,
        rearDisplayHeightPx,
        hasRearDisplayArea,
      );
}

/// Explicit state machine for external display sessions (Spec Section G.3).
enum ExternalSessionPhase {
  idle,
  requesting,
  presenting,
  transferred,
  closing,
}

/// Clean, non-sensitive display payload sent to the outer screen during
/// `OPERATION_PRESENT_ON_AREA`. NEVER carries GPS, address, gallery, or notes.
@immutable
class DualPreviewPresentationState {
  const DualPreviewPresentationState({
    this.mirrored = true,
    this.countdownSeconds = 0,
    this.aspectRatio = 4.0 / 3.0,
    this.privacyBlanked = false,
    this.headerLabel = 'FULOOK • XEM TRƯỚC',
    this.promptLabel = 'Nhìn vào ống kính',
  });

  final bool mirrored;
  final int countdownSeconds;
  final double aspectRatio;
  final bool privacyBlanked;
  final String headerLabel;
  final String promptLabel;

  Map<String, dynamic> toWire() => <String, dynamic>{
        'mirrored': mirrored,
        'countdownSeconds': countdownSeconds,
        'aspectRatio': aspectRatio,
        'privacyBlanked': privacyBlanked,
        'headerLabel': headerLabel,
        'promptLabel': promptLabel,
      };
}

/// Camera state snapshot preserved across Rear Camera Selfie transfer so
/// exiting restores the user's exact previous lens/zoom/flash/mode state.
@immutable
class SavedCameraStateBeforeTransfer {
  const SavedCameraStateBeforeTransfer({
    required this.wasFrontCamera,
    required this.zoomRatio,
    required this.flashModeName,
    this.cameraModeName = 'photo',
  });

  final bool wasFrontCamera;
  final double zoomRatio;
  final String flashModeName;
  final String cameraModeName;
}

/// Native platform abstraction for Jetpack WindowManager `FoldingFeature` and
/// `WindowAreaController` so business logic is 100% testable without OEM hacks.
abstract class ExternalDisplayAdapter {
  Stream<WindowAreaCapabilities> get capabilitiesStream;
  Stream<List<FoldFeatureData>> get foldingFeaturesStream;
  Stream<String> get sessionEventsStream;

  Future<WindowAreaCapabilities> queryCapabilities();
  Future<bool> startDualPreview(DualPreviewPresentationState state);
  Future<void> updateDualPreview(DualPreviewPresentationState state);
  Future<void> stopDualPreview({bool blankImmediately = true});
  Future<bool> startRearSelfieTransfer();
  Future<void> stopRearSelfieTransfer();
  void dispose();
}

/// Production Android adapter bridged to Kotlin `FoldableWindowBridge.kt`.
///
/// Strictly reports honest OS capabilities — NEVER fakes or simulates
/// `WindowAreaController` support in release or non-Android environments.
class MethodChannelExternalDisplayAdapter implements ExternalDisplayAdapter {
  MethodChannelExternalDisplayAdapter();

  static const MethodChannel _windowAreaCh =
      MethodChannel('com.fulook.fulook/window_area');
  static const EventChannel _foldEventCh =
      EventChannel('com.fulook.fulook/foldable_window');
  static const EventChannel _areaEventCh =
      EventChannel('com.fulook.fulook/window_area_events');

  final StreamController<WindowAreaCapabilities> _capCtrl =
      StreamController<WindowAreaCapabilities>.broadcast();
  final StreamController<List<FoldFeatureData>> _foldCtrl =
      StreamController<List<FoldFeatureData>>.broadcast();
  final StreamController<String> _sessionEvtCtrl =
      StreamController<String>.broadcast();

  StreamSubscription<dynamic>? _foldSub;
  StreamSubscription<dynamic>? _areaSub;
  bool _started = false;
  bool _disposed = false;

  void _ensureListening() {
    if (_started || _disposed || !Platform.isAndroid) return;
    _started = true;
    try {
      _foldSub = _foldEventCh.receiveBroadcastStream().listen(
        (dynamic event) {
          if (_disposed || event is! Map) return;
          final dpr = (event['density'] as num?)?.toDouble() ?? 1.0;
          final rawFeatures = event['features'] as List<dynamic>?;
          _foldCtrl.add(
            FoldFeatureData.fromNativeList(
              rawFeatures,
              devicePixelRatio: dpr,
            ),
          );
        },
        onError: (_) {},
      );
    } catch (_) {}

    try {
      _areaSub = _areaEventCh.receiveBroadcastStream().listen(
        (dynamic event) {
          if (_disposed || event is! Map) return;
          final type = event['type']?.toString() ?? 'capabilities';
          if (type == 'session_event') {
            final evt = event['event']?.toString() ?? '';
            if (evt.isNotEmpty) _sessionEvtCtrl.add(evt);
            return;
          }
          _capCtrl.add(_parseCapabilities(event));
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  WindowAreaCapabilities _parseCapabilities(Map<dynamic, dynamic> map) {
    return WindowAreaCapabilities(
      presentOnArea:
          WindowAreaCapabilityStatus.fromWire(map['presentStatus']?.toString()),
      transferToArea: WindowAreaCapabilityStatus.fromWire(
          map['transferStatus']?.toString()),
      rearDisplayWidthPx: (map['rearWidthPx'] as num?)?.toInt() ?? 0,
      rearDisplayHeightPx: (map['rearHeightPx'] as num?)?.toInt() ?? 0,
      hasRearDisplayArea: map['hasRearDisplayArea'] == true,
    );
  }

  @override
  Stream<WindowAreaCapabilities> get capabilitiesStream {
    _ensureListening();
    return _capCtrl.stream;
  }

  @override
  Stream<List<FoldFeatureData>> get foldingFeaturesStream {
    _ensureListening();
    return _foldCtrl.stream;
  }

  @override
  Stream<String> get sessionEventsStream {
    _ensureListening();
    return _sessionEvtCtrl.stream;
  }

  @override
  Future<WindowAreaCapabilities> queryCapabilities() async {
    _ensureListening();
    if (!Platform.isAndroid) return WindowAreaCapabilities.unsupportedAll;
    try {
      final raw = await _windowAreaCh
          .invokeMapMethod<String, dynamic>('getCapabilities');
      if (raw == null) return WindowAreaCapabilities.unsupportedAll;
      final parsed = _parseCapabilities(raw);
      if (!_disposed) _capCtrl.add(parsed);
      return parsed;
    } catch (_) {
      return WindowAreaCapabilities.unsupportedAll;
    }
  }

  @override
  Future<bool> startDualPreview(DualPreviewPresentationState state) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _windowAreaCh.invokeMethod<bool>(
        'startDualPreview',
        state.toWire(),
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> updateDualPreview(DualPreviewPresentationState state) async {
    if (!Platform.isAndroid) return;
    try {
      await _windowAreaCh.invokeMethod<void>(
        'updateDualPreview',
        state.toWire(),
      );
    } catch (_) {}
  }

  @override
  Future<void> stopDualPreview({bool blankImmediately = true}) async {
    if (!Platform.isAndroid) return;
    try {
      await _windowAreaCh.invokeMethod<void>('stopDualPreview', {
        'blankImmediately': blankImmediately,
      });
    } catch (_) {}
  }

  @override
  Future<bool> startRearSelfieTransfer() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok =
          await _windowAreaCh.invokeMethod<bool>('startRearSelfieTransfer');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopRearSelfieTransfer() async {
    if (!Platform.isAndroid) return;
    try {
      await _windowAreaCh.invokeMethod<void>('stopRearSelfieTransfer');
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_foldSub?.cancel());
    unawaited(_areaSub?.cancel());
    unawaited(_capCtrl.close());
    unawaited(_foldCtrl.close());
    unawaited(_sessionEvtCtrl.close());
  }
}

/// Coordinates Dual Screen Preview (`OPERATION_PRESENT_ON_AREA`) and Rear
/// Camera Selfie (`OPERATION_TRANSFER_ACTIVITY_TO_AREA`) with a strict,
/// race-free state machine:
/// `Idle -> Requesting -> Presenting | Transferred -> Closing -> Idle`.
class ExternalPreviewCoordinator extends ChangeNotifier {
  ExternalPreviewCoordinator({
    ExternalDisplayAdapter? adapter,
    this.requestTimeout = const Duration(seconds: 12),
  }) : _adapter = adapter ?? MethodChannelExternalDisplayAdapter();

  final ExternalDisplayAdapter _adapter;
  final Duration requestTimeout;

  WindowAreaCapabilities _capabilities = WindowAreaCapabilities.unsupportedAll;
  List<FoldFeatureData> _nativeFoldingFeatures = const [];
  ExternalSessionPhase _phase = ExternalSessionPhase.idle;
  DualPreviewPresentationState _presentationState =
      const DualPreviewPresentationState();
  SavedCameraStateBeforeTransfer? _savedBeforeTransfer;
  bool _rearSelfieMirrored = true;
  String? _lastErrorCode;
  int _opGeneration = 0;

  StreamSubscription<WindowAreaCapabilities>? _capSub;
  StreamSubscription<List<FoldFeatureData>>? _foldSub;
  StreamSubscription<String>? _evtSub;
  bool _initialized = false;
  bool _disposed = false;

  WindowAreaCapabilities get capabilities => _capabilities;
  List<FoldFeatureData> get nativeFoldingFeatures => _nativeFoldingFeatures;
  ExternalSessionPhase get phase => _phase;
  DualPreviewPresentationState get presentationState => _presentationState;
  SavedCameraStateBeforeTransfer? get savedBeforeTransfer =>
      _savedBeforeTransfer;
  bool get rearSelfieMirrored => _rearSelfieMirrored;
  String? get lastErrorCode => _lastErrorCode;

  bool get isDualPreviewActive => _phase == ExternalSessionPhase.presenting;
  bool get isRearSelfieActive => _phase == ExternalSessionPhase.transferred;
  bool get isBusy =>
      _phase == ExternalSessionPhase.requesting ||
      _phase == ExternalSessionPhase.closing;

  bool get canShowDualPreviewControl =>
      _capabilities.canPresentDualPreview || isDualPreviewActive;
  bool get canShowRearSelfieControl =>
      _capabilities.canTransferRearSelfie || isRearSelfieActive;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    _capSub = _adapter.capabilitiesStream.listen(_onCapabilitiesUpdated);
    _foldSub = _adapter.foldingFeaturesStream.listen((features) {
      if (_disposed) return;
      _nativeFoldingFeatures = features;
      notifyListeners();
    });
    _evtSub = _adapter.sessionEventsStream.listen(_onNativeSessionEvent);

    final initial = await _adapter.queryCapabilities();
    if (!_disposed) {
      _onCapabilitiesUpdated(initial);
    }
  }

  void _onCapabilitiesUpdated(WindowAreaCapabilities next) {
    if (_disposed) return;
    final prev = _capabilities;
    _capabilities = next;

    // If an active session loses hardware capability (e.g. user folds phone
    // shut or OS revokes window area), cleanly transition back to idle.
    if (_phase == ExternalSessionPhase.presenting &&
        next.presentOnArea != WindowAreaCapabilityStatus.active &&
        next.presentOnArea != WindowAreaCapabilityStatus.available) {
      _phase = ExternalSessionPhase.idle;
      _lastErrorCode = 'dual_preview_ended';
    } else if (_phase == ExternalSessionPhase.transferred &&
        next.transferToArea != WindowAreaCapabilityStatus.active &&
        next.transferToArea != WindowAreaCapabilityStatus.available) {
      _phase = ExternalSessionPhase.idle;
      _lastErrorCode = 'rear_selfie_ended';
    }

    if (prev != next || _lastErrorCode != null) {
      notifyListeners();
    }
  }

  void _onNativeSessionEvent(String event) {
    if (_disposed) return;
    switch (event) {
      case 'present_started':
        _phase = ExternalSessionPhase.presenting;
        _lastErrorCode = null;
        notifyListeners();
        break;
      case 'present_ended':
      case 'present_failed':
        if (_phase == ExternalSessionPhase.presenting ||
            _phase == ExternalSessionPhase.requesting ||
            _phase == ExternalSessionPhase.closing) {
          _phase = ExternalSessionPhase.idle;
          if (event == 'present_failed') {
            _lastErrorCode = 'present_failed';
          }
          notifyListeners();
        }
        break;
      case 'transfer_started':
        _phase = ExternalSessionPhase.transferred;
        _lastErrorCode = null;
        notifyListeners();
        break;
      case 'transfer_ended':
      case 'transfer_failed':
        if (_phase == ExternalSessionPhase.transferred ||
            _phase == ExternalSessionPhase.requesting ||
            _phase == ExternalSessionPhase.closing) {
          _phase = ExternalSessionPhase.idle;
          if (event == 'transfer_failed') {
            _lastErrorCode = 'transfer_failed';
          }
          notifyListeners();
        }
        break;
    }
  }

  void clearError() {
    if (_lastErrorCode == null) return;
    _lastErrorCode = null;
    notifyListeners();
  }

  void toggleRearSelfieMirror() {
    _rearSelfieMirrored = !_rearSelfieMirrored;
    notifyListeners();
  }

  /// Toggles Dual Screen Preview (`OPERATION_PRESENT_ON_AREA`).
  ///
  /// Guards against double-tap races, closes Rear Selfie first if active, and
  /// never pretends to succeed when capability is unavailable/unsupported.
  Future<bool> toggleDualPreview({
    required double aspectRatio,
    int countdownSeconds = 0,
    bool mirrored = true,
    String headerLabel = 'FULOOK • XEM TRƯỚC',
    String promptLabel = 'Nhìn vào ống kính',
  }) async {
    if (_disposed || isBusy) return false;
    if (_phase == ExternalSessionPhase.presenting) {
      await stopDualPreview();
      return true;
    }
    return startDualPreview(
      DualPreviewPresentationState(
        mirrored: mirrored,
        countdownSeconds: countdownSeconds,
        aspectRatio: aspectRatio,
        privacyBlanked: false,
        headerLabel: headerLabel,
        promptLabel: promptLabel,
      ),
    );
  }

  Future<bool> startDualPreview(DualPreviewPresentationState state) async {
    if (_disposed || isBusy) return false;
    if (!_capabilities.canPresentDualPreview) {
      _lastErrorCode = _capabilities.presentOnArea ==
              WindowAreaCapabilityStatus.unavailable
          ? 'present_unavailable'
          : 'present_unsupported';
      notifyListeners();
      return false;
    }
    if (_phase == ExternalSessionPhase.transferred) {
      await stopRearSelfie();
      if (_disposed) return false;
    }

    final gen = ++_opGeneration;
    _phase = ExternalSessionPhase.requesting;
    _presentationState = state;
    _lastErrorCode = null;
    notifyListeners();

    bool ok = false;
    try {
      ok = await _adapter.startDualPreview(state).timeout(
            requestTimeout,
            onTimeout: () => false,
          );
    } catch (_) {
      ok = false;
    }
    if (_disposed || gen != _opGeneration) return false;

    if (ok) {
      _phase = ExternalSessionPhase.presenting;
      _lastErrorCode = null;
    } else {
      unawaited(_adapter.stopDualPreview(blankImmediately: true));
      _phase = ExternalSessionPhase.idle;
      _lastErrorCode = 'present_denied_or_failed';
    }
    notifyListeners();
    return ok;
  }

  Future<void> updateDualPreviewState({
    bool? mirrored,
    int? countdownSeconds,
    double? aspectRatio,
    bool? privacyBlanked,
    String? headerLabel,
    String? promptLabel,
  }) async {
    if (_disposed) return;
    final next = DualPreviewPresentationState(
      mirrored: mirrored ?? _presentationState.mirrored,
      countdownSeconds: countdownSeconds ?? _presentationState.countdownSeconds,
      aspectRatio: aspectRatio ?? _presentationState.aspectRatio,
      privacyBlanked: privacyBlanked ?? _presentationState.privacyBlanked,
      headerLabel: headerLabel ?? _presentationState.headerLabel,
      promptLabel: promptLabel ?? _presentationState.promptLabel,
    );
    _presentationState = next;
    if (_phase == ExternalSessionPhase.presenting) {
      await _adapter.updateDualPreview(next);
    }
  }

  Future<void> stopDualPreview({bool blankImmediately = true}) async {
    if (_disposed) return;
    if (_phase != ExternalSessionPhase.presenting &&
        _phase != ExternalSessionPhase.requesting) {
      return;
    }
    final gen = ++_opGeneration;
    _phase = ExternalSessionPhase.closing;
    notifyListeners();
    try {
      await _adapter.stopDualPreview(blankImmediately: blankImmediately);
    } catch (_) {}
    if (_disposed || gen != _opGeneration) return;
    _phase = ExternalSessionPhase.idle;
    notifyListeners();
  }

  /// Starts Rear Camera Selfie (`OPERATION_TRANSFER_ACTIVITY_TO_AREA`).
  ///
  /// - Blocks cleanly if video is actively recording (Spec Section G.3).
  /// - Automatically closes active Dual Screen Preview first and waits for
  ///   completion before starting Activity transfer (mutual exclusion).
  Future<bool> startRearSelfie({
    required bool isRecordingVideo,
    required SavedCameraStateBeforeTransfer currentCameraState,
  }) async {
    if (_disposed || isBusy) return false;
    if (_phase == ExternalSessionPhase.transferred) return true;
    if (isRecordingVideo) {
      _lastErrorCode = 'recording_blocks_transfer';
      notifyListeners();
      return false;
    }
    if (!_capabilities.canTransferRearSelfie) {
      _lastErrorCode = _capabilities.transferToArea ==
              WindowAreaCapabilityStatus.unavailable
          ? 'transfer_unavailable'
          : 'transfer_unsupported';
      notifyListeners();
      return false;
    }

    // Mutual exclusion: always close presentation before transfer.
    if (_phase == ExternalSessionPhase.presenting) {
      await stopDualPreview(blankImmediately: true);
      if (_disposed) return false;
    }

    final gen = ++_opGeneration;
    _savedBeforeTransfer = currentCameraState;
    _phase = ExternalSessionPhase.requesting;
    _lastErrorCode = null;
    notifyListeners();

    bool ok = false;
    try {
      ok = await _adapter.startRearSelfieTransfer().timeout(
            requestTimeout,
            onTimeout: () => false,
          );
    } catch (_) {
      ok = false;
    }
    if (_disposed || gen != _opGeneration) return false;

    if (ok) {
      _phase = ExternalSessionPhase.transferred;
      _lastErrorCode = null;
    } else {
      unawaited(_adapter.stopRearSelfieTransfer());
      _phase = ExternalSessionPhase.idle;
      _lastErrorCode = 'transfer_denied_or_failed';
    }
    notifyListeners();
    return ok;
  }

  /// Idempotently closes Rear Camera Selfie transfer and returns the saved
  /// camera snapshot so the caller can restore lens/zoom/flash.
  Future<SavedCameraStateBeforeTransfer?> stopRearSelfie() async {
    if (_disposed) return null;
    final saved = _savedBeforeTransfer;
    if (_phase != ExternalSessionPhase.transferred &&
        _phase != ExternalSessionPhase.requesting) {
      _savedBeforeTransfer = null;
      return saved;
    }
    final gen = ++_opGeneration;
    _phase = ExternalSessionPhase.closing;
    notifyListeners();
    try {
      await _adapter.stopRearSelfieTransfer();
    } catch (_) {}
    if (_disposed || gen != _opGeneration) return saved;
    _phase = ExternalSessionPhase.idle;
    _savedBeforeTransfer = null;
    notifyListeners();
    return saved;
  }

  /// Immediately blanks and closes external presentation when leaving the
  /// camera (Gallery, Share, Settings, permission loss, screen lock, pause) so
  /// sensitive content NEVER leaks onto the subject's outer display.
  Future<void> enterPrivacyCurtain() async {
    if (_disposed) return;
    if (_phase == ExternalSessionPhase.presenting ||
        _phase == ExternalSessionPhase.requesting) {
      await updateDualPreviewState(privacyBlanked: true);
      await stopDualPreview(blankImmediately: true);
    }
  }

  /// Idempotently terminates any active external session.
  Future<void> closeAllSessions() async {
    if (_disposed) return;
    if (_phase == ExternalSessionPhase.presenting) {
      await stopDualPreview(blankImmediately: true);
    } else if (_phase == ExternalSessionPhase.transferred) {
      await stopRearSelfie();
    } else if (_phase == ExternalSessionPhase.requesting) {
      _opGeneration += 1;
      try {
        await _adapter.stopDualPreview(blankImmediately: true);
      } catch (_) {}
      try {
        await _adapter.stopRearSelfieTransfer();
      } catch (_) {}
      if (!_disposed) {
        _phase = ExternalSessionPhase.idle;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_capSub?.cancel());
    unawaited(_foldSub?.cancel());
    unawaited(_evtSub?.cancel());
    if (_phase == ExternalSessionPhase.presenting) {
      unawaited(_adapter.stopDualPreview(blankImmediately: true));
    } else if (_phase == ExternalSessionPhase.transferred) {
      unawaited(_adapter.stopRearSelfieTransfer());
    }
    _adapter.dispose();
    super.dispose();
  }
}

/// Strictly test-only fake adapter for verifying all 4 Jetpack WindowArea
/// capability matrices (`none`, `present-only`, `transfer-only`, `both`),
/// mid-request transitions, denials, and privacy curtains without real OEM hardware.
@visibleForTesting
class FakeExternalDisplayAdapter implements ExternalDisplayAdapter {
  FakeExternalDisplayAdapter({
    WindowAreaCapabilities initialCapabilities =
        WindowAreaCapabilities.unsupportedAll,
    this.shouldApprovePresent = true,
    this.shouldApproveTransfer = true,
    this.requestDelay = Duration.zero,
  }) : _current = initialCapabilities;

  WindowAreaCapabilities _current;
  bool shouldApprovePresent;
  bool shouldApproveTransfer;
  Duration requestDelay;

  final List<String> callLog = <String>[];
  DualPreviewPresentationState? lastPresentationState;
  bool isBlanked = false;

  final StreamController<WindowAreaCapabilities> _capCtrl =
      StreamController<WindowAreaCapabilities>.broadcast();
  final StreamController<List<FoldFeatureData>> _foldCtrl =
      StreamController<List<FoldFeatureData>>.broadcast();
  final StreamController<String> _evtCtrl = StreamController<String>.broadcast();

  void emitCapabilities(WindowAreaCapabilities next) {
    _current = next;
    if (!_capCtrl.isClosed) _capCtrl.add(next);
  }

  void emitFoldingFeatures(List<FoldFeatureData> features) {
    if (!_foldCtrl.isClosed) _foldCtrl.add(features);
  }

  void emitSessionEvent(String event) {
    if (!_evtCtrl.isClosed) _evtCtrl.add(event);
  }

  @override
  Stream<WindowAreaCapabilities> get capabilitiesStream => _capCtrl.stream;

  @override
  Stream<List<FoldFeatureData>> get foldingFeaturesStream => _foldCtrl.stream;

  @override
  Stream<String> get sessionEventsStream => _evtCtrl.stream;

  @override
  Future<WindowAreaCapabilities> queryCapabilities() async => _current;

  @override
  Future<bool> startDualPreview(DualPreviewPresentationState state) async {
    callLog.add('startDualPreview');
    lastPresentationState = state;
    isBlanked = state.privacyBlanked;
    if (requestDelay > Duration.zero) {
      await Future<void>.delayed(requestDelay);
    }
    if (!shouldApprovePresent || !_current.canPresentDualPreview) {
      return false;
    }
    _current = WindowAreaCapabilities(
      presentOnArea: WindowAreaCapabilityStatus.active,
      transferToArea: _current.transferToArea,
      rearDisplayWidthPx: _current.rearDisplayWidthPx,
      rearDisplayHeightPx: _current.rearDisplayHeightPx,
      hasRearDisplayArea: _current.hasRearDisplayArea,
    );
    emitCapabilities(_current);
    return true;
  }

  @override
  Future<void> updateDualPreview(DualPreviewPresentationState state) async {
    callLog.add('updateDualPreview(blank=${state.privacyBlanked},cd=${state.countdownSeconds})');
    lastPresentationState = state;
    isBlanked = state.privacyBlanked;
  }

  @override
  Future<void> stopDualPreview({bool blankImmediately = true}) async {
    callLog.add('stopDualPreview(blank=$blankImmediately)');
    if (blankImmediately) isBlanked = true;
    if (_current.presentOnArea == WindowAreaCapabilityStatus.active) {
      _current = WindowAreaCapabilities(
        presentOnArea: WindowAreaCapabilityStatus.available,
        transferToArea: _current.transferToArea,
        rearDisplayWidthPx: _current.rearDisplayWidthPx,
        rearDisplayHeightPx: _current.rearDisplayHeightPx,
        hasRearDisplayArea: _current.hasRearDisplayArea,
      );
      emitCapabilities(_current);
    }
  }

  @override
  Future<bool> startRearSelfieTransfer() async {
    callLog.add('startRearSelfieTransfer');
    if (requestDelay > Duration.zero) {
      await Future<void>.delayed(requestDelay);
    }
    if (!shouldApproveTransfer || !_current.canTransferRearSelfie) {
      return false;
    }
    _current = WindowAreaCapabilities(
      presentOnArea: _current.presentOnArea,
      transferToArea: WindowAreaCapabilityStatus.active,
      rearDisplayWidthPx: _current.rearDisplayWidthPx,
      rearDisplayHeightPx: _current.rearDisplayHeightPx,
      hasRearDisplayArea: _current.hasRearDisplayArea,
    );
    emitCapabilities(_current);
    return true;
  }

  @override
  Future<void> stopRearSelfieTransfer() async {
    callLog.add('stopRearSelfieTransfer');
    if (_current.transferToArea == WindowAreaCapabilityStatus.active) {
      _current = WindowAreaCapabilities(
        presentOnArea: _current.presentOnArea,
        transferToArea: WindowAreaCapabilityStatus.available,
        rearDisplayWidthPx: _current.rearDisplayWidthPx,
        rearDisplayHeightPx: _current.rearDisplayHeightPx,
        hasRearDisplayArea: _current.hasRearDisplayArea,
      );
      emitCapabilities(_current);
    }
  }

  @override
  void dispose() {
    unawaited(_capCtrl.close());
    unawaited(_foldCtrl.close());
    unawaited(_evtCtrl.close());
  }
}
