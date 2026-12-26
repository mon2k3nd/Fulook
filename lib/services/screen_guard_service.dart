import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pro_service.dart';

/// Coordinates native screenshot & screen-recording protection across Android
/// (`FLAG_SECURE`) and iOS (secure `UITextField` window layer + capture shield).
///
/// Policy:
/// - Free users (`!ProService.instance.isPro`): screen capture is blocked across
///   the app so Pro live previews (Mini-Map, sensors, stamp styles) cannot be
///   screenshotted to bypass Pro.
/// - Pro users (`ProService.instance.isPro`): screen capture is unlocked live.
class ScreenGuardService {
  ScreenGuardService._();

  static final ScreenGuardService instance = ScreenGuardService._();

  static const MethodChannel _channel = MethodChannel(
    'com.fulook.fulook/camera_lens',
  );

  bool _started = false;
  bool? _lastSentSecure;

  @visibleForTesting
  bool? debugForceSupportedPlatform;

  bool get _isSupportedPlatform =>
      debugForceSupportedPlatform ??
      (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  /// Whether screenshot protection should currently be enforced.
  bool get shouldProtectScreen => !ProService.instance.isPro;

  /// Begins listening to [ProService] and synchronizes the native guard state.
  void start() {
    if (!_started) {
      _started = true;
      ProService.instance.addListener(_onProChanged);
    }
    unawaited(syncNow(force: true));
  }

  /// Stops listening to [ProService] (primarily for tests).
  @visibleForTesting
  void resetForTesting() {
    if (_started) {
      ProService.instance.removeListener(_onProChanged);
      _started = false;
    }
    _lastSentSecure = null;
    debugForceSupportedPlatform = null;
  }

  void _onProChanged() {
    unawaited(syncNow());
  }

  /// Pushes the active guard flag to native Android / iOS.
  Future<void> syncNow({bool force = false}) async {
    if (!_isSupportedPlatform) return;
    final desired = shouldProtectScreen;
    if (!force && _lastSentSecure == desired) return;
    _lastSentSecure = desired;
    try {
      await _channel.invokeMethod<void>('setGlobalScreenGuard', {
        'secure': desired,
      });
    } on MissingPluginException {
      // Safe no-op in headless widget/unit tests.
    } catch (_) {}
  }
}
