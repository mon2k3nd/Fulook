import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  testWidgets('FulookApp defaults to Soft Daylight (#FFFFFF) and switches live themes',
      (WidgetTester tester) async {
    await tester.pumpWidget(const FulookApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(FulookApp), findsOneWidget);

    // Default theme is Soft Daylight (#FFFFFF) and clean offline watermark defaults
    final defaults = SettingsController.instance.settings;
    expect(defaults.showWatermark, isTrue);
    expect(defaults.projectName, isEmpty);
    expect(defaults.inspectorName, isEmpty);
    expect(defaults.showProject, isFalse);
    expect(defaults.showInspector, isFalse);
    expect(defaults.compassHudBackground, isFalse);
    expect(defaults.offlineMode, isTrue);
    expect(defaults.colorFilter, CameraFilterPreset.none);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final softColors = materialApp.theme?.extension<FulookColors>();
    expect(softColors, isNotNull);
    expect(softColors!.bgChrome, const Color(0xFFFFFFFF));
    expect(softColors.sky, Colors.white);
    expect(softColors.shutterCore, Colors.white);
    expect(softColors.isDark, isFalse);

    // Live switch to Crisp White (#FFFFFF)
    await tester.runAsync(() => SettingsController.instance.updateSettings(
          themeMode: FulookThemeMode.white,
        ));
    await tester.pump(const Duration(milliseconds: 100));
    final whiteApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(whiteApp.theme?.extension<FulookColors>()?.bgChrome, const Color(0xFFFFFFFF));

    // Live switch to Soft Dark (#0E141B) with crisp white accents
    await tester.runAsync(() => SettingsController.instance.updateSettings(
          themeMode: FulookThemeMode.dark,
        ));
    await tester.pump(const Duration(milliseconds: 100));
    final darkApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(darkApp.theme?.extension<FulookColors>()?.bgChrome, const Color(0xFF0E141B));
    expect(darkApp.theme?.extension<FulookColors>()?.sky, Colors.white);
    expect(darkApp.theme?.extension<FulookColors>()?.isDark, isTrue);
  });
}
