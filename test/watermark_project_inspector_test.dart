import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'FulookWatermarkWidget renders projectName below inspectorName with no background and matching style across all 5 styles',
    (tester) async {
      const inspector = 'KS. Nguyễn Văn An';
      const project = 'Trạm biến áp 110kV';

      for (final rightAligned in [false, true]) {
        for (final showDateTime in [true, false]) {
          for (int style = 0; style <= 4; style++) {
            final settings = SettingsModel(
              watermarkStyle: style,
              showDateTime: showDateTime,
              showInspector: true,
              inspectorName: inspector,
              showProject: true,
              projectName: project,
              stampBgOpacity: 0.0,
            );

            await tester.pumpWidget(
              MaterialApp(
                theme: buildFulookTheme(FulookThemeMode.soft),
                home: Scaffold(
                  body: Center(
                    child: FulookWatermarkWidget(
                      settings: settings,
                      timestamp: DateTime(2026, 12, 8, 10, 30, 0),
                      address: 'Hoàn Kiếm, Hà Nội',
                      rightAligned: rightAligned,
                      maxWidth: 240.0,
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);

            final expectedInspectorText = switch (style) {
              1 => inspector,
              2 => 'NV: $inspector',
              3 => showDateTime ? inspector : 'Kiểm định: $inspector',
              _ => 'Người chụp: $inspector',
            };
            final expectedProjectText =
                style == 1 ? project : 'Dự án: $project';

            final projectFinder = find.text(expectedProjectText);
            expect(projectFinder, findsOneWidget);

            final inspectorFinder = style == 3 && showDateTime
                ? find.textContaining(inspector)
                : find.text(expectedInspectorText);
            expect(inspectorFinder, findsOneWidget);

            // Project must render vertically below inspector
            final inspectorTop = tester.getTopLeft(inspectorFinder).dy;
            final projectTop = tester.getTopLeft(projectFinder).dy;
            expect(
              projectTop,
              greaterThan(inspectorTop),
              reason:
                  'Style $style (showDateTime=$showDateTime, rightAligned=$rightAligned) must place project below inspector',
            );

            // Project must have NO pill/background Container decoration
            final decoratedAncestors = find.ancestor(
              of: projectFinder,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Container &&
                    w.decoration is BoxDecoration &&
                    ((w.decoration! as BoxDecoration).color != null ||
                        (w.decoration! as BoxDecoration).border != null),
              ),
            );
            expect(decoratedAncestors, findsNothing);

            // Typography & shadow parity with inspector
            final projectWidget = tester.widget<Text>(projectFinder);
            final inspectorWidget = tester.widget<Text>(inspectorFinder);
            expect(projectWidget.style?.color, inspectorWidget.style?.color);
            expect(
              projectWidget.style?.fontWeight,
              inspectorWidget.style?.fontWeight,
            );
            expect(
              projectWidget.style?.fontFamily,
              inspectorWidget.style?.fontFamily,
            );
            expect(
              projectWidget.style?.shadows?.length,
              inspectorWidget.style?.shadows?.length,
            );
            if (!(style == 3 && showDateTime)) {
              expect(
                projectWidget.style?.fontSize,
                inspectorWidget.style?.fontSize,
              );
            }
          }
        }
      }
    },
  );
}
