package com.fulook.fulook

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.annotation.RequiresApi
import androidx.core.location.LocationCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import kotlin.math.abs

/**
 * Hardware-backed Android Keystore HMAC-SHA256 signing, anti-tamper device
 * time/GPS verification, system Settings launchers, and external map intent
 * bridge (`com.fulook.fulook/integrity`).
 */
class IntegrityBridge(context: Context) {

    private val appContext: Context = context.applicationContext

    companion object {
        const val CHANNEL = "com.fulook.fulook/integrity"
        const val KEY_ALIAS = "fulook_evidence_hmac_v1"

        fun isLocationMocked(loc: Location): Boolean {
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    loc.isMock
                } else {
                    @Suppress("DEPRECATION")
                    loc.isFromMockProvider
                }
            } catch (_: Exception) {
                false
            }
        }
    }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "signHmacSha256" -> handleSignHmacSha256(call, result)
                "verifyHmacSha256" -> handleVerifyHmacSha256(call, result)
                "getIntegrityCapabilities" -> handleGetIntegrityCapabilities(result)
                "checkDeviceTimeAndGpsIntegrity" -> handleCheckDeviceTimeAndGpsIntegrity(result)
                "openDateSettings" -> result.success(openSystemSettings(Settings.ACTION_DATE_SETTINGS))
                "openLocationSettings" -> result.success(openSystemSettings(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                "openDeveloperSettings" -> result.success(openSystemSettings(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))
                "openMapCoordinates" -> {
                    val lat = call.argument<Double>("lat")
                    val lng = call.argument<Double>("lng")
                    val label = call.argument<String>("label") ?: ""
                    result.success(openExternalMap(lat, lng, label))
                }
                else -> result.notImplemented()
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.M)
    private fun getOrCreateIntegrityHmacKey(): SecretKey? {
        return try {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
            val keyGen = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_HMAC_SHA256,
                "AndroidKeyStore"
            )
            val spec = KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY
            )
                .setDigests(KeyProperties.DIGEST_SHA256)
                .build()
            keyGen.init(spec)
            keyGen.generateKey()
        } catch (_: Exception) {
            null
        }
    }

    private fun computeKeystoreHmacBytes(message: String): ByteArray? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        return try {
            val key = getOrCreateIntegrityHmacKey() ?: return null
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(key)
            mac.doFinal(message.toByteArray(Charsets.UTF_8))
        } catch (_: Exception) {
            null
        }
    }

    private fun openExternalMap(lat: Double?, lng: Double?, label: String): Boolean {
        if (lat == null || lng == null || !lat.isFinite() || !lng.isFinite()) return false
        val coord = "${lat},${lng}"
        val encodedLabel = Uri.encode(if (label.isNotBlank()) label else coord)
        val geoUri = Uri.parse("geo:$coord?q=$coord($encodedLabel)")
        val geoIntent = Intent(Intent.ACTION_VIEW, geoUri).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            appContext.startActivity(geoIntent)
            true
        } catch (_: Exception) {
            try {
                val webUri = Uri.parse("https://maps.google.com/?q=$coord")
                val webIntent = Intent(Intent.ACTION_VIEW, webUri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                appContext.startActivity(webIntent)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun bytesToUpperHex(bytes: ByteArray): String {
        val hexChars = "0123456789ABCDEF"
        val out = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            out[i * 2] = hexChars[v ushr 4]
            out[i * 2 + 1] = hexChars[v and 0x0F]
        }
        return String(out)
    }

    private fun hexToBytes(hex: String): ByteArray? {
        val clean = hex.trim()
        if (clean.length != 64 || clean.length % 2 != 0) return null
        return try {
            ByteArray(clean.length / 2) { i ->
                clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun handleSignHmacSha256(call: MethodCall, result: MethodChannel.Result) {
        val message = call.argument<String>("message")
        if (message == null) {
            result.success(null)
            return
        }
        val macBytes = computeKeystoreHmacBytes(message)
        result.success(macBytes?.let { bytesToUpperHex(it) })
    }

    private fun handleVerifyHmacSha256(call: MethodCall, result: MethodChannel.Result) {
        val message = call.argument<String>("message")
        val hmacHex = call.argument<String>("hmacHex")
        if (message == null || hmacHex == null) {
            result.success(null)
            return
        }
        val expectedBytes = computeKeystoreHmacBytes(message)
        val actualBytes = hexToBytes(hmacHex)
        if (expectedBytes == null || actualBytes == null) {
            result.success(null)
            return
        }
        result.success(MessageDigest.isEqual(expectedBytes, actualBytes))
    }

    private fun handleGetIntegrityCapabilities(result: MethodChannel.Result) {
        val available = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            getOrCreateIntegrityHmacKey() != null
        } else {
            false
        }
        result.success(
            hashMapOf<String, Any>(
                "keystoreAvailable" to available,
                "algorithm" to "HmacSHA256",
                "keyAlias" to KEY_ALIAS
            )
        )
    }

    private fun openSystemSettings(action: String): Boolean {
        return try {
            val intent = Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            appContext.startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                val fallback = Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                appContext.startActivity(fallback)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun handleCheckDeviceTimeAndGpsIntegrity(result: MethodChannel.Result) {
        val resolver = appContext.contentResolver
        val isAutoTimeEnabled = try {
            Settings.Global.getInt(resolver, Settings.Global.AUTO_TIME, 0) == 1
        } catch (_: Exception) {
            false
        }
        val isAutoTimeZoneEnabled = try {
            Settings.Global.getInt(resolver, Settings.Global.AUTO_TIME_ZONE, 0) == 1
        } catch (_: Exception) {
            false
        }

        val lm = appContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager

        val isLocationEnabled = try {
            if (lm == null) {
                false
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                lm.isLocationEnabled
            } else {
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }
        } catch (_: Exception) {
            false
        }

        var isMockLocationDetected = false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            try {
                @Suppress("DEPRECATION")
                val mockSetting = Settings.Secure.getString(resolver, Settings.Secure.ALLOW_MOCK_LOCATION)
                if (mockSetting != null && mockSetting != "0") {
                    isMockLocationDetected = true
                }
            } catch (_: Exception) {
            }
        }

        var isTimeDriftDetected = false
        var gpsTimeDriftSeconds: Int? = null

        val hasLocationPermission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            appContext.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
                PackageManager.PERMISSION_GRANTED ||
                appContext.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

        if (lm != null && hasLocationPermission) {
            val providers = arrayOf(
                LocationManager.GPS_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.PASSIVE_PROVIDER
            )
            var latestGpsFix: Location? = null
            for (provider in providers) {
                val loc = try {
                    lm.getLastKnownLocation(provider)
                } catch (_: Exception) {
                    null
                } ?: continue
                if (isLocationMocked(loc)) {
                    isMockLocationDetected = true
                }
                if (provider == LocationManager.GPS_PROVIDER && !isLocationMocked(loc) && loc.time > 0L) {
                    if (latestGpsFix == null || loc.time > latestGpsFix.time) {
                        latestGpsFix = loc
                    }
                }
            }

            // Compare fresh GPS UTC time against device wall-clock to catch manual clock drift
            val gpsFix = latestGpsFix
            if (gpsFix != null) {
                val nowElapsedMs = SystemClock.elapsedRealtime()
                val fixElapsedMs = LocationCompat.getElapsedRealtimeMillis(gpsFix)
                val fixAgeMs = nowElapsedMs - fixElapsedMs
                if (fixAgeMs in 0L..600_000L) {
                    val estimatedTrueUtcMs = gpsFix.time + fixAgeMs
                    val driftSec = ((System.currentTimeMillis() - estimatedTrueUtcMs) / 1000L).toInt()
                    gpsTimeDriftSeconds = driftSec
                    if (abs(driftSec) > 120) {
                        isTimeDriftDetected = true
                    }
                }
            }
        }

        result.success(
            hashMapOf<String, Any?>(
                "isAutoTimeEnabled" to isAutoTimeEnabled,
                "isAutoTimeZoneEnabled" to isAutoTimeZoneEnabled,
                "isLocationEnabled" to isLocationEnabled,
                "isMockLocationDetected" to isMockLocationDetected,
                "isTimeDriftDetected" to isTimeDriftDetected,
                "gpsTimeDriftSeconds" to gpsTimeDriftSeconds
            )
        )
    }
}
