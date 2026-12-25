import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';
import 'daily_reminder_service.dart';

/// Coordinates upfront permission requests on first launch and polite
/// every-3rd-launch retries when a permission was previously denied.
class PermissionCoordinator {
  PermissionCoordinator._();

  static final PermissionCoordinator instance = PermissionCoordinator._();

  static const String keyAppOpenCount = 'fulook_app_open_count_v1';
  static const String _keyLastAskedPrefix = 'fulook_perm_last_asked_';
  static const int retryLaunchInterval = 3;

  static const String permKeyNotification = 'notification';
  static const String permKeyCamera = 'camera';
  static const String permKeyLocation = 'location';
  static const String permKeyMicrophone = 'microphone';

  /// Permission keys requested on app startup. Microphone is intentionally
  /// omitted here and requested just-in-time when the user switches to Video.
  @visibleForTesting
  static const List<String> startupPermissionKeys = <String>[
    permKeyCamera,
    permKeyLocation,
    permKeyNotification,
  ];

  bool _startupInFlight = false;

  /// Increments the persistent app open counter (`fulook_app_open_count_v1`).
  Future<int> onAppLaunched() async {
    final prefs = await SharedPreferences.getInstance();
    final next = (prefs.getInt(keyAppOpenCount) ?? 0) + 1;
    await prefs.setInt(keyAppOpenCount, next);
    await AppStrings.syncResolvedLanguageToPrefs();
    return next;
  }

  /// Returns `true` when a missing permission should be requested on [openCount].
  ///
  /// Prompts on first launch (`openCount <= 1` or [lastAskedOpenCount] is null),
  /// then skips intermediate launches and re-asks every [retryLaunchInterval]
  /// launches (`openCount - lastAskedOpenCount >= 3`).
  @visibleForTesting
  static bool shouldPromptForPermission({
    required int openCount,
    required int? lastAskedOpenCount,
  }) {
    if (lastAskedOpenCount == null) return true;
    if (openCount <= 1) return false;
    return (openCount - lastAskedOpenCount) >= retryLaunchInterval;
  }

  /// Requests Camera, Location, and Notification permissions using smart retry
  /// pacing. Microphone is requested just-in-time when entering Video mode so
  /// first-launch users aren't interrupted by an unneeded audio prompt.
  Future<void> requestStartupPermissions(BuildContext context) async {
    if (_startupInFlight) return;
    _startupInFlight = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      var openCount = prefs.getInt(keyAppOpenCount) ?? 0;
      if (openCount <= 0) {
        openCount = 1;
        await prefs.setInt(keyAppOpenCount, openCount);
      }

      // 1. Standard runtime permissions (Camera, Location, Notification).
      final entries = <(String key, Permission perm)>[
        (permKeyCamera, Permission.camera),
        (permKeyLocation, Permission.locationWhenInUse),
        (permKeyNotification, Permission.notification),
      ];

      final toRequest = <Permission>[];
      final permanentlyDenied = <String>[];

      for (final (key, perm) in entries) {
        final status = await perm.status;
        if (status.isGranted || status.isLimited) continue;

        final lastAsked = prefs.getInt('$_keyLastAskedPrefix$key');
        if (!shouldPromptForPermission(
          openCount: openCount,
          lastAskedOpenCount: lastAsked,
        )) {
          continue;
        }

        await prefs.setInt('$_keyLastAskedPrefix$key', openCount);
        if (status.isPermanentlyDenied) {
          permanentlyDenied.add(key);
        } else {
          toRequest.add(perm);
        }
      }

      final permByKey = <Permission, String>{
        for (final (key, perm) in entries) perm: key,
      };
      if (toRequest.isNotEmpty) {
        if (!kIsWeb && Platform.isIOS) {
          // Request sequentially on iOS: concurrent permission_handler requests
          // race inside PermissionManager.m and stack system dialogs, causing
          // Location to auto-fail as denied on first launch.
          for (final perm in toRequest) {
            final status = await perm.request();
            final key = permByKey[perm];
            if (key != null &&
                status.isPermanentlyDenied &&
                !permanentlyDenied.contains(key)) {
              permanentlyDenied.add(key);
            }
          }
        } else {
          final results = await toRequest.request();
          results.forEach((perm, status) {
            final key = permByKey[perm];
            if (key != null &&
                status.isPermanentlyDenied &&
                !permanentlyDenied.contains(key)) {
              permanentlyDenied.add(key);
            }
          });
        }
      }

      // Handle permanently denied permissions independently so none are dropped.
      if (permanentlyDenied.contains(permKeyNotification) && context.mounted) {
        final s = AppStrings.current;
        final open = await _showRationaleDialog(
          context,
          title: s.permNotificationTitle,
          body: s.permNotificationSettingsBody,
          confirmLabel: s.openSettings,
        );
        if (open) {
          await DailyReminderService.instance.openNotificationSettings();
        }
      }
      if ((permanentlyDenied.contains(permKeyCamera) ||
              permanentlyDenied.contains(permKeyLocation)) &&
          context.mounted) {
        final s = AppStrings.current;
        final isCam = permanentlyDenied.contains(permKeyCamera);
        final open = await _showRationaleDialog(
          context,
          title: isCam ? s.permCameraTitle : s.permLocationTitle,
          body: isCam ? s.permCameraBody : s.permLocationBody,
          confirmLabel: s.openSettings,
        );
        if (open) {
          await openAppSettings();
        }
      }

      await DailyReminderService.instance.refreshAndReschedule();
    } catch (e) {
      debugPrint('PermissionCoordinator.requestStartupPermissions error: $e');
    } finally {
      _startupInFlight = false;
    }
  }

  Future<bool> _showRationaleDialog(
    BuildContext context, {
    required String title,
    required String body,
    required String confirmLabel,
  }) async {
    final s = AppStrings.current;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(s.later),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
    return result == true;
  }
}
