package com.movelook.core.protocol

import org.json.JSONArray
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Wire protocol matching protocol/schema.json, protocol/send.json, protocol/receive.json,
 * and protocol/error-codes.md.
 *
 * Frame layout on authenticated TLS socket:
 * - FrameKind byte:
 *   0x01 = JSON Control Envelope (4-byte big-endian UTF-8 length <= 1,052,672 + JSON bytes)
 *   0x02 = Binary Chunk Stream (header JSON length + header JSON + exact raw chunk bytes via MlStreamCopy)
 */
object MoveLookProtocol {
    const val PROTOCOL_VERSION = 1
    const val MAX_PAYLOAD_BYTES = 1_048_576
    const val MAX_ENVELOPE_BYTES = MAX_PAYLOAD_BYTES + 4096
    const val DEFAULT_CHUNK_SIZE = 256 * 1024 // 256 KiB streaming chunks
    const val MAX_CHUNK_BYTES = 4 * 1024 * 1024 // 4 MiB hard cap per binary chunk frame
    const val MAX_IN_FLIGHT_CHUNKS = 16 // 4 MiB sliding credit window for instant Pause/Cancel & zero bufferbloat
    const val FSYNC_EVERY_CHUNKS = 16 // Physical NAND fsync every 4 MiB + mandatory fsync on final chunk
    const val QR_TTL_MS = 120_000L // 120 seconds one-time QR ticket TTL

    const val FRAME_CONTROL: Int = 0x01
    const val FRAME_BINARY_CHUNK: Int = 0x02

    val VALID_TYPES = setOf(
        "HELLO",
        "CAPABILITIES",
        "MANIFEST_PAGE",
        "MANIFEST_END",
        "PLAN",
        "APPROVAL",
        "READY",
        "CHUNK_ACK",
        "PAUSE",
        "RESUME",
        "CANCEL",
        "VERIFY_RESULT",
        "SOURCE_RELEASE",
        "SOURCE_RELEASE_ACK",
        "ERROR",
    )

    data class ControlEnvelope(
        val version: Int = PROTOCOL_VERSION,
        val sessionId: String,
        val seq: Int,
        val ack: Int,
        val revision: Int,
        val type: String,
        val payloadLength: Int,
        val payload: JSONObject,
    ) {
        fun validate() {
            require(version == PROTOCOL_VERSION) { "Unsupported protocol version $version" }
            require(sessionId.length in 16..128) { "Invalid sessionId length" }
            require(seq >= 1) { "Invalid seq $seq" }
            require(ack >= 0) { "Invalid ack $ack" }
            require(revision >= 0) { "Invalid revision $revision" }
            require(type in VALID_TYPES) { "Invalid message type $type" }
            require(payloadLength in 0..MAX_PAYLOAD_BYTES) { "Invalid payloadLength $payloadLength" }
        }

        fun serializeCompactBytes(): ByteArray {
            val payloadCompact = payload.toString()
            val payloadUtf8 = payloadCompact.toByteArray(Charsets.UTF_8)
            require(payloadUtf8.size in 0..MAX_PAYLOAD_BYTES) { "Payload exceeds 1 MiB limit" }
            val root = JSONObject().apply {
                put("version", version)
                put("sessionId", sessionId)
                put("seq", seq)
                put("ack", ack)
                put("revision", revision)
                put("type", type)
                put("payloadLength", payloadUtf8.size)
                put("payload", JSONObject(payloadCompact))
            }
            return root.toString().toByteArray(Charsets.UTF_8)
        }

        companion object {
            fun create(
                sessionId: String,
                seq: Int,
                ack: Int,
                revision: Int,
                type: String,
                payload: JSONObject,
            ): ControlEnvelope {
                val len = payload.toString().toByteArray(Charsets.UTF_8).size
                return ControlEnvelope(
                    version = PROTOCOL_VERSION,
                    sessionId = sessionId,
                    seq = seq,
                    ack = ack,
                    revision = revision,
                    type = type,
                    payloadLength = len,
                    payload = payload,
                ).also { it.validate() }
            }

            fun parse(utf8Bytes: ByteArray): ControlEnvelope {
                require(utf8Bytes.size <= MAX_ENVELOPE_BYTES) { "Envelope too large" }
                val obj = JSONObject(String(utf8Bytes, Charsets.UTF_8))
                val allowedKeys = setOf(
                    "version", "sessionId", "seq", "ack", "revision", "type", "payloadLength", "payload"
                )
                val keysIter = obj.keys()
                while (keysIter.hasNext()) {
                    val k = keysIter.next()
                    require(k in allowedKeys) { "Unexpected envelope field: $k" }
                }
                val payloadObj = obj.getJSONObject("payload")
                val declaredLen = obj.getInt("payloadLength")
                val env = ControlEnvelope(
                    version = obj.getInt("version"),
                    sessionId = obj.getString("sessionId"),
                    seq = obj.getInt("seq"),
                    ack = obj.getInt("ack"),
                    revision = obj.getInt("revision"),
                    type = obj.getString("type"),
                    payloadLength = declaredLen,
                    payload = payloadObj,
                )
                env.validate()
                return env
            }
        }
    }

    data class PairingTicket(
        val version: Int = PROTOCOL_VERSION,
        val sessionId: String,
        val addresses: List<String>,
        val port: Int,
        val certSha256Hex: String,
        val nonceHex: String,
        val expiresAtEpochMs: Long,
        val senderName: String,
        val senderOs: String,
        val onboardHttpPort: Int = 0,
    ) {
        fun isExpired(nowEpochMs: Long = System.currentTimeMillis()): Boolean =
            nowEpochMs > expiresAtEpochMs

        /**
         * Encodes the one-time pairing ticket as a camera-friendly URL whose secret stays strictly
         * inside the client-side '#' fragment (RFC 3986 — never sent in HTTP GET lines, query strings,
         * server logs, or Referer headers, per docs/03-ENGINE.md Section 05).
         * - Phones WITHOUT MoveLook scanning with the native Camera open http://<ip>:<onboardHttpPort>/ml
         *   and see the Vietnamese H04 "Mở bằng MoveLook" onboarding page.
         * - Phones WITH MoveLook parse the '#' fragment offline in memory and connect directly via pinned TLS 1.3.
         */
        fun encodeQrString(): String {
            val certB64 = hexToBase64Url(certSha256Hex)
            val nonceB64 = hexToBase64Url(nonceHex)
            val compact = JSONObject().apply {
                put("v", version)
                put("s", sessionId)
                put("i", JSONArray(addresses))
                put("p", port)
                put("c", certB64)
                put("k", nonceB64)
                put("e", expiresAtEpochMs)
                put("n", senderName)
                put("o", senderOs)
            }
            val token = java.util.Base64.getUrlEncoder()
                .withoutPadding()
                .encodeToString(compact.toString().toByteArray(Charsets.UTF_8))
            val primaryHost = addresses.firstOrNull()?.takeIf { it.isNotBlank() } ?: "127.0.0.1"
            return if (onboardHttpPort in 1024..65535) {
                "http://$primaryHost:$onboardHttpPort/ml#$token"
            } else {
                "movelook://pair#$token"
            }
        }

        companion object {
            private fun hexToBase64Url(hex: String): String {
                val clean = hex.trim()
                val bytes = ByteArray(clean.length / 2) { i ->
                    clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
                }
                return java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
            }

            private fun base64UrlToHex(b64: String): String {
                val bytes = java.util.Base64.getUrlDecoder().decode(b64.trim())
                return bytes.joinToString("") { "%02x".format(it) }
            }

            fun parseQrString(raw: String): PairingTicket? {
                return try {
                    val trimmed = raw.trim()
                    if (trimmed.isEmpty() || trimmed.length > 4096) return null

                    // 1. URL / Deep-link format with client-side '#' fragment:
                    //    http://<ip>:<httpPort>/ml#<base64url> or movelook://pair#<base64url>
                    if (!trimmed.startsWith("{") && trimmed.contains("#")) {
                        val afterHash = trimmed.substringAfter("#").substringBefore(";").trim()
                        if (afterHash.isEmpty()) return null
                        val decodedBytes = java.util.Base64.getUrlDecoder().decode(afterHash)
                        val obj = JSONObject(String(decodedBytes, Charsets.UTF_8))
                        val v = obj.optInt("v", -1)
                        if (v != PROTOCOL_VERSION) return null
                        val sid = obj.optString("s", obj.optString("sid"))
                        if (sid.length !in 16..128) return null
                        val ipsArr = obj.optJSONArray("i") ?: obj.getJSONArray("ips")
                        val ips = List(ipsArr.length()) { idx -> ipsArr.getString(idx) }
                            .filter { it.isNotBlank() }
                        if (ips.isEmpty()) return null
                        val port = obj.optInt("p", obj.optInt("port", -1))
                        if (port !in 1024..65535) return null
                        val certHex = if (obj.has("c")) base64UrlToHex(obj.getString("c")) else obj.getString("cert")
                        val nonceHex = if (obj.has("k")) base64UrlToHex(obj.getString("k")) else obj.getString("nonce")
                        if (certHex.length != 64 || nonceHex.length < 32) return null
                        val exp = if (obj.has("e")) obj.getLong("e") else obj.getLong("exp")
                        return PairingTicket(
                            version = v,
                            sessionId = sid,
                            addresses = ips,
                            port = port,
                            certSha256Hex = certHex,
                            nonceHex = nonceHex,
                            expiresAtEpochMs = exp,
                            senderName = obj.optString("n", obj.optString("name", "Android")).take(64),
                            senderOs = obj.optString("o", obj.optString("os", "Android")).take(16),
                        )
                    }

                    // 2. Legacy raw JSON format (supported for protocol test fixtures)
                    if (!trimmed.startsWith("{")) return null
                    val obj = JSONObject(trimmed)
                    if (obj.optString("p") != "movelook-v31") return null
                    val v = obj.getInt("v")
                    if (v != PROTOCOL_VERSION) return null
                    val sid = obj.getString("sid")
                    if (sid.length !in 16..128) return null
                    val ipsArr = obj.getJSONArray("ips")
                    val ips = List(ipsArr.length()) { idx -> ipsArr.getString(idx) }
                        .filter { it.isNotBlank() }
                    if (ips.isEmpty()) return null
                    val port = obj.getInt("port")
                    if (port !in 1024..65535) return null
                    val cert = obj.getString("cert")
                    val nonce = obj.getString("nonce")
                    if (cert.length != 64 || nonce.length < 32) return null
                    PairingTicket(
                        version = v,
                        sessionId = sid,
                        addresses = ips,
                        port = port,
                        certSha256Hex = cert,
                        nonceHex = nonce,
                        expiresAtEpochMs = obj.getLong("exp"),
                        senderName = obj.optString("name", "Android").take(64),
                        senderOs = obj.optString("os", "Android").take(16),
                    )
                } catch (_: Exception) {
                    null
                }
            }
        }
    }

    fun generateRandomHex(byteCount: Int): String {
        val b = ByteArray(byteCount)
        SecureRandom().nextBytes(b)
        return b.joinToString("") { "%02x".format(it) }
    }

    fun computeHandshakeProofHex(nonceHex: String, sessionId: String, role: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(nonceHex.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        val digest = mac.doFinal("$sessionId:$role".toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    /**
     * Computes deterministic 6-digit Short Authentication String (K06: e.g. "428 163")
     * bound to the pinned TLS certificate SHA-256 and sessionId for cable pairing confirmation.
     */
    fun computeSasCode6Digits(certSha256Hex: String, sessionId: String): String {
        val md = java.security.MessageDigest.getInstance("SHA-256")
        val digest = md.digest("${certSha256Hex.lowercase()}:$sessionId".toByteArray(Charsets.UTF_8))
        val raw = ((digest[0].toLong() and 0xFFL) shl 24) or
            ((digest[1].toLong() and 0xFFL) shl 16) or
            ((digest[2].toLong() and 0xFFL) shl 8) or
            (digest[3].toLong() and 0xFFL)
        val six = (raw % 1_000_000L).toInt()
        val padded = "%06d".format(six)
        return "${padded.substring(0, 3)} ${padded.substring(3, 6)}"
    }

    @Synchronized
    fun writeControlFrame(out: DataOutputStream, envelope: ControlEnvelope) {
        val bytes = envelope.serializeCompactBytes()
        out.writeByte(FRAME_CONTROL)
        out.writeInt(bytes.size)
        out.write(bytes)
        out.flush()
    }

    data class ChunkHeader(
        val sessionId: String,
        val revision: Int,
        val itemId: String,
        val chunkIndex: Int,
        val offsetBytes: Long,
        val lengthBytes: Int,
        val chunkSha256Hex: String,
        val itemTotalBytes: Long,
        val itemSha256Hex: String?,
        val prefixSha256Hex: String? = null,
    ) {
        fun toJsonBytes(): ByteArray = JSONObject().apply {
            put("sid", sessionId)
            put("rev", revision)
            put("itemId", itemId)
            put("idx", chunkIndex)
            put("off", offsetBytes)
            put("len", lengthBytes)
            put("sha", chunkSha256Hex)
            put("total", itemTotalBytes)
            if (itemSha256Hex != null) put("itemSha", itemSha256Hex)
            if (prefixSha256Hex != null) put("pfxSha", prefixSha256Hex)
        }.toString().toByteArray(Charsets.UTF_8)

        companion object {
            fun fromJsonBytes(bytes: ByteArray): ChunkHeader {
                val o = JSONObject(String(bytes, Charsets.UTF_8))
                val idx = o.getInt("idx")
                val off = o.getLong("off")
                val len = o.getInt("len")
                val total = o.getLong("total")
                require(idx >= 0) { "Negative chunkIndex: $idx" }
                require(off >= 0L) { "Negative offsetBytes: $off" }
                require(len in 0..MAX_CHUNK_BYTES) { "Invalid chunk lengthBytes: $len" }
                require(total >= 0L) { "Negative itemTotalBytes: $total" }
                require(if (total == 0L) (off == 0L && len == 0) else (off + len.toLong() <= total)) {
                    "Chunk range [$off..${off + len}] exceeds itemTotalBytes $total"
                }
                return ChunkHeader(
                    sessionId = o.getString("sid"),
                    revision = o.getInt("rev"),
                    itemId = o.getString("itemId"),
                    chunkIndex = idx,
                    offsetBytes = off,
                    lengthBytes = len,
                    chunkSha256Hex = o.getString("sha"),
                    itemTotalBytes = total,
                    itemSha256Hex = o.optString("itemSha", "").takeIf { it.isNotEmpty() },
                    prefixSha256Hex = o.optString("pfxSha", "").takeIf { it.isNotEmpty() },
                )
            }
        }
    }

    sealed interface IncomingFrame {
        data class Control(val envelope: ControlEnvelope) : IncomingFrame
        data class Chunk(val header: ChunkHeader) : IncomingFrame
    }

    fun readFrameHeader(input: DataInputStream): IncomingFrame {
        val frameType = input.readUnsignedByte()
        val headerLen = input.readInt()
        if (headerLen <= 0 || headerLen > MAX_ENVELOPE_BYTES) {
            throw IOException("Invalid frame header length: $headerLen")
        }
        val headerBytes = ByteArray(headerLen)
        input.readFully(headerBytes)
        return when (frameType) {
            FRAME_CONTROL -> IncomingFrame.Control(ControlEnvelope.parse(headerBytes))
            FRAME_BINARY_CHUNK -> IncomingFrame.Chunk(ChunkHeader.fromJsonBytes(headerBytes))
            else -> throw IOException("Unknown frame kind: $frameType")
        }
    }
}
