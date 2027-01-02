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
        fun onCableSasConfirmationNeededOnSender(peerName: String, sasCode: String) {}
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
        fun onItemSourceFailedOnReceiver(itemId: String, reasonCode: String, revision: Int) {}
        fun onAllChunksStagedOnReceiver(revision: Int)
        fun onSourceReleasedOnSender(sentBytes: Long)
        fun onRemotePaused(paused: Boolean)
        fun onRemoteCancelled()
        fun onTransportDisconnected(errorCode: String)
    }

    private class RunToken {
        val cancelled = AtomicBoolean(false)
        val paused = AtomicBoolean(false)
        val cableApprovalLatch = java.util.concurrent.CountDownLatch(1)
        val cableApproved = AtomicBoolean(false)
        val chunkCredits = java.util.concurrent.Semaphore(MoveLookProtocol.MAX_IN_FLIGHT_CHUNKS)
        val seqCounter = AtomicInteger(0)
        val lastAckSeq = AtomicInteger(0)
        val writeLock = Any()
        @Volatile
        var activeSocket: SSLSocket? = null
        @Volatile
        var dataOut: DataOutputStream? = null
    }

    @Volatile
    private var currentToken: RunToken = RunToken()
    @Volatile
    private var cableDiscoveryAllowed: Boolean = false
    @Volatile
    private var serverSocket: SSLServerSocket? = null
    @Volatile
    private var onboardHttpSocket: java.net.ServerSocket? = null
    @Volatile
    private var cableDiscoverySocket: java.net.DatagramSocket? = null
    private val ticketConsumed = AtomicBoolean(false)

    fun setCableDiscoveryEnabled(enabled: Boolean) {
        cableDiscoveryAllowed = enabled
    }

    fun resolveSenderCableSasApproval(approved: Boolean) {
        val tok = currentToken
        tok.cableApproved.set(approved)
        tok.cableApprovalLatch.countDown()
    }

    @Volatile
    private var activeTicket: MoveLookProtocol.PairingTicket? = null
    @Volatile
    private var activeIdentity: EphemeralTlsIdentity? = null

    fun discoverLanIpv4Addresses(): List<String> {
        val ranked = mutableListOf<Pair<Int, String>>()
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return emptyList()
            for (nif in ifaces) {
                if (!nif.isUp || nif.isLoopback) continue
                val name = nif.name.lowercase()
                if (name.startsWith("rmnet") ||
                    name.startsWith("ccmni") ||
                    name.startsWith("pdp") ||
                    name.startsWith("clat") ||
                    name.startsWith("tun") ||
                    name.startsWith("ppp") ||
                    name.startsWith("ipsec") ||
                    name.startsWith("dummy") ||
                    name.startsWith("v4-")
                ) {
                    continue
                }
                val isUsbIface = name.startsWith("rndis") ||
                    name.startsWith("ncm") ||
                    name.startsWith("usb") ||
                    name.startsWith("eth") ||
                    name.startsWith("gadget")
                val isWifiIface = name.startsWith("wlan") ||
                    name.startsWith("ap") ||
                    name.startsWith("swlan") ||
                    name.startsWith("wifi") ||
                    name.startsWith("p2p")

                for (addr in nif.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        val isUsbSubnet = ip.startsWith("172.20.10.") ||
                            ip.startsWith("192.168.42.") ||
                            ip.startsWith("192.168.45.")
                        if (addr.isLinkLocalAddress) {
                            if (isUsbIface) ranked.add(3 to ip)
                        } else {
                            val rank = when {
                                isUsbIface || isUsbSubnet -> 0
                                isWifiIface -> 1
                                else -> 2
                            }
                            ranked.add(rank to ip)
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        return ranked.sortedBy { it.first }.map { it.second }.distinct()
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
        knownLengthOpener: ((TransferItemEntry) -> Pair<InputStream, Long>?)? = null,
        listener: Listener,
    ): MoveLookProtocol.PairingTicket {
        closeQuietly()
        val token = RunToken()
        currentToken = token
        ticketConsumed.set(false)

        val ips = if (bindLoopbackOnlyForTest) listOf("127.0.0.1") else discoverLanIpv4Addresses()
        if (ips.isEmpty()) {
            throw IllegalStateException("NO_NETWORK")
        }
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

        if (!bindLoopbackOnlyForTest) {
            try {
                val udp = java.net.DatagramSocket(null).apply {
                    reuseAddress = true
                    broadcast = true
                    bind(InetSocketAddress(UDP_CABLE_PORT))
                }
                cableDiscoverySocket = udp
                Thread({
                    runSenderCableDiscoveryLoop(token, udp, ticket)
                }, "MoveLook-Cable-UDP").apply { isDaemon = true }.start()
            } catch (_: Exception) {
            }
        }

        Thread({
            runOnboardingHttpLoop(
                token = token,
                httpSrv = httpSrv,
                senderName = senderName,
                apkFileProvider = apkFileProvider,
            )
        }, "MoveLook-H04-Onboard").apply { isDaemon = true }.start()

        Thread({
            runSenderAcceptLoop(
                token = token,
                srv = srv,
                ticket = ticket,
                senderName = senderName,
                senderPlatform = senderPlatform,
                manifestProvider = manifestProvider,
                streamOpener = streamOpener,
                knownLengthOpener = knownLengthOpener,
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
        token: RunToken,
        httpSrv: java.net.ServerSocket,
        senderName: String,
        apkFileProvider: (() -> File?)?,
    ) {
        while (!token.cancelled.get() && !httpSrv.isClosed) {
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
                        val reqLine = reader.readLine()?.take(1024) ?: return@use
                        // Bounded header drain against slowloris / memory exhaustion
                        var hdrLines = 0
                        var hdrBytes = reqLine.length
                        while (hdrLines < 64 && hdrBytes < 8192) {
                            val h = reader.readLine()
                            if (h.isNullOrEmpty()) break
                            hdrLines++
                            hdrBytes += h.length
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
<a class="alt" href="https://github.com/mon2k3nd/Fulook/releases/latest" rel="noreferrer noopener">Tải bản cài đặt iOS (.ipa) / Android (.apk)</a>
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
        token: RunToken,
        srv: SSLServerSocket,
        ticket: MoveLookProtocol.PairingTicket,
        senderName: String,
        senderPlatform: PlatformKind,
        manifestProvider: () -> List<TransferItemEntry>,
        streamOpener: (TransferItemEntry) -> InputStream,
        knownLengthOpener: ((TransferItemEntry) -> Pair<InputStream, Long>?)?,
        listener: Listener,
    ) {
        try {
            while (!token.cancelled.get() && !srv.isClosed) {
                val client = (srv.accept() as SSLSocket).apply {
                    soTimeout = 15_000
                    keepAlive = true
                    tcpNoDelay = true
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
                            token = token,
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

                // Single peer accepted — close listening socket & UDP cable discovery immediately
                srv.closeQuietly()
                cableDiscoverySocket.closeQuietly()
                cableDiscoverySocket = null
                handleAuthenticatedSenderSession(
                    token = token,
                    sock = client,
                    ticket = ticket,
                    senderName = senderName,
                    senderPlatform = senderPlatform,
                    manifestProvider = manifestProvider,
                    streamOpener = streamOpener,
                    knownLengthOpener = knownLengthOpener,
                    listener = listener,
                )
                return
            }
        } catch (_: Exception) {
            if (!token.cancelled.get() && token.activeSocket == null) {
                listener.onTransportDisconnected("LINK_LOST")
            }
        }
    }

    private fun handleAuthenticatedSenderSession(
        token: RunToken,
        sock: SSLSocket,
        ticket: MoveLookProtocol.PairingTicket,
        senderName: String,
        senderPlatform: PlatformKind,
        manifestProvider: () -> List<TransferItemEntry>,
        streamOpener: (TransferItemEntry) -> InputStream,
        knownLengthOpener: ((TransferItemEntry) -> Pair<InputStream, Long>?)?,
        listener: Listener,
    ) {
        try {
            sock.startHandshake()
            val input = DataInputStream(sock.inputStream)
            val output = DataOutputStream(sock.outputStream)
            token.activeSocket = sock
            token.dataOut = output

            // 1. Verify Receiver HELLO proof
            val first = MoveLookProtocol.readFrameHeader(input)
            if (first !is MoveLookProtocol.IncomingFrame.Control ||
                first.envelope.type != "HELLO" ||
                first.envelope.sessionId != ticket.sessionId
            ) {
                sendControl(token, output, ticket.sessionId, 0, "ERROR", JSONObject().put("code", "PEER_MISMATCH"))
                sock.closeQuietly()
                listener.onPairingRejected("PEER_MISMATCH")
                return
            }
            token.lastAckSeq.set(first.envelope.seq)
            val expectedReceiverProof = MoveLookProtocol.computeHandshakeProofHex(
                nonceHex = ticket.nonceHex,
                sessionId = ticket.sessionId,
                role = "receive",
            )
            val providedProof = first.envelope.payload.optString("proof", "")
            if (!MessageDigest.isEqual(
                    providedProof.lowercase().toByteArray(Charsets.UTF_8),
                    expectedReceiverProof.lowercase().toByteArray(Charsets.UTF_8),
                )
            ) {
                sendControl(token, output, ticket.sessionId, 0, "ERROR", JSONObject().put("code", "PEER_MISMATCH"))
                sock.closeQuietly()
                listener.onPairingRejected("PEER_MISMATCH")
                return
            }

            val receiverName = first.envelope.payload.optString("deviceName", "Android").take(64)
            val receiverOsStr = first.envelope.payload.optString("os", "Android")
            val receiverOs = if (receiverOsStr.equals("iOS", ignoreCase = true)) PlatformKind.IOS else PlatformKind.Android
            val viaCable = first.envelope.payload.optBoolean("viaCable", false)

            // Send Sender HELLO proof back
            val senderProof = MoveLookProtocol.computeHandshakeProofHex(
                nonceHex = ticket.nonceHex,
                sessionId = ticket.sessionId,
                role = "send",
            )
            sendControl(
                token = token,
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

            // K06 Mutual 6-digit SAS verification when paired over Cable discovery (zero data before owner approval!)
            if (viaCable) {
                val sas = MoveLookProtocol.computeSasCode6Digits(ticket.certSha256Hex, ticket.sessionId)
                listener.onCableSasConfirmationNeededOnSender(receiverName, sas)
                val waited = token.cableApprovalLatch.await(90, java.util.concurrent.TimeUnit.SECONDS)
                if (!waited || !token.cableApproved.get() || token.cancelled.get()) {
                    runCatching {
                        sendControl(token, output, ticket.sessionId, 0, "ERROR", JSONObject().put("code", "PEER_MISMATCH"))
                    }
                    sock.closeQuietly()
                    if (!token.cancelled.get()) {
                        listener.onPairingRejected("PEER_MISMATCH")
                    }
                    return
                }
            }

            // Disable read timeout after authentication so long Custom selection, Pause, or iCloud video exports never drop!
            sock.keepAlive = true
            sock.tcpNoDelay = true
            sock.soTimeout = 0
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
                    token = token,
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
                token = token,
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

            while (!token.cancelled.get() && !sock.isClosed) {
                val frame = MoveLookProtocol.readFrameHeader(input)
                if (frame is MoveLookProtocol.IncomingFrame.Control) {
                    val env = frame.envelope
                    if (env.sessionId != ticket.sessionId) continue
                    token.lastAckSeq.set(env.seq)
                    when (env.type) {
                        "PLAN" -> {
                            planRevision = env.revision
                            val idsJson = env.payload.getJSONArray("itemIds")
                            val ids = List(idsJson.length()) { i -> idsJson.getString(i) }
                                .filter { it in itemMap }
                            val resumeMap = HashMap<String, Long>()
                            env.payload.optJSONObject("resumeOffsets")?.let { ro ->
                                val keys = ro.keys()
                                while (keys.hasNext()) {
                                    val k = keys.next()
                                    val off = ro.optLong(k, 0L)
                                    if (off > 0L && k in itemMap) {
                                        resumeMap[k] = off
                                    }
                                }
                            }
                            val priorCommittedBytes = env.payload.optLong("priorBytes", 0L).coerceAtLeast(0L)
                            approvedIds = ids
                            val chosenItems = ids.map { itemMap.getValue(it) }
                                .filter { it.category != DataCategory.Apps }
                            val resumedPrefixBytes = chosenItems.sumOf { item ->
                                (resumeMap[item.id] ?: 0L).coerceIn(0L, item.sizeBytes.coerceAtLeast(0L))
                            }
                            totalPlannedBytes = priorCommittedBytes + chosenItems.sumOf { it.sizeBytes }
                            ackedBytes = priorCommittedBytes + resumedPrefixBytes
                            ackedChunks.clear()
                            token.chunkCredits.drainPermits()
                            token.chunkCredits.release(MoveLookProtocol.MAX_IN_FLIGHT_CHUNKS)

                            listener.onPlanReceivedOnSender(ids, planRevision)
                            sendControl(
                                token = token,
                                out = output,
                                sessionId = ticket.sessionId,
                                revision = planRevision,
                                type = "READY",
                                payload = JSONObject().apply {
                                    put("acceptedCount", ids.size)
                                    put("resumedBytes", resumedPrefixBytes)
                                },
                            )
                            // Start streaming approved items on dedicated sender worker thread
                            Thread({
                                streamItemsToReceiver(
                                    token = token,
                                    output = output,
                                    sessionId = ticket.sessionId,
                                    revision = planRevision,
                                    items = chosenItems,
                                    resumeOffsets = resumeMap,
                                    streamOpener = streamOpener,
                                    knownLengthOpener = knownLengthOpener,
                                    listener = listener,
                                )
                            }, "MoveLook-ChunkStreamer").apply { isDaemon = true }.start()
                        }
                        "CHUNK_ACK" -> {
                            if (token.chunkCredits.availablePermits() < MoveLookProtocol.MAX_IN_FLIGHT_CHUNKS) {
                                token.chunkCredits.release()
                            }
                            val itemId = env.payload.getString("itemId")
                            val idx = env.payload.getInt("idx")
                            val chunkBytes = env.payload.optLong("bytes", 0L)
                            val updatedTotal = env.payload.optLong("totalBytes", totalPlannedBytes)
                            if (updatedTotal > 0L) totalPlannedBytes = updatedTotal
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
                                val catDone = env.payload.optInt("catDoneItems", minOf(durableItems, catItems.size))
                                listener.onTransferProgress(
                                    activeCategory = cat,
                                    categoryDoneItems = minOf(catDone, catItems.size.coerceAtLeast(1)),
                                    categoryTotalItems = catItems.size.coerceAtLeast(1),
                                    ackedBytes = ackedBytes,
                                    totalBytes = maxOf(ackedBytes, totalPlannedBytes),
                                    durableItemsCount = durableItems,
                                    goodputBytesPerSec = ewmaBps,
                                )
                            }
                        }
                        "PAUSE" -> {
                            token.paused.set(true)
                            listener.onRemotePaused(true)
                        }
                        "RESUME" -> {
                            token.paused.set(false)
                            lastSpeedTickMs = System.nanoTime() / 1_000_000L
                            windowBytes = 0L
                            listener.onRemotePaused(false)
                        }
                        "CANCEL" -> {
                            token.cancelled.set(true)
                            listener.onRemoteCancelled()
                            closeQuietly()
                            return
                        }
                        "SOURCE_RELEASE" -> {
                            sendControl(
                                token = token,
                                out = output,
                                sessionId = ticket.sessionId,
                                revision = env.revision,
                                type = "SOURCE_RELEASE_ACK",
                                payload = JSONObject().put("released", true),
                            )
                            val reportedSentBytes = if (ackedBytes > 0L) ackedBytes else 0L
                            listener.onSourceReleasedOnSender(reportedSentBytes)
                            closeQuietly()
                            return
                        }
                    }
                }
            }
        } catch (_: Exception) {
            if (!token.cancelled.get()) {
                listener.onTransportDisconnected("LINK_LOST")
            }
        }
    }

    private fun acquireChunkCredit(token: RunToken): Boolean {
        while (!token.cancelled.get()) {
            waitIfPaused(token)
            if (token.cancelled.get()) return false
            try {
                if (token.chunkCredits.tryAcquire(60, java.util.concurrent.TimeUnit.MILLISECONDS)) {
                    return !token.cancelled.get()
                }
            } catch (_: InterruptedException) {
                return false
            }
        }
        return false
    }

    private fun streamItemsToReceiver(
        token: RunToken,
        output: DataOutputStream,
        sessionId: String,
        revision: Int,
        items: List<TransferItemEntry>,
        resumeOffsets: Map<String, Long>,
        streamOpener: (TransferItemEntry) -> InputStream,
        knownLengthOpener: ((TransferItemEntry) -> Pair<InputStream, Long>?)?,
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
            val chunkBuf = ByteArray(MoveLookProtocol.DEFAULT_CHUNK_SIZE)

            for (item in ordered) {
                if (token.cancelled.get()) return
                val rawResume = resumeOffsets[item.id] ?: 0L
                val alignedResume = (rawResume / MoveLookProtocol.DEFAULT_CHUNK_SIZE) * MoveLookProtocol.DEFAULT_CHUNK_SIZE

                // Fast-path single-pass streaming when exact byte size is known via fstat/AFD
                val fastPair = try {
                    knownLengthOpener?.invoke(item)
                } catch (_: Exception) {
                    null
                }
                if (fastPair != null && fastPair.second >= 0L) {
                    val (fastStream, exactLen) = fastPair
                    var streamFailedBeforeFirstChunk = true
                    try {
                        fastStream.use { input ->
                            val fullMd = MessageDigest.getInstance("SHA-256")
                            if (exactLen == 0L) {
                                if (!acquireChunkCredit(token)) return
                                val emptySha = EphemeralTlsIdentity.toHex(fullMd.digest())
                                streamFailedBeforeFirstChunk = false
                                writeBinaryChunk(
                                    token = token,
                                    out = output,
                                    header = MoveLookProtocol.ChunkHeader(
                                        sessionId = sessionId,
                                        revision = revision,
                                        itemId = item.id,
                                        chunkIndex = 0,
                                        offsetBytes = 0L,
                                        lengthBytes = 0,
                                        chunkSha256Hex = emptySha,
                                        itemTotalBytes = 0L,
                                        itemSha256Hex = emptySha,
                                    ),
                                    chunkBytes = ByteArray(0),
                                    length = 0,
                                )
                            } else {
                                val effectiveResume = if (alignedResume in 1 until exactLen) alignedResume else 0L
                                var prefixShaHex: String? = null
                                if (effectiveResume > 0L) {
                                    val prefixMd = MessageDigest.getInstance("SHA-256")
                                    var skipped = 0L
                                    while (skipped < effectiveResume && !token.cancelled.get()) {
                                        val step = minOf(chunkBuf.size.toLong(), effectiveResume - skipped).toInt()
                                        val r = input.read(chunkBuf, 0, step)
                                        if (r <= 0) throw IllegalStateException("Premature EOF while hashing resume prefix")
                                        fullMd.update(chunkBuf, 0, r)
                                        prefixMd.update(chunkBuf, 0, r)
                                        skipped += r
                                    }
                                    prefixShaHex = EphemeralTlsIdentity.toHex(prefixMd.digest())
                                }

                                var offset = effectiveResume
                                var chunkIdx = (effectiveResume / MoveLookProtocol.DEFAULT_CHUNK_SIZE).toInt()
                                var firstSent = true
                                while (offset < exactLen && !token.cancelled.get()) {
                                    if (!acquireChunkCredit(token)) return
                                    val want = minOf(chunkBuf.size.toLong(), exactLen - offset).toInt()
                                    var readSoFar = 0
                                    while (readSoFar < want) {
                                        val r = input.read(chunkBuf, readSoFar, want - readSoFar)
                                        if (r <= 0) break
                                        readSoFar += r
                                    }
                                    if (readSoFar <= 0) {
                                        throw IllegalStateException("Premature EOF on source item ${item.id}")
                                    }
                                    fullMd.update(chunkBuf, 0, readSoFar)
                                    val chunkSha = EphemeralTlsIdentity.toHex(
                                        MessageDigest.getInstance("SHA-256").apply {
                                            update(chunkBuf, 0, readSoFar)
                                        }.digest()
                                    )
                                    val isLast = (offset + readSoFar) >= exactLen
                                    val finalItemSha = if (isLast) EphemeralTlsIdentity.toHex(fullMd.digest()) else null
                                    val pfxToAttach = if (firstSent) prefixShaHex else null
                                    firstSent = false
                                    streamFailedBeforeFirstChunk = false
                                    writeBinaryChunk(
                                        token = token,
                                        out = output,
                                        header = MoveLookProtocol.ChunkHeader(
                                            sessionId = sessionId,
                                            revision = revision,
                                            itemId = item.id,
                                            chunkIndex = chunkIdx,
                                            offsetBytes = offset,
                                            lengthBytes = readSoFar,
                                            chunkSha256Hex = chunkSha,
                                            itemTotalBytes = exactLen,
                                            itemSha256Hex = finalItemSha,
                                            prefixSha256Hex = pfxToAttach,
                                        ),
                                        chunkBytes = chunkBuf,
                                        length = readSoFar,
                                    )
                                    offset += readSoFar
                                    chunkIdx++
                                }
                            }
                        }
                        continue
                    } catch (e: Exception) {
                        if (streamFailedBeforeFirstChunk) {
                            sendControl(
                                token = token,
                                out = output,
                                sessionId = sessionId,
                                revision = revision,
                                type = "VERIFY_RESULT",
                                payload = JSONObject().apply {
                                    put("itemId", item.id)
                                    put("ok", false)
                                    put("reason", "SOURCE_CHANGED")
                                },
                            )
                            continue
                        } else {
                            throw e
                        }
                    }
                }

                // Fallback 2-pass path for virtual/unknown-length streams
                val (itemShaHex, actualLen) = try {
                    val fullMd = MessageDigest.getInstance("SHA-256")
                    var len = 0L
                    streamOpener(item).use { s ->
                        val b = ByteArray(64 * 1024)
                        while (true) {
                            val r = s.read(b)
                            if (r <= 0) break
                            fullMd.update(b, 0, r)
                            len += r
                        }
                    }
                    EphemeralTlsIdentity.toHex(fullMd.digest()) to len
                } catch (_: Exception) {
                    sendControl(
                        token = token,
                        out = output,
                        sessionId = sessionId,
                        revision = revision,
                        type = "VERIFY_RESULT",
                        payload = JSONObject().apply {
                            put("itemId", item.id)
                            put("ok", false)
                            put("reason", "SOURCE_CHANGED")
                        },
                    )
                    continue
                }

                if (actualLen == 0L) {
                    if (!acquireChunkCredit(token)) return
                    writeBinaryChunk(
                        token = token,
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
                    val effectiveResume = if (alignedResume in 1 until actualLen) alignedResume else 0L
                    var prefixShaHex: String? = null
                    if (effectiveResume > 0L) {
                        val prefixMd = MessageDigest.getInstance("SHA-256")
                        var skipped = 0L
                        while (skipped < effectiveResume && !token.cancelled.get()) {
                            val step = minOf(chunkBuf.size.toLong(), effectiveResume - skipped).toInt()
                            val r = input.read(chunkBuf, 0, step)
                            if (r <= 0) break
                            prefixMd.update(chunkBuf, 0, r)
                            skipped += r
                        }
                        if (skipped == effectiveResume) {
                            prefixShaHex = EphemeralTlsIdentity.toHex(prefixMd.digest())
                        }
                    }
                    var offset = if (prefixShaHex != null) effectiveResume else 0L
                    var chunkIdx = (offset / MoveLookProtocol.DEFAULT_CHUNK_SIZE).toInt()
                    var firstSent = true
                    while (offset < actualLen && !token.cancelled.get()) {
                        if (!acquireChunkCredit(token)) return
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
                        val pfxToAttach = if (firstSent) prefixShaHex else null
                        firstSent = false
                        writeBinaryChunk(
                            token = token,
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
                                prefixSha256Hex = pfxToAttach,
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
            if (!token.cancelled.get()) {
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
        viaCable: Boolean = false,
        stagingFileProvider: (String) -> File,
        onChunkDurableRecord: (revision: Int, itemId: String, chunkIdx: Int, offset: Long, length: Int, digest: ByteArray) -> Unit,
        listener: Listener,
    ) {
        closeQuietly()
        val token = RunToken()
        currentToken = token
        activeTicket = ticket

        if (ticket.isExpired()) {
            listener.onPairingRejected("PAIR_EXPIRED")
            return
        }

        Thread({
            try {
                val sslCtx = EphemeralTlsIdentity.createPinnedClientSslContext(ticket.certSha256Hex)
                var connectedSock: SSLSocket? = null
                ticket.addresses.forEachIndexed { ipIdx, ip ->
                    if (connectedSock != null || token.cancelled.get()) return@forEachIndexed
                    try {
                        val connectTimeoutMs = if (ipIdx == 0) 6_000 else 3_000
                        val s = (sslCtx.socketFactory.createSocket() as SSLSocket).apply {
                            val preferred = enabledProtocols.filter { it == "TLSv1.3" || it == "TLSv1.2" }
                            if (preferred.isNotEmpty()) enabledProtocols = preferred.toTypedArray()
                            keepAlive = true
                            tcpNoDelay = true
                            connect(InetSocketAddress(ip, ticket.port), connectTimeoutMs)
                            soTimeout = if (viaCable) 95_000 else 15_000
                            startHandshake()
                        }
                        connectedSock = s
                    } catch (_: Exception) {
                    }
                }
                val sock = connectedSock ?: run {
                    if (!token.cancelled.get()) {
                        listener.onTransportDisconnected("LINK_LOST")
                    }
                    return@Thread
                }

                val input = DataInputStream(sock.inputStream)
                val output = DataOutputStream(sock.outputStream)
                token.activeSocket = sock
                token.dataOut = output

                // 1. Send Receiver HELLO with single-use nonce HMAC proof
                val receiverProof = MoveLookProtocol.computeHandshakeProofHex(
                    nonceHex = ticket.nonceHex,
                    sessionId = ticket.sessionId,
                    role = "receive",
                )
                sendControl(
                    token = token,
                    out = output,
                    sessionId = ticket.sessionId,
                    revision = 0,
                    type = "HELLO",
                    payload = JSONObject().apply {
                        put("deviceName", receiverName)
                        put("os", receiverPlatform.displayName)
                        put("proof", receiverProof)
                        if (viaCable) put("viaCable", true)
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
                        actualSenderProof.lowercase().toByteArray(Charsets.UTF_8),
                        expectedSenderProof.lowercase().toByteArray(Charsets.UTF_8),
                    )
                ) {
                    sock.closeQuietly()
                    listener.onPairingRejected("PEER_MISMATCH")
                    return@Thread
                }
                token.lastAckSeq.set(reply.envelope.seq)
                val senderName = reply.envelope.payload.optString("deviceName", ticket.senderName)
                val senderOsStr = reply.envelope.payload.optString("os", ticket.senderOs)
                val senderPlatform = if (senderOsStr.equals("iOS", true)) PlatformKind.IOS else PlatformKind.Android
                sock.keepAlive = true
                sock.tcpNoDelay = true
                sock.soTimeout = 0
                listener.onPeerAuthenticated(senderName, senderPlatform)

                // 3. Receiver main frame loop: MANIFEST_PAGE -> MANIFEST_END -> READY -> binary chunks
                val manifestMap = LinkedHashMap<String, TransferItemEntry>()
                var expectedBinaryItemCount = 0
                var stagedItemsCount = 0
                var sourceFailedItemsCount = 0
                val stagedItemIds = HashSet<String>()
                val sourceFailedItemIds = HashSet<String>()
                val reconciledSizeIds = HashSet<String>()
                val doneByCategory = HashMap<DataCategory, Int>()
                val durableChunkKeys = HashSet<String>()
                var totalPlannedBytes = 0L
                var receivedDurableBytes = 0L
                var ewmaBps = 0.0
                var lastSpeedTickMs = System.nanoTime() / 1_000_000L
                var windowBytes = 0L
                var openWriterItemId: String? = null
                var openWriterRaf: java.io.RandomAccessFile? = null
                var openWriterChunksSinceSync = 0

                fun closeOpenWriter(forceSync: Boolean) {
                    val raf = openWriterRaf
                    openWriterRaf = null
                    openWriterItemId = null
                    openWriterChunksSinceSync = 0
                    if (raf != null) {
                        try {
                            if (forceSync) raf.fd.sync()
                        } catch (_: Exception) {
                        } finally {
                            raf.closeQuietly()
                        }
                    }
                }

                try {
                while (!token.cancelled.get() && !sock.isClosed) {
                    val frame = MoveLookProtocol.readFrameHeader(input)
                    when (frame) {
                        is MoveLookProtocol.IncomingFrame.Control -> {
                            val env = frame.envelope
                            if (env.sessionId != ticket.sessionId) continue
                            token.lastAckSeq.set(env.seq)
                            when (env.type) {
                                "ERROR" -> {
                                    val code = env.payload.optString("code", "PEER_MISMATCH")
                                    closeOpenWriter(forceSync = false)
                                    sock.closeQuietly()
                                    listener.onPairingRejected(code)
                                    return@Thread
                                }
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
                                    closeOpenWriter(forceSync = false)
                                    expectedBinaryItemCount = approvedPlanIdsOnReceiver
                                        .mapNotNull { manifestMap[it] }
                                        .count { it.category != DataCategory.Apps }
                                    val resumedBytes = env.payload.optLong("resumedBytes", 0L).coerceAtLeast(0L)
                                    totalPlannedBytes = priorCommittedBytesOnReceiver + approvedPlanIdsOnReceiver
                                        .mapNotNull { manifestMap[it] }
                                        .filter { it.category != DataCategory.Apps }
                                        .sumOf { it.sizeBytes }
                                    stagedItemsCount = priorCommittedCountOnReceiver
                                    sourceFailedItemsCount = 0
                                    stagedItemIds.clear()
                                    sourceFailedItemIds.clear()
                                    reconciledSizeIds.clear()
                                    doneByCategory.clear()
                                    doneByCategory.putAll(priorCategoryDoneOnReceiver)
                                    durableChunkKeys.clear()
                                    receivedDurableBytes = priorCommittedBytesOnReceiver + resumedBytes
                                    lastSpeedTickMs = System.nanoTime() / 1_000_000L
                                    windowBytes = 0L
                                    if (expectedBinaryItemCount == 0) {
                                        listener.onAllChunksStagedOnReceiver(env.revision)
                                    }
                                }
                                "VERIFY_RESULT" -> {
                                    val itemId = env.payload.optString("itemId", "")
                                    val ok = env.payload.optBoolean("ok", true)
                                    if (!ok && itemId in approvedPlanSetOnReceiver && sourceFailedItemIds.add(itemId)) {
                                        if (openWriterItemId == itemId) closeOpenWriter(forceSync = false)
                                        sourceFailedItemsCount = sourceFailedItemIds.size
                                        manifestMap[itemId]?.let { failedItem ->
                                            totalPlannedBytes = (totalPlannedBytes - failedItem.sizeBytes).coerceAtLeast(receivedDurableBytes)
                                        }
                                        val reason = env.payload.optString("reason", "SOURCE_CHANGED")
                                        listener.onItemSourceFailedOnReceiver(itemId, reason, env.revision)
                                        if ((stagedItemsCount - priorCommittedCountOnReceiver) + sourceFailedItemsCount >= expectedBinaryItemCount) {
                                            listener.onAllChunksStagedOnReceiver(env.revision)
                                        }
                                    }
                                }
                                "PAUSE" -> {
                                    token.paused.set(true)
                                    listener.onRemotePaused(true)
                                }
                                "RESUME" -> {
                                    token.paused.set(false)
                                    lastSpeedTickMs = System.nanoTime() / 1_000_000L
                                    windowBytes = 0L
                                    listener.onRemotePaused(false)
                                }
                                "CANCEL" -> {
                                    token.cancelled.set(true)
                                    closeOpenWriter(forceSync = false)
                                    listener.onRemoteCancelled()
                                    closeQuietly()
                                    return@Thread
                                }
                                "SOURCE_RELEASE_ACK" -> {
                                    closeOpenWriter(forceSync = false)
                                    closeQuietly()
                                    return@Thread
                                }
                            }
                        }

                        is MoveLookProtocol.IncomingFrame.Chunk -> {
                            val hdr = frame.header
                            if (hdr.sessionId != ticket.sessionId || hdr.itemId !in approvedPlanSetOnReceiver) {
                                skipExactly(input, hdr.lengthBytes.toLong())
                                sendControl(
                                    token = token,
                                    out = output,
                                    sessionId = ticket.sessionId,
                                    revision = hdr.revision,
                                    type = "CHUNK_ACK",
                                    payload = JSONObject().apply {
                                        put("itemId", hdr.itemId)
                                        put("idx", hdr.chunkIndex)
                                        put("durable", false)
                                        put("bytes", 0)
                                    },
                                )
                                continue
                            }
                            val item = manifestMap[hdr.itemId] ?: run {
                                skipExactly(input, hdr.lengthBytes.toLong())
                                continue
                            }
                            if (reconciledSizeIds.add(hdr.itemId) && hdr.itemTotalBytes != item.sizeBytes) {
                                totalPlannedBytes = (totalPlannedBytes + (hdr.itemTotalBytes - item.sizeBytes)).coerceAtLeast(0L)
                                manifestMap[hdr.itemId] = item.copy(sizeBytes = hdr.itemTotalBytes)
                            }

                            if (openWriterItemId != null && openWriterItemId != hdr.itemId) {
                                closeOpenWriter(forceSync = true)
                            }
                            val stageFile = stagingFileProvider(hdr.itemId)
                            if (hdr.chunkIndex == 0 && hdr.offsetBytes == 0L) {
                                closeOpenWriter(forceSync = false)
                                if (stageFile.exists()) stageFile.delete()
                            }

                            var raf = openWriterRaf
                            if (raf == null) {
                                raf = java.io.RandomAccessFile(stageFile, "rw")
                                openWriterRaf = raf
                                openWriterItemId = hdr.itemId
                                openWriterChunksSinceSync = 0
                            }

                            // Verify non-gap exact offset & optional resume prefix SHA-256!
                            val currentLen = raf.length()
                            if (hdr.offsetBytes > currentLen) {
                                closeOpenWriter(forceSync = false)
                                skipExactly(input, hdr.lengthBytes.toLong())
                                throw IllegalStateException("Non-contiguous chunk offset ${hdr.offsetBytes} > $currentLen")
                            }
                            if (hdr.prefixSha256Hex != null && hdr.offsetBytes > 0L) {
                                raf.seek(0L)
                                val pfxMd = MessageDigest.getInstance("SHA-256")
                                val vBuf = ByteArray(64 * 1024)
                                var rem = hdr.offsetBytes
                                while (rem > 0L) {
                                    val r = raf.read(vBuf, 0, minOf(vBuf.size.toLong(), rem).toInt())
                                    if (r <= 0) break
                                    pfxMd.update(vBuf, 0, r)
                                    rem -= r
                                }
                                val localPfxHex = EphemeralTlsIdentity.toHex(pfxMd.digest())
                                if (!localPfxHex.equals(hdr.prefixSha256Hex, ignoreCase = true)) {
                                    closeOpenWriter(forceSync = false)
                                    stageFile.delete()
                                    skipExactly(input, hdr.lengthBytes.toLong())
                                    throw IllegalStateException("Resume prefix HASH_MISMATCH on ${hdr.itemId}")
                                }
                            }

                            val chunkMd = MessageDigest.getInstance("SHA-256")
                            if (hdr.offsetBytes < currentLen) {
                                raf.setLength(hdr.offsetBytes)
                            }
                            raf.seek(hdr.offsetBytes)
                            if (hdr.lengthBytes > 0) {
                                val copyRes = MlStreamCopy.copy(
                                    length = hdr.lengthBytes.toLong(),
                                    src = { buf, want -> input.read(buf, 0, want) },
                                    dst = { buf, off, len ->
                                        chunkMd.update(buf, off, len)
                                        raf.write(buf, off, len)
                                        len
                                    },
                                    progress = { token.cancelled.get() },
                                )
                                if (copyRes.status != MlStreamCopy.ML_OK) {
                                    closeOpenWriter(forceSync = false)
                                    throw IllegalStateException("Chunk stream interrupted: ${copyRes.status}")
                                }
                            }

                            val digestBytes = chunkMd.digest()
                            val actualChunkSha = EphemeralTlsIdentity.toHex(digestBytes)
                            if (hdr.lengthBytes > 0 && !actualChunkSha.equals(hdr.chunkSha256Hex, ignoreCase = true)) {
                                closeOpenWriter(forceSync = false)
                                stageFile.delete()
                                throw IllegalStateException("HASH_MISMATCH on chunk ${hdr.chunkIndex}")
                            }

                            openWriterChunksSinceSync++
                            val fileComplete = (hdr.offsetBytes + hdr.lengthBytes) >= hdr.itemTotalBytes
                            val shouldPeriodicFlush = openWriterChunksSinceSync >= MoveLookProtocol.FSYNC_EVERY_CHUNKS

                            if (fileComplete) {
                                // Mandatory physical fsync & close BEFORE handing file to pipelined commit worker!
                                closeOpenWriter(forceSync = true)
                            } else if (shouldPeriodicFlush) {
                                raf.fd.sync()
                                openWriterChunksSinceSync = 0
                            }

                            if ((fileComplete || shouldPeriodicFlush) && hdr.lengthBytes > 0) {
                                onChunkDurableRecord(
                                    hdr.revision,
                                    hdr.itemId,
                                    hdr.chunkIndex,
                                    hdr.offsetBytes,
                                    hdr.lengthBytes,
                                    digestBytes,
                                )
                            }

                            if (fileComplete && hdr.itemSha256Hex != null) {
                                val exactItem = item.copy(sizeBytes = hdr.itemTotalBytes)
                                manifestMap[hdr.itemId] = exactItem
                                if (stagedItemIds.add(hdr.itemId)) {
                                    stagedItemsCount = priorCommittedCountOnReceiver + stagedItemIds.size
                                    doneByCategory[item.category] = (doneByCategory[item.category] ?: 0) + 1
                                }
                                listener.onItemStagedOnReceiver(
                                    item = exactItem,
                                    stagedFile = stageFile,
                                    expectedSha256Hex = hdr.itemSha256Hex,
                                    revision = hdr.revision,
                                )
                            }

                            val chunkKey = "${hdr.revision}:${hdr.itemId}:${hdr.chunkIndex}"
                            if (durableChunkKeys.add(chunkKey)) {
                                receivedDurableBytes += hdr.lengthBytes.toLong()
                                windowBytes += hdr.lengthBytes.toLong()
                            }
                            val nowMs = System.nanoTime() / 1_000_000L
                            val dtSec = (nowMs - lastSpeedTickMs) / 1000.0
                            if (dtSec >= 0.5) {
                                val instant = windowBytes / dtSec
                                ewmaBps = if (ewmaBps <= 0.0) instant else (0.2 * instant + 0.8 * ewmaBps)
                                windowBytes = 0L
                                lastSpeedTickMs = nowMs
                            }

                            val catDoneCount = doneByCategory[item.category] ?: 0
                            val effectiveTotal = maxOf(receivedDurableBytes, totalPlannedBytes)
                            sendControl(
                                token = token,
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
                                    put("catDoneItems", catDoneCount)
                                    put("totalBytes", effectiveTotal)
                                },
                            )

                            val priorCatTotal = priorCategoryDoneOnReceiver[item.category] ?: 0
                            val catTotal = priorCatTotal + approvedPlanIdsOnReceiver
                                .mapNotNull { manifestMap[it] }
                                .count { it.category == item.category }
                            listener.onTransferProgress(
                                activeCategory = item.category,
                                categoryDoneItems = minOf(catDoneCount, catTotal.coerceAtLeast(1)),
                                categoryTotalItems = catTotal.coerceAtLeast(1),
                                ackedBytes = receivedDurableBytes,
                                totalBytes = effectiveTotal,
                                durableItemsCount = stagedItemsCount,
                                goodputBytesPerSec = ewmaBps,
                            )

                            if (fileComplete && ((stagedItemsCount - priorCommittedCountOnReceiver) + sourceFailedItemsCount) >= expectedBinaryItemCount) {
                                listener.onAllChunksStagedOnReceiver(hdr.revision)
                            }
                        }
                    }
                }
                } finally {
                    closeOpenWriter(forceSync = false)
                }
            } catch (_: Exception) {
                if (!token.cancelled.get()) {
                    listener.onTransportDisconnected("LINK_LOST")
                }
            }
        }, "MoveLook-TLS-Receiver").apply { isDaemon = true }.start()
    }

    @Volatile
    private var approvedPlanIdsOnReceiver: List<String> = emptyList()
    @Volatile
    private var approvedPlanSetOnReceiver: Set<String> = emptySet()
    @Volatile
    private var priorCommittedBytesOnReceiver: Long = 0L
    @Volatile
    private var priorCommittedCountOnReceiver: Int = 0
    @Volatile
    private var priorCategoryDoneOnReceiver: Map<DataCategory, Int> = emptyMap()

    fun sendApprovedPlanFromReceiver(
        sessionId: String,
        revision: Int,
        selectedIds: List<String>,
        resumeOffsets: Map<String, Long> = emptyMap(),
        priorCommittedBytes: Long = 0L,
        priorCommittedCount: Int = 0,
        priorCategoryDone: Map<DataCategory, Int> = emptyMap(),
    ) {
        approvedPlanIdsOnReceiver = selectedIds
        approvedPlanSetOnReceiver = selectedIds.toHashSet()
        priorCommittedBytesOnReceiver = priorCommittedBytes
        priorCommittedCountOnReceiver = priorCommittedCount
        priorCategoryDoneOnReceiver = priorCategoryDone
        val tok = currentToken
        val out = tok.dataOut ?: return
        Thread({
            try {
                val payload = JSONObject().apply {
                    put("itemIds", JSONArray(selectedIds))
                    if (resumeOffsets.isNotEmpty()) {
                        val ro = JSONObject()
                        resumeOffsets.forEach { (k, v) -> if (v > 0L) ro.put(k, v) }
                        put("resumeOffsets", ro)
                    }
                    if (priorCommittedBytes > 0L) {
                        put("priorBytes", priorCommittedBytes)
                    }
                }
                sendControl(
                    token = tok,
                    out = out,
                    sessionId = sessionId,
                    revision = revision,
                    type = "PLAN",
                    payload = payload,
                )
            } catch (_: Exception) {
            }
        }, "MoveLook-SendPlan").start()
    }

    fun sendSourceReleaseFromReceiver(sessionId: String, revision: Int, verifiedAll: Boolean = true) {
        val tok = currentToken
        val out = tok.dataOut ?: return
        Thread({
            try {
                sendControl(
                    token = tok,
                    out = out,
                    sessionId = sessionId,
                    revision = revision,
                    type = "SOURCE_RELEASE",
                    payload = JSONObject().put("verifiedAll", verifiedAll),
                )
            } catch (_: Exception) {
            }
        }, "MoveLook-SendRelease").start()
    }

    fun setPaused(sessionId: String, revision: Int, paused: Boolean) {
        val tok = currentToken
        tok.paused.set(paused)
        val out = tok.dataOut ?: return
        Thread({
            try {
                sendControl(
                    token = tok,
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
        val tok = currentToken
        tok.cancelled.set(true)
        tok.paused.set(false)
        tok.cableApprovalLatch.countDown()
        val out = tok.dataOut
        if (out != null && sessionId.length >= 16) {
            Thread({
                try {
                    sendControl(tok, out, sessionId, revision, "CANCEL", JSONObject())
                } catch (_: Exception) {
                } finally {
                    closeQuietly()
                }
            }, "MoveLook-Cancel").start()
        } else {
            closeQuietly()
        }
    }

    private fun sendControl(
        token: RunToken,
        out: DataOutputStream,
        sessionId: String,
        revision: Int,
        type: String,
        payload: JSONObject,
    ) {
        synchronized(token.writeLock) {
            val env = MoveLookProtocol.ControlEnvelope.create(
                sessionId = sessionId,
                seq = token.seqCounter.incrementAndGet(),
                ack = token.lastAckSeq.get(),
                revision = revision,
                type = type,
                payload = payload,
            )
            MoveLookProtocol.writeControlFrame(out, env)
        }
    }

    private fun writeBinaryChunk(
        token: RunToken,
        out: DataOutputStream,
        header: MoveLookProtocol.ChunkHeader,
        chunkBytes: ByteArray,
        length: Int,
    ) {
        synchronized(token.writeLock) {
            val hdrBytes = header.toJsonBytes()
            out.writeByte(MoveLookProtocol.FRAME_BINARY_CHUNK)
            out.writeInt(hdrBytes.size)
            out.write(hdrBytes)
            if (length > 0) {
                out.write(chunkBytes, 0, length)
            }
            out.flush()
        }
    }

    private fun waitIfPaused(token: RunToken) {
        while (token.paused.get() && !token.cancelled.get()) {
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

    private fun runSenderCableDiscoveryLoop(
        token: RunToken,
        udp: java.net.DatagramSocket,
        ticket: MoveLookProtocol.PairingTicket,
    ) {
        val buf = ByteArray(2048)
        while (!token.cancelled.get() && !udp.isClosed && !ticketConsumed.get()) {
            try {
                val pkt = java.net.DatagramPacket(buf, buf.size)
                udp.receive(pkt)
                // Security invariant: ONLY respond to UDP cable probes when Sender is explicitly on the USB Cable screen!
                if (!cableDiscoveryAllowed || ticket.isExpired() || ticketConsumed.get()) continue
                val msg = String(pkt.data, pkt.offset, pkt.length, Charsets.UTF_8).trim()
                if (!msg.startsWith(CABLE_PROBE_PREFIX)) continue

                val peerIp = pkt.address?.hostAddress.orEmpty()
                val peerPrefix = peerIp.substringBeforeLast('.', "")
                val prioritizedIps = if (peerPrefix.isNotEmpty()) {
                    val sameSubnet = ticket.addresses.filter { it.startsWith("$peerPrefix.") }
                    val rest = ticket.addresses.filterNot { it.startsWith("$peerPrefix.") }
                    (sameSubnet + rest).ifEmpty { ticket.addresses }
                } else {
                    ticket.addresses
                }
                val tailoredQr = ticket.copy(addresses = prioritizedIps).encodeQrString()
                val replyBytes = "$CABLE_OFFER_PREFIX|$tailoredQr".toByteArray(Charsets.UTF_8)
                val resp = java.net.DatagramPacket(replyBytes, replyBytes.size, pkt.address, pkt.port)
                udp.send(resp)
            } catch (_: Exception) {
                if (udp.isClosed || token.cancelled.get()) return
            }
        }
    }

    /**
     * Probes active USB tethering / hotspot-over-USB / direct local subnets for an active Sender
     * when the user taps "Đã nối cáp" on K10.
     */
    fun discoverSenderOverCableOrLink(timeoutMs: Long = 3_500L): MoveLookProtocol.PairingTicket? {
        val targets = linkedSetOf<String>()
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces()
            if (ifaces != null) {
                for (nif in ifaces) {
                    if (!nif.isUp || nif.isLoopback) continue
                    val name = nif.name.lowercase()
                    if (name.startsWith("rmnet") || name.startsWith("ccmni") || name.startsWith("pdp") || name.startsWith("tun")) continue
                    for (ia in nif.interfaceAddresses) {
                        val addr = ia.address
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            ia.broadcast?.hostAddress?.let(targets::add)
                            val ip = addr.hostAddress ?: continue
                            val prefix = ip.substringBeforeLast('.', "")
                            if (prefix.isNotEmpty()) {
                                targets.add("$prefix.1")
                                targets.add("$prefix.129")
                                targets.add("$prefix.255")
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        targets.add("172.20.10.1")
        targets.add("172.20.10.15")
        targets.add("192.168.42.129")
        targets.add("192.168.42.1")
        targets.add("192.168.42.255")
        targets.add("192.168.45.1")
        targets.add("192.168.45.255")
        targets.add("255.255.255.255")

        val probeBytes = CABLE_PROBE_PREFIX.toByteArray(Charsets.UTF_8)
        val deadline = System.currentTimeMillis() + timeoutMs
        return try {
            java.net.DatagramSocket().use { sock ->
                sock.broadcast = true
                sock.soTimeout = 450
                val recvBuf = ByteArray(4096)
                while (System.currentTimeMillis() < deadline) {
                    for (host in targets) {
                        try {
                            val dst = java.net.InetAddress.getByName(host)
                            sock.send(java.net.DatagramPacket(probeBytes, probeBytes.size, dst, UDP_CABLE_PORT))
                        } catch (_: Exception) {
                        }
                    }
                    val waitEnd = System.currentTimeMillis() + 500L
                    while (System.currentTimeMillis() < waitEnd && System.currentTimeMillis() < deadline) {
                        try {
                            val incoming = java.net.DatagramPacket(recvBuf, recvBuf.size)
                            sock.receive(incoming)
                            val text = String(incoming.data, incoming.offset, incoming.length, Charsets.UTF_8).trim()
                            if (text.startsWith("$CABLE_OFFER_PREFIX|")) {
                                val rawQr = text.substringAfter("|")
                                val parsed = MoveLookProtocol.PairingTicket.parseQrString(rawQr)
                                if (parsed != null && !parsed.isExpired()) {
                                    val senderIp = incoming.address?.hostAddress
                                    val mergedIps = if (!senderIp.isNullOrBlank()) {
                                        (listOf(senderIp) + parsed.addresses).distinct()
                                    } else {
                                        parsed.addresses
                                    }
                                    return parsed.copy(addresses = mergedIps)
                                }
                            }
                        } catch (_: java.net.SocketTimeoutException) {
                            break
                        } catch (_: Exception) {
                            break
                        }
                    }
                }
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun closeQuietly() {
        val tok = currentToken
        tok.cancelled.set(true)
        tok.paused.set(false)
        tok.cableApprovalLatch.countDown()
        tok.chunkCredits.release(MoveLookProtocol.MAX_IN_FLIGHT_CHUNKS)
        activeIdentity = null
        activeTicket = null
        tok.dataOut = null
        tok.activeSocket.closeQuietly()
        tok.activeSocket = null
        serverSocket.closeQuietly()
        serverSocket = null
        onboardHttpSocket.closeQuietly()
        onboardHttpSocket = null
        cableDiscoverySocket.closeQuietly()
        cableDiscoverySocket = null
    }

    companion object {
        const val UDP_CABLE_PORT = 45130
        const val CABLE_PROBE_PREFIX = "MOVELOOK_CABLE_PROBE_V31"
        const val CABLE_OFFER_PREFIX = "MOVELOOK_CABLE_OFFER_V31"
    }

    private fun Closeable?.closeQuietly() {
        try {
            this?.close()
        } catch (_: Exception) {
        }
    }
}
