import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/permission_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppStrings.updateFromLanguage(AppLanguage.system, const Locale('vi'));
  });

  tearDown(() {
    AppStrings.updateFromLanguage(AppLanguage.system);
  });

  group('PermissionCoordinator.shouldPromptForPermission', () {
    test('prompts on first launch when never asked before', () {
      expect(
        PermissionCoordinator.shouldPromptForPermission(
          openCount: 1,
          lastAskedOpenCount: null,
        ),
        isTrue,
      );
    });

    test('skips intermediate launches after denial (openCount 2 and 3)', () {
      expect(
        PermissionCoordinator.shouldPromptForPermission(
          openCount: 2,
          lastAskedOpenCount: 1,
        ),
        isFalse,
      );
      expect(
        PermissionCoordinator.shouldPromptForPermission(
          openCount: 3,
          lastAskedOpenCount: 1,
        ),
        isFalse,
      );
    });

    test('re-prompts on 4th launch (every 3rd launch after denial)', () {
      expect(
        PermissionCoordinator.shouldPromptForPermission(
          openCount: 4,
          lastAskedOpenCount: 1,
        ),
        isTrue,
      );
    });

    test('startupPermissionKeys omits Microphone (requested just-in-time for Video)', () {
      expect(
        PermissionCoordinator.startupPermissionKeys,
        containsAll(<String>[
          PermissionCoordinator.permKeyCamera,
          PermissionCoordinator.permKeyLocation,
          PermissionCoordinator.permKeyNotification,
        ]),
      );
      expect(
        PermissionCoordinator.startupPermissionKeys,
        isNot(contains(PermissionCoordinator.permKeyMicrophone)),
      );
    });

    test('onAppLaunched increments persistent open count and syncs lang', () async {
      final first = await PermissionCoordinator.instance.onAppLaunched();
      final second = await PermissionCoordinator.instance.onAppLaunched();
      expect(first, 1);
      expect(second, 2);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getInt(PermissionCoordinator.keyAppOpenCount),
        2,
      );
      expect(
        prefs.getString(AppStrings.keyResolvedLang),
        'vi',
      );
    });
  });

  group('AppStrings.updateFromLanguage', () {
    test('switches cleanly between Vietnamese and English', () async {
      AppStrings.updateFromLanguage(AppLanguage.vi);
      expect(AppStrings.resolvedLangCode, 'vi');
      expect(AppStrings.isVietnamese, isTrue);
      expect(AppStrings.t('Hủy', 'Cancel'), 'Hủy');
      expect(AppStrings.current.languageSystem, 'Theo hệ thống');

      AppStrings.updateFromLanguage(AppLanguage.en);
      expect(AppStrings.resolvedLangCode, 'en');
      expect(AppStrings.isVietnamese, isFalse);
      expect(AppStrings.t('Hủy', 'Cancel'), 'Cancel');
      expect(AppStrings.current.languageSystem, 'System default');

      await AppStrings.syncResolvedLanguageToPrefs();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppStrings.keyResolvedLang), 'en');
    });

    test('resolves AppLanguage.system using provided systemLocale', () {
      AppStrings.updateFromLanguage(AppLanguage.system, const Locale('en', 'US'));
      expect(AppStrings.resolvedLangCode, 'en');
      expect(AppStrings.isVietnamese, isFalse);

      AppStrings.updateFromLanguage(AppLanguage.system, const Locale('vi', 'VN'));
      expect(AppStrings.resolvedLangCode, 'vi');
      expect(AppStrings.isVietnamese, isTrue);
    });
  });
}
