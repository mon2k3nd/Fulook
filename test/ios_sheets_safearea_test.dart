import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/report_modal.dart';
import 'package:fulook/services/app_update_service.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/camera/camera_hud_widgets.dart';
import 'package:fulook/widgets/settings/app_update_screen.dart';
import 'package:fulook/widgets/stamp_studio/custom_map_pin_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const List<String> _mockChannels = [
  'com.fulook.fulook/camera_lens',
  'com.fulook.fulook/compass',
  'com.fulook.fulook/gnss',
  'com.fulook.fulook/level',
  'com.fulook.fulook/env',
  'com.fulook.fulook/environment',
  'com.fulook.fulook/orientation',
  'com.fulook.fulook/integrity',
  'com.fulook.fulook/network',
  'com.fulook.fulook/app_update',
  'plugins.flutter.io/path_provider',
];

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    for (final ch in _mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async {
        if (ch == 'com.fulook.fulook/network') return true;
        if (ch == 'plugins.flutter.io/path_provider') return '.';
        if (ch == 'com.fulook.fulook/app_update' &&
            call.method == 'getAppBuildInfo') {
          return {
            'versionName': '1.0.5',
            'versionCode': 15,
            'installerPackage': 'com.apple.AppStore',
          };
        }
        return null;
      });
    }
    AppUpdateService.instance.debugResetForTest();
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() async {
    AppUpdateService.instance.debugResetForTest();
    SettingsController.instance.debugResetForTest();
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in _mockChannels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('iOS sheets SafeArea, keyboard & swipe-back polish', () {
    testWidgets(
      'QuickSurveyNoteSheet places SafeArea inside colored sheet, avoids double keyboard padding, and supports next/done + tap-outside unfocus',
      (tester) async {
        _setViewport(tester, const Size(393, 852));

        Widget buildHarness({
          required EdgeInsets padding,
          required EdgeInsets viewInsets,
        }) {
          return MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(393, 852),
                padding: padding,
                viewPadding: padding,
                viewInsets: viewInsets,
              ),
              child: Scaffold(
                resizeToAvoidBottomInset: false,
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: QuickSurveyNoteSheet(onSaved: () {}),
                ),
              ),
            ),
          );
        }

        // 1. Face ID iPhone portrait, keyboard closed: colored Container extends flush to bottom (no 34pt gap).
        await tester.pumpWidget(
          buildHarness(
            padding: const EdgeInsets.only(top: 59, bottom: 34),
            viewInsets: EdgeInsets.zero,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        final sheetFinder = find.byType(QuickSurveyNoteSheet);
        final sheetContainerFinder = find
            .descendant(of: sheetFinder, matching: find.byType(Container))
            .first;
        final safeAreaFinder = find.descendant(
          of: sheetContainerFinder,
          matching: find.byType(SafeArea),
        );
        expect(safeAreaFinder, findsOneWidget);
        expect(tester.widget<SafeArea>(safeAreaFinder).top, isFalse);
        expect(tester.widget<SafeArea>(safeAreaFinder).bottom, isTrue);
        expect(tester.getRect(sheetContainerFinder).bottom, closeTo(852.0, 0.1));

        // Check TextField actions & keyboard flow
        final fields = find.descendant(
          of: sheetFinder,
          matching: find.byType(TextField),
        );
        expect(fields, findsNWidgets(2));
        final projectField = tester.widget<TextField>(fields.at(0));
        final noteField = tester.widget<TextField>(fields.at(1));
        expect(projectField.textInputAction, TextInputAction.next);
        expect(noteField.textInputAction, TextInputAction.done);

        await tester.tap(fields.at(0));
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, isNotNull);

        // Submitting "next" moves focus to the field-note TextField
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();
        expect(noteField.focusNode?.hasFocus, isTrue);

        // Submitting "done" dismisses keyboard focus
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(noteField.focusNode?.hasFocus, isFalse);

        // Re-focus and verify tapping outside unfocuses
        await tester.tap(fields.at(1));
        await tester.pump();
        expect(noteField.focusNode?.hasFocus, isTrue);
        await tester.tapAt(const Offset(20, 20));
        await tester.pump();
        expect(noteField.focusNode?.hasFocus, isFalse);

        // 2. Keyboard open: SafeArea disables bottom inset so there is no double padding.
        await tester.pumpWidget(
          buildHarness(
            padding: const EdgeInsets.only(top: 59, bottom: 34),
            viewInsets: const EdgeInsets.only(bottom: 336),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.widget<SafeArea>(safeAreaFinder).bottom, isFalse);
        expect(tester.getRect(sheetContainerFinder).bottom, closeTo(852.0, 0.1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CustomMapPinPickerSheet extends edge-to-edge under Home Indicator and avoids double keyboard padding',
      (tester) async {
        _setViewport(tester, const Size(393, 852));

        Future<void> openSheet({
          required EdgeInsets padding,
          required EdgeInsets viewInsets,
        }) async {
          late BuildContext hostCtx;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildFulookTheme(FulookThemeMode.soft),
              builder: (context, child) => MediaQuery(
                data: MediaQueryData(
                  size: const Size(393, 852),
                  padding: padding,
                  viewPadding: padding,
                  viewInsets: viewInsets,
                ),
                child: child!,
              ),
              home: Builder(
                builder: (ctx) {
                  hostCtx = ctx;
                  return const Scaffold(body: SizedBox.expand());
                },
              ),
            ),
          );
          await tester.pump();
          // Open modal sheet inside MediaQuery-wrapped MaterialApp
          // ignore: unawaited_futures
          showCustomMapPinPickerSheet(hostCtx);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }

        // Keyboard closed with 34pt Home Indicator inset
        await openSheet(
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          viewInsets: EdgeInsets.zero,
        );
        final sheetFinder = find.byKey(
          const ValueKey('custom_map_pin_picker_sheet'),
        );
        expect(sheetFinder, findsOneWidget);
        expect(tester.getRect(sheetFinder).bottom, closeTo(852.0, 0.1));

        final safeAreaFinder = find.descendant(
          of: sheetFinder,
          matching: find.byType(SafeArea),
        );
        expect(safeAreaFinder, findsOneWidget);
        expect(tester.widget<SafeArea>(safeAreaFinder).top, isFalse);
        expect(tester.widget<SafeArea>(safeAreaFinder).bottom, isTrue);
        expect(tester.takeException(), isNull);

        // Close and reopen with keyboard open (336pt) + non-zero padding.bottom
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        await openSheet(
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          viewInsets: const EdgeInsets.only(bottom: 336),
        );
        expect(sheetFinder, findsOneWidget);
        expect(tester.getRect(sheetFinder).bottom, closeTo(852.0, 0.1));
        expect(tester.widget<SafeArea>(safeAreaFinder).bottom, isFalse);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'AppVersionUpdateScreen applies landscape SafeArea and bottom MediaQuery padding to ListView',
      (tester) async {
        // Portrait Face ID iPhone
        _setViewport(tester, const Size(393, 852));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(393, 852),
                padding: EdgeInsets.only(top: 59, bottom: 34),
                viewPadding: EdgeInsets.only(top: 59, bottom: 34),
              ),
              child: AppVersionUpdateScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final listView = tester.widget<ListView>(find.byType(ListView));
        expect(listView.padding, const EdgeInsets.fromLTRB(16, 16, 16, 66));
        expect(tester.takeException(), isNull);

        // Landscape iPhone with Dynamic Island left/right insets (59pt) + 21pt bottom
        _setViewport(tester, const Size(852, 393));
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(852, 393),
                padding: EdgeInsets.only(left: 59, right: 59, bottom: 21),
                viewPadding: EdgeInsets.only(left: 59, right: 59, bottom: 21),
              ),
              child: AppVersionUpdateScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final landscapeList = tester.widget<ListView>(find.byType(ListView));
        expect(
          landscapeList.padding,
          const EdgeInsets.fromLTRB(16, 16, 16, 53),
        );
        final listRect = tester.getRect(find.byType(ListView));
        expect(listRect.left, closeTo(59.0, 0.1));
        expect(listRect.right, closeTo(852.0 - 59.0, 0.1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'OfflineReportModal configures PopScope for iOS swipe-back and preserves Pro modal navigation',
      (tester) async {
        _setViewport(tester, const Size(393, 852));
        await ProService.instance.setProStatus(true);
        addTearDown(() => ProService.instance.setProStatus(false));

        late BuildContext hostCtx;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            home: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const Scaffold(body: Center(child: Text('Host')));
              },
            ),
          ),
        );
        await tester.pump();

        final modalFuture = showOfflineReportModal(
          hostCtx,
          projectName: 'PRJ-IOS',
          items: const [],
        );
        await tester.pumpAndSettle();

        expect(find.byType(OfflineReportModal), findsOneWidget);
        final popScope = tester.widget<PopScope<dynamic>>(
          find.descendant(
            of: find.byType(OfflineReportModal),
            matching: find.byWidgetPredicate((w) => w is PopScope),
          ),
        );
        expect(popScope.canPop, Platform.isIOS);

        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(await modalFuture, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
