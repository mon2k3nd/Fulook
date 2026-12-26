import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/foldable/external_preview_coordinator.dart';
import 'package:fulook/foldable/fold_layout_policy.dart';
import 'package:fulook/foldable/session_review_store.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('FoldLayoutPolicy — full device, posture, hinge & font-scale matrix', () {
    test('regular phones and narrow portrait windows preserve phonePortrait layout', () {
      const phoneSizes = <Size>[
        Size(320, 568),
        Size(360, 840), // Fold8 Ultra cover portrait (1080x2520 @3x)
        Size(396, 858), // Standard phone Reference.webp
        Size(412, 652), // Fold8 cover portrait (1248x1972 @3x)
        Size(400, 800), // Narrow split-screen
        Size(583, 800), // Below hysteresis exit threshold
      ];
      for (final sz in phoneSizes) {
        final d = FoldLayoutPolicy.compute(
          FoldLayoutInput(windowSize: sz),
        );
        expect(
          d.kind,
          FoldLayoutKind.phonePortrait,
          reason: 'Expected phonePortrait for $sz, got ${d.kind}',
        );
        expect(d.isRegularPhonePortrait, isTrue);
        expect(d.usesFoldV2Shell, isFalse);
      }
    });

    test('16dp hysteresis around 600dp prevents jitter at 599/600/601dp', () {
      final at599Fresh = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(599, 800),
          wasWideSplitActive: false,
        ),
      );
      expect(at599Fresh.kind, FoldLayoutKind.phonePortrait);

      final at600Enter = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(600, 800),
          wasWideSplitActive: false,
        ),
      );
      expect(at600Enter.kind, FoldLayoutKind.unfoldedFlatPortrait);

      final at599StillIn = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(599, 800),
          wasWideSplitActive: true,
        ),
      );
      expect(at599StillIn.kind, FoldLayoutKind.unfoldedFlatPortrait);

      final at584StillIn = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(584, 800),
          wasWideSplitActive: true,
        ),
      );
      expect(at584StillIn.kind, FoldLayoutKind.unfoldedFlatPortrait);

      final at583Exit = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(583, 800),
          wasWideSplitActive: true,
        ),
      );
      expect(at583Exit.kind, FoldLayoutKind.phonePortrait);
    });

    test('wide unfolded flat screens (Fold8, Ultra, 600x800, 720x800, 820x620) split cleanly with >=48dp divider & zero overlap', () {
      const wideSizes = <Size>[
        Size(600, 800),
        Size(800, 600),
        Size(720, 800),
        Size(800, 720),
        Size(820, 620),
        Size(620, 820),
        Size(816, 616), // Fold8 inner (2448x1848 @3x)
        Size(752, 835), // Ultra inner (2256x2504 @3x)
      ];
      for (final sz in wideSizes) {
        for (final side in FoldPanelSide.values) {
          final d = FoldLayoutPolicy.compute(
            FoldLayoutInput(
              windowSize: sz,
              viewPadding: const EdgeInsets.fromLTRB(8, 24, 8, 16),
              preferredPanelSide: side,
            ),
          );
          expect(d.isSideBySide, isTrue, reason: '$sz / $side');
          expect(d.canDragDivider, isTrue, reason: '$sz / $side');
          expect(d.panelRect.width, greaterThanOrEqualTo(FoldLayoutPolicy.minPanelWidth - 0.1));
          expect(d.cameraRect.width, greaterThanOrEqualTo(FoldLayoutPolicy.minCameraWidth - 0.1));
          expect(d.dividerHitRect.width, greaterThanOrEqualTo(48.0));

          // Non-overlapping panel and camera regions
          final overlap = d.panelRect.intersect(d.cameraRect);
          expect(overlap.width <= 0.0 || overlap.height <= 0.0, isTrue,
              reason: 'Panel ${d.panelRect} overlapped camera ${d.cameraRect} on $sz / $side');

          // Both strictly inside safeRect
          expect(d.panelRect.left, greaterThanOrEqualTo(d.safeRect.left - 0.1));
          expect(d.panelRect.right, lessThanOrEqualTo(d.safeRect.right + 0.1));
          expect(d.cameraRect.left, greaterThanOrEqualTo(d.safeRect.left - 0.1));
          expect(d.cameraRect.right, lessThanOrEqualTo(d.safeRect.right + 0.1));

          // Side placement respected
          if (side == FoldPanelSide.left) {
            expect(d.panelRect.right, lessThanOrEqualTo(d.cameraRect.left));
          } else {
            expect(d.cameraRect.right, lessThanOrEqualTo(d.panelRect.left));
          }
        }
      }
    });

    test('Book Mode splits strictly at REAL vertical hinge bounds (0dp, 20dp, off-center 40/60) and disables divider drag', () {
      final hingeConfigs = <(String, Rect)>[
        ('0dp fold line', const Rect.fromLTRB(400, 0, 400, 800)),
        ('20dp physical hinge', const Rect.fromLTRB(390, 0, 410, 800)),
        ('off-center 40/60 hinge', const Rect.fromLTRB(310, 0, 330, 800)),
      ];
      for (final (name, hingeBounds) in hingeConfigs) {
        final d = FoldLayoutPolicy.compute(
          FoldLayoutInput(
            windowSize: const Size(800, 800),
            foldingFeatures: [
              FoldFeatureData(
                bounds: hingeBounds,
                orientation: FoldFeatureOrientation.vertical,
                state: FoldFeatureState.halfOpened,
                isSeparating: true,
                occlusionType: hingeBounds.width > 0
                    ? FoldFeatureOcclusion.full
                    : FoldFeatureOcclusion.none,
              ),
            ],
          ),
        );
        expect(d.kind, FoldLayoutKind.bookMode, reason: name);
        expect(d.canDragDivider, isFalse, reason: name);
        expect(d.hingeAvoidRect, isNotNull, reason: name);
        // Default panelSide is right (Camera on left, Controls/Review on right).
        // Neither camera nor panel ever touches the hinge avoidance zone.
        expect(d.cameraRect.right, lessThanOrEqualTo(hingeBounds.left - 12.0 + 0.1),
            reason: '$name camera right=${d.cameraRect.right} vs hingeLeft=${hingeBounds.left}');
        expect(d.panelRect.left, greaterThanOrEqualTo(hingeBounds.right + 12.0 - 0.1),
            reason: '$name panel left=${d.panelRect.left} vs hingeRight=${hingeBounds.right}');

        // Swapped left-handed Book Mode also clears hinge strictly on both sides.
        final dLeft = FoldLayoutPolicy.compute(
          FoldLayoutInput(
            windowSize: const Size(800, 800),
            preferredPanelSide: FoldPanelSide.left,
            foldingFeatures: [
              FoldFeatureData(
                bounds: hingeBounds,
                orientation: FoldFeatureOrientation.vertical,
                state: FoldFeatureState.halfOpened,
                isSeparating: true,
                occlusionType: hingeBounds.width > 0
                    ? FoldFeatureOcclusion.full
                    : FoldFeatureOcclusion.none,
              ),
            ],
          ),
        );
        expect(dLeft.panelRect.right, lessThanOrEqualTo(hingeBounds.left - 12.0 + 0.1));
        expect(dLeft.cameraRect.left, greaterThanOrEqualTo(hingeBounds.right + 12.0 - 0.1));
      }
    });

    test('Tabletop Mode splits across horizontal hinge with 35-42% bottom recent pane and compact strip when short', () {
      final normalTabletop = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(800, 720),
          foldingFeatures: [
            FoldFeatureData(
              bounds: Rect.fromLTRB(0, 350, 800, 370),
              orientation: FoldFeatureOrientation.horizontal,
              state: FoldFeatureState.halfOpened,
              isSeparating: true,
              occlusionType: FoldFeatureOcclusion.full,
            ),
          ],
        ),
      );
      expect(normalTabletop.kind, FoldLayoutKind.tabletopMode);
      expect(normalTabletop.canDragDivider, isFalse);
      expect(normalTabletop.topHalfRect.bottom, lessThanOrEqualTo(350 - 12.0 + 0.1));
      expect(normalTabletop.bottomHalfRect.top, greaterThanOrEqualTo(370 + 12.0 - 0.1));
      final recentFrac = normalTabletop.bottomLeftRect.width /
          normalTabletop.bottomHalfRect.width;
      expect(recentFrac, inInclusiveRange(0.35, 0.425));
      expect(normalTabletop.useCompactStrip, isFalse);

      // Short bottom half switches automatically to compact thumbnail strip
      final shortTabletop = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(720, 500),
          foldingFeatures: [
            FoldFeatureData(
              bounds: Rect.fromLTRB(0, 260, 720, 270),
              orientation: FoldFeatureOrientation.horizontal,
              state: FoldFeatureState.halfOpened,
              isSeparating: true,
              occlusionType: FoldFeatureOcclusion.none,
            ),
          ],
        ),
      );
      expect(shortTabletop.kind, FoldLayoutKind.tabletopMode);
      expect(shortTabletop.useCompactStrip, isTrue);
    });

    test('Cover landscape right (01) vs left (12) and Rear Selfie (07) resolve accurately', () {
      final landRight = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(840, 360),
          isLandscapeLeftHold: false,
        ),
      );
      expect(landRight.kind, FoldLayoutKind.coverLandscapeRight);

      final landLeft = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(840, 360),
          isLandscapeLeftHold: true,
        ),
      );
      expect(landLeft.kind, FoldLayoutKind.coverLandscapeLeft);

      final rearSelfie = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(412, 652),
          isRearSelfieTransferred: true,
        ),
      );
      expect(rearSelfie.kind, FoldLayoutKind.rearSelfieOuter);
    });

    test('Large font scale 2.0 switches Quick Settings grid to 1-column list cleanly', () {
      final normalFont = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(820, 620),
          textScaleFactor: 1.0,
        ),
      );
      expect(normalFont.quickPanelColumns, 2);

      final hugeFont = FoldLayoutPolicy.compute(
        const FoldLayoutInput(
          windowSize: Size(820, 620),
          textScaleFactor: 2.0,
        ),
      );
      expect(hugeFont.quickPanelColumns, 1);
    });

    test('fromDisplayFeatures and fromNativeList parse vertical/horizontal folds accurately', () {
      final parsedFlutter = FoldFeatureData.fromDisplayFeatures(const [
        ui.DisplayFeature(
          bounds: Rect.fromLTRB(390, 0, 410, 800),
          type: ui.DisplayFeatureType.hinge,
          state: ui.DisplayFeatureState.postureHalfOpened,
        ),
      ]);
      expect(parsedFlutter, hasLength(1));
      expect(parsedFlutter.first.isVertical, isTrue);
      expect(parsedFlutter.first.isHalfOpened, isTrue);
      expect(parsedFlutter.first.isOccluding, isTrue);

      final parsedNative = FoldFeatureData.fromNativeList(
        const [
          {
            'left': 0,
            'top': 900,
            'right': 2400,
            'bottom': 960,
            'orientation': 'horizontal',
            'state': 'half_opened',
            'occlusionType': 'full',
            'isSeparating': true,
          },
        ],
        devicePixelRatio: 3.0,
      );
      expect(parsedNative, hasLength(1));
      expect(parsedNative.first.isHorizontal, isTrue);
      expect(parsedNative.first.bounds.top, closeTo(300.0, 0.01));
      expect(parsedNative.first.bounds.bottom, closeTo(320.0, 0.01));
    });
  });

  group('SessionReviewStore — rapid capture, stable pin, ghost & deletion safety', () {
    test('starts empty, tracks 20 captures, keeps pinned #2 stable & increments +N badge', () {
      final store = SessionReviewStore(sessionId: 'test_sess');
      expect(store.isEmpty, isTrue);

      final first = store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 9, 0),
        tempFilePath: '/tmp/p1.jpg',
        locationTitle: 'Ba Đình',
        locationSubtitle: 'Hà Nội · 26 tháng 12',
      );
      store.markSaved(first.id, finalFilePath: '/dcim/p1.jpg');

      final second = store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 9, 1),
        tempFilePath: '/tmp/p2.jpg',
        locationTitle: 'Cầu Giấy',
        locationSubtitle: 'Hà Nội · 26 tháng 12',
      );
      store.markSaved(second.id, finalFilePath: '/dcim/p2.jpg');

      // Pin photo #2 and enable Ghost
      store.toggleGhost(second.id);
      expect(store.pinnedId, second.id);
      expect(store.ghostEnabled, isTrue);
      expect(store.ghostOpacity, closeTo(0.32, 0.001));

      // Capture 18 more photos with different locations
      for (int i = 3; i <= 20; i++) {
        final item = store.beginCapture(
          capturedAt: DateTime(2026, 12, 26, 9, i),
          tempFilePath: '/tmp/p$i.jpg',
          locationTitle: 'Quận $i',
        );
        store.markSaved(item.id, finalFilePath: '/dcim/p$i.jpg');
      }

      expect(store.itemCount, 20);
      expect(store.pinnedId, second.id);
      expect(store.selectedItem?.id, second.id);
      // Selected pinned item still reports its OWN location, never #20's location!
      expect(store.selectedItem?.locationTitle, 'Cầu Giấy');
      expect(store.unseenWhilePinnedCount, 18);
      expect(store.canCompareInPanel, isTrue);

      // Jump to newest clears unseen counter
      store.jumpToNewest();
      expect(store.unseenWhilePinnedCount, 0);
      expect(store.selectedItem?.locationTitle, 'Quận 20');
      // Pin stays active until unpinned
      expect(store.pinnedId, second.id);
    });

    test('failed save supports retry without losing prior captures', () async {
      final store = SessionReviewStore(sessionId: 'retry_sess');
      bool retried = false;
      final item = store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 10, 0),
        tempFilePath: '/tmp/raw.jpg',
      );
      expect(item.isPending, isTrue);

      store.markFailed(
        item.id,
        errorMessage: 'Disk full',
        retryCallback: () async {
          retried = true;
          store.markSaved(item.id, finalFilePath: '/dcim/recovered.jpg');
          return true;
        },
      );
      expect(store.selectedItem?.isFailed, isTrue);

      final ok = await store.retryFailedItem(item.id);
      expect(ok, isTrue);
      expect(retried, isTrue);
      expect(store.selectedItem?.isSaved, isTrue);
      expect(store.selectedItem?.filePath, '/dcim/recovered.jpg');
    });

    test('deleting pinned reference file immediately stops ghost & notifies user', () async {
      final store = SessionReviewStore(sessionId: 'del_sess');
      final item = store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 11, 0),
        tempFilePath: '/dcim/ref.jpg',
        initialStatus: SessionMediaStatus.saved,
      );
      store.toggleGhost(item.id);
      expect(store.ghostEnabled, isTrue);

      await store.verifyPersistedFiles(
        fileExistsChecker: (_) async => false,
      );
      expect(store.pinnedId, isNull);
      expect(store.ghostEnabled, isFalse);
      expect(store.lastReferenceNotice, 'reference_deleted');
    });

    test('ghost opacity clamps strictly to 10%-60% and resets to 32%', () {
      final store = SessionReviewStore(sessionId: 'ghost_sess');
      final item = store.beginCapture(
        capturedAt: DateTime(2026, 12, 26, 11, 0),
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
      );
      store.toggleGhost(item.id);
      store.setGhostOpacity(0.01);
      expect(store.ghostOpacity, closeTo(0.10, 0.001));
      store.setGhostOpacity(0.95);
      expect(store.ghostOpacity, closeTo(0.60, 0.001));
      store.toggleGhostTemporaryVisibility();
      expect(store.shouldRenderGhostImage, isFalse);
      store.resetGhostOpacity();
      expect(store.ghostOpacity, closeTo(0.32, 0.001));
      expect(store.shouldRenderGhostImage, isTrue);
    });
  });

  group('ExternalPreviewCoordinator — all 4 capability matrices & race guards', () {
    test('capability matrix: none / present-only / transfer-only / both', () async {
      // 1. Neither supported
      final cNone = ExternalPreviewCoordinator(
        adapter: FakeExternalDisplayAdapter(
          initialCapabilities: WindowAreaCapabilities.unsupportedAll,
        ),
      );
      await cNone.initialize();
      expect(cNone.canShowDualPreviewControl, isFalse);
      expect(cNone.canShowRearSelfieControl, isFalse);
      cNone.dispose();

      // 2. Present-only
      final cPres = ExternalPreviewCoordinator(
        adapter: FakeExternalDisplayAdapter(
          initialCapabilities: const WindowAreaCapabilities(
            presentOnArea: WindowAreaCapabilityStatus.available,
            transferToArea: WindowAreaCapabilityStatus.unsupported,
          ),
        ),
      );
      await cPres.initialize();
      expect(cPres.canShowDualPreviewControl, isTrue);
      expect(cPres.canShowRearSelfieControl, isFalse);
      cPres.dispose();

      // 3. Transfer-only
      final cTrans = ExternalPreviewCoordinator(
        adapter: FakeExternalDisplayAdapter(
          initialCapabilities: const WindowAreaCapabilities(
            presentOnArea: WindowAreaCapabilityStatus.unsupported,
            transferToArea: WindowAreaCapabilityStatus.available,
          ),
        ),
      );
      await cTrans.initialize();
      expect(cTrans.canShowDualPreviewControl, isFalse);
      expect(cTrans.canShowRearSelfieControl, isTrue);
      cTrans.dispose();

      // 4. Both supported
      final cBoth = ExternalPreviewCoordinator(
        adapter: FakeExternalDisplayAdapter(
          initialCapabilities: const WindowAreaCapabilities(
            presentOnArea: WindowAreaCapabilityStatus.available,
            transferToArea: WindowAreaCapabilityStatus.available,
          ),
        ),
      );
      await cBoth.initialize();
      expect(cBoth.canShowDualPreviewControl, isTrue);
      expect(cBoth.canShowRearSelfieControl, isTrue);
      cBoth.dispose();
    });

    test('mutual exclusion closes presentation BEFORE transfer, blocks during recording, and privacy curtain blanks immediately', () async {
      final fake = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
      );
      final coord = ExternalPreviewCoordinator(adapter: fake);
      await coord.initialize();

      // Start Dual Preview
      final startedDual = await coord.toggleDualPreview(aspectRatio: 4 / 3);
      expect(startedDual, isTrue);
      expect(coord.isDualPreviewActive, isTrue);

      // Recording blocks transfer
      final blocked = await coord.startRearSelfie(
        isRecordingVideo: true,
        currentCameraState: const SavedCameraStateBeforeTransfer(
          wasFrontCamera: false,
          zoomRatio: 1.0,
          flashModeName: 'off',
        ),
      );
      expect(blocked, isFalse);
      expect(coord.lastErrorCode, 'recording_blocks_transfer');
      expect(coord.isDualPreviewActive, isTrue);

      // Starting Rear Selfie while Dual Preview is active MUST close presentation first
      final startedSelfie = await coord.startRearSelfie(
        isRecordingVideo: false,
        currentCameraState: const SavedCameraStateBeforeTransfer(
          wasFrontCamera: true,
          zoomRatio: 1.0,
          flashModeName: 'auto',
        ),
      );
      expect(startedSelfie, isTrue);
      expect(coord.isRearSelfieActive, isTrue);
      expect(coord.isDualPreviewActive, isFalse);
      final stopIdx = fake.callLog.indexWhere((e) => e.startsWith('stopDualPreview'));
      final transferIdx = fake.callLog.indexOf('startRearSelfieTransfer');
      expect(stopIdx, greaterThanOrEqualTo(0));
      expect(transferIdx, greaterThan(stopIdx));

      // Idempotent stop returns saved camera state
      final restored = await coord.stopRearSelfie();
      expect(restored?.wasFrontCamera, isTrue);
      expect(coord.phase, ExternalSessionPhase.idle);
      await coord.stopRearSelfie(); // safe second call

      // Re-open Dual Preview then trigger Privacy Curtain (e.g. open Gallery / lock screen)
      await coord.toggleDualPreview(aspectRatio: 4 / 3);
      expect(coord.isDualPreviewActive, isTrue);
      await coord.enterPrivacyCurtain();
      expect(fake.isBlanked, isTrue);
      expect(coord.isDualPreviewActive, isFalse);
      expect(coord.phase, ExternalSessionPhase.idle);

      coord.dispose();
    });

    test('double-tap race guard, denial recovery, and mid-session capability loss', () async {
      final fake = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
        ),
        requestDelay: const Duration(milliseconds: 30),
      );
      final coord = ExternalPreviewCoordinator(adapter: fake);
      await coord.initialize();

      // Double-tap while requesting -> only 1 native call
      final f1 = coord.toggleDualPreview(aspectRatio: 4 / 3);
      final f2 = coord.toggleDualPreview(aspectRatio: 4 / 3);
      final results = await Future.wait([f1, f2]);
      expect(results[0], isTrue);
      expect(results[1], isFalse);
      expect(fake.callLog.where((e) => e == 'startDualPreview').length, 1);

      // Capability lost mid-session (e.g. user folds phone shut) -> returns cleanly to idle
      fake.emitCapabilities(const WindowAreaCapabilities(
        presentOnArea: WindowAreaCapabilityStatus.unavailable,
        transferToArea: WindowAreaCapabilityStatus.unavailable,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(coord.phase, ExternalSessionPhase.idle);
      expect(coord.lastErrorCode, 'dual_preview_ended');

      // Denial recovers cleanly to idle
      fake.shouldApprovePresent = false;
      fake.emitCapabilities(const WindowAreaCapabilities(
        presentOnArea: WindowAreaCapabilityStatus.available,
        transferToArea: WindowAreaCapabilityStatus.available,
      ));
      await Future<void>.delayed(Duration.zero);
      final denied = await coord.toggleDualPreview(aspectRatio: 4 / 3);
      expect(denied, isFalse);
      expect(coord.phase, ExternalSessionPhase.idle);
      expect(coord.lastErrorCode, 'present_denied_or_failed');

      coord.dispose();
    });

    test('requestTimeout recovers cleanly from hung OEM dialog without deadlock & preserves cameraModeName', () async {
      final hangingAdapter = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
        requestDelay: const Duration(seconds: 5),
      );
      final coord = ExternalPreviewCoordinator(
        adapter: hangingAdapter,
        requestTimeout: const Duration(milliseconds: 40),
      );
      await coord.initialize();

      // Hung Dual Preview request times out cleanly to idle (never deadlocks)
      final timedOutDual = await coord.toggleDualPreview(aspectRatio: 4 / 3);
      expect(timedOutDual, isFalse);
      expect(coord.phase, ExternalSessionPhase.idle);
      expect(coord.isBusy, isFalse);
      expect(coord.lastErrorCode, 'present_denied_or_failed');

      // Hung Rear Selfie request also times out cleanly to idle
      final timedOutSelfie = await coord.startRearSelfie(
        isRecordingVideo: false,
        currentCameraState: const SavedCameraStateBeforeTransfer(
          wasFrontCamera: false,
          zoomRatio: 2.0,
          flashModeName: 'off',
          cameraModeName: 'video',
        ),
      );
      expect(timedOutSelfie, isFalse);
      expect(coord.phase, ExternalSessionPhase.idle);
      expect(coord.isBusy, isFalse);
      expect(coord.lastErrorCode, 'transfer_denied_or_failed');

      // Saved cameraModeName snapshot preserves mode across normal transfer
      final fastAdapter = FakeExternalDisplayAdapter(
        initialCapabilities: const WindowAreaCapabilities(
          presentOnArea: WindowAreaCapabilityStatus.available,
          transferToArea: WindowAreaCapabilityStatus.available,
          hasRearDisplayArea: true,
        ),
      );
      final coordFast = ExternalPreviewCoordinator(adapter: fastAdapter);
      await coordFast.initialize();
      final ok = await coordFast.startRearSelfie(
        isRecordingVideo: false,
        currentCameraState: const SavedCameraStateBeforeTransfer(
          wasFrontCamera: false,
          zoomRatio: 1.5,
          flashModeName: 'auto',
          cameraModeName: 'video',
        ),
      );
      expect(ok, isTrue);
      final restored = await coordFast.stopRearSelfie();
      expect(restored?.cameraModeName, 'video');
      expect(restored?.zoomRatio, closeTo(1.5, 0.001));

      coord.dispose();
      coordFast.dispose();
    });
  });
}
