package com.movelook.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.HardwareRenderer
import android.graphics.PixelFormat
import android.graphics.RenderNode
import android.media.ImageReader
import android.view.Choreographer
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.movelook.core.model.*
import com.movelook.platform.storage.AndroidStorageAdapters
import com.movelook.platform.transport.EphemeralTlsIdentity
import com.movelook.ui.components.LayoutBoundsRegistry
import com.movelook.ui.components.LocalLayoutBoundsRegistry
import com.movelook.ui.screens.MoveLookRootScreen
import com.movelook.ui.theme.MoveLookTheme
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt
import kotlin.random.Random

/**
 * Native UI visual & geometric verification harness (TEST TARGET ONLY — never shipped in release APK).
 * - Renders all 19 V31 states across 390x818, 320x568, 430x932, and 600x700 at fontScale = 1.0 & Reduce Motion.
 * - Captures native Jetpack Compose PNG screenshots via Android HardwareRenderer for visual overlay & pixel-diff inspection.
 * - Exports measured logical bounds JSON matching reference JSON files for python qa/compare_layout.py.
 * - Executes real MediaStore & Downloads file commitment + read-back SHA-256 verification on Android OS.
 */
@RunWith(AndroidJUnit4::class)
class V31VisualAndGeometryTest {

    data class ReferenceCase(
        val name: String,
        val state: SessionUiState,
    )

    private class ExactViewportHostViewGroup(context: Context) : ViewGroup(context) {
        var viewportWidthPx: Int = 1170
        var viewportHeightPx: Int = 2454

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val wSpec = MeasureSpec.makeMeasureSpec(viewportWidthPx, MeasureSpec.EXACTLY)
            val hSpec = MeasureSpec.makeMeasureSpec(viewportHeightPx, MeasureSpec.EXACTLY)
            for (i in 0 until childCount) {
                getChildAt(i).measure(wSpec, hSpec)
            }
            setMeasuredDimension(viewportWidthPx, viewportHeightPx)
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            for (i in 0 until childCount) {
                getChildAt(i).layout(0, 0, viewportWidthPx, viewportHeightPx)
            }
        }
    }

    private fun awaitChoreographerFrames(count: Int) {
        val inst = InstrumentationRegistry.getInstrumentation()
        repeat(count) {
            val latch = CountDownLatch(1)
            inst.runOnMainSync {
                Choreographer.getInstance().postFrameCallback {
                    latch.countDown()
                }
            }
            assertTrue("Timed out waiting for Choreographer frame", latch.await(5, TimeUnit.SECONDS))
            inst.waitForIdleSync()
        }
    }

    private fun captureViewHardware(view: View, widthPx: Int, heightPx: Int): Bitmap {
        val imageReader = ImageReader.newInstance(widthPx, heightPx, PixelFormat.RGBA_8888, 2)
        val renderer = HardwareRenderer()
        try {
            renderer.setSurface(imageReader.surface)
            renderer.setLightSourceAlpha(0.08f, 0.18f)
            renderer.setLightSourceGeometry(widthPx / 2f, 0f, 800f, 800f)
            val rootNode = RenderNode("v31Capture").apply {
                setPosition(0, 0, widthPx, heightPx)
            }
            val rec = rootNode.beginRecording(widthPx, heightPx)
            rec.drawColor(android.graphics.Color.WHITE)
            view.draw(rec)
            rootNode.endRecording()
            renderer.setContentRoot(rootNode)
            val syncResult = renderer.createRenderRequest()
                .setWaitForPresent(true)
                .syncAndDraw()
            val image = imageReader.acquireNextImage()
                ?: error("HardwareRenderer produced no image (syncResult=$syncResult)")
            try {
                val plane = image.planes[0]
                val buffer = plane.buffer
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                val rowPadding = rowStride - pixelStride * widthPx
                val padded = Bitmap.createBitmap(
                    widthPx + rowPadding / pixelStride,
                    heightPx,
                    Bitmap.Config.ARGB_8888,
                )
                padded.copyPixelsFromBuffer(buffer)
                return if (rowPadding == 0) {
                    padded
                } else {
                    Bitmap.createBitmap(padded, 0, 0, widthPx, heightPx).also { padded.recycle() }
                }
            } finally {
                image.close()
            }
        } finally {
            renderer.destroy()
            imageReader.close()
        }
    }

    @Test
    fun exportAllFourViewports_nativeScreenshotsAndGeometryBounds() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val context = inst.targetContext
        val outBase = File(context.getExternalFilesDir(null), "v31_qa").apply {
            deleteRecursively()
            mkdirs()
        }

        val cases = build19ReferenceCases()
        val viewports = listOf(
            390 to 818,
            320 to 568,
            430 to 932,
            600 to 700,
        )

        var currentCaseKey by mutableStateOf("init")
        var currentState by mutableStateOf(cases.first().state)
        val registry = LayoutBoundsRegistry()
        val density = context.resources.displayMetrics.density

        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
            lateinit var hostView: ExactViewportHostViewGroup
            lateinit var composeView: ComposeView

            scenario.onActivity { activity ->
                composeView = ComposeView(activity).apply {
                    setContent {
                        val baseDensity = LocalDensity.current.density
                        // Enforce exact fontScale = 1.0f per MoveLook-Native-UI-V31.md Section 03 & 08
                        CompositionLocalProvider(
                            LocalDensity provides Density(density = baseDensity, fontScale = 1f),
                            LocalLayoutBoundsRegistry provides registry,
                        ) {
                            MoveLookTheme(reduceMotion = true) {
                                key(currentCaseKey) {
                                    Box(modifier = Modifier.fillMaxSize()) {
                                        MoveLookRootScreen(
                                            state = currentState,
                                            applySafeAreaInsets = false,
                                            enableLiveCamera = false,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                hostView = ExactViewportHostViewGroup(activity).apply {
                    viewportWidthPx = (390 * density).roundToInt()
                    viewportHeightPx = (818 * density).roundToInt()
                    addView(composeView)
                }
                activity.setContentView(hostView)
            }

            awaitChoreographerFrames(3)

            for ((vw, vh) in viewports) {
                val vpKey = "${vw}x${vh}"
                val pxW = (vw * density).roundToInt()
                val pxH = (vh * density).roundToInt()
                val shotDir = File(outBase, "screenshots/$vpKey").apply { mkdirs() }
                val viewportJson = JSONObject()

                for (c in cases) {
                    inst.runOnMainSync {
                        registry.clear()
                        hostView.viewportWidthPx = pxW
                        hostView.viewportHeightPx = pxH
                        currentState = c.state
                        currentCaseKey = "$vpKey:${c.name}"
                        hostView.requestLayout()
                        composeView.requestLayout()
                        composeView.invalidate()
                    }
                    // Allow Compose recomposition + dynamic whole-row resize30 second pass to settle
                    awaitChoreographerFrames(4)

                    var visible: Map<String, com.movelook.ui.components.LogicalRect> = emptyMap()
                    var capturedBmp: Bitmap? = null
                    val shouldCapture = (vw == 390 && vh == 818) ||
                        c.name in setOf("home", "pick", "custom", "review", "transfer", "sent", "report")

                    inst.runOnMainSync {
                        // Force synchronous measure/layout at exact pxW x pxH if pending
                        hostView.measure(
                            View.MeasureSpec.makeMeasureSpec(pxW, View.MeasureSpec.EXACTLY),
                            View.MeasureSpec.makeMeasureSpec(pxH, View.MeasureSpec.EXACTLY),
                        )
                        hostView.layout(0, 0, pxW, pxH)
                        visible = registry.visibleElements()
                        if (shouldCapture) {
                            capturedBmp = captureViewHardware(composeView, pxW, pxH)
                        }
                    }

                    val elementsJson = JSONObject()
                    for ((elKey, rect) in visible) {
                        val rectArr = JSONArray()
                        rect.toList().forEach { rectArr.put(it.toDouble()) }
                        elementsJson.put(elKey, JSONObject().put("rect", rectArr))
                    }

                    val pageJson = JSONObject().apply {
                        put("phase", c.state.phase.wireName)
                        put("role", c.state.role.index)
                        put("viewport", JSONArray().put(vw).put(vh))
                        put("elements", elementsJson)
                    }
                    viewportJson.put(c.name, pageJson)

                    capturedBmp?.let { bmp ->
                        FileOutputStream(File(shotDir, "${c.name}.png")).use { fos ->
                            bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
                        }
                        bmp.recycle()
                    }
                }

                File(outBase, "actual_$vpKey.json").writeText(viewportJson.toString(1), Charsets.UTF_8)
            }
        }
    }

    @Test
    fun realMediaStoreAndDownloadsCommit_verifiesReadBackSha256DuplicateAndCollision() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val storage = AndroidStorageAdapters(context)
        val sid = "qa_real_storage_${System.currentTimeMillis()}"

        // 1. Real valid 16x16 JPEG via Android Bitmap.compress + SHA-256 read-back from MediaStore.Images
        val rawBmp = Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888).apply {
            eraseColor(android.graphics.Color.rgb(21, 95, 232))
        }
        val stageJpeg = storage.stagingFileForItem(sid, "jpeg_1")
        FileOutputStream(stageJpeg).use { rawBmp.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        val jpegSha = storage.sha256OfFile(stageJpeg)
        val jpegName = "MoveLook_QA_${System.currentTimeMillis()}.jpg"
        val jpegEntry = TransferItemEntry(
            id = "jpeg_1",
            category = DataCategory.Photos,
            displayName = jpegName,
            relativePath = "DCIM/MoveLookQA",
            mimeType = "image/jpeg",
            sizeBytes = stageJpeg.length(),
        )
        val resJpeg = storage.commitStagedItemAndVerify(jpegEntry, stageJpeg, jpegSha)
        assertTrue("MediaStore JPEG commit & read-back must succeed", resJpeg.success)
        assertFalse(resJpeg.isExistingDuplicate)
        assertEquals(jpegSha, resJpeg.readBackSha256Hex)
        assertTrue(resJpeg.targetUriString.startsWith("content://"))

        // 2. Re-sending identical JPEG content -> detected as existing duplicate without re-writing!
        val stageJpegDup = storage.stagingFileForItem(sid, "jpeg_1_dup")
        context.contentResolver.openInputStream(android.net.Uri.parse(resJpeg.targetUriString))!!.use { inp ->
            stageJpegDup.outputStream().use { outp -> inp.copyTo(outp) }
        }
        val resDup = storage.commitStagedItemAndVerify(jpegEntry, stageJpegDup, jpegSha)
        assertTrue(resDup.success)
        assertTrue("Identical content must be flagged as existing duplicate", resDup.isExistingDuplicate)

        // 3. Real PDF committed to MediaStore.Downloads + same-name DIFFERENT-content collision test
        val pdfBytes1 = "%PDF-1.4\n% MoveLook V31 Document A\n1 0 obj<<>>endobj\n%%EOF".toByteArray()
        val pdfSha1 = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(pdfBytes1))
        val pdfName = "MoveLook_Doc_${System.currentTimeMillis()}.pdf"
        val stagePdf1 = storage.stagingFileForItem(sid, "pdf_1").apply { writeBytes(pdfBytes1) }
        val pdfEntry1 = TransferItemEntry(
            id = "pdf_1",
            category = DataCategory.Documents,
            displayName = pdfName,
            relativePath = "Download/MoveLookQA",
            mimeType = "application/pdf",
            sizeBytes = pdfBytes1.size.toLong(),
        )
        val resPdf1 = storage.commitStagedItemAndVerify(pdfEntry1, stagePdf1, pdfSha1)
        assertTrue("MediaStore Downloads PDF commit & read-back must succeed", resPdf1.success)
        assertEquals(pdfSha1, resPdf1.readBackSha256Hex)

        // Different content with SAME filename -> must rename with " (1)" and NEVER overwrite pdf_1!
        val pdfBytes2 = ("%PDF-1.4\n% MoveLook V31 Document B DIFFERENT\n" + Random(7).nextInt() + "\n%%EOF").toByteArray()
        val pdfSha2 = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(pdfBytes2))
        val stagePdf2 = storage.stagingFileForItem(sid, "pdf_2").apply { writeBytes(pdfBytes2) }
        val pdfEntry2 = pdfEntry1.copy(id = "pdf_2", sizeBytes = pdfBytes2.size.toLong())
        val resPdf2 = storage.commitStagedItemAndVerify(pdfEntry2, stagePdf2, pdfSha2)
        assertTrue(resPdf2.success)
        assertFalse(resPdf2.isExistingDuplicate)
        assertNotEquals("Must not overwrite first PDF URI", resPdf1.targetUriString, resPdf2.targetUriString)
        assertEquals(pdfSha2, resPdf2.readBackSha256Hex)

        // Verify original first PDF is still 100% intact on destination!
        val firstStillBytes = context.contentResolver.openInputStream(android.net.Uri.parse(resPdf1.targetUriString))!!.use {
            it.readBytes()
        }
        assertArrayEquals(pdfBytes1, firstStillBytes)

        // Cleanup QA test entries from MediaStore
        listOf(resJpeg.targetUriString, resPdf1.targetUriString, resPdf2.targetUriString).forEach { u ->
            try {
                context.contentResolver.delete(android.net.Uri.parse(u), null, null)
            } catch (_: Exception) {
            }
        }
        storage.stagingDirForSession(sid).deleteRecursively()
    }

    private fun build19ReferenceCases(): List<ReferenceCase> {
        val sampleCategories = listOf(
            CategoryGroupSummary(DataCategory.Photos, 1480, 1480, 3580.0, 3580.0),
            CategoryGroupSummary(DataCategory.Videos, 42, 42, 8220.0, 8220.0),
            CategoryGroupSummary(DataCategory.Contacts, 800, 800, 4.0, 4.0),
            CategoryGroupSummary(DataCategory.Documents, 45, 45, 856.0, 856.0),
            CategoryGroupSummary(
                category = DataCategory.Apps,
                totalCount = 4,
                selectedCount = 4,
                totalSizeMb = 0.0,
                selectedSizeMb = 0.0,
                items = listOf("Spotify", "Zalo", "YouTube", "Gmail").mapIndexed { idx, n ->
                    TransferItemEntry(
                        id = "app_$idx",
                        category = DataCategory.Apps,
                        displayName = n,
                        relativePath = "App Store",
                        mimeType = "application/vnd.movelook.app",
                        sizeBytes = 0L,
                        selected = true,
                    )
                },
            ),
            CategoryGroupSummary(DataCategory.Music, 24, 24, 186.0, 186.0),
            CategoryGroupSummary(DataCategory.Recordings, 12, 12, 65.0, 65.0),
            CategoryGroupSummary(DataCategory.Notes, 8, 8, 3.0, 3.0),
            CategoryGroupSummary(DataCategory.Wallpaper, 2, 2, 6.0, 6.0),
            CategoryGroupSummary(DataCategory.Calendar, 34, 34, 2.0, 2.0),
        )
        val sampleAccounts = listOf(
            AccountConfirmationItem("google", "Google · Gmail", selected = true),
            AccountConfirmationItem("ms", "Microsoft · Outlook", selected = true),
        )

        val sampleReport = ReportUiModel(
            sessionId = "sample-v31",
            senderName = "Galaxy S24",
            receiverName = "iPhone 15",
            durationText = "9 phút 42 giây",
            isComplete = true,
            isAppsOnly = false,
            headline = "Đã nhận dữ liệu",
            newSavedSizeMb = 12801.79,
            newSavedCount = 2411,
            existingCount = 36,
            totalCheckedCount = 2447,
            totalPlannedCount = 2447,
            installedAppsCount = 4,
            plannedAppsCount = 4,
            storageSegments = listOf(
                ReportStorageSegment(1, "Video", 8220.0),
                ReportStorageSegment(0, "Ảnh", 3497.76),
                ReportStorageSegment(3, "Tài liệu", 817.96),
                ReportStorageSegment(-1, "Khác", 266.0, isOther = true),
            ),
            categoryRows = listOf(
                ReportCategoryRow(DataCategory.Photos, 1480, 1480, 1446, 34, 3497.76, "3,5 GB"),
                ReportCategoryRow(DataCategory.Videos, 42, 42, 42, 0, 8220.0, "8,22 GB"),
                ReportCategoryRow(DataCategory.Contacts, 800, 800, 800, 0, 4.0, "4 MB"),
                ReportCategoryRow(DataCategory.Documents, 45, 45, 43, 2, 817.96, "818 MB"),
                ReportCategoryRow(DataCategory.Apps, 4, 4, 0, 4, 0.0, "Đã cài"),
                ReportCategoryRow(DataCategory.Music, 24, 24, 24, 0, 186.0, "186 MB"),
                ReportCategoryRow(DataCategory.Recordings, 12, 12, 12, 0, 65.0, "65 MB"),
                ReportCategoryRow(DataCategory.Notes, 8, 8, 8, 0, 3.0, "3 MB"),
                ReportCategoryRow(DataCategory.Wallpaper, 2, 2, 2, 0, 6.0, "6 MB"),
                ReportCategoryRow(DataCategory.Calendar, 34, 34, 34, 0, 2.0, "2 MB"),
            ),
            folderReceipts = emptyList(),
            appReceipts = emptyList(),
            followUpTasks = listOf(
                FollowUpTask("home", "Sắp xếp màn hình chính", "Cần tự sắp xếp", emptyList(), FollowUpKind.Manual),
                FollowUpTask("wall", "Đặt lại hình nền", "Chỉ lưu ảnh", emptyList(), FollowUpKind.Manual),
                FollowUpTask("acct", "Đăng nhập Google", "Đăng nhập trên máy nhận", emptyList(), FollowUpKind.Manual),
            ),
            hasRecoverableBlock = false,
            sentTotalSizeMb = 12801.79,
        )

        val qrSample = """{"p":"movelook-v31","v":1,"sid":"test-session-0001","ips":["192.168.1.10"],"port":45123,"cert":"${"a".repeat(64)}","nonce":"${"b".repeat(32)}","exp":9999999999999,"name":"Galaxy S24","os":"Android"}"""

        val base = SessionUiState(
            sessionId = "test-session-0001",
            localDeviceName = "Galaxy S24",
            peerDeviceName = "iPhone 15",
            senderPlatform = PlatformKind.Android,
            receiverPlatform = PlatformKind.IOS,
            usbSupported = true,
            introCompleted = true,
            qrPayload = qrSample,
            categories = sampleCategories,
            accounts = sampleAccounts,
            selectedItemCount = 2447,
            selectedAppCount = 4,
            selectedTotalSizeMb = 12922.0,
            transferNeededSizeMb = 12801.79,
            duplicateCount = 36,
            duplicateSavedSizeMb = 120.21,
            estimatedSeconds = 419,
            priorityGroupsSummary = "danh bạ, lịch, ghi chú đã xuất",
        )

        return listOf(
            ReferenceCase("home", base.copy(phase = SessionPhase.Home, role = DeviceRole.Sender)),
            ReferenceCase("qr", base.copy(phase = SessionPhase.Pair, role = DeviceRole.Sender)),
            ReferenceCase(
                "camera",
                base.copy(
                    phase = SessionPhase.Pair,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    showSimulationBadgeInTest = true,
                )
            ),
            ReferenceCase(
                "link",
                base.copy(
                    phase = SessionPhase.Link,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                )
            ),
            ReferenceCase(
                "scanWait",
                base.copy(
                    phase = SessionPhase.Scan,
                    role = DeviceRole.Sender,
                    peerDeviceName = "iPhone 15",
                )
            ),
            ReferenceCase(
                "scan",
                base.copy(
                    phase = SessionPhase.Scan,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    scanKnownTotal = true,
                    scanPercent = 40,
                    scanCurrentCategoryName = "Ảnh",
                    scanCategoryFound = 978,
                    scanCategoryTotal = 1480,
                    scanOverallFound = 978,
                    scanOverallTotal = 2447,
                    scanSubtitle = "Đang đọc danh sách",
                )
            ),
            ReferenceCase(
                "pick",
                base.copy(
                    phase = SessionPhase.Pick,
                    role = DeviceRole.Receiver,
                    preset = DataPreset.All,
                )
            ),
            ReferenceCase(
                "custom",
                base.copy(
                    phase = SessionPhase.Custom,
                    role = DeviceRole.Receiver,
                    preset = DataPreset.Custom,
                    customTab = CustomTab.All,
                )
            ),
            ReferenceCase(
                "apps",
                base.copy(
                    phase = SessionPhase.Items,
                    role = DeviceRole.Receiver,
                    preset = DataPreset.Custom,
                    activeCategoryIndex = 4,
                )
            ),
            ReferenceCase(
                "review",
                base.copy(
                    phase = SessionPhase.Review,
                    role = DeviceRole.Receiver,
                    preset = DataPreset.All,
                )
            ),
            ReferenceCase(
                "approval",
                base.copy(
                    phase = SessionPhase.Auth,
                    role = DeviceRole.Sender,
                    peerDeviceName = "iPhone 15",
                    activeAccountIndex = 0,
                    activeAccountTotal = 2,
                )
            ),
            ReferenceCase(
                "approvalWait",
                base.copy(
                    phase = SessionPhase.Auth,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    activeAccountIndex = 0,
                    activeAccountTotal = 2,
                )
            ),
            ReferenceCase(
                "transfer",
                base.copy(
                    phase = SessionPhase.Run,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    transferPercent = 48,
                    transferEtaText = "Còn khoảng 3 phút 32 giây",
                    activeGroupTitle = "Video",
                    activeGroupProgressText = "8 / 42",
                    activeGroupFraction = 0.48f,
                    bytesProgressText = "6,18 GB / 12,8 GB",
                    readyStagedText = "2.412 mục đã lưu tạm · Xem chi tiết",
                    hasReadyStagedPill = true,
                )
            ),
            ReferenceCase(
                "sending",
                base.copy(
                    phase = SessionPhase.Run,
                    role = DeviceRole.Sender,
                    localDeviceName = "Galaxy S24",
                    peerDeviceName = "iPhone 15",
                    transferPercent = 48,
                    transferEtaText = "Còn khoảng 3 phút 32 giây",
                    activeGroupTitle = "Video",
                    activeGroupProgressText = "8 / 42",
                    activeGroupFraction = 0.48f,
                    bytesProgressText = "6,18 GB / 12,8 GB",
                    readyStagedText = "2.412 mục đã lưu tạm · Xem chi tiết",
                    hasReadyStagedPill = true,
                )
            ),
            ReferenceCase(
                "paused",
                base.copy(
                    phase = SessionPhase.Run,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    paused = true,
                    transferPercent = 48,
                    transferEtaText = "Tiến độ đã được giữ",
                    activeGroupTitle = "Video",
                    activeGroupProgressText = "8 / 42",
                    activeGroupFraction = 0.48f,
                    bytesProgressText = "6,18 GB / 12,8 GB",
                    readyStagedText = "2.412 mục đã lưu tạm · Xem chi tiết",
                    hasReadyStagedPill = true,
                )
            ),
            ReferenceCase(
                "verify",
                base.copy(
                    phase = SessionPhase.Verify,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    transferPercent = 99,
                    transferEtaText = "Giữ hai máy kết nối",
                    activeGroupTitle = "Đã kiểm tra",
                    activeGroupProgressText = "2.410 / 2.411",
                    activeGroupFraction = 0.999f,
                    bytesProgressText = "12,8 GB / 12,8 GB",
                    readyStagedText = "2.446 mục đã lưu tạm · Xem chi tiết",
                    hasReadyStagedPill = true,
                )
            ),
            ReferenceCase(
                "organize",
                base.copy(
                    phase = SessionPhase.Sort,
                    role = DeviceRole.Receiver,
                    localDeviceName = "iPhone 15",
                    peerDeviceName = "Galaxy S24",
                    organizeHeadline = "Đang sắp xếp",
                    organizePrimaryActionLabel = "Cài ứng dụng",
                    showSimulationBadgeInTest = true,
                    organizeTasks = listOf(
                        OrganizeTaskLine("file", "Dữ liệu", "0 / 2.447", "Danh bạ", 0f),
                        OrganizeTaskLine("apps", "Ứng dụng", "0 / 4", "Spotify · Chờ xác nhận", 0f),
                        OrganizeTaskLine("photo", "Màn hình chính", "", "Chờ cài đủ ứng dụng", 0f),
                    ),
                )
            ),
            ReferenceCase(
                "sent",
                base.copy(
                    phase = SessionPhase.Report,
                    role = DeviceRole.Sender,
                    report = sampleReport,
                )
            ),
            ReferenceCase(
                "report",
                base.copy(
                    phase = SessionPhase.Report,
                    role = DeviceRole.Receiver,
                    report = sampleReport,
                )
            ),
        )
    }
}
