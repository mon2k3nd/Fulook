import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_intro_overlay.dart';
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
        key: UniqueKey(),
        theme: buildFulookTheme(themeMode),
        home: child,
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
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
  group('FulookIntroOverlay', () {
    testWidgets(
      'renders on launch, keeps child mounted, and dismisses cleanly on completion across 320x568 and 396x858',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(396, 858)]) {
          _setViewport(tester, vp);
          bool finishedCalled = false;

          await _pumpNoOverflow(
            tester,
            FulookIntroOverlay(
              key: UniqueKey(),
              onFinished: () => finishedCalled = true,
              child: const Scaffold(
                body: Center(child: Text('CAMERA_READY')),
              ),
            ),
            themeMode: vp.width < 360
                ? FulookThemeMode.soft
                : FulookThemeMode.dark,
          );

          expect(
            find.byKey(const ValueKey('fulook_intro_overlay')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('fulook_intro_logo')),
            findsOneWidget,
          );
          expect(find.text('CAMERA_READY'), findsOneWidget);
          expect(finishedCalled, isFalse);

          // Advance past the 950ms intro duration.
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            find.byKey(const ValueKey('fulook_intro_overlay')),
            findsOneWidget,
          );

          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          expect(
            find.byKey(const ValueKey('fulook_intro_overlay')),
            findsNothing,
          );
          expect(find.text('CAMERA_READY'), findsOneWidget);
          expect(finishedCalled, isTrue);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('tap anywhere skips intro immediately without errors', (
      tester,
    ) async {
      _setViewport(tester, const Size(396, 858));
      bool finishedCalled = false;

      await _pumpNoOverflow(
        tester,
        FulookIntroOverlay(
          onFinished: () => finishedCalled = true,
          child: const Scaffold(
            body: Center(child: Text('CAMERA_READY')),
          ),
        ),
      );

      final overlay = find.byKey(const ValueKey('fulook_intro_overlay'));
      expect(overlay, findsOneWidget);

      await tester.tap(overlay);
      await tester.pump();

      expect(overlay, findsNothing);
      expect(find.text('CAMERA_READY'), findsOneWidget);
      expect(finishedCalled, isTrue);
      expect(FulookIntroOverlay.isCurrentlyShowing, isFalse);
      expect(tester.takeException(), isNull);
    });

    test('maps all 3 themes to dedicated bundled MP4 intro assets on disk', () {
      final expected = <FulookThemeMode, String>{
        FulookThemeMode.soft: 'assets/videos/intro_soft.mp4',
        FulookThemeMode.white: 'assets/videos/intro_white.mp4',
        FulookThemeMode.dark: 'assets/videos/intro_dark.mp4',
      };
      for (final entry in expected.entries) {
        final path = FulookIntroOverlay.assetPathForTheme(entry.key);
        expect(path, entry.value);
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: 'Missing $path');
        expect(file.lengthSync(), greaterThan(50000), reason: 'Empty $path');
      }
    });

    testWidgets(
      'selects the right per-theme MP4 asset and falls back cleanly if video init throws',
      (tester) async {
        for (final mode in FulookThemeMode.values) {
          _setViewport(tester, const Size(396, 858));
          String? requestedAsset;
          bool finishedCalled = false;

          await _pumpNoOverflow(
            tester,
            FulookIntroOverlay(
              key: UniqueKey(),
              videoControllerFactory: (assetPath) {
                requestedAsset = assetPath;
                throw StateError('Simulated decoder unavailable');
              },
              onFinished: () => finishedCalled = true,
              child: const Scaffold(
                body: Center(child: Text('CAMERA_READY')),
              ),
            ),
            themeMode: mode,
          );

          expect(
            requestedAsset,
            FulookIntroOverlay.assetPathForTheme(mode),
            reason: 'Wrong intro video asset requested for $mode',
          );
          expect(FulookIntroOverlay.isCurrentlyShowing, isTrue);
          expect(
            find.byKey(const ValueKey('fulook_intro_logo')),
            findsOneWidget,
          );

          await tester.pump(const Duration(milliseconds: 1050));
          await tester.pump();
          expect(finishedCalled, isTrue);
          expect(FulookIntroOverlay.isCurrentlyShowing, isFalse);
          expect(
            find.byKey(const ValueKey('fulook_intro_overlay')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'skips 9:16 portrait video on unfolded Fold inner screens & tablets so no vertical stripe appears',
      (tester) async {
        expect(
          FulookIntroOverlay.shouldUseVideoForViewport(const Size(396, 858)),
          isTrue,
        );
        expect(
          FulookIntroOverlay.shouldUseVideoForViewport(const Size(416, 657)),
          isTrue,
        );
        expect(
          FulookIntroOverlay.shouldUseVideoForViewport(const Size(816, 616)),
          isFalse,
        );
        expect(
          FulookIntroOverlay.shouldUseVideoForViewport(const Size(616, 816)),
          isFalse,
        );
        expect(
          FulookIntroOverlay.shouldUseVideoForViewport(const Size(752, 835)),
          isFalse,
        );
        expect(
          FulookIntroOverlay.shouldUseVideoForViewport(const Size(1024, 768)),
          isFalse,
        );

        _setViewport(tester, const Size(816, 616));
        bool videoRequested = false;
        await _pumpNoOverflow(
          tester,
          FulookIntroOverlay(
            key: UniqueKey(),
            videoControllerFactory: (_) {
              videoRequested = true;
              throw StateError('Should not request 9:16 portrait video on Fold inner');
            },
            child: const Scaffold(body: Center(child: Text('FOLD_READY'))),
          ),
          themeMode: FulookThemeMode.soft,
        );
        expect(videoRequested, isFalse);
        expect(find.byKey(const ValueKey('fulook_intro_logo')), findsOneWidget);
        expect(find.byKey(const ValueKey('fulook_intro_video')), findsNothing);
        await tester.pump(const Duration(milliseconds: 1050));
        await tester.pump();
        expect(find.byKey(const ValueKey('fulook_intro_overlay')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
