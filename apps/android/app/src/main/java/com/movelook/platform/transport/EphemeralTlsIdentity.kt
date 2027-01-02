package com.movelook.platform.transport

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.math.BigInteger
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.Signature
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/**
 * Generates an ephemeral in-memory EC P-256 X.509v3 certificate per transfer session
 * and creates strictly certificate-pinned TLSv1.3/TLSv1.2 SSLContexts.
 * Private keys exist only in RAM for the single session and are never persisted.
 */
class EphemeralTlsIdentity private constructor(
    val keyPair: KeyPair,
    val certificate: X509Certificate,
    val certificateSha256Hex: String,
) {
    fun createServerSslContext(): SSLContext {
        val ks = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
            load(null, null)
            setKeyEntry("session", keyPair.private, CharArray(0), arrayOf(certificate))
        }
        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply {
            init(ks, CharArray(0))
        }
        return createBestTlsContext().apply {
            init(kmf.keyManagers, null, SecureRandom())
        }
    }

    companion object {
        fun generate(): EphemeralTlsIdentity {
            val kpg = KeyPairGenerator.getInstance("EC")
            kpg.initialize(ECGenParameterSpec("secp256r1"), SecureRandom())
            val kp = kpg.generateKeyPair()
            val certBytes = buildSelfSignedEcP256CertDer(kp)
            val cf = CertificateFactory.getInstance("X.509")
            val cert = cf.generateCertificate(ByteArrayInputStream(certBytes)) as X509Certificate
            val digest = sha256Bytes(cert.encoded)
            return EphemeralTlsIdentity(
                keyPair = kp,
                certificate = cert,
                certificateSha256Hex = toHex(digest),
            )
        }

        fun createPinnedClientSslContext(expectedCertSha256Hex: String): SSLContext {
            val expectedBytes = fromHex(expectedCertSha256Hex)
            require(expectedBytes.size == 32) { "Invalid certificate SHA-256 length" }
            val pinnedTrust = object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                    throw CertificateException("Client auth not expected on client")
                }

                override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                    if (chain.isNullOrEmpty()) throw CertificateException("Empty server certificate chain")
                    val actual = sha256Bytes(chain[0].encoded)
                    if (!MessageDigest.isEqual(actual, expectedBytes)) {
                        throw CertificateException("PEER_MISMATCH: Server certificate SHA-256 mismatch")
                    }
                    chain[0].checkValidity()
                }

                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            return createBestTlsContext().apply {
                init(null, arrayOf<TrustManager>(pinnedTrust), SecureRandom())
            }
        }

        private fun createBestTlsContext(): SSLContext =
            try {
                SSLContext.getInstance("TLSv1.3")
            } catch (_: Exception) {
                SSLContext.getInstance("TLS")
            }

        fun sha256Bytes(input: ByteArray): ByteArray =
            MessageDigest.getInstance("SHA-256").digest(input)

        fun toHex(bytes: ByteArray): String =
            bytes.joinToString("") { "%02x".format(it) }

        fun fromHex(hex: String): ByteArray {
            val clean = hex.trim().lowercase(Locale.ROOT)
            require(clean.length % 2 == 0) { "Odd hex length" }
            return ByteArray(clean.length / 2) { i ->
                clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
            }
        }

        // Minimal, RFC 5280 compliant ASN.1 DER X.509v3 self-signed ECDSA-SHA256 certificate builder
        private fun buildSelfSignedEcP256CertDer(keyPair: KeyPair): ByteArray {
            val now = System.currentTimeMillis()
            val notBefore = Date(now - 300_000L) // -5 min clock skew tolerance
            val notAfter = Date(now + 86_400_000L) // +24h max session lifetime
            val serialBytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
            serialBytes[0] = (serialBytes[0].toInt() and 0x7F).coerceAtLeast(1).toByte()

            // OID 1.2.840.10045.4.3.2 = ecdsa-with-SHA256
            val sigAlgId = derSequence(
                derOid(intArrayOf(1, 2, 840, 10045, 4, 3, 2))
            )
            // CN=MoveLookSession (OID 2.5.4.3)
            val rdnCn = derSet(
                derSequence(
                    derOid(intArrayOf(2, 5, 4, 3)),
                    derUtf8String("MoveLookSession")
                )
            )
            val dn = derSequence(rdnCn)
            val validity = derSequence(
                derUtcTime(notBefore),
                derUtcTime(notAfter),
            )
            val subjectPublicKeyInfo = keyPair.public.encoded // Already DER SubjectPublicKeyInfo

            val tbsCert = derSequence(
                derExplicit(0, derInteger(BigInteger.valueOf(2))), // v3
                derInteger(BigInteger(1, serialBytes)),
                sigAlgId,
                dn,
                validity,
                dn,
                subjectPublicKeyInfo,
            )

            val signer = Signature.getInstance("SHA256withECDSA")
            signer.initSign(keyPair.private, SecureRandom())
            signer.update(tbsCert)
            val signatureBytes = signer.sign()

            return derSequence(
                tbsCert,
                sigAlgId,
                derBitString(signatureBytes),
            )
        }

        private fun derTag(tag: Int, content: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            out.write(tag)
            val len = content.size
            if (len < 128) {
                out.write(len)
            } else {
                val lenBytes = ByteArrayOutputStream()
                var tmp = len
                while (tmp > 0) {
                    lenBytes.write(tmp and 0xFF)
                    tmp = tmp ushr 8
                }
                val rev = lenBytes.toByteArray().reversedArray()
                out.write(0x80 or rev.size)
                out.write(rev)
            }
            out.write(content)
            return out.toByteArray()
        }

        private fun derSequence(vararg parts: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            parts.forEach { out.write(it) }
            return derTag(0x30, out.toByteArray())
        }

        private fun derSet(vararg parts: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            parts.forEach { out.write(it) }
            return derTag(0x31, out.toByteArray())
        }

        private fun derExplicit(tagNo: Int, inner: ByteArray): ByteArray =
            derTag(0xA0 or tagNo, inner)

        private fun derInteger(value: BigInteger): ByteArray =
            derTag(0x02, value.toByteArray())

        private fun derBitString(bytes: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            out.write(0x00) // 0 unused bits
            out.write(bytes)
            return derTag(0x03, out.toByteArray())
        }

        private fun derUtf8String(s: String): ByteArray =
            derTag(0x0C, s.toByteArray(Charsets.UTF_8))

        private fun derUtcTime(date: Date): ByteArray {
            val fmt = SimpleDateFormat("yyMMddHHmmss'Z'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }
            return derTag(0x17, fmt.format(date).toByteArray(Charsets.US_ASCII))
        }

        private fun derOid(nodes: IntArray): ByteArray {
            val out = ByteArrayOutputStream()
            out.write(nodes[0] * 40 + nodes[1])
            for (i in 2 until nodes.size) {
                var v = nodes[i]
                val stack = mutableListOf<Int>()
                stack.add(v and 0x7F)
                v = v ushr 7
                while (v > 0) {
                    stack.add(0x80 or (v and 0x7F))
                    v = v ushr 7
                }
                for (b in stack.asReversed()) out.write(b)
            }
            return derTag(0x06, out.toByteArray())
        }
    }
}
