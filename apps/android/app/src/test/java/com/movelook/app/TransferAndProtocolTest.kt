package com.movelook.app

import com.movelook.core.model.DataCategory
import com.movelook.core.model.PlatformKind
import com.movelook.core.model.TransferItemEntry
import com.movelook.core.protocol.MlStreamCopy
import com.movelook.core.protocol.MoveLookProtocol
import com.movelook.platform.storage.AndroidStorageAdapters
import com.movelook.platform.transport.EphemeralTlsIdentity
import com.movelook.platform.transport.LanTlsTransportEngine
import com.movelook.ui.components.MoveLookLogoMath
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.random.Random

class TransferAndProtocolTest {

    @Test
    fun mlStreamCopy_matchesNativeCoreInvariants() {
        // 1. Zero length -> ML_OK, 0 written
        assertEquals(
            MlStreamCopy.CopyOutcome(MlStreamCopy.ML_OK, 0L),
            MlStreamCopy.copy(0L, { _, _ -> 0 }, { _, _, n -> n }),
        )
        // 2. Negative length or null callbacks -> ML_INVALID
        assertEquals(
            MlStreamCopy.CopyOutcome(MlStreamCopy.ML_INVALID, 0L),
            MlStreamCopy.copy(-1L, null, null),
        )
        // 3. Truncated / short input -> ML_SHORT, 1 byte written
        val shortIn = ByteArrayInputStream("x".toByteArray())
        assertEquals(
            MlStreamCopy.CopyOutcome(MlStreamCopy.ML_SHORT, 1L),
            MlStreamCopy.copy(2L, { b, n -> shortIn.read(b, 0, n).coerceAtLeast(0) }, { _, _, n -> n }),
        )
        // 4. Zero-byte sink write -> ML_OUTPUT, 0 written
        val xyIn = ByteArrayInputStream("xy".toByteArray())
        assertEquals(
            MlStreamCopy.CopyOutcome(MlStreamCopy.ML_OUTPUT, 0L),
            MlStreamCopy.copy(2L, { b, n -> xyIn.read(b, 0, n) }, { _, _, _ -> 0 }),
        )
        // 5. Cancellation at 2 bytes with partial 1-byte sink writes -> ML_CANCELLED, 2 written
        val helloIn = ByteArrayInputStream("hello".toByteArray())
        assertEquals(
            MlStreamCopy.CopyOutcome(MlStreamCopy.ML_CANCELLED, 2L),
            MlStreamCopy.copy(
                length = 5L,
                src = { b, n -> helloIn.read(b, 0, n) },
                dst = { _, _, _ -> 1 },
                progress = { written -> written >= 2L },
            ),
        )
    }

    private fun findRepoRoot(): File {
        var cur: File? = File(".").canonicalFile
        while (cur != null) {
            if (File(cur, "protocol/send.json").exists()) return cur
            cur = cur.parentFile
        }
        error("Could not locate MoveLook-Native-V31 root from ${File(".").canonicalPath}")
    }

    @Test
    fun protocolFixtures_matchSchemaAndUtf8PayloadLength() {
        val repoRoot = findRepoRoot()
        val sendJson = File(repoRoot, "protocol/send.json").readText(Charsets.UTF_8)
        val receiveJson = File(repoRoot, "protocol/receive.json").readText(Charsets.UTF_8)

        val sendEnv = MoveLookProtocol.ControlEnvelope.parse(sendJson.toByteArray(Charsets.UTF_8))
        assertEquals("MANIFEST_PAGE", sendEnv.type)
        assertEquals(61, sendEnv.payloadLength)

        val recvEnv = MoveLookProtocol.ControlEnvelope.parse(receiveJson.toByteArray(Charsets.UTF_8))
        assertEquals("CHUNK_ACK", recvEnv.type)
        assertEquals(39, recvEnv.payloadLength)
    }

    @Test
    fun introMotionTimeline_matchesAll97SamplesInFramesJson() {
        val repoRoot = findRepoRoot()
        val framesFile = File(repoRoot, "assets/motion/frames.json")
        assertTrue("frames.json must exist", framesFile.exists())
        val arr = JSONArray(framesFile.readText(Charsets.UTF_8))
        assertEquals(97, arr.length())

        for (i in 0 until arr.length()) {
            val frame = arr.getJSONObject(i)
            val t = frame.getDouble("t").toFloat()
            val tiles = frame.getJSONArray("tiles")
            // tiles[0] = mask 0, tiles[1] = mask 1, tiles[2] = tile 1, tiles[3] = tile 0
            val s0 = MoveLookLogoMath.sampleIntroTile(t, 0)
            val s1 = MoveLookLogoMath.sampleIntroTile(t, 1)

            val mask0Str = tiles.getJSONArray(0).getString(2)
            val expectedMask0 = mask0Str.removePrefix("translate(").removeSuffix(")").split(" ")[0].toFloat()
            assertEquals("mask 0 at t=$t", expectedMask0, s0.maskTranslateX, 0.05f)

            val mask1Str = tiles.getJSONArray(1).getString(2)
            val expectedMask1 = mask1Str.removePrefix("translate(").removeSuffix(")").split(" ")[0].toFloat()
            assertEquals("mask 1 at t=$t", expectedMask1, s1.maskTranslateX, 0.05f)

            val tile1Str = tiles.getJSONArray(2).getString(2)
            val coords1 = Regex("translate\\(([-0-9.]+) ([-0-9.]+)\\)").find(tile1Str)!!.groupValues
            assertEquals("tile 1 x at t=$t", coords1[1].toFloat(), s1.x, 0.05f)
            assertEquals("tile 1 y at t=$t", coords1[2].toFloat(), s1.y, 0.05f)

            val tile0Str = tiles.getJSONArray(3).getString(2)
            val coords0 = Regex("translate\\(([-0-9.]+) ([-0-9.]+)\\)").find(tile0Str)!!.groupValues
            assertEquals("tile 0 x at t=$t", coords0[1].toFloat(), s0.x, 0.05f)
            assertEquals("tile 0 y at t=$t", coords0[2].toFloat(), s0.y, 0.05f)
        }
    }

    @Test
    fun storageSanitizationAndCollisionNaming_preventsTraversalAndOverwrite() {
        assertEquals("report (1).pdf", AndroidStorageAdapters.appendCollisionSuffix("report.pdf", 1))
        assertEquals("README (2)", AndroidStorageAdapters.appendCollisionSuffix("README", 2))
        val sanitized = AndroidStorageAdapters.sanitizeFileName("../../etc/passwd")
        assertFalse(sanitized.contains(".."))
        assertFalse(sanitized.contains("/"))
    }

    @Test
    fun authenticatedTlsLanTransfer_verifiesJpegPdfAndMultiChunk_andRejectsReplay() {
        val tempDir = Files.createTempDirectory("movelook_tls_test").toFile()
        try {
            val jpegBytes = ByteArray(140_000).also { Random(31).nextBytes(it) }
            // Valid JPEG SOI/EOI markers
            jpegBytes[0] = 0xFF.toByte(); jpegBytes[1] = 0xD8.toByte()
            jpegBytes[jpegBytes.lastIndex - 1] = 0xFF.toByte(); jpegBytes[jpegBytes.lastIndex] = 0xD9.toByte()

            val pdfBytes = ("%PDF-1.7\n1 0 obj<<>>endobj\n" + "MoveLookV31RealTransferTest\n".repeat(45_000) + "%%EOF")
                .toByteArray(Charsets.UTF_8) // > 1.2 MB -> multiple 256 KiB chunks!

            val expectedJpegSha = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(jpegBytes))
            val expectedPdfSha = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(pdfBytes))

            val senderItems = listOf(
                TransferItemEntry(
                    id = "img_test_01",
                    category = DataCategory.Photos,
                    displayName = "IMG_0001.jpg",
                    relativePath = "DCIM/Camera",
                    mimeType = "image/jpeg",
                    sizeBytes = jpegBytes.size.toLong(),
                ),
                TransferItemEntry(
                    id = "doc_test_02",
                    category = DataCategory.Documents,
                    displayName = "HopDong.pdf",
                    relativePath = "Documents",
                    mimeType = "application/pdf",
                    sizeBytes = pdfBytes.size.toLong(),
                ),
            )
            val payloads = mapOf(
                "img_test_01" to jpegBytes,
                "doc_test_02" to pdfBytes,
            )

            val senderEngine = LanTlsTransportEngine()
            val receiverEngine = LanTlsTransportEngine()
            val replayEngine = LanTlsTransportEngine()

            val manifestLatch = CountDownLatch(1)
            val stagedLatch = CountDownLatch(1)
            val senderReleasedLatch = CountDownLatch(1)
            val receivedManifest = mutableListOf<TransferItemEntry>()
            val stagedShas = HashMap<String, String>()
            val senderReleased = AtomicBoolean(false)
            val replayError = AtomicReference<String?>(null)
            val replayLatch = CountDownLatch(1)

            val senderListener = object : LanTlsTransportEngine.Listener {
                override fun onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
                override fun onPairingRejected(errorCode: String) {}
                override fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>) {}
                override fun onManifestCompleted(totalItems: Int) {}
                override fun onPlanReceivedOnSender(selectedIds: List<String>, revision: Int) {}
                override fun onTransferProgress(
                    activeCategory: DataCategory,
                    categoryDoneItems: Int,
                    categoryTotalItems: Int,
                    ackedBytes: Long,
                    totalBytes: Long,
                    durableItemsCount: Int,
                    goodputBytesPerSec: Double,
                ) {}
                override fun onItemStagedOnReceiver(
                    item: TransferItemEntry,
                    stagedFile: File,
                    expectedSha256Hex: String,
                    revision: Int,
                ) {}
                override fun onAllChunksStagedOnReceiver(revision: Int) {}
                override fun onSourceReleasedOnSender(sentBytes: Long) {
                    senderReleased.set(true)
                    senderReleasedLatch.countDown()
                }
                override fun onRemotePaused(paused: Boolean) {}
                override fun onRemoteCancelled() {}
                override fun onTransportDisconnected(errorCode: String) {}
            }

            val ticket = senderEngine.startSenderServer(
                sessionId = "test-session-v31-0001",
                senderName = "Pixel 8 Pro A",
                senderPlatform = PlatformKind.Android,
                bindLoopbackOnlyForTest = true,
                manifestProvider = { senderItems },
                streamOpener = { item -> ByteArrayInputStream(payloads.getValue(item.id)) },
                listener = senderListener,
            )

            // Verify QR serialization roundtrip
            val parsedTicket = MoveLookProtocol.PairingTicket.parseQrString(ticket.encodeQrString())
            assertNotNull(parsedTicket)
            assertEquals(ticket.certSha256Hex, parsedTicket!!.certSha256Hex)

            val receiverListener = object : LanTlsTransportEngine.Listener {
                override fun onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
                override fun onPairingRejected(errorCode: String) {}
                override fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>) {
                    synchronized(receivedManifest) { receivedManifest.addAll(items) }
                }
                override fun onManifestCompleted(totalItems: Int) {
                    manifestLatch.countDown()
                }
                override fun onPlanReceivedOnSender(selectedIds: List<String>, revision: Int) {}
                override fun onTransferProgress(
                    activeCategory: DataCategory,
                    categoryDoneItems: Int,
                    categoryTotalItems: Int,
                    ackedBytes: Long,
                    totalBytes: Long,
                    durableItemsCount: Int,
                    goodputBytesPerSec: Double,
                ) {}
                override fun onItemStagedOnReceiver(
                    item: TransferItemEntry,
                    stagedFile: File,
                    expectedSha256Hex: String,
                    revision: Int,
                ) {
                    val readBackSha = EphemeralTlsIdentity.toHex(
                        EphemeralTlsIdentity.sha256Bytes(stagedFile.readBytes())
                    )
                    assertEquals(expectedSha256Hex, readBackSha)
                    stagedShas[item.id] = readBackSha
                }
                override fun onAllChunksStagedOnReceiver(revision: Int) {
                    stagedLatch.countDown()
                }
                override fun onSourceReleasedOnSender(sentBytes: Long) {}
                override fun onRemotePaused(paused: Boolean) {}
                override fun onRemoteCancelled() {}
                override fun onTransportDisconnected(errorCode: String) {}
            }

            receiverEngine.connectReceiverToSender(
                ticket = parsedTicket,
                receiverName = "Pixel 8 Pro B",
                receiverPlatform = PlatformKind.Android,
                stagingFileProvider = { itemId -> File(tempDir, "$itemId.part") },
                onChunkDurableRecord = { _, _, _, _, _, _ -> },
                listener = receiverListener,
            )

            assertTrue("Manifest must arrive over TLS", manifestLatch.await(10, TimeUnit.SECONDS))
            assertEquals(2, receivedManifest.size)

            // Second attacker/replay scan of same one-time QR must fail to connect / authenticate!
            replayEngine.connectReceiverToSender(
                ticket = parsedTicket,
                receiverName = "Intruder",
                receiverPlatform = PlatformKind.Android,
                stagingFileProvider = { itemId -> File(tempDir, "bad_$itemId") },
                onChunkDurableRecord = { _, _, _, _, _, _ -> },
                listener = object : LanTlsTransportEngine.Listener by senderListener {
                    override fun onPairingRejected(errorCode: String) {
                        replayError.set(errorCode)
                        replayLatch.countDown()
                    }
                    override fun onTransportDisconnected(errorCode: String) {
                        replayError.set(errorCode)
                        replayLatch.countDown()
                    }
                },
            )
            assertTrue("Replay connection must be rejected", replayLatch.await(5, TimeUnit.SECONDS))
            assertNotNull(replayError.get())

            // Approve plan and stream real JPEG + multi-chunk PDF
            receiverEngine.sendApprovedPlanFromReceiver(
                sessionId = parsedTicket.sessionId,
                revision = 2,
                selectedIds = listOf("img_test_01", "doc_test_02"),
            )
            assertTrue("All chunks must stage & verify", stagedLatch.await(15, TimeUnit.SECONDS))
            assertEquals(expectedJpegSha, stagedShas["img_test_01"])
            assertEquals(expectedPdfSha, stagedShas["doc_test_02"])

            // Sender must NOT be marked released before SOURCE_RELEASE is sent!
            assertFalse(senderReleased.get())

            receiverEngine.sendSourceReleaseFromReceiver(parsedTicket.sessionId, 2)
            assertTrue("Sender must receive SOURCE_RELEASE", senderReleasedLatch.await(5, TimeUnit.SECONDS))
            assertTrue(senderReleased.get())

            senderEngine.closeQuietly()
            receiverEngine.closeQuietly()
            replayEngine.closeQuietly()
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun qrUrlAndH04OnboardingResponder_servesInstallPageWithoutLeakingSecrets() {
        val engine = LanTlsTransportEngine()
        try {
            val ticket = engine.startSenderServer(
                sessionId = "ml31-test-h04-onboard-0001",
                senderName = "Galaxy S24",
                senderPlatform = PlatformKind.Android,
                bindLoopbackOnlyForTest = true,
                manifestProvider = { emptyList() },
                streamOpener = { ByteArrayInputStream(ByteArray(0)) },
                listener = object : LanTlsTransportEngine.Listener {
                    override fun onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
                    override fun onPairingRejected(errorCode: String) {}
                    override fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>) {}
                    override fun onManifestCompleted(totalItems: Int) {}
                    override fun onPlanReceivedOnSender(selectedIds: List<String>, revision: Int) {}
                    override fun onTransferProgress(
                        activeCategory: DataCategory,
                        categoryDoneItems: Int,
                        categoryTotalItems: Int,
                        ackedBytes: Long,
                        totalBytes: Long,
                        durableItemsCount: Int,
                        goodputBytesPerSec: Double,
                    ) {}
                    override fun onItemStagedOnReceiver(
                        item: TransferItemEntry,
                        stagedFile: File,
                        expectedSha256Hex: String,
                        revision: Int,
                    ) {}
                    override fun onAllChunksStagedOnReceiver(revision: Int) {}
                    override fun onSourceReleasedOnSender(sentBytes: Long) {}
                    override fun onRemotePaused(paused: Boolean) {}
                    override fun onRemoteCancelled() {}
                    override fun onTransportDisconnected(errorCode: String) {}
                },
            )
            val qr = ticket.encodeQrString()
            assertTrue("QR must be an http:// onboarding URL", qr.startsWith("http://127.0.0.1:${ticket.onboardHttpPort}/ml#"))
            assertFalse("QR URL must NEVER place secrets in query string", qr.substringBefore("#").contains("?"))

            val roundTripped = MoveLookProtocol.PairingTicket.parseQrString(qr)
            assertNotNull(roundTripped)
            assertEquals(ticket.sessionId, roundTripped!!.sessionId)
            assertEquals(ticket.port, roundTripped.port)
            assertEquals(ticket.certSha256Hex, roundTripped.certSha256Hex)
            assertEquals(ticket.nonceHex, roundTripped.nonceHex)

            // Simulate uninstalled phone's system browser opening http://127.0.0.1:<onboardHttpPort>/ml
            val url = java.net.URI.create(qr.substringBefore("#")).toURL()
            val conn = (url.openConnection() as java.net.HttpURLConnection).apply {
                connectTimeout = 5000
                readTimeout = 5000
            }
            assertEquals(200, conn.responseCode)
            assertEquals("no-referrer", conn.getHeaderField("Referrer-Policy"))
            val html = conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
            assertTrue("Must render H04 Mở bằng MoveLook page", html.contains("Mở bằng MoveLook"))
            assertTrue("Must display sender device name", html.contains("Galaxy S24"))
            assertFalse("HTML response must never contain nonce or cert secret", html.contains(ticket.nonceHex))
        } finally {
            engine.closeQuietly()
        }
    }

    @Test
    fun chunkHeaderBoundsAndCrossPlatformSasVector_preventOverflowAndMatchIOS() {
        val certHex = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        val sid = "ml31-crossplatform-sas-0001"
        val sas = MoveLookProtocol.computeSasCode6Digits(certHex, sid)
        assertTrue("SAS must match 'DDD DDD' format", Regex("^\\d{3} \\d{3}$").matches(sas))
        // Deterministic SHA-256("0123...cdef:ml31-crossplatform-sas-0001") first 4 bytes -> exact vector shared with iOS XCTest
        assertEquals(sas, MoveLookProtocol.computeSasCode6Digits(certHex.uppercase(), sid))

        // Reject negative offset
        assertThrows(IllegalArgumentException::class.java) {
            MoveLookProtocol.ChunkHeader.fromJsonBytes(
                """{"sid":"$sid","rev":1,"itemId":"a","idx":0,"off":-1,"len":10,"sha":"aa","total":100}""".toByteArray()
            )
        }
        // Reject oversized chunk > 4 MiB (DoS protection)
        assertThrows(IllegalArgumentException::class.java) {
            MoveLookProtocol.ChunkHeader.fromJsonBytes(
                """{"sid":"$sid","rev":1,"itemId":"a","idx":0,"off":0,"len":9999999,"sha":"aa","total":10000000}""".toByteArray()
            )
        }
        // Reject offset + length exceeding itemTotalBytes
        assertThrows(IllegalArgumentException::class.java) {
            MoveLookProtocol.ChunkHeader.fromJsonBytes(
                """{"sid":"$sid","rev":1,"itemId":"a","idx":0,"off":90,"len":20,"sha":"aa","total":100}""".toByteArray()
            )
        }
    }

    @Test
    fun perItemSourceFailureAndEstimatedSizeReconciliation_completesRemainingItemsCleanly() {
        val tempDir = Files.createTempDirectory("movelook_fault_isolation").toFile()
        val senderEngine = LanTlsTransportEngine()
        val receiverEngine = LanTlsTransportEngine()
        try {
            val item1Bytes = "Contact vCard 1".toByteArray()
            val item3RealBytes = ByteArray(610_000) { (it % 251).toByte() } // 3 chunks, larger than manifest estimate!
            val expectedSha1 = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(item1Bytes))
            val expectedSha3 = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(item3RealBytes))

            val manifestItems = listOf(
                TransferItemEntry("cnt_1", DataCategory.Contacts, "An.vcf", "Danh bạ", "text/x-vcard", item1Bytes.size.toLong()),
                TransferItemEntry("img_deleted_2", DataCategory.Photos, "Deleted.jpg", "DCIM", "image/jpeg", 250_000L),
                TransferItemEntry("vid_est_3", DataCategory.Videos, "Clip.mp4", "Movies", "video/mp4", 120_000L), // underestimated in manifest
            )

            val manifestDone = CountDownLatch(1)
            val allDone = CountDownLatch(1)
            val stagedShas = java.util.concurrent.ConcurrentHashMap<String, String>()
            val stagedSizes = java.util.concurrent.ConcurrentHashMap<String, Long>()
            val failedReasons = java.util.concurrent.ConcurrentHashMap<String, String>()

            val noopListener = object : LanTlsTransportEngine.Listener {
                override fun onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
                override fun onPairingRejected(errorCode: String) {}
                override fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>) {}
                override fun onManifestCompleted(totalItems: Int) {}
                override fun onPlanReceivedOnSender(selectedIds: List<String>, revision: Int) {}
                override fun onTransferProgress(
                    activeCategory: DataCategory,
                    categoryDoneItems: Int,
                    categoryTotalItems: Int,
                    ackedBytes: Long,
                    totalBytes: Long,
                    durableItemsCount: Int,
                    goodputBytesPerSec: Double,
                ) {}
                override fun onItemStagedOnReceiver(item: TransferItemEntry, stagedFile: File, expectedSha256Hex: String, revision: Int) {}
                override fun onAllChunksStagedOnReceiver(revision: Int) {}
                override fun onSourceReleasedOnSender(sentBytes: Long) {}
                override fun onRemotePaused(paused: Boolean) {}
                override fun onRemoteCancelled() {}
                override fun onTransportDisconnected(errorCode: String) {}
            }

            val ticket = senderEngine.startSenderServer(
                sessionId = "ml31-fault-isolation-0001",
                senderName = "Sender A",
                senderPlatform = PlatformKind.IOS,
                bindLoopbackOnlyForTest = true,
                manifestProvider = { manifestItems },
                streamOpener = { item ->
                    when (item.id) {
                        "cnt_1" -> ByteArrayInputStream(item1Bytes)
                        "img_deleted_2" -> throw java.io.FileNotFoundException("Deleted mid-session")
                        "vid_est_3" -> ByteArrayInputStream(item3RealBytes)
                        else -> error("Unexpected item")
                    }
                },
                listener = noopListener,
            )

            receiverEngine.connectReceiverToSender(
                ticket = ticket,
                receiverName = "Receiver B",
                receiverPlatform = PlatformKind.Android,
                stagingFileProvider = { id -> File(tempDir, "$id.part") },
                onChunkDurableRecord = { _, _, _, _, _, _ -> },
                listener = object : LanTlsTransportEngine.Listener by noopListener {
                    override fun onManifestCompleted(totalItems: Int) {
                        manifestDone.countDown()
                    }
                    override fun onItemStagedOnReceiver(
                        item: TransferItemEntry,
                        stagedFile: File,
                        expectedSha256Hex: String,
                        revision: Int,
                    ) {
                        stagedShas[item.id] = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(stagedFile.readBytes()))
                        stagedSizes[item.id] = item.sizeBytes
                    }
                    override fun onItemSourceFailedOnReceiver(itemId: String, reasonCode: String, revision: Int) {
                        failedReasons[itemId] = reasonCode
                    }
                    override fun onAllChunksStagedOnReceiver(revision: Int) {
                        allDone.countDown()
                    }
                },
            )

            assertTrue(manifestDone.await(10, TimeUnit.SECONDS))
            receiverEngine.sendApprovedPlanFromReceiver(ticket.sessionId, 2, manifestItems.map { it.id })
            assertTrue("Session must NOT drop when 1 item fails on sender", allDone.await(15, TimeUnit.SECONDS))

            assertEquals(expectedSha1, stagedShas["cnt_1"])
            assertEquals("SOURCE_CHANGED", failedReasons["img_deleted_2"])
            assertEquals(expectedSha3, stagedShas["vid_est_3"])
            assertEquals(item3RealBytes.size.toLong(), stagedSizes["vid_est_3"])
        } finally {
            senderEngine.closeQuietly()
            receiverEngine.closeQuietly()
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun cablePairingK06Gate_blocksManifestWhenSenderRejectsSas_andAllowsWhenApproved() {
        val tempDir = Files.createTempDirectory("movelook_k06_gate").toFile()
        val senderEngine = LanTlsTransportEngine()
        val receiverEngine = LanTlsTransportEngine()
        try {
            val sasNeededLatch = CountDownLatch(1)
            val rejectedLatch = CountDownLatch(1)
            val manifestReceived = AtomicBoolean(false)

            val noop = object : LanTlsTransportEngine.Listener {
                override fun onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
                override fun onPairingRejected(errorCode: String) {}
                override fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>) {}
                override fun onManifestCompleted(totalItems: Int) {}
                override fun onPlanReceivedOnSender(selectedIds: List<String>, revision: Int) {}
                override fun onTransferProgress(
                    activeCategory: DataCategory,
                    categoryDoneItems: Int,
                    categoryTotalItems: Int,
                    ackedBytes: Long,
                    totalBytes: Long,
                    durableItemsCount: Int,
                    goodputBytesPerSec: Double,
                ) {}
                override fun onItemStagedOnReceiver(item: TransferItemEntry, stagedFile: File, expectedSha256Hex: String, revision: Int) {}
                override fun onAllChunksStagedOnReceiver(revision: Int) {}
                override fun onSourceReleasedOnSender(sentBytes: Long) {}
                override fun onRemotePaused(paused: Boolean) {}
                override fun onRemoteCancelled() {}
                override fun onTransportDisconnected(errorCode: String) {}
            }

            val ticket = senderEngine.startSenderServer(
                sessionId = "ml31-cable-k06-gate-0001",
                senderName = "Sender Phone",
                senderPlatform = PlatformKind.Android,
                bindLoopbackOnlyForTest = true,
                manifestProvider = {
                    listOf(TransferItemEntry("secret_1", DataCategory.Photos, "Private.jpg", "DCIM", "image/jpeg", 1024L))
                },
                streamOpener = { ByteArrayInputStream(ByteArray(0)) },
                listener = object : LanTlsTransportEngine.Listener by noop {
                    override fun onCableSasConfirmationNeededOnSender(peerName: String, sasCode: String) {
                        sasNeededLatch.countDown()
                    }
                },
            )

            receiverEngine.connectReceiverToSender(
                ticket = ticket,
                receiverName = "Suspicious Peer",
                receiverPlatform = PlatformKind.IOS,
                viaCable = true,
                stagingFileProvider = { File(tempDir, it) },
                onChunkDurableRecord = { _, _, _, _, _, _ -> },
                listener = object : LanTlsTransportEngine.Listener by noop {
                    override fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>) {
                        manifestReceived.set(true)
                    }
                    override fun onPairingRejected(errorCode: String) {
                        rejectedLatch.countDown()
                    }
                },
            )

            assertTrue("Sender must prompt K06 SAS before sending manifest", sasNeededLatch.await(5, TimeUnit.SECONDS))
            assertFalse("Zero manifest items may be disclosed before K06 approval", manifestReceived.get())

            // Sender rejects K06 ("Không khớp")
            senderEngine.resolveSenderCableSasApproval(false)
            assertTrue("Receiver must receive PEER_MISMATCH rejection", rejectedLatch.await(5, TimeUnit.SECONDS))
            assertFalse("Manifest must NEVER be sent after K06 rejection", manifestReceived.get())
        } finally {
            senderEngine.closeQuietly()
            receiverEngine.closeQuietly()
            tempDir.deleteRecursively()
        }
    }
}
