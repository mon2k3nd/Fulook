package com.movelook.platform.transport

import com.movelook.core.model.DataCategory
import com.movelook.core.model.PlatformKind
import com.movelook.core.model.TransferItemEntry
import com.movelook.core.protocol.MlStreamCopy
import com.movelook.core.protocol.MoveLookProtocol
import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket

/**
 * Real Peer-to-Peer Authenticated TLS 1.3 LAN Transport Engine.
 * - Uses ephemeral EC P-256 X.509v3 certificate pinned to the one-time QR ticket SHA-256.
 * - Enforces single-use nonce HMAC handshake before ANY manifest metadata is revealed.
 * - Separates JSON control frames (0x01) and streaming 256 KiB binary chunk frames (0x02).
 * - Never sends SOURCE_RELEASE until Receiver confirms all required items are durable & verified.
 */
class LanTlsTransportEngine {

    interface Listener {
        fun onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind)
        fun onPairingRejected(errorCode: String)
        fun onManifestPageReceived(page: Int, items: List<TransferItemEntry>)
        fun onManifestCompleted(totalItems: Int)
        fun onPlanReceivedOnSender(selectedIds: List<String>, revision: Int)
        fun onTransferProgress(
            activeCategory: DataCategory,
            categoryDoneItems: Int,
            categoryTotalItems: Int,
            ackedBytes: Long,
            totalBytes: Long,
            durableItemsCount: Int,
            goodputBytesPerSec: Double,
        )
        fun onItemStagedOnReceiver(
            item: TransferItemEntry,
            stagedFile: File,
            expectedSha256Hex: String,
            revision: Int,
        )
        fun onAllChunksStagedOnReceiver(revision: Int)
        fun onSourceReleasedOnSender(sentBytes: Long)
        fun onRemotePaused(paused: Boolean)
        fun onRemoteCancelled()
        fun onTransportDisconnected(errorCode: String)
    }

    @Volatile
    private var serverSocket: SSLServerSocket? = null
    @Volatile
    private var onboardHttpSocket: java.net.ServerSocket? = null
    @Volatile
    private var activeSocket: SSLSocket? = null
    @Volatile
    private var dataOut: DataOutputStream? = null
    private val seqCounter = AtomicInteger(0)
    private val lastAckSeq = AtomicInteger(0)
    private val ticketConsumed = AtomicBoolean(false)
    private val pausedFlag = AtomicBoolean(false)
    private val cancelledFlag = AtomicBoolean(false)

    @Volatile
    private var activeTicket: MoveLookProtocol.PairingTicket? = null
    @Volatile
    private var activeIdentity: EphemeralTlsIdentity? = null

    fun discoverLanIpv4Addresses(): List<String> {
        val result = mutableListOf<String>()
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return listOf("127.0.0.1")
            for (nif in ifaces) {
                if (!nif.isUp || nif.isLoopback) continue
                for (addr in nif.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress && !addr.isLinkLocalAddress) {
                        addr.hostAddress?.let(result::add)
                    }
                }
            }
        } catch (_: Exception) {
        }
        return if (result.isEmpty()) listOf("127.0.0.1") else result.distinct()
    }

    /**
     * Starts an authenticated TLS server on the Sender and returns the one-time 120s QR PairingTicket.
     */
    fun startSenderServer(
        sessionId: String,
        senderName: String,
        senderPlatform: PlatformKind,
        bindLoopbackOnlyForTest: Boolean = false,
        apkFileProvider: (() -> File?)? = null,
        manifestProvider: () -> List<TransferItemEntry>,
        streamOpener: (TransferItemEntry) -> InputStream,
        listener: Listener,
    ): MoveLookProtocol.PairingTicket {
        closeQuietly()
        cancelledFlag.set(false)
        pausedFlag.set(false)
        ticketConsumed.set(false)
        seqCounter.set(0)
        lastAckSeq.set(0)

        val identity = EphemeralTlsIdentity.generate()
        activeIdentity = identity
        val sslCtx = identity.createServerSslContext()
        val srv = (sslCtx.serverSocketFactory.createServerSocket() as SSLServerSocket).apply {
            reuseAddress = true
            val preferred = enabledProtocols.filter { it == "TLSv1.3" || it == "TLSv1.2" }
            if (preferred.isNotEmpty()) enabledProtocols = preferred.toTypedArray()
            bind(InetSocketAddress(0))
        }
        serverSocket = srv

        val httpSrv = java.net.ServerSocket().apply {
            reuseAddress = true
            bind(InetSocketAddress(0))
        }
        onboardHttpSocket = httpSrv

        val nonce = MoveLookProtocol.generateRandomHex(16)
        val ips = if (bindLoopbackOnlyForTest) listOf("127.0.0.1") else discoverLanIpv4Addresses()
        val ticket = MoveLookProtocol.PairingTicket(
            sessionId = sessionId,
            addresses = ips,
            port = srv.localPort,
            certSha256Hex = identity.certificateSha256Hex,
            nonceHex = nonce,
            expiresAtEpochMs = System.currentTimeMillis() + MoveLookProtocol.QR_TTL_MS,
            senderName = senderName,
            senderOs = senderPlatform.displayName,
            onboardHttpPort = httpSrv.localPort,
        )
        activeTicket = ticket

        Thread({
            runOnboardingHttpLoop(
                httpSrv = httpSrv,
                senderName = senderName,
                apkFileProvider = apkFileProvider,
            )
        }, "MoveLook-H04-Onboard").apply { isDaemon = true }.start()

        Thread({
            runSenderAcceptLoop(
                srv = srv,
                ticket = ticket,
                senderName = senderName,
                senderPlatform = senderPlatform,
                manifestProvider = manifestProvider,
                streamOpener = streamOpener,
                listener = listener,
            )
        }, "MoveLook-TLS-Sender").apply { isDaemon = true }.start()

        return ticket
    }

    /**
     * Serves H04 "Mở bằng MoveLook" in the external browser when an uninstalled phone scans
     * the QR code with its native Camera app over local Wi-Fi. Zero user data or pairing secrets
     * ever cross this HTTP socket (secrets remain strictly in the client-side '#' URL fragment).
     */
    private fun runOnboardingHttpLoop(
        httpSrv: java.net.ServerSocket,
        senderName: String,
        apkFileProvider: (() -> File?)?,
    ) {
        while (!cancelledFlag.get() && !httpSrv.isClosed) {
            val client = try {
                httpSrv.accept()
            } catch (_: Exception) {
                return
            }
            Thread({
                client.use { sock ->
                    try {
                        sock.soTimeout = 8000
                        val reader = sock.getInputStream().bufferedReader(Charsets.UTF_8)
                        val reqLine = reader.readLine() ?: return@use
                        // Drain request headers
                        while (true) {
                            val h = reader.readLine()
                            if (h.isNullOrEmpty()) break
                        }
                        val path = reqLine.split(" ").getOrNull(1)?.substringBefore("?") ?: "/ml"
                        val out = sock.getOutputStream()
                        val apkFile = apkFileProvider?.invoke()?.takeIf { it.isFile && it.canRead() }

                        if (path == "/movelook.apk" && apkFile != null) {
                            val headers = buildString {
                                append("HTTP/1.1 200 OK\r\n")
                                append("Content-Type: application/vnd.android.package-archive\r\n")
                                append("Content-Length: ${apkFile.length()}\r\n")
                                append("Content-Disposition: attachment; filename=\"MoveLook-V31.apk\"\r\n")
                                append("Referrer-Policy: no-referrer\r\n")
                                append("Cache-Control: no-store\r\n")
                                append("Connection: close\r\n\r\n")
                            }
                            out.write(headers.toByteArray(Charsets.UTF_8))
                            apkFile.inputStream().use { fis ->
                                val buf = ByteArray(64 * 1024)
                                while (true) {
                                    val r = fis.read(buf)
                                    if (r <= 0) break
                                    out.write(buf, 0, r)
                                }
                            }
                            out.flush()
                        } else {
                            val safeSender = senderName
                                .replace("&", "&amp;")
                                .replace("<", "&lt;")
                                .replace(">", "&gt;")
                                .replace("\"", "&quot;")
                            val hasApk = apkFile != null
                            val html = buildH04OnboardingHtml(safeSender, hasApk)
                            val bodyBytes = html.toByteArray(Charsets.UTF_8)
                            val headers = buildString {
                                append("HTTP/1.1 200 OK\r\n")
                                append("Content-Type: text/html; charset=utf-8\r\n")
                                append("Content-Length: ${bodyBytes.size}\r\n")
                                append("Referrer-Policy: no-referrer\r\n")
                                append("X-Content-Type-Options: nosniff\r\n")
                                append("Cache-Control: no-store\r\n")
                                append("Connection: close\r\n\r\n")
                            }
                            out.write(headers.toByteArray(Charsets.UTF_8))
                            out.write(bodyBytes)
                            out.flush()
                        }
                    } catch (_: Exception) {
                    }
                }
            }, "MoveLook-H04-Client").apply { isDaemon = true }.start()
        }
    }

    private fun buildH04OnboardingHtml(safeSenderName: String, hasDirectApk: Boolean): String {
        val apkBtn = if (hasDirectApk) {
            """<a class="cta" href="/movelook.apk">Cài MoveLook cho Android (.apk)</a>"""
        } else {
            ""
        }
        val openClass = if (hasDirectApk) "alt" else "cta"
        return """<!doctype html>
<html lang="vi"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Mở bằng MoveLook</title>
<style>
*{box-sizing:border-box}body{margin:0;min-height:100dvh;display:flex;flex-direction:column;justify-content:space-between;padding:28px 24px 32px;font-family:system-ui,-apple-system,sans-serif;color:#112545;background:linear-gradient(172deg,#f4f9ff,#fff 44%)}
.mid{margin:auto 0;text-align:center}
.mark{width:76px;height:76px;margin:0 auto 20px;display:block}
h1{font-size:30px;line-height:1.18;letter-spacing:-.04em;margin:0 0 12px}
p{font-size:15px;line-height:1.55;color:#506684;margin:0 auto;max-width:320px}
.foot{display:flex;flex-direction:column;gap:10px;width:100%;max-width:380px;margin:0 auto}
.cta,.alt{display:flex;align-items:center;justify-content:center;min-height:54px;border-radius:22px;font-weight:700;font-size:16px;text-decoration:none;border:0;cursor:pointer;width:100%}
.cta{background:#155fe8;color:#fff;box-shadow:0 8px 20px -12px #1853df99}
.alt{background:#edf5ff;color:#1e54ab}
small{display:block;text-align:center;font-size:13px;color:#586e86;margin-top:6px;line-height:1.5}
</style></head><body>
<div class="mid">
<svg class="mark" viewBox="-145 -145 290 290" aria-hidden="true">
<defs>
<linearGradient id="g0" x2=".6" y2="1"><stop stop-color="#a6e3ff"/><stop offset="1" stop-color="#51b5fc"/></linearGradient>
<linearGradient id="g1" x2=".6" y2="1"><stop stop-color="#397dfb"/><stop offset="1" stop-color="#104fce"/></linearGradient>
<mask id="m0" maskUnits="userSpaceOnUse" x="-500" y="-500" width="1000" height="1000"><rect x="-500" y="-500" width="1000" height="1000" fill="white"/><path d="M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63H260V-63Z" fill="black"/></mask>
<mask id="m1" maskUnits="userSpaceOnUse" x="-500" y="-500" width="1000" height="1000"><rect x="-500" y="-500" width="1000" height="1000" fill="white"/><path d="M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63 L-2 63 Q8 63 16 54 L53.95 6.3 Q59.8 0 53.95 -6.3 L12 -55 Q5 -63 -4 -63Z" fill="black"/></mask>
</defs>
<g mask="url(#m1)"><g transform="translate(41 32) skewX(-8.53)"><path d="M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z" fill="url(#g1)"/></g></g>
<g mask="url(#m0)"><g transform="translate(-41 -32) skewX(-8.53)"><path d="M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z" fill="url(#g0)"/></g></g>
</svg>
<h1>Mở bằng MoveLook</h1>
<p>Máy gửi: <b>$safeSenderName</b>.<br>Cài ứng dụng MoveLook trên máy này, sau đó mở ứng dụng, chọn <b>Nhận</b> và quét lại mã QR nếu phiên đã hết hạn.</p>
</div>
<div class="foot">
$apkBtn
<a id="openApp" class="$openClass" href="movelook://pair">Đã cài ứng dụng · Mở MoveLook</a>
<small>Kết nối trực tiếp qua mạng nội bộ TLS 1.3 · Không tải dữ liệu lên đám mây.</small>
</div>
<script>
(function(){
  var h = window.location.hash || "";
  var bt = document.getElementById("openApp");
  if (bt && h) bt.href = "movelook://pair" + h;
})();
</script>
</body></html>"""
    }

    private fun runSenderAcceptLoop(
        srv: SSLServerSocket,
        ticket: MoveLookProtocol.PairingTicket,
        senderName: String,
        senderPlatform: PlatformKind,
        manifestProvider: () -> List<TransferItemEntry>,
        streamOpener: (TransferItemEntry) -> InputStream,
        listener: Listener,
    ) {
        try {
            while (!cancelledFlag.get() && !srv.isClosed) {
                val client = (srv.accept() as SSLSocket).apply {
                    soTimeout = 30_000
                    val preferred = enabledProtocols.filter { it == "TLSv1.3" || it == "TLSv1.2" }
                    if (preferred.isNotEmpty()) enabledProtocols = preferred.toTypedArray()
                }
                if (ticket.isExpired()) {
                    client.closeQuietly()
                    listener.onPairingRejected("PAIR_EXPIRED")
                    continue
                }
                if (!ticketConsumed.compareAndSet(false, true)) {
                    // Reject concurrent or replay QR scan without disclosing manifest
                    try {
                        client.startHandshake()
                        val out = DataOutputStream(client.outputStream)
                        sendControl(
                            out = out,
                            sessionId = ticket.sessionId,
                            revision = 0,
                            type = "ERROR",
                            payload = JSONObject().put("code", "PEER_MISMATCH"),
                        )
                    } catch (_: Exception) {
                    } finally {
                        client.closeQuietly()
                    }
                    continue
                }

                // Single peer accepted — close listening socket immediately
                srv.closeQuietly()
                handleAuthenticatedSenderSession(
                    sock = client,
                    ticket = ticket,
                    senderName = senderName,
                    senderPlatform = senderPlatform,
                    manifestProvider = manifestProvider,
                    streamOpener = streamOpener,
                    listener = listener,
                )
                return
            }
        } catch (_: Exception) {
            if (!cancelledFlag.get() && activeSocket == null) {
                listener.onTransportDisconnected("LINK_LOST")
            }
        }
    }

    private fun handleAuthenticatedSenderSession(
        sock: SSLSocket,
        ticket: MoveLookProtocol.PairingTicket,
        senderName: String,
        senderPlatform: PlatformKind,
        manifestProvider: () -> List<TransferItemEntry>,
        streamOpener: (TransferItemEntry) -> InputStream,
        listener: Listener,
    ) {
        try {
            sock.startHandshake()
            val input = DataInputStream(sock.inputStream)
            val output = DataOutputStream(sock.outputStream)
            activeSocket = sock
            dataOut = output

            // 1. Verify Receiver HELLO proof
            val first = MoveLookProtocol.readFrameHeader(input)
            if (first !is MoveLookProtocol.IncomingFrame.Control ||
                first.envelope.type != "HELLO" ||
                first.envelope.sessionId != ticket.sessionId
            ) {
                sendControl(output, ticket.sessionId, 0, "ERROR", JSONObject().put("code", "PEER_MISMATCH"))
                sock.closeQuietly()
                listener.onPairingRejected("PEER_MISMATCH")
                return
            }
            lastAckSeq.set(first.envelope.seq)
            val expectedReceiverProof = MoveLookProtocol.computeHandshakeProofHex(
                nonceHex = ticket.nonceHex,
                sessionId = ticket.sessionId,
                role = "receive",
            )
            val providedProof = first.envelope.payload.optString("proof", "")
            if (!MessageDigest.isEqual(
                    providedProof.toByteArray(Charsets.UTF_8),
                    expectedReceiverProof.toByteArray(Charsets.UTF_8),
                )
            ) {
                sendControl(output, ticket.sessionId, 0, "ERROR", JSONObject().put("code", "PEER_MISMATCH"))
                sock.closeQuietly()
                listener.onPairingRejected("PEER_MISMATCH")
                return
            }

            val receiverName = first.envelope.payload.optString("deviceName", "Android").take(64)
            val receiverOsStr = first.envelope.payload.optString("os", "Android")
            val receiverOs = if (receiverOsStr.equals("iOS", ignoreCase = true)) PlatformKind.IOS else PlatformKind.Android

            // Send Sender HELLO proof back
            val senderProof = MoveLookProtocol.computeHandshakeProofHex(
                nonceHex = ticket.nonceHex,
                sessionId = ticket.sessionId,
                role = "send",
            )
            sendControl(
                out = output,
                sessionId = ticket.sessionId,
                revision = 0,
                type = "HELLO",
                payload = JSONObject().apply {
                    put("deviceName", senderName)
                    put("os", senderPlatform.displayName)
                    put("proof", senderProof)
                },
            )

            sock.soTimeout = 120_000
            listener.onPeerAuthenticated(receiverName, receiverOs)

            // 2. Stream paginated manifest (50 items per page) ONLY after mutual authentication
            val allItems = manifestProvider()
            val itemMap = allItems.associateBy { it.id }
            val pages = allItems.chunked(50)
            pages.forEachIndexed { pageIdx, batch ->
                val arr = JSONArray()
                batch.forEach { item ->
                    arr.put(
                        JSONObject().apply {
                            put("id", item.id)
                            put("kind", item.category.iconName)
                            put("catIdx", item.category.index)
                            put("name", item.displayName)
                            put("relPath", item.relativePath)
                            put("mime", item.mimeType)
                            put("bytes", item.sizeBytes)
                            put("modMs", item.modifiedEpochMs)
                            if (item.packageName != null) put("pkg", item.packageName)
                        }
                    )
                }
                sendControl(
                    out = output,
                    sessionId = ticket.sessionId,
                    revision = 1,
                    type = "MANIFEST_PAGE",
                    payload = JSONObject().apply {
                        put("page", pageIdx + 1)
                        put("items", arr)
                    },
                )
            }
            sendControl(
                out = output,
                sessionId = ticket.sessionId,
                revision = 1,
                type = "MANIFEST_END",
                payload = JSONObject().put("totalItems", allItems.size),
            )

            // 3. Control loop on Sender: wait for PLAN -> stream chunks -> wait for CHUNK_ACK & SOURCE_RELEASE
            var approvedIds: List<String> = emptyList()
            var planRevision = 1
            var totalPlannedBytes = 0L
            var ackedBytes = 0L
            val ackedChunks = HashSet<String>()
            var ewmaBps = 0.0
            var lastSpeedTickMs = System.nanoTime() / 1_000_000L
            var windowBytes = 0L

            while (!cancelledFlag.get() && !sock.isClosed) {
                val frame = MoveLookProtocol.readFrameHeader(input)
                if (frame is MoveLookProtocol.IncomingFrame.Control) {
                    val env = frame.envelope
                    if (env.sessionId != ticket.sessionId) continue
                    lastAckSeq.set(env.seq)
                    when (env.type) {
                        "PLAN" -> {
                            planRevision = env.revision
                            val idsJson = env.payload.getJSONArray("itemIds")
                            val ids = List(idsJson.length()) { i -> idsJson.getString(i) }
                                .filter { it in itemMap }
                            approvedIds = ids
                            totalPlannedBytes = ids.sumOf { itemMap.getValue(it).sizeBytes }
                            listener.onPlanReceivedOnSender(ids, planRevision)
                            sendControl(
                                out = output,
                                sessionId = ticket.sessionId,
                                revision = planRevision,
                                type = "READY",
                                payload = JSONObject().put("acceptedCount", ids.size),
                            )
                            // Start streaming approved items on dedicated sender worker thread
                            val chosenItems = ids.map { itemMap.getValue(it) }
                                .filter { it.category != DataCategory.Apps }
                            Thread({
                                streamItemsToReceiver(
                                    output = output,
                                    sessionId = ticket.sessionId,
                                    revision = planRevision,
                                    items = chosenItems,
                                    streamOpener = streamOpener,
                                    listener = listener,
                                )
                            }, "MoveLook-ChunkStreamer").apply { isDaemon = true }.start()
                        }
                        "CHUNK_ACK" -> {
                            val itemId = env.payload.getString("itemId")
                            val idx = env.payload.getInt("idx")
                            val chunkBytes = env.payload.optLong("bytes", 0L)
                            val key = "$planRevision:$itemId:$idx"
                            if (env.payload.optBoolean("durable", false) && ackedChunks.add(key)) {
                                ackedBytes += chunkBytes
                                windowBytes += chunkBytes
                                val nowMs = System.nanoTime() / 1_000_000L
                                val dtSec = (nowMs - lastSpeedTickMs) / 1000.0
                                if (dtSec >= 0.5) {
                                    val instant = windowBytes / dtSec
                                    ewmaBps = if (ewmaBps <= 0.0) instant else (0.2 * instant + 0.8 * ewmaBps)
                                    windowBytes = 0L
                                    lastSpeedTickMs = nowMs
                                }
                                val item = itemMap[itemId]
                                val cat = item?.category ?: DataCategory.Documents
                                val catItems = approvedIds.mapNotNull { itemMap[it] }.filter { it.category == cat }
                                val durableItems = env.payload.optInt("durableItems", 0)
                                listener.onTransferProgress(
                                    activeCategory = cat,
                                    categoryDoneItems = minOf(durableItems, catItems.size.coerceAtLeast(1)),
                                    categoryTotalItems = catItems.size.coerceAtLeast(1),
                                    ackedBytes = ackedBytes,
                                    totalBytes = totalPlannedBytes,
                                    durableItemsCount = durableItems,
                                    goodputBytesPerSec = ewmaBps,
                                )
                            }
                        }
                        "PAUSE" -> {
                            pausedFlag.set(true)
                            listener.onRemotePaused(true)
                        }
                        "RESUME" -> {
                            pausedFlag.set(false)
                            lastSpeedTickMs = System.nanoTime() / 1_000_000L
                            windowBytes = 0L
                            listener.onRemotePaused(false)
                        }
                        "CANCEL" -> {
                            cancelledFlag.set(true)
                            listener.onRemoteCancelled()
                            closeQuietly()
                            return
                        }
                        "SOURCE_RELEASE" -> {
                            sendControl(
                                out = output,
                                sessionId = ticket.sessionId,
                                revision = env.revision,
                                type = "SOURCE_RELEASE_ACK",
                                payload = JSONObject().put("released", true),
                            )
                            listener.onSourceReleasedOnSender(ackedBytes.coerceAtLeast(totalPlannedBytes))
                            closeQuietly()
                            return
                        }
                    }
                }
            }
        } catch (_: Exception) {
            if (!cancelledFlag.get()) {
                listener.onTransportDisconnected("LINK_LOST")
            }
        }
    }

    private fun streamItemsToReceiver(
        output: DataOutputStream,
        sessionId: String,
        revision: Int,
        items: List<TransferItemEntry>,
        streamOpener: (TransferItemEntry) -> InputStream,
        listener: Listener,
    ) {
        try {
            // Order by priority per docs/03-ENGINE.md: Contacts, Calendar, Notes, Wallpaper, Docs, Audio, Photos, Videos
            val priorityOrder = listOf(
                DataCategory.Contacts,
                DataCategory.Calendar,
                DataCategory.Notes,
                DataCategory.Wallpaper,
                DataCategory.Documents,
                DataCategory.Recordings,
                DataCategory.Music,
                DataCategory.Photos,
                DataCategory.Videos,
            )
            val ordered = items.sortedBy { priorityOrder.indexOf(it.category).let { idx -> if (idx < 0) 99 else idx } }

            for (item in ordered) {
                if (cancelledFlag.get()) return
                // Compute full source SHA-256 first to lock integrity proof
                val fullMd = MessageDigest.getInstance("SHA-256")
                var actualLen = 0L
                streamOpener(item).use { s ->
                    val b = ByteArray(64 * 1024)
                    while (true) {
                        val r = s.read(b)
                        if (r <= 0) break
                        fullMd.update(b, 0, r)
                        actualLen += r
                    }
                }
                val itemShaHex = EphemeralTlsIdentity.toHex(fullMd.digest())

                if (actualLen == 0L) {
                    waitIfPaused()
                    if (cancelledFlag.get()) return
                    writeBinaryChunk(
                        out = output,
                        header = MoveLookProtocol.ChunkHeader(
                            sessionId = sessionId,
                            revision = revision,
                            itemId = item.id,
                            chunkIndex = 0,
                            offsetBytes = 0L,
                            lengthBytes = 0,
                            chunkSha256Hex = itemShaHex,
                            itemTotalBytes = 0L,
                            itemSha256Hex = itemShaHex,
                        ),
                        chunkBytes = ByteArray(0),
                        length = 0,
                    )
                    continue
                }

                streamOpener(item).use { input ->
                    val chunkBuf = ByteArray(MoveLookProtocol.DEFAULT_CHUNK_SIZE)
                    var offset = 0L
                    var chunkIdx = 0
                    while (offset < actualLen && !cancelledFlag.get()) {
                        waitIfPaused()
                        if (cancelledFlag.get()) return
                        val want = minOf(chunkBuf.size.toLong(), actualLen - offset).toInt()
                        var readSoFar = 0
                        while (readSoFar < want) {
                            val r = input.read(chunkBuf, readSoFar, want - readSoFar)
                            if (r <= 0) break
                            readSoFar += r
                        }
                        if (readSoFar <= 0) break
                        val chunkSha = EphemeralTlsIdentity.toHex(
                            MessageDigest.getInstance("SHA-256").apply {
                                update(chunkBuf, 0, readSoFar)
                            }.digest()
                        )
                        val isLast = (offset + readSoFar) >= actualLen
                        writeBinaryChunk(
                            out = output,
                            header = MoveLookProtocol.ChunkHeader(
                                sessionId = sessionId,
                                revision = revision,
                                itemId = item.id,
                                chunkIndex = chunkIdx,
                                offsetBytes = offset,
                                lengthBytes = readSoFar,
                                chunkSha256Hex = chunkSha,
                                itemTotalBytes = actualLen,
                                itemSha256Hex = if (isLast) itemShaHex else null,
                            ),
                            chunkBytes = chunkBuf,
                            length = readSoFar,
                        )
                        offset += readSoFar
                        chunkIdx++
                    }
                }
            }
        } catch (_: Exception) {
            if (!cancelledFlag.get()) {
                listener.onTransportDisconnected("LINK_LOST")
            }
        }
    }

    /**
     * Connects Receiver to Sender over certificate-pinned TLS 1.3 using the scanned one-time QR PairingTicket.
     */
    fun connectReceiverToSender(
        ticket: MoveLookProtocol.PairingTicket,
        receiverName: String,
        receiverPlatform: PlatformKind,
        stagingFileProvider: (String) -> File,
        onChunkDurableRecord: (revision: Int, itemId: String, chunkIdx: Int, offset: Long, length: Int, digest: ByteArray) -> Unit,
        listener: Listener,
    ) {
        closeQuietly()
        cancelledFlag.set(false)
        pausedFlag.set(false)
        seqCounter.set(0)
        lastAckSeq.set(0)
        activeTicket = ticket

        if (ticket.isExpired()) {
            listener.onPairingRejected("PAIR_EXPIRED")
            return
        }

        Thread({
            try {
                val sslCtx = EphemeralTlsIdentity.createPinnedClientSslContext(ticket.certSha256Hex)
                var connectedSock: SSLSocket? = null
                for (ip in ticket.addresses) {
                    try {
                        val s = (sslCtx.socketFactory.createSocket() as SSLSocket).apply {
                            val preferred = enabledProtocols.filter { it == "TLSv1.3" || it == "TLSv1.2" }
                            if (preferred.isNotEmpty()) enabledProtocols = preferred.toTypedArray()
                            connect(InetSocketAddress(ip, ticket.port), 6_000)
                            soTimeout = 30_000
                            startHandshake()
                        }
                        connectedSock = s
                        break
                    } catch (_: Exception) {
                    }
                }
                val sock = connectedSock ?: run {
                    listener.onTransportDisconnected("LINK_LOST")
                    return@Thread
                }

                val input = DataInputStream(sock.inputStream)
                val output = DataOutputStream(sock.outputStream)
                activeSocket = sock
                dataOut = output

                // 1. Send Receiver HELLO with single-use nonce HMAC proof
                val receiverProof = MoveLookProtocol.computeHandshakeProofHex(
                    nonceHex = ticket.nonceHex,
                    sessionId = ticket.sessionId,
                    role = "receive",
                )
                sendControl(
                    out = output,
                    sessionId = ticket.sessionId,
                    revision = 0,
                    type = "HELLO",
                    payload = JSONObject().apply {
                        put("deviceName", receiverName)
                        put("os", receiverPlatform.displayName)
                        put("proof", receiverProof)
                    },
                )

                // 2. Verify Sender HELLO response
                val reply = MoveLookProtocol.readFrameHeader(input)
                if (reply !is MoveLookProtocol.IncomingFrame.Control) {
                    sock.closeQuietly()
                    listener.onPairingRejected("PEER_MISMATCH")
                    return@Thread
                }
                if (reply.envelope.type == "ERROR") {
                    sock.closeQuietly()
                    listener.onPairingRejected(reply.envelope.payload.optString("code", "PEER_MISMATCH"))
                    return@Thread
                }
                val expectedSenderProof = MoveLookProtocol.computeHandshakeProofHex(
                    nonceHex = ticket.nonceHex,
                    sessionId = ticket.sessionId,
                    role = "send",
                )
                val actualSenderProof = reply.envelope.payload.optString("proof", "")
                if (reply.envelope.type != "HELLO" ||
                    !MessageDigest.isEqual(
                        actualSenderProof.toByteArray(Charsets.UTF_8),
                        expectedSenderProof.toByteArray(Charsets.UTF_8),
                    )
                ) {
                    sock.closeQuietly()
                    listener.onPairingRejected("PEER_MISMATCH")
                    return@Thread
                }
                lastAckSeq.set(reply.envelope.seq)
                val senderName = reply.envelope.payload.optString("deviceName", ticket.senderName)
                val senderOsStr = reply.envelope.payload.optString("os", ticket.senderOs)
                val senderPlatform = if (senderOsStr.equals("iOS", true)) PlatformKind.IOS else PlatformKind.Android
                sock.soTimeout = 120_000
                listener.onPeerAuthenticated(senderName, senderPlatform)

                // 3. Receiver main frame loop: MANIFEST_PAGE -> MANIFEST_END -> READY -> binary chunks
                val manifestMap = LinkedHashMap<String, TransferItemEntry>()
                var expectedBinaryItemCount = 0
                var stagedItemsCount = 0
                var totalPlannedBytes = 0L
                var receivedDurableBytes = 0L
                var ewmaBps = 0.0
                var lastSpeedTickMs = System.nanoTime() / 1_000_000L
                var windowBytes = 0L

                while (!cancelledFlag.get() && !sock.isClosed) {
                    val frame = MoveLookProtocol.readFrameHeader(input)
                    when (frame) {
                        is MoveLookProtocol.IncomingFrame.Control -> {
                            val env = frame.envelope
                            if (env.sessionId != ticket.sessionId) continue
                            lastAckSeq.set(env.seq)
                            when (env.type) {
                                "MANIFEST_PAGE" -> {
                                    val page = env.payload.getInt("page")
                                    val arr = env.payload.getJSONArray("items")
                                    val parsed = mutableListOf<TransferItemEntry>()
                                    for (i in 0 until arr.length()) {
                                        val o = arr.getJSONObject(i)
                                        val cat = DataCategory.fromIndex(o.optInt("catIdx", 3))
                                        val entry = TransferItemEntry(
                                            id = o.getString("id"),
                                            category = cat,
                                            displayName = o.optString("name", "file"),
                                            relativePath = o.optString("relPath", ""),
                                            mimeType = o.optString("mime", "application/octet-stream"),
                                            sizeBytes = o.optLong("bytes", 0L),
                                            modifiedEpochMs = o.optLong("modMs", 0L),
                                            packageName = o.optString("pkg", "").takeIf { it.isNotEmpty() },
                                        )
                                        manifestMap[entry.id] = entry
                                        parsed.add(entry)
                                    }
                                    listener.onManifestPageReceived(page, parsed)
                                }
                                "MANIFEST_END" -> {
                                    listener.onManifestCompleted(manifestMap.size)
                                }
                                "READY" -> {
                                    expectedBinaryItemCount = approvedPlanIdsOnReceiver
                                        .mapNotNull { manifestMap[it] }
                                        .count { it.category != DataCategory.Apps }
                                    totalPlannedBytes = approvedPlanIdsOnReceiver
                                        .mapNotNull { manifestMap[it] }
                                        .filter { it.category != DataCategory.Apps }
                                        .sumOf { it.sizeBytes }
                                    stagedItemsCount = 0
                                    receivedDurableBytes = 0L
                                    lastSpeedTickMs = System.nanoTime() / 1_000_000L
                                    windowBytes = 0L
                                    if (expectedBinaryItemCount == 0) {
                                        listener.onAllChunksStagedOnReceiver(env.revision)
                                    }
                                }
                                "PAUSE" -> {
                                    pausedFlag.set(true)
                                    listener.onRemotePaused(true)
                                }
                                "RESUME" -> {
                                    pausedFlag.set(false)
                                    lastSpeedTickMs = System.nanoTime() / 1_000_000L
                                    windowBytes = 0L
                                    listener.onRemotePaused(false)
                                }
                                "CANCEL" -> {
                                    cancelledFlag.set(true)
                                    listener.onRemoteCancelled()
                                    closeQuietly()
                                    return@Thread
                                }
                                "SOURCE_RELEASE_ACK" -> {
                                    closeQuietly()
                                    return@Thread
                                }
                            }
                        }

                        is MoveLookProtocol.IncomingFrame.Chunk -> {
                            val hdr = frame.header
                            if (hdr.sessionId != ticket.sessionId || hdr.itemId !in approvedPlanSetOnReceiver) {
                                // Drain unexpected bytes safely and reject
                                skipExactly(input, hdr.lengthBytes.toLong())
                                continue
                            }
                            val item = manifestMap[hdr.itemId] ?: run {
                                skipExactly(input, hdr.lengthBytes.toLong())
                                continue
                            }
                            val stageFile = stagingFileProvider(hdr.itemId)
                            if (hdr.chunkIndex == 0 && hdr.offsetBytes == 0L && stageFile.exists()) {
                                stageFile.delete()
                            }

                            val chunkMd = MessageDigest.getInstance("SHA-256")
                            if (hdr.lengthBytes > 0) {
                                FileOutputStream(stageFile, hdr.offsetBytes > 0L).use { fos ->
                                    val copyRes = MlStreamCopy.copy(
                                        length = hdr.lengthBytes.toLong(),
                                        src = { buf, want -> input.read(buf, 0, want) },
                                        dst = { buf, off, len ->
                                            chunkMd.update(buf, off, len)
                                            fos.write(buf, off, len)
                                            len
                                        },
                                        progress = { cancelledFlag.get() },
                                    )
                                    fos.flush()
                                    fos.fd.sync()
                                    if (copyRes.status != MlStreamCopy.ML_OK) {
                                        throw IllegalStateException("Chunk stream interrupted: ${copyRes.status}")
                                    }
                                }
                            } else {
                                FileOutputStream(stageFile, false).use { fos ->
                                    fos.flush()
                                    fos.fd.sync()
                                }
                            }

                            val digestBytes = chunkMd.digest()
                            val actualChunkSha = EphemeralTlsIdentity.toHex(digestBytes)
                            if (hdr.lengthBytes > 0 && !actualChunkSha.equals(hdr.chunkSha256Hex, ignoreCase = true)) {
                                stageFile.delete()
                                throw IllegalStateException("HASH_MISMATCH on chunk ${hdr.chunkIndex}")
                            }

                            // Persist chunk record to durable journal BEFORE sending CHUNK_ACK!
                            onChunkDurableRecord(
                                hdr.revision,
                                hdr.itemId,
                                hdr.chunkIndex,
                                hdr.offsetBytes,
                                hdr.lengthBytes,
                                digestBytes,
                            )

                            val fileComplete = (hdr.offsetBytes + hdr.lengthBytes) >= hdr.itemTotalBytes
                            if (fileComplete && hdr.itemSha256Hex != null) {
                                stagedItemsCount++
                                listener.onItemStagedOnReceiver(
                                    item = item,
                                    stagedFile = stageFile,
                                    expectedSha256Hex = hdr.itemSha256Hex,
                                    revision = hdr.revision,
                                )
                            }

                            receivedDurableBytes += hdr.lengthBytes.toLong()
                            windowBytes += hdr.lengthBytes.toLong()
                            val nowMs = System.nanoTime() / 1_000_000L
                            val dtSec = (nowMs - lastSpeedTickMs) / 1000.0
                            if (dtSec >= 0.5) {
                                val instant = windowBytes / dtSec
                                ewmaBps = if (ewmaBps <= 0.0) instant else (0.2 * instant + 0.8 * ewmaBps)
                                windowBytes = 0L
                                lastSpeedTickMs = nowMs
                            }

                            sendControl(
                                out = output,
                                sessionId = ticket.sessionId,
                                revision = hdr.revision,
                                type = "CHUNK_ACK",
                                payload = JSONObject().apply {
                                    put("itemId", hdr.itemId)
                                    put("idx", hdr.chunkIndex)
                                    put("durable", true)
                                    put("bytes", hdr.lengthBytes)
                                    put("durableItems", stagedItemsCount)
                                },
                            )

                            val catItems = approvedPlanIdsOnReceiver
                                .mapNotNull { manifestMap[it] }
                                .filter { it.category == item.category }
                            listener.onTransferProgress(
                                activeCategory = item.category,
                                categoryDoneItems = minOf(stagedItemsCount, catItems.size.coerceAtLeast(1)),
                                categoryTotalItems = catItems.size.coerceAtLeast(1),
                                ackedBytes = receivedDurableBytes,
                                totalBytes = totalPlannedBytes,
                                durableItemsCount = stagedItemsCount,
                                goodputBytesPerSec = ewmaBps,
                            )

                            if (fileComplete && stagedItemsCount >= expectedBinaryItemCount) {
                                listener.onAllChunksStagedOnReceiver(hdr.revision)
                            }
                        }
                    }
                }
            } catch (_: Exception) {
                if (!cancelledFlag.get()) {
                    listener.onTransportDisconnected("LINK_LOST")
                }
            }
        }, "MoveLook-TLS-Receiver").apply { isDaemon = true }.start()
    }

    @Volatile
    private var approvedPlanIdsOnReceiver: List<String> = emptyList()
    @Volatile
    private var approvedPlanSetOnReceiver: Set<String> = emptySet()

    fun sendApprovedPlanFromReceiver(sessionId: String, revision: Int, selectedIds: List<String>) {
        approvedPlanIdsOnReceiver = selectedIds
        approvedPlanSetOnReceiver = selectedIds.toHashSet()
        val out = dataOut ?: return
        Thread({
            try {
                sendControl(
                    out = out,
                    sessionId = sessionId,
                    revision = revision,
                    type = "PLAN",
                    payload = JSONObject().put("itemIds", JSONArray(selectedIds)),
                )
            } catch (_: Exception) {
            }
        }, "MoveLook-SendPlan").start()
    }

    fun sendSourceReleaseFromReceiver(sessionId: String, revision: Int) {
        val out = dataOut ?: return
        Thread({
            try {
                sendControl(
                    out = out,
                    sessionId = sessionId,
                    revision = revision,
                    type = "SOURCE_RELEASE",
                    payload = JSONObject().put("verifiedAll", true),
                )
            } catch (_: Exception) {
            }
        }, "MoveLook-SendRelease").start()
    }

    fun setPaused(sessionId: String, revision: Int, paused: Boolean) {
        pausedFlag.set(paused)
        val out = dataOut ?: return
        Thread({
            try {
                sendControl(
                    out = out,
                    sessionId = sessionId,
                    revision = revision,
                    type = if (paused) "PAUSE" else "RESUME",
                    payload = JSONObject(),
                )
            } catch (_: Exception) {
            }
        }, "MoveLook-PauseToggle").start()
    }

    fun cancelActiveSession(sessionId: String, revision: Int) {
        cancelledFlag.set(true)
        pausedFlag.set(false)
        val out = dataOut
        if (out != null && sessionId.length >= 16) {
            Thread({
                try {
                    sendControl(out, sessionId, revision, "CANCEL", JSONObject())
                } catch (_: Exception) {
                } finally {
                    closeQuietly()
                }
            }, "MoveLook-Cancel").start()
        } else {
            closeQuietly()
        }
    }

    @Synchronized
    private fun sendControl(
        out: DataOutputStream,
        sessionId: String,
        revision: Int,
        type: String,
        payload: JSONObject,
    ) {
        val env = MoveLookProtocol.ControlEnvelope.create(
            sessionId = sessionId,
            seq = seqCounter.incrementAndGet(),
            ack = lastAckSeq.get(),
            revision = revision,
            type = type,
            payload = payload,
        )
        MoveLookProtocol.writeControlFrame(out, env)
    }

    @Synchronized
    private fun writeBinaryChunk(
        out: DataOutputStream,
        header: MoveLookProtocol.ChunkHeader,
        chunkBytes: ByteArray,
        length: Int,
    ) {
        val hdrBytes = header.toJsonBytes()
        out.writeByte(MoveLookProtocol.FRAME_BINARY_CHUNK)
        out.writeInt(hdrBytes.size)
        out.write(hdrBytes)
        if (length > 0) {
            out.write(chunkBytes, 0, length)
        }
        out.flush()
    }

    private fun waitIfPaused() {
        while (pausedFlag.get() && !cancelledFlag.get()) {
            try {
                Thread.sleep(80)
            } catch (_: InterruptedException) {
                return
            }
        }
    }

    private fun skipExactly(input: DataInputStream, count: Long) {
        var rem = count
        val trash = ByteArray(16 * 1024)
        while (rem > 0L) {
            val r = input.read(trash, 0, minOf(rem, trash.size.toLong()).toInt())
            if (r <= 0) break
            rem -= r
        }
    }

    fun closeQuietly() {
        activeIdentity = null
        activeTicket = null
        dataOut = null
        activeSocket.closeQuietly()
        activeSocket = null
        serverSocket.closeQuietly()
        serverSocket = null
        onboardHttpSocket.closeQuietly()
        onboardHttpSocket = null
    }

    private fun Closeable?.closeQuietly() {
        try {
            this?.close()
        } catch (_: Exception) {
        }
    }
}
