import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_onboarding_sheet.dart';
import 'package:material_ui/material_ui.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpNoOverflow(
  WidgetTester tester,
  Widget child, {
  FulookThemeMode themeMode = FulookThemeMode.soft,
}) async {
  final errors = <FlutterErrorDetails>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details);
  try {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildFulookTheme(themeMode),
        home: child,
      ),
    );
    await tester.pumpAndSettle();
  } finally {
    FlutterError.onError = prev;
  }
  expect(
    errors,
    isEmpty,
    reason: errors.map((e) => e.exceptionAsString()).join('\n'),
  );
}

void main() {
  group('FulookOnboardingDialog', () {
    const viewports = <Size>[
      Size(320, 480), // Flip cover
      Size(396, 858), // Standard phone
      Size(768, 900), // Unfolded Fold
    ];

    for (final vp in viewports) {
      testWidgets(
        'renders and advances through all 5 slides without overflow on ${vp.width.toInt()}x${vp.height.toInt()}',
        (tester) async {
          _setViewport(tester, vp);

          await _pumpNoOverflow(
            tester,
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showFulookOnboarding(context),
                    child: const Text('OPEN_ONBOARDING'),
                  ),
                ),
              ),
            ),
            themeMode: vp.width < 360
                ? FulookThemeMode.soft
                : FulookThemeMode.dark,
          );

          await tester.tap(find.text('OPEN_ONBOARDING'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('fulook_onboarding_dialog')),
            findsOneWidget,
          );

          const expectedTitles = <String>[
            'Tem GPS & Cao độ 0m',
            'Chống giả mạo SHA-256',
            'Scan Tài liệu',
            'So sánh Trước–Sau',
            'Bản đồ Offline & Thư viện',
          ];

          for (int i = 0; i < expectedTitles.length; i++) {
            expect(find.text('${i + 1}/5'), findsOneWidget);
            expect(find.text(expectedTitles[i]), findsOneWidget);
            expect(tester.takeException(), isNull);

            final nextBtn = find.byKey(const ValueKey('onboarding_next_btn'));
            expect(nextBtn, findsOneWidget);
            expect(
              find.text(i == expectedTitles.length - 1 ? 'Bắt đầu' : 'Tiếp'),
              findsOneWidget,
            );

            await tester.tap(nextBtn);
            await tester.pumpAndSettle();
          }

          expect(
            find.byKey(const ValueKey('fulook_onboarding_dialog')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('coach marks step through all targets on 3 viewports', (
      tester,
    ) async {
      for (final vp in viewports) {
        _setViewport(tester, vp);
        final keys = List.generate(4, (_) => GlobalKey());
        bool finished = false;
        await _pumpNoOverflow(
          tester,
          Scaffold(
            key: UniqueKey(),
            body: Stack(
              children: [
                Positioned(
                  left: 10,
                  top: 40,
                  child: SizedBox(key: keys[0], width: 80, height: 40),
                ),
                Positioned(
                  right: 10,
                  top: vp.height / 2,
                  child: SizedBox(key: keys[1], width: 120, height: 40),
                ),
                Positioned(
                  left: vp.width / 2 - 30,
                  bottom: 100,
                  child: SizedBox(key: keys[2], width: 60, height: 60),
                ),
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: SizedBox(key: keys[3], width: 50, height: 50),
                ),
                Positioned.fill(
                  child: FulookCoachMarksOverlay(
                    onFinish: () => finished = true,
                    steps: [
                      for (int i = 0; i < 4; i++)
                        CoachMarkStep(
                          targetKey: keys[i],
                          title: 'T$i',
                          description: 'D$i',
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
        for (int i = 0; i < 4; i++) {
          expect(find.text('T$i'), findsOneWidget);
          expect(find.text('${i + 1}/4'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('coach_next_btn')));
          await tester.pumpAndSettle();
        }
        expect(finished, isTrue);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('skip button dismisses dialog immediately', (tester) async {
      _setViewport(tester, const Size(396, 858));

      await _pumpNoOverflow(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showFulookOnboarding(context),
                child: const Text('OPEN_ONBOARDING'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN_ONBOARDING'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('fulook_onboarding_dialog')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('onboarding_skip_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('fulook_onboarding_dialog')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'coach marks auto-scroll to off-screen target in scrollable list',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final topKey = GlobalKey();
        final offscreenKey = GlobalKey();
        bool finished = false;

        await _pumpNoOverflow(
          tester,
          Scaffold(
            body: Stack(
              children: [
                SingleChildScrollView(
                  child: Column(
                    children: [
                      SizedBox(key: topKey, width: 200, height: 60),
                      const SizedBox(height: 1400),
                      SizedBox(
                        key: offscreenKey,
                        width: 220,
                        height: 60,
                        child: const Text('OFFSCREEN_TARGET'),
                      ),
                      const SizedBox(height: 200),
                    ],
                  ),
                ),
                Positioned.fill(
                  child: FulookCoachMarksOverlay(
                    onFinish: () => finished = true,
                    steps: [
                      CoachMarkStep(
                        targetKey: topKey,
                        title: 'Top',
                        description: 'Top desc',
                      ),
                      CoachMarkStep(
                        targetKey: offscreenKey,
                        title: 'Bottom',
                        description: 'Bottom desc',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        expect(find.text('Top'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('coach_next_btn')));
        await tester.pumpAndSettle();

        expect(find.text('Bottom'), findsOneWidget);
        final targetTop = tester.getTopLeft(find.byKey(offscreenKey)).dy;
        expect(targetTop, greaterThanOrEqualTo(0.0));
        expect(targetTop, lessThan(858.0));

        await tester.tap(find.byKey(const ValueKey('coach_next_btn')));
        await tester.pumpAndSettle();
        expect(finished, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'coach marks update spotlight & card when top banner shifts layout',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final targetKey = GlobalKey();
        final showBanner = ValueNotifier<bool>(false);
        addTearDown(showBanner.dispose);

        await _pumpNoOverflow(
          tester,
          Scaffold(
            body: Stack(
              children: [
                Column(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: showBanner,
                      builder: (_, show, _) => SizedBox(height: show ? 64 : 0),
                    ),
                    const SizedBox(height: 40),
                    SizedBox(key: targetKey, width: 160, height: 48),
                  ],
                ),
                Positioned.fill(
                  child: FulookCoachMarksOverlay(
                    onFinish: () {},
                    steps: [
                      CoachMarkStep(
                        targetKey: targetKey,
                        title: 'AdShift',
                        description: 'Tracks banner shift',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        final cardTopBefore =
            tester.getTopLeft(find.byKey(const ValueKey('coach_mark_card'))).dy;

        showBanner.value = true;
        await tester.pumpAndSettle();

        final cardTopAfter =
            tester.getTopLeft(find.byKey(const ValueKey('coach_mark_card'))).dy;
        expect(cardTopAfter - cardTopBefore, closeTo(64.0, 2.0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
