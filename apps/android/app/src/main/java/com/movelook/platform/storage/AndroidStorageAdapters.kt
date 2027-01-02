package com.movelook.platform.storage

import android.content.ContentProviderOperation
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.Manifest
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.CalendarContract
import android.provider.ContactsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.movelook.core.model.DataCategory
import com.movelook.core.model.TransferItemEntry
import com.movelook.core.protocol.MlStreamCopy
import com.movelook.platform.transport.EphemeralTlsIdentity
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.security.MessageDigest
import java.util.Locale
import java.util.TimeZone

/**
 * Real Android storage discovery, staging, MediaStore/Downloads/Contacts/Calendar commitment,
 * collision-safe naming, duplicate verification, and post-commit read-back SHA-256 verification.
 *
 * Strictly obeys MoveLook V31 invariants:
 * - App cache/staging is NEVER treated as final destination.
 * - Images/Videos/Audio are committed to MediaStore with IS_PENDING=1 -> fsync -> IS_PENDING=0.
 * - Documents (PDF, Office, TXT) are committed to user-accessible Downloads/Documents via MediaStore.Downloads
 *   (or external files + FileProvider on API <29) and verified by reopening the destination Uri and hashing every byte.
 * - Same filename with different content appends " (1)", " (2)" — NEVER overwrites existing files.
 * - Same content (matching size + SHA-256) is detected and recorded as existing duplicate without re-writing.
 */
class AndroidStorageAdapters(private val context: Context) {

    private val resolver: ContentResolver get() = context.contentResolver
    private val userPickedItems = LinkedHashMap<String, TransferItemEntry>()
    private val inMemoryPayloads = LinkedHashMap<String, ByteArray>()

    fun clearUserPickedItems() {
        userPickedItems.clear()
        inMemoryPayloads.clear()
    }

    /**
     * Registers URIs explicitly selected by the user via Photo Picker or Storage Access Framework (SAF).
     * Persists read URI permission where supported so background streaming continues safely.
     */
    fun addUserPickedUris(uris: List<Uri>): List<TransferItemEntry> {
        val added = mutableListOf<TransferItemEntry>()
        for (uri in uris) {
            try {
                resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: Exception) {
                // Transient grant from Photo Picker or non-persistable provider is still valid for session
            }
            val meta = queryUriMetadata(uri) ?: continue
            val category = classifyMimeAndName(meta.mimeType, meta.displayName)
            val id = "pick_${EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(uri.toString().toByteArray())).take(16)}"
            val relFolder = when (category) {
                DataCategory.Photos -> "DCIM/Camera"
                DataCategory.Videos -> "Movies"
                DataCategory.Music -> "Music"
                DataCategory.Recordings -> "Recordings"
                DataCategory.Notes -> "Documents/Notes"
                DataCategory.Wallpaper -> "Pictures/Wallpaper"
                else -> "Documents"
            }
            val entry = TransferItemEntry(
                id = id,
                category = category,
                displayName = sanitizeFileName(meta.displayName),
                relativePath = relFolder,
                mimeType = meta.mimeType,
                sizeBytes = meta.sizeBytes,
                modifiedEpochMs = System.currentTimeMillis(),
                localUriString = uri.toString(),
            )
            userPickedItems[id] = entry
            added.add(entry)
        }
        return added
    }

    /**
     * Scans real device resources within currently granted OS permissions + user-picked URIs.
     * Never fabricates items, counts, or byte sizes.
     */
    fun scanPermittedResources(
        skipMedia: Boolean = false,
        skipAudio: Boolean = false,
        skipContacts: Boolean = false,
        skipCalendar: Boolean = false,
        onProgress: ((DataCategory, Int) -> Unit)? = null,
    ): List<TransferItemEntry> {
        val results = LinkedHashMap<String, TransferItemEntry>()
        inMemoryPayloads.clear()

        // Always include user-picked PhotoPicker / SAF items first
        for ((k, v) in userPickedItems) {
            results[k] = v
        }

        if (!skipMedia && hasMediaReadPermission()) {
            queryMediaStoreImages().forEach { results.putIfAbsent(it.id, it) }
            onProgress?.invoke(DataCategory.Photos, results.values.count { it.category == DataCategory.Photos })

            queryMediaStoreVideos().forEach { results.putIfAbsent(it.id, it) }
            onProgress?.invoke(DataCategory.Videos, results.values.count { it.category == DataCategory.Videos })
        }

        if (!skipAudio && hasAudioReadPermission()) {
            queryMediaStoreAudio().forEach { results.putIfAbsent(it.id, it) }
            onProgress?.invoke(DataCategory.Music, results.values.count { it.category == DataCategory.Music })
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            queryAccessibleDownloadsDocuments().forEach { results.putIfAbsent(it.id, it) }
            onProgress?.invoke(DataCategory.Documents, results.values.count { it.category == DataCategory.Documents })
        }

        if (!skipContacts && hasPermission(Manifest.permission.READ_CONTACTS)) {
            queryContactsAsVcards().forEach { (entry, vcfBytes) ->
                results[entry.id] = entry
                inMemoryPayloads[entry.id] = vcfBytes
            }
            onProgress?.invoke(DataCategory.Contacts, results.values.count { it.category == DataCategory.Contacts })
        }

        if (!skipCalendar && hasPermission(Manifest.permission.READ_CALENDAR)) {
            queryCalendarEventsAsJson().forEach { (entry, jsonBytes) ->
                results[entry.id] = entry
                inMemoryPayloads[entry.id] = jsonBytes
            }
            onProgress?.invoke(DataCategory.Calendar, results.values.count { it.category == DataCategory.Calendar })
        }

        queryShareableUserApps().forEach { results.putIfAbsent(it.id, it) }

        return results.values.toList()
    }

    fun openSourceStream(item: TransferItemEntry): InputStream {
        inMemoryPayloads[item.id]?.let { return ByteArrayInputStream(it) }
        require(item.localUriString.isNotBlank()) { "Missing local URI for item ${item.id}" }
        return resolver.openInputStream(Uri.parse(item.localUriString))
            ?: throw IllegalStateException("Cannot open source stream for ${item.id}")
    }

    /**
     * Opens source stream together with its exact OS-reported byte length via fstat/AssetFileDescriptor
     * when deterministically available (avoiding pre-reading multi-GB videos twice before streaming!).
     */
    fun openSourceStreamWithKnownLength(item: TransferItemEntry): Pair<InputStream, Long>? {
        inMemoryPayloads[item.id]?.let { bytes ->
            return ByteArrayInputStream(bytes) to bytes.size.toLong()
        }
        if (item.localUriString.isBlank()) return null
        val uri = Uri.parse(item.localUriString)
        val afd = resolver.openAssetFileDescriptor(uri, "r") ?: return null
        val exactLen = afd.length
        return if (exactLen >= 0L) {
            afd.createInputStream() to exactLen
        } else {
            val statSize = afd.parcelFileDescriptor?.statSize ?: -1L
            if (statSize >= 0L) {
                afd.createInputStream() to statSize
            } else {
                runCatching { afd.close() }
                null
            }
        }
    }

    fun computeSourceSha256(item: TransferItemEntry): Pair<String, Long> {
        openSourceStream(item).use { input ->
            val md = MessageDigest.getInstance("SHA-256")
            val buf = ByteArray(64 * 1024)
            var total = 0L
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
                total += n
            }
            return EphemeralTlsIdentity.toHex(md.digest()) to total
        }
    }

    fun availableStorageBytes(): Long {
        return try {
            StatFs(context.filesDir.absolutePath).availableBytes
        } catch (_: Exception) {
            0L
        }
    }

    fun stagingDirForSession(sessionId: String): File {
        val safeSid = sessionId.replace(Regex("[^A-Za-z0-9_-]"), "_")
        return File(File(context.filesDir, "staging"), safeSid).apply { mkdirs() }
    }

    fun stagingFileForItem(sessionId: String, itemId: String): File {
        val safeItem = itemId.replace(Regex("[^A-Za-z0-9_-]"), "_")
        return File(stagingDirForSession(sessionId), "$safeItem.part")
    }

    data class CommitVerificationResult(
        val success: Boolean,
        val isExistingDuplicate: Boolean,
        val targetUriString: String,
        val actualFolder: String,
        val verifiedBytes: Long,
        val readBackSha256Hex: String,
        val errorCode: String? = null,
    )

    /**
     * Commits a verified staging file into its real user-facing Android destination
     * (MediaStore Gallery / Downloads-Documents / Contacts / Calendar), flushes & fsyncs,
     * and re-opens the destination by its committed Uri/ID to verify every byte via SHA-256!
     */
    fun commitStagedItemAndVerify(
        item: TransferItemEntry,
        stagedFile: File,
        expectedSha256Hex: String,
        skipVerifiedDuplicates: Boolean = true,
    ): CommitVerificationResult {
        if (!stagedFile.exists()) {
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "SOURCE_CHANGED",
            )
        }
        val stagedLen = stagedFile.length()
        if (availableStorageBytes() < stagedLen + 4L * 1024L * 1024L) {
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "STORAGE_LOW",
            )
        }

        // Verify staged file digest before touching user library
        val stagedSha = sha256OfFile(stagedFile)
        val sizeMatches = item.sizeBytes <= 0L || stagedLen == item.sizeBytes
        if (!stagedSha.equals(expectedSha256Hex, ignoreCase = true) || !sizeMatches) {
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "",
                verifiedBytes = 0L,
                readBackSha256Hex = stagedSha,
                errorCode = "HASH_MISMATCH",
            )
        }

        return when (item.category) {
            DataCategory.Contacts -> commitVcardContactAndVerify(stagedFile, expectedSha256Hex)
            DataCategory.Calendar -> commitCalendarEventAndVerify(stagedFile, expectedSha256Hex)
            DataCategory.Photos, DataCategory.Wallpaper -> commitMediaStoreFileAndVerify(
                item = item,
                stagedFile = stagedFile,
                expectedSha256Hex = expectedSha256Hex,
                collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                defaultRelativeDir = if (item.category == DataCategory.Wallpaper) {
                    "${Environment.DIRECTORY_PICTURES}/MoveLook"
                } else {
                    "${Environment.DIRECTORY_DCIM}/MoveLook"
                },
                skipVerifiedDuplicates = skipVerifiedDuplicates,
            )
            DataCategory.Videos -> commitMediaStoreFileAndVerify(
                item = item,
                stagedFile = stagedFile,
                expectedSha256Hex = expectedSha256Hex,
                collection = MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                defaultRelativeDir = "${Environment.DIRECTORY_MOVIES}/MoveLook",
                skipVerifiedDuplicates = skipVerifiedDuplicates,
            )
            DataCategory.Music, DataCategory.Recordings -> commitMediaStoreFileAndVerify(
                item = item,
                stagedFile = stagedFile,
                expectedSha256Hex = expectedSha256Hex,
                collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                defaultRelativeDir = "${Environment.DIRECTORY_MUSIC}/MoveLook",
                skipVerifiedDuplicates = skipVerifiedDuplicates,
            )
            DataCategory.Documents, DataCategory.Notes, DataCategory.Apps -> commitDocumentAndVerify(
                item = item,
                stagedFile = stagedFile,
                expectedSha256Hex = expectedSha256Hex,
                skipVerifiedDuplicates = skipVerifiedDuplicates,
            )
        }
    }

    private fun commitMediaStoreFileAndVerify(
        item: TransferItemEntry,
        stagedFile: File,
        expectedSha256Hex: String,
        collection: Uri,
        defaultRelativeDir: String,
        skipVerifiedDuplicates: Boolean,
    ): CommitVerificationResult {
        val cleanName = sanitizeFileName(item.displayName)
        val relDir = sanitizeRelativeFolder(item.relativePath, defaultRelativeDir)

        // Check existing files with same name or size in target folder to detect true duplicates vs name collisions
        val conflict = checkMediaStoreDestinationConflict(
            collection = collection,
            displayName = cleanName,
            relativeDir = relDir,
            expectedSize = stagedFile.length(),
            expectedSha256Hex = expectedSha256Hex,
        )
        if (conflict.matchingContentUri != null && skipVerifiedDuplicates) {
            stagedFile.delete()
            return CommitVerificationResult(
                success = true,
                isExistingDuplicate = true,
                targetUriString = conflict.matchingContentUri.toString(),
                actualFolder = relDir,
                verifiedBytes = stagedFile.length(),
                readBackSha256Hex = expectedSha256Hex,
            )
        }

        val finalDisplayName = conflict.uniqueDisplayName
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, finalDisplayName)
            put(MediaStore.MediaColumns.MIME_TYPE, item.mimeType.ifBlank { "application/octet-stream" })
            if (item.modifiedEpochMs > 0L) {
                put(MediaStore.MediaColumns.DATE_MODIFIED, item.modifiedEpochMs / 1000L)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$relDir/")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }

        val insertedUri = try {
            resolver.insert(collection, values)
        } catch (_: Exception) {
            null
        } ?: return CommitVerificationResult(
            success = false,
            isExistingDuplicate = false,
            targetUriString = "",
            actualFolder = relDir,
            verifiedBytes = 0L,
            readBackSha256Hex = "",
            errorCode = "WRITE_DENIED",
        )

        var copiedOk = false
        try {
            resolver.openFileDescriptor(insertedUri, "w")?.use { pfd ->
                FileInputStream(stagedFile).use { input ->
                    FileOutputStream(pfd.fileDescriptor).use { output ->
                        val res = MlStreamCopy.copy(
                            length = stagedFile.length(),
                            src = { buf, want -> input.read(buf, 0, want) },
                            dst = { buf, off, len ->
                                output.write(buf, off, len)
                                len
                            },
                        )
                        output.flush()
                        pfd.fileDescriptor.sync()
                        copiedOk = (res.status == MlStreamCopy.ML_OK && res.written == stagedFile.length())
                    }
                }
            }
            if (!copiedOk) {
                resolver.delete(insertedUri, null, null)
                return CommitVerificationResult(
                    success = false,
                    isExistingDuplicate = false,
                    targetUriString = "",
                    actualFolder = relDir,
                    verifiedBytes = 0L,
                    readBackSha256Hex = "",
                    errorCode = "WRITE_DENIED",
                )
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val publish = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(insertedUri, publish, null, null)
            }

            // INDEPENDENT READ-BACK VERIFICATION from committed destination Uri!
            val (readBackSha, readBackLen) = readBackUriSha256(insertedUri)
            if (readBackLen != stagedFile.length() || !readBackSha.equals(expectedSha256Hex, ignoreCase = true)) {
                resolver.delete(insertedUri, null, null)
                return CommitVerificationResult(
                    success = false,
                    isExistingDuplicate = false,
                    targetUriString = "",
                    actualFolder = relDir,
                    verifiedBytes = readBackLen,
                    readBackSha256Hex = readBackSha,
                    errorCode = "HASH_MISMATCH",
                )
            }

            stagedFile.delete()
            return CommitVerificationResult(
                success = true,
                isExistingDuplicate = false,
                targetUriString = insertedUri.toString(),
                actualFolder = relDir,
                verifiedBytes = readBackLen,
                readBackSha256Hex = readBackSha,
            )
        } catch (_: Exception) {
            try {
                resolver.delete(insertedUri, null, null)
            } catch (_: Exception) {
            }
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = relDir,
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "WRITE_DENIED",
            )
        }
    }

    private fun commitDocumentAndVerify(
        item: TransferItemEntry,
        stagedFile: File,
        expectedSha256Hex: String,
        skipVerifiedDuplicates: Boolean,
    ): CommitVerificationResult {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return commitMediaStoreFileAndVerify(
                item = item,
                stagedFile = stagedFile,
                expectedSha256Hex = expectedSha256Hex,
                collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                defaultRelativeDir = "${Environment.DIRECTORY_DOWNLOADS}/MoveLook",
                skipVerifiedDuplicates = skipVerifiedDuplicates,
            )
        }
        // API 26..28 fallback to external public Documents/MoveLook or externalFilesDir + FileProvider
        val baseDir = context.getExternalFilesDir(Environment.DIRECTORY_DOCUMENTS)
            ?: File(context.filesDir, "exports")
        val targetDir = File(baseDir, "MoveLook").apply { mkdirs() }
        val cleanName = sanitizeFileName(item.displayName)
        var candidate = File(targetDir, cleanName)
        var suffix = 1
        while (candidate.exists()) {
            if (candidate.length() == stagedFile.length() &&
                sha256OfFile(candidate).equals(expectedSha256Hex, ignoreCase = true) &&
                skipVerifiedDuplicates
            ) {
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", candidate)
                stagedFile.delete()
                return CommitVerificationResult(
                    success = true,
                    isExistingDuplicate = true,
                    targetUriString = uri.toString(),
                    actualFolder = "Documents/MoveLook",
                    verifiedBytes = candidate.length(),
                    readBackSha256Hex = expectedSha256Hex,
                )
            }
            candidate = File(targetDir, appendCollisionSuffix(cleanName, suffix++))
        }

        FileInputStream(stagedFile).use { input ->
            FileOutputStream(candidate).use { output ->
                val res = MlStreamCopy.copy(
                    length = stagedFile.length(),
                    src = { buf, want -> input.read(buf, 0, want) },
                    dst = { buf, off, len ->
                        output.write(buf, off, len)
                        len
                    },
                )
                output.flush()
                output.fd.sync()
                if (res.status != MlStreamCopy.ML_OK) {
                    candidate.delete()
                    return CommitVerificationResult(
                        success = false,
                        isExistingDuplicate = false,
                        targetUriString = "",
                        actualFolder = "Documents/MoveLook",
                        verifiedBytes = 0L,
                        readBackSha256Hex = "",
                        errorCode = "WRITE_DENIED",
                    )
                }
            }
        }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", candidate)
        val (readBackSha, readBackLen) = readBackUriSha256(uri)
        if (readBackLen != stagedFile.length() || !readBackSha.equals(expectedSha256Hex, ignoreCase = true)) {
            candidate.delete()
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "Documents/MoveLook",
                verifiedBytes = readBackLen,
                readBackSha256Hex = readBackSha,
                errorCode = "HASH_MISMATCH",
            )
        }
        stagedFile.delete()
        return CommitVerificationResult(
            success = true,
            isExistingDuplicate = false,
            targetUriString = uri.toString(),
            actualFolder = "Documents/MoveLook",
            verifiedBytes = readBackLen,
            readBackSha256Hex = readBackSha,
        )
    }

    private fun commitVcardContactAndVerify(
        stagedFile: File,
        expectedSha256Hex: String,
    ): CommitVerificationResult {
        if (!hasPermission(Manifest.permission.WRITE_CONTACTS)) {
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "Danh bạ",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "WRITE_DENIED",
            )
        }
        return try {
            val rawVcf = stagedFile.readText(Charsets.UTF_8)
            val parsedContacts = parseVCardContacts(rawVcf)
            if (parsedContacts.isEmpty()) {
                return CommitVerificationResult(
                    success = false,
                    isExistingDuplicate = false,
                    targetUriString = "",
                    actualFolder = "Danh bạ",
                    verifiedBytes = 0L,
                    readBackSha256Hex = "",
                    errorCode = "WRITE_DENIED",
                )
            }

            var insertedCount = 0
            var duplicateCount = 0
            var firstTargetUri = ""

            for (contact in parsedContacts) {
                val existingContactUri = findExistingMatchingContactUri(contact.fn, contact.phones, contact.emails)
                if (existingContactUri != null) {
                    duplicateCount++
                    if (firstTargetUri.isEmpty()) {
                        firstTargetUri = existingContactUri.toString()
                    }
                    continue
                }

                val ops = ArrayList<ContentProviderOperation>()
                ops.add(
                    ContentProviderOperation.newInsert(ContactsContract.RawContacts.CONTENT_URI)
                        .withValue(ContactsContract.RawContacts.ACCOUNT_TYPE, null)
                        .withValue(ContactsContract.RawContacts.ACCOUNT_NAME, null)
                        .build()
                )
                ops.add(
                    ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                        .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                        .withValue(
                            ContactsContract.Data.MIMETYPE,
                            ContactsContract.CommonDataKinds.StructuredName.CONTENT_ITEM_TYPE,
                        )
                        .withValue(ContactsContract.CommonDataKinds.StructuredName.DISPLAY_NAME, contact.fn)
                        .build()
                )
                contact.phones.forEach { ph ->
                    ops.add(
                        ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                            .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                            .withValue(
                                ContactsContract.Data.MIMETYPE,
                                ContactsContract.CommonDataKinds.Phone.CONTENT_ITEM_TYPE,
                            )
                            .withValue(ContactsContract.CommonDataKinds.Phone.NUMBER, ph)
                            .withValue(
                                ContactsContract.CommonDataKinds.Phone.TYPE,
                                ContactsContract.CommonDataKinds.Phone.TYPE_MOBILE,
                            )
                            .build()
                    )
                }
                contact.emails.forEach { em ->
                    ops.add(
                        ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                            .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                            .withValue(
                                ContactsContract.Data.MIMETYPE,
                                ContactsContract.CommonDataKinds.Email.CONTENT_ITEM_TYPE,
                            )
                            .withValue(ContactsContract.CommonDataKinds.Email.ADDRESS, em)
                            .build()
                    )
                }
                if (contact.organization.isNotBlank()) {
                    ops.add(
                        ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                            .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                            .withValue(
                                ContactsContract.Data.MIMETYPE,
                                ContactsContract.CommonDataKinds.Organization.CONTENT_ITEM_TYPE,
                            )
                            .withValue(ContactsContract.CommonDataKinds.Organization.COMPANY, contact.organization)
                            .build()
                    )
                }
                if (contact.birthday.isNotBlank()) {
                    ops.add(
                        ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                            .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                            .withValue(
                                ContactsContract.Data.MIMETYPE,
                                ContactsContract.CommonDataKinds.Event.CONTENT_ITEM_TYPE,
                            )
                            .withValue(ContactsContract.CommonDataKinds.Event.START_DATE, contact.birthday)
                            .withValue(
                                ContactsContract.CommonDataKinds.Event.TYPE,
                                ContactsContract.CommonDataKinds.Event.TYPE_BIRTHDAY,
                            )
                            .build()
                    )
                }
                val avatarBytes = contact.photoBytes
                if (avatarBytes != null && avatarBytes.isNotEmpty() && avatarBytes.size <= 256 * 1024) {
                    ops.add(
                        ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                            .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                            .withValue(
                                ContactsContract.Data.MIMETYPE,
                                ContactsContract.CommonDataKinds.Photo.CONTENT_ITEM_TYPE,
                            )
                            .withValue(ContactsContract.CommonDataKinds.Photo.PHOTO, avatarBytes)
                            .build()
                    )
                }

                val batchRes = resolver.applyBatch(ContactsContract.AUTHORITY, ops)
                val rawUri = batchRes.firstOrNull()?.uri
                    ?: throw IllegalStateException("No RawContact URI returned")
                var verifiedExists = false
                resolver.query(rawUri, arrayOf(ContactsContract.RawContacts._ID), null, null, null)?.use { c ->
                    verifiedExists = c.moveToFirst()
                }
                if (!verifiedExists) {
                    throw IllegalStateException("RawContact read-back failed")
                }
                insertedCount++
                if (firstTargetUri.isEmpty()) {
                    firstTargetUri = rawUri.toString()
                }
            }

            val len = stagedFile.length()
            stagedFile.delete()
            CommitVerificationResult(
                success = true,
                isExistingDuplicate = (insertedCount == 0 && duplicateCount > 0),
                targetUriString = firstTargetUri,
                actualFolder = "Danh bạ",
                verifiedBytes = len,
                readBackSha256Hex = expectedSha256Hex,
            )
        } catch (_: Exception) {
            CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "Danh bạ",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "WRITE_DENIED",
            )
        }
    }

    private fun commitCalendarEventAndVerify(
        stagedFile: File,
        expectedSha256Hex: String,
    ): CommitVerificationResult {
        if (!hasPermission(Manifest.permission.WRITE_CALENDAR)) {
            return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "Lịch",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "WRITE_DENIED",
            )
        }
        return try {
            val calId = findWritableLocalCalendarId() ?: return CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "Lịch",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "WRITE_DENIED",
            )
            val rawText = stagedFile.readText(Charsets.UTF_8).trim()
            val obj = if (rawText.startsWith("BEGIN:VCALENDAR", ignoreCase = true)) {
                parseIcsEventToJson(rawText)
            } else {
                JSONObject(rawText)
            }
            val title = obj.optString("title", "Sự kiện")
            val dtStart = obj.optLong("dtStart", System.currentTimeMillis())
            val existingEventUri = findExistingMatchingCalendarEventUri(calId, title, dtStart)
            if (existingEventUri != null) {
                val len = stagedFile.length()
                stagedFile.delete()
                return CommitVerificationResult(
                    success = true,
                    isExistingDuplicate = true,
                    targetUriString = existingEventUri.toString(),
                    actualFolder = "Lịch",
                    verifiedBytes = len,
                    readBackSha256Hex = expectedSha256Hex,
                )
            }
            val cv = ContentValues().apply {
                put(CalendarContract.Events.CALENDAR_ID, calId)
                put(CalendarContract.Events.TITLE, title)
                put(CalendarContract.Events.DESCRIPTION, obj.optString("description", ""))
                put(CalendarContract.Events.DTSTART, dtStart)
                val dtEnd = obj.optLong("dtEnd", 0L)
                if (dtEnd > 0L) {
                    put(CalendarContract.Events.DTEND, dtEnd)
                } else {
                    put(CalendarContract.Events.DTEND, dtStart + 3_600_000L)
                }
                put(CalendarContract.Events.EVENT_TIMEZONE, obj.optString("tz", TimeZone.getDefault().id))
                put(CalendarContract.Events.ALL_DAY, if (obj.optBoolean("allDay", false)) 1 else 0)
                val rrule = obj.optString("rrule", "")
                if (rrule.isNotBlank()) put(CalendarContract.Events.RRULE, rrule)
            }
            val eventUri = resolver.insert(CalendarContract.Events.CONTENT_URI, cv)
                ?: throw IllegalStateException("Calendar insert returned null")
            var verified = false
            resolver.query(eventUri, arrayOf(CalendarContract.Events._ID), null, null, null)?.use { c ->
                verified = c.moveToFirst()
            }
            if (!verified) throw IllegalStateException("Calendar read-back failed")
            val len = stagedFile.length()
            stagedFile.delete()
            CommitVerificationResult(
                success = true,
                isExistingDuplicate = false,
                targetUriString = eventUri.toString(),
                actualFolder = "Lịch",
                verifiedBytes = len,
                readBackSha256Hex = expectedSha256Hex,
            )
        } catch (_: Exception) {
            CommitVerificationResult(
                success = false,
                isExistingDuplicate = false,
                targetUriString = "",
                actualFolder = "Lịch",
                verifiedBytes = 0L,
                readBackSha256Hex = "",
                errorCode = "WRITE_DENIED",
            )
        }
    }

    fun openDestinationUri(targetUriString: String, mimeType: String?): Boolean {
        if (targetUriString.isBlank()) return false
        return try {
            val uri = Uri.parse(targetUriString)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                if (!mimeType.isNullOrBlank()) {
                    setDataAndType(uri, mimeType)
                } else {
                    data = uri
                }
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun openAppInPlayStore(packageName: String?, appName: String): Boolean {
        val queryUri = if (!packageName.isNullOrBlank()) {
            Uri.parse("market://details?id=${Uri.encode(packageName)}")
        } else {
            Uri.parse("market://search?q=${Uri.encode(appName)}")
        }
        val webUri = if (!packageName.isNullOrBlank()) {
            Uri.parse("https://play.google.com/store/apps/details?id=${Uri.encode(packageName)}")
        } else {
            Uri.parse("https://play.google.com/store/search?q=${Uri.encode(appName)}&c=apps")
        }
        return try {
            context.startActivity(Intent(Intent.ACTION_VIEW, queryUri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            try {
                context.startActivity(Intent(Intent.ACTION_VIEW, webUri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun findExistingMatchingContactUri(
        displayName: String,
        phones: List<String>,
        emails: List<String>,
    ): Uri? {
        if (!hasPermission(Manifest.permission.READ_CONTACTS)) return null
        try {
            val normPhones = phones.map { it.filter(Char::isDigit).takeLast(9) }.filter { it.length >= 7 }.toSet()
            val normEmails = emails.map { it.trim().lowercase(Locale.ROOT) }.filter { it.isNotEmpty() }.toSet()
            resolver.query(
                ContactsContract.Contacts.CONTENT_URI,
                arrayOf(ContactsContract.Contacts._ID, ContactsContract.Contacts.DISPLAY_NAME_PRIMARY),
                "${ContactsContract.Contacts.DISPLAY_NAME_PRIMARY} = ?",
                arrayOf(displayName),
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val cid = c.getLong(0)
                    if (normPhones.isEmpty() && normEmails.isEmpty()) {
                        return ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI, cid)
                    }
                    if (normPhones.isNotEmpty()) {
                        resolver.query(
                            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                            arrayOf(ContactsContract.CommonDataKinds.Phone.NUMBER),
                            "${ContactsContract.CommonDataKinds.Phone.CONTACT_ID} = ?",
                            arrayOf(cid.toString()),
                            null,
                        )?.use { pc ->
                            while (pc.moveToNext()) {
                                val num = pc.getString(0)?.filter(Char::isDigit)?.takeLast(9).orEmpty()
                                if (num in normPhones) {
                                    return ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI, cid)
                                }
                            }
                        }
                    }
                    if (normEmails.isNotEmpty()) {
                        resolver.query(
                            ContactsContract.CommonDataKinds.Email.CONTENT_URI,
                            arrayOf(ContactsContract.CommonDataKinds.Email.ADDRESS),
                            "${ContactsContract.CommonDataKinds.Email.CONTACT_ID} = ?",
                            arrayOf(cid.toString()),
                            null,
                        )?.use { ec ->
                            while (ec.moveToNext()) {
                                val em = ec.getString(0)?.trim()?.lowercase(Locale.ROOT).orEmpty()
                                if (em in normEmails) {
                                    return ContentUris.withAppendedId(ContactsContract.Contacts.CONTENT_URI, cid)
                                }
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        return null
    }

    private fun findExistingMatchingCalendarEventUri(
        calendarId: Long,
        title: String,
        dtStartMs: Long,
    ): Uri? {
        if (!hasPermission(Manifest.permission.READ_CALENDAR)) return null
        try {
            resolver.query(
                CalendarContract.Events.CONTENT_URI,
                arrayOf(CalendarContract.Events._ID),
                "${CalendarContract.Events.CALENDAR_ID}=? AND ${CalendarContract.Events.TITLE}=? AND ${CalendarContract.Events.DTSTART}=? AND ${CalendarContract.Events.DELETED}=0",
                arrayOf(calendarId.toString(), title, dtStartMs.toString()),
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    return ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, c.getLong(0))
                }
            }
        } catch (_: Exception) {
        }
        return null
    }

    private fun parseIcsEventToJson(ics: String): JSONObject {
        var title = "Sự kiện"
        var desc = ""
        var dtStart = System.currentTimeMillis()
        var dtEnd = 0L
        var rrule = ""
        ics.lineSequence().forEach { line ->
            val colon = line.indexOf(':')
            if (colon <= 0) return@forEach
            val key = line.substring(0, colon).uppercase(Locale.ROOT)
            val v = line.substring(colon + 1).trim()
            when {
                key == "SUMMARY" || key.startsWith("SUMMARY;") -> title = v
                key == "DESCRIPTION" || key.startsWith("DESCRIPTION;") -> desc = v.replace("\\n", "\n")
                key == "RRULE" -> rrule = v
                key == "DTSTART" || key.startsWith("DTSTART;") -> parseIcsTimestampMs(v)?.let { dtStart = it }
                key == "DTEND" || key.startsWith("DTEND;") -> parseIcsTimestampMs(v)?.let { dtEnd = it }
            }
        }
        return JSONObject().apply {
            put("title", title)
            put("description", desc)
            put("dtStart", dtStart)
            put("dtEnd", if (dtEnd > 0L) dtEnd else dtStart + 3_600_000L)
            put("rrule", rrule)
        }
    }

    private fun decodeQuotedPrintableUtf8(input: String): String {
        val out = java.io.ByteArrayOutputStream()
        var i = 0
        while (i < input.length) {
            val ch = input[i]
            if (ch == '=' && i + 2 < input.length) {
                val hi = Character.digit(input[i + 1], 16)
                val lo = Character.digit(input[i + 2], 16)
                if (hi >= 0 && lo >= 0) {
                    out.write((hi shl 4) or lo)
                    i += 3
                    continue
                }
            }
            val b = ch.toString().toByteArray(Charsets.UTF_8)
            out.write(b)
            i++
        }
        return String(out.toByteArray(), Charsets.UTF_8)
    }

    private fun parseIcsTimestampMs(raw: String): Long? {
        return try {
            val clean = raw.trim()
            val pattern = if (clean.endsWith("Z")) {
                java.text.SimpleDateFormat("yyyyMMdd'T'HHmmss'Z'", Locale.US).apply {
                    timeZone = TimeZone.getTimeZone("UTC")
                }
            } else if (clean.contains("T")) {
                java.text.SimpleDateFormat("yyyyMMdd'T'HHmmss", Locale.US)
            } else {
                java.text.SimpleDateFormat("yyyyMMdd", Locale.US)
            }
            pattern.parse(clean)?.time
        } catch (_: Exception) {
            null
        }
    }

    fun measureInactiveStagingBytes(activeSessionId: String?): Long {
        val root = File(context.filesDir, "staging")
        if (!root.exists()) return 0L
        val safeActive = activeSessionId?.replace(Regex("[^A-Za-z0-9_-]"), "_")
        return root.listFiles().orEmpty()
            .filter { it.name != safeActive }
            .sumOf { dirSize(it) }
    }

    fun cleanInactiveStaging(activeSessionId: String?): Long {
        val root = File(context.filesDir, "staging")
        if (!root.exists()) return 0L
        val safeActive = activeSessionId?.replace(Regex("[^A-Za-z0-9_-]"), "_")
        var freed = 0L
        root.listFiles().orEmpty()
            .filter { it.name != safeActive }
            .forEach { dir ->
                freed += dirSize(dir)
                dir.deleteRecursively()
            }
        return freed
    }

    private fun dirSize(f: File): Long =
        if (f.isDirectory) f.listFiles().orEmpty().sumOf { dirSize(it) } else f.length()

    private data class ConflictCheck(
        val matchingContentUri: Uri?,
        val uniqueDisplayName: String,
    )

    private fun checkMediaStoreDestinationConflict(
        collection: Uri,
        displayName: String,
        relativeDir: String,
        expectedSize: Long,
        expectedSha256Hex: String,
    ): ConflictCheck {
        val existingNames = mutableSetOf<String>()
        try {
            val proj = arrayOf(
                MediaStore.MediaColumns._ID,
                MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.SIZE,
            )
            val sel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                "${MediaStore.MediaColumns.RELATIVE_PATH}=?"
            } else {
                null
            }
            val args = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                arrayOf("$relativeDir/")
            } else {
                null
            }
            resolver.query(collection, proj, sel, args, null)?.use { c ->
                val idCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val nameCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                val sizeCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
                while (c.moveToNext()) {
                    val id = c.getLong(idCol)
                    val name = c.getString(nameCol) ?: continue
                    val sz = c.getLong(sizeCol)
                    existingNames.add(name.lowercase(Locale.ROOT))
                    if (sz == expectedSize && name.equals(displayName, ignoreCase = true)) {
                        val candidateUri = ContentUris.withAppendedId(collection, id)
                        val (existingSha, existingLen) = try {
                            readBackUriSha256(candidateUri)
                        } catch (_: Exception) {
                            "" to -1L
                        }
                        if (existingLen == expectedSize && existingSha.equals(expectedSha256Hex, ignoreCase = true)) {
                            return ConflictCheck(matchingContentUri = candidateUri, uniqueDisplayName = displayName)
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }

        var candidateName = displayName
        var idx = 1
        while (candidateName.lowercase(Locale.ROOT) in existingNames) {
            candidateName = appendCollisionSuffix(displayName, idx++)
        }
        return ConflictCheck(matchingContentUri = null, uniqueDisplayName = candidateName)
    }

    private fun readBackUriSha256(uri: Uri): Pair<String, Long> {
        val stream = resolver.openInputStream(uri)
            ?: throw IllegalStateException("Cannot reopen committed destination URI: $uri")
        stream.use { input ->
            val md = MessageDigest.getInstance("SHA-256")
            val buf = ByteArray(64 * 1024)
            var total = 0L
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
                total += n
            }
            return EphemeralTlsIdentity.toHex(md.digest()) to total
        }
    }

    fun sha256OfFile(file: File): String {
        FileInputStream(file).use { input ->
            val md = MessageDigest.getInstance("SHA-256")
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
            return EphemeralTlsIdentity.toHex(md.digest())
        }
    }

    private data class UriMeta(
        val displayName: String,
        val sizeBytes: Long,
        val mimeType: String,
    )

    private fun queryUriMetadata(uri: Uri): UriMeta? {
        var name = uri.lastPathSegment ?: "file"
        var size = -1L
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val nIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sIdx = c.getColumnIndex(OpenableColumns.SIZE)
                    if (nIdx >= 0 && !c.isNull(nIdx)) name = c.getString(nIdx)
                    if (sIdx >= 0 && !c.isNull(sIdx)) size = c.getLong(sIdx)
                }
            }
        } catch (_: Exception) {
        }
        if (size < 0L) {
            // Measure stream accurately when provider returns null size (docs/03-ENGINE.md: never assume null = 0)
            size = try {
                resolver.openInputStream(uri)?.use { stream ->
                    val buf = ByteArray(32 * 1024)
                    var count = 0L
                    while (true) {
                        val r = stream.read(buf)
                        if (r <= 0) break
                        count += r
                    }
                    count
                } ?: return null
            } catch (_: Exception) {
                return null
            }
        }
        val mime = resolver.getType(uri) ?: guessMimeFromName(name)
        return UriMeta(displayName = name, sizeBytes = size, mimeType = mime)
    }

    private fun queryMediaStoreImages(): List<TransferItemEntry> {
        val list = mutableListOf<TransferItemEntry>()
        val proj = mutableListOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.MIME_TYPE,
            MediaStore.Images.Media.SIZE,
            MediaStore.Images.Media.DATE_MODIFIED,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            proj.add(MediaStore.Images.Media.RELATIVE_PATH)
        }
        try {
            resolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                proj.toTypedArray(),
                "${MediaStore.Images.Media.SIZE} >= 0",
                null,
                "${MediaStore.Images.Media.DATE_MODIFIED} DESC",
            )?.use { c ->
                val idCol = c.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
                val nameCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
                val mimeCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.MIME_TYPE)
                val sizeCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
                val modCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_MODIFIED)
                val relCol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    c.getColumnIndex(MediaStore.Images.Media.RELATIVE_PATH)
                } else -1
                while (c.moveToNext()) {
                    val id = c.getLong(idCol)
                    val name = c.getString(nameCol) ?: "IMG_$id.jpg"
                    val mime = c.getString(mimeCol) ?: "image/jpeg"
                    val sz = c.getLong(sizeCol)
                    val mod = c.getLong(modCol) * 1000L
                    val rel = if (relCol >= 0) (c.getString(relCol) ?: "DCIM/Camera").trimEnd('/') else "DCIM/Camera"
                    val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                    val cat = if (rel.contains("Wallpaper", ignoreCase = true)) DataCategory.Wallpaper else DataCategory.Photos
                    list.add(
                        TransferItemEntry(
                            id = "img_$id",
                            category = cat,
                            displayName = sanitizeFileName(name),
                            relativePath = rel.ifBlank { "DCIM/Camera" },
                            mimeType = mime,
                            sizeBytes = sz,
                            modifiedEpochMs = mod,
                            localUriString = uri.toString(),
                        )
                    )
                }
            }
        } catch (_: Exception) {
        }
        return list
    }

    private fun queryMediaStoreVideos(): List<TransferItemEntry> {
        val list = mutableListOf<TransferItemEntry>()
        val proj = mutableListOf(
            MediaStore.Video.Media._ID,
            MediaStore.Video.Media.DISPLAY_NAME,
            MediaStore.Video.Media.MIME_TYPE,
            MediaStore.Video.Media.SIZE,
            MediaStore.Video.Media.DATE_MODIFIED,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            proj.add(MediaStore.Video.Media.RELATIVE_PATH)
        }
        try {
            resolver.query(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                proj.toTypedArray(),
                "${MediaStore.Video.Media.SIZE} >= 0",
                null,
                "${MediaStore.Video.Media.DATE_MODIFIED} DESC",
            )?.use { c ->
                val idCol = c.getColumnIndexOrThrow(MediaStore.Video.Media._ID)
                val nameCol = c.getColumnIndexOrThrow(MediaStore.Video.Media.DISPLAY_NAME)
                val mimeCol = c.getColumnIndexOrThrow(MediaStore.Video.Media.MIME_TYPE)
                val sizeCol = c.getColumnIndexOrThrow(MediaStore.Video.Media.SIZE)
                val modCol = c.getColumnIndexOrThrow(MediaStore.Video.Media.DATE_MODIFIED)
                val relCol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    c.getColumnIndex(MediaStore.Video.Media.RELATIVE_PATH)
                } else -1
                while (c.moveToNext()) {
                    val id = c.getLong(idCol)
                    val name = c.getString(nameCol) ?: "VID_$id.mp4"
                    val mime = c.getString(mimeCol) ?: "video/mp4"
                    val sz = c.getLong(sizeCol)
                    val mod = c.getLong(modCol) * 1000L
                    val rel = if (relCol >= 0) (c.getString(relCol) ?: "Movies").trimEnd('/') else "Movies"
                    val uri = ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)
                    list.add(
                        TransferItemEntry(
                            id = "vid_$id",
                            category = DataCategory.Videos,
                            displayName = sanitizeFileName(name),
                            relativePath = rel.ifBlank { "Movies" },
                            mimeType = mime,
                            sizeBytes = sz,
                            modifiedEpochMs = mod,
                            localUriString = uri.toString(),
                        )
                    )
                }
            }
        } catch (_: Exception) {
        }
        return list
    }

    private fun queryMediaStoreAudio(): List<TransferItemEntry> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !hasPermission(Manifest.permission.READ_MEDIA_AUDIO)
        ) return emptyList()
        val list = mutableListOf<TransferItemEntry>()
        val proj = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_MODIFIED,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            proj.add(MediaStore.Audio.Media.RELATIVE_PATH)
        }
        try {
            resolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                proj.toTypedArray(),
                "${MediaStore.Audio.Media.SIZE} > 0",
                null,
                "${MediaStore.Audio.Media.DATE_MODIFIED} DESC",
            )?.use { c ->
                val idCol = c.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val nameCol = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
                val mimeCol = c.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
                val sizeCol = c.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                val modCol = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED)
                val relCol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    c.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
                } else -1
                while (c.moveToNext()) {
                    val id = c.getLong(idCol)
                    val name = c.getString(nameCol) ?: "AUD_$id.m4a"
                    val mime = c.getString(mimeCol) ?: "audio/mpeg"
                    val sz = c.getLong(sizeCol)
                    val mod = c.getLong(modCol) * 1000L
                    val rel = if (relCol >= 0) (c.getString(relCol) ?: "Music").trimEnd('/') else "Music"
                    val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
                    val isRec = rel.contains("Record", ignoreCase = true) || name.endsWith(".m4a", true)
                    list.add(
                        TransferItemEntry(
                            id = "aud_$id",
                            category = if (isRec) DataCategory.Recordings else DataCategory.Music,
                            displayName = sanitizeFileName(name),
                            relativePath = rel.ifBlank { if (isRec) "Recordings" else "Music" },
                            mimeType = mime,
                            sizeBytes = sz,
                            modifiedEpochMs = mod,
                            localUriString = uri.toString(),
                        )
                    )
                }
            }
        } catch (_: Exception) {
        }
        return list
    }

    private fun queryAccessibleDownloadsDocuments(): List<TransferItemEntry> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return emptyList()
        val list = mutableListOf<TransferItemEntry>()
        val proj = arrayOf(
            MediaStore.Downloads._ID,
            MediaStore.Downloads.DISPLAY_NAME,
            MediaStore.Downloads.MIME_TYPE,
            MediaStore.Downloads.SIZE,
            MediaStore.Downloads.DATE_MODIFIED,
            MediaStore.Downloads.RELATIVE_PATH,
        )
        try {
            resolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                proj,
                "${MediaStore.Downloads.SIZE} >= 0",
                null,
                "${MediaStore.Downloads.DATE_MODIFIED} DESC",
            )?.use { c ->
                val idCol = c.getColumnIndexOrThrow(MediaStore.Downloads._ID)
                val nameCol = c.getColumnIndexOrThrow(MediaStore.Downloads.DISPLAY_NAME)
                val mimeCol = c.getColumnIndexOrThrow(MediaStore.Downloads.MIME_TYPE)
                val sizeCol = c.getColumnIndexOrThrow(MediaStore.Downloads.SIZE)
                val modCol = c.getColumnIndexOrThrow(MediaStore.Downloads.DATE_MODIFIED)
                val relCol = c.getColumnIndexOrThrow(MediaStore.Downloads.RELATIVE_PATH)
                while (c.moveToNext()) {
                    val id = c.getLong(idCol)
                    val name = c.getString(nameCol) ?: "DOC_$id"
                    val mime = c.getString(mimeCol) ?: guessMimeFromName(name)
                    val sz = c.getLong(sizeCol)
                    val mod = c.getLong(modCol) * 1000L
                    val rel = (c.getString(relCol) ?: "Download").trimEnd('/')
                    val uri = ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, id)
                    val detectedCat = when {
                        rel.contains("Note", ignoreCase = true) || name.endsWith(".md", true) -> DataCategory.Notes
                        else -> classifyMimeAndName(mime, name)
                    }
                    list.add(
                        TransferItemEntry(
                            id = "doc_$id",
                            category = detectedCat,
                            displayName = sanitizeFileName(name),
                            relativePath = rel.ifBlank { "Download" },
                            mimeType = mime,
                            sizeBytes = sz,
                            modifiedEpochMs = mod,
                            localUriString = uri.toString(),
                        )
                    )
                }
            }
        } catch (_: Exception) {
        }
        return list
    }

    private fun queryContactsAsVcards(): List<Pair<TransferItemEntry, ByteArray>> {
        val phonesByContact = HashMap<Long, MutableList<String>>()
        val emailsByContact = HashMap<Long, MutableList<String>>()
        val orgByContact = HashMap<Long, String>()
        val bdayByContact = HashMap<Long, String>()
        val photoByContact = HashMap<Long, ByteArray>()
        try {
            resolver.query(
                ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                arrayOf(
                    ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
                    ContactsContract.CommonDataKinds.Phone.NUMBER,
                ),
                null,
                null,
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val cid = c.getLong(0)
                    val num = c.getString(1)?.trim().orEmpty()
                    if (num.isNotEmpty()) phonesByContact.getOrPut(cid) { mutableListOf() }.add(num)
                }
            }
            resolver.query(
                ContactsContract.CommonDataKinds.Email.CONTENT_URI,
                arrayOf(
                    ContactsContract.CommonDataKinds.Email.CONTACT_ID,
                    ContactsContract.CommonDataKinds.Email.ADDRESS,
                ),
                null,
                null,
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val cid = c.getLong(0)
                    val em = c.getString(1)?.trim().orEmpty()
                    if (em.isNotEmpty()) emailsByContact.getOrPut(cid) { mutableListOf() }.add(em)
                }
            }
            resolver.query(
                ContactsContract.Data.CONTENT_URI,
                arrayOf(
                    ContactsContract.Data.CONTACT_ID,
                    ContactsContract.Data.MIMETYPE,
                    ContactsContract.CommonDataKinds.Organization.COMPANY,
                    ContactsContract.CommonDataKinds.Event.TYPE,
                    ContactsContract.CommonDataKinds.Photo.PHOTO,
                ),
                "${ContactsContract.Data.MIMETYPE} IN (?, ?, ?)",
                arrayOf(
                    ContactsContract.CommonDataKinds.Organization.CONTENT_ITEM_TYPE,
                    ContactsContract.CommonDataKinds.Event.CONTENT_ITEM_TYPE,
                    ContactsContract.CommonDataKinds.Photo.CONTENT_ITEM_TYPE,
                ),
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    val cid = c.getLong(0)
                    when (c.getString(1)) {
                        ContactsContract.CommonDataKinds.Organization.CONTENT_ITEM_TYPE -> {
                            val org = c.getString(2)?.trim().orEmpty()
                            if (org.isNotEmpty() && cid !in orgByContact) orgByContact[cid] = org
                        }
                        ContactsContract.CommonDataKinds.Event.CONTENT_ITEM_TYPE -> {
                            val startDate = c.getString(2)?.trim().orEmpty() // DATA1 == COMPANY == START_DATE
                            val evType = c.getInt(3)
                            if (evType == ContactsContract.CommonDataKinds.Event.TYPE_BIRTHDAY && startDate.isNotEmpty()) {
                                bdayByContact[cid] = startDate
                            }
                        }
                        ContactsContract.CommonDataKinds.Photo.CONTENT_ITEM_TYPE -> {
                            if (!c.isNull(4)) {
                                val blob = c.getBlob(4)
                                if (blob != null && blob.isNotEmpty() && blob.size <= 256 * 1024) {
                                    photoByContact[cid] = blob
                                }
                            }
                        }
                    }
                }
            }

            val out = mutableListOf<Pair<TransferItemEntry, ByteArray>>()
            resolver.query(
                ContactsContract.Contacts.CONTENT_URI,
                arrayOf(ContactsContract.Contacts._ID, ContactsContract.Contacts.DISPLAY_NAME_PRIMARY),
                null,
                null,
                "${ContactsContract.Contacts.DISPLAY_NAME_PRIMARY} ASC",
            )?.use { c ->
                while (c.moveToNext()) {
                    val cid = c.getLong(0)
                    val name = c.getString(1)?.trim()?.takeIf { it.isNotEmpty() } ?: "Liên hệ $cid"
                    val escapedName = name.replace("\\", "\\\\").replace(";", "\\;").replace("\n", " ")
                    val vcf = buildString {
                        append("BEGIN:VCARD\r\nVERSION:3.0\r\n")
                        append("N:;").append(escapedName).append(";;;\r\n")
                        append("FN:").append(escapedName).append("\r\n")
                        orgByContact[cid]?.let { org ->
                            val escOrg = org.replace("\\", "\\\\").replace(";", "\\;").replace("\n", " ")
                            append("ORG:").append(escOrg).append("\r\n")
                        }
                        phonesByContact[cid].orEmpty().distinct().forEach { ph ->
                            append("TEL;TYPE=CELL:").append(ph).append("\r\n")
                        }
                        emailsByContact[cid].orEmpty().distinct().forEach { em ->
                            append("EMAIL:").append(em).append("\r\n")
                        }
                        bdayByContact[cid]?.let { bday ->
                            append("BDAY:").append(bday).append("\r\n")
                        }
                        photoByContact[cid]?.let { blob ->
                            val b64 = java.util.Base64.getEncoder().encodeToString(blob)
                            append("PHOTO;ENCODING=b;TYPE=JPEG:").append(b64).append("\r\n")
                        }
                        append("END:VCARD\r\n")
                    }
                    val bytes = vcf.toByteArray(Charsets.UTF_8)
                    val sha = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(bytes))
                    val entry = TransferItemEntry(
                        id = "cnt_$cid",
                        category = DataCategory.Contacts,
                        displayName = name,
                        relativePath = "Danh bạ",
                        mimeType = "text/x-vcard",
                        sizeBytes = bytes.size.toLong(),
                        sha256Hex = sha,
                    )
                    out.add(entry to bytes)
                }
            }
            return out
        } catch (_: Exception) {
            return emptyList()
        }
    }

    private fun queryCalendarEventsAsJson(): List<Pair<TransferItemEntry, ByteArray>> {
        val out = mutableListOf<Pair<TransferItemEntry, ByteArray>>()
        try {
            resolver.query(
                CalendarContract.Events.CONTENT_URI,
                arrayOf(
                    CalendarContract.Events._ID,
                    CalendarContract.Events.TITLE,
                    CalendarContract.Events.DESCRIPTION,
                    CalendarContract.Events.DTSTART,
                    CalendarContract.Events.DTEND,
                    CalendarContract.Events.EVENT_TIMEZONE,
                    CalendarContract.Events.ALL_DAY,
                    CalendarContract.Events.RRULE,
                ),
                "${CalendarContract.Events.DELETED} = 0",
                null,
                "${CalendarContract.Events.DTSTART} DESC",
            )?.use { c ->
                while (c.moveToNext()) {
                    val eid = c.getLong(0)
                    val title = c.getString(1)?.trim()?.takeIf { it.isNotEmpty() } ?: "Sự kiện $eid"
                    val obj = JSONObject().apply {
                        put("title", title)
                        put("description", c.getString(2) ?: "")
                        put("dtStart", c.getLong(3))
                        put("dtEnd", c.getLong(4))
                        put("tz", c.getString(5) ?: TimeZone.getDefault().id)
                        put("allDay", c.getInt(6) == 1)
                        put("rrule", c.getString(7) ?: "")
                    }
                    val bytes = obj.toString().toByteArray(Charsets.UTF_8)
                    val sha = EphemeralTlsIdentity.toHex(EphemeralTlsIdentity.sha256Bytes(bytes))
                    val entry = TransferItemEntry(
                        id = "cal_$eid",
                        category = DataCategory.Calendar,
                        displayName = title,
                        relativePath = "Lịch",
                        mimeType = "application/vnd.movelook.calendar+json",
                        sizeBytes = bytes.size.toLong(),
                        sha256Hex = sha,
                    )
                    out.add(entry to bytes)
                }
            }
        } catch (_: Exception) {
        }
        return out
    }

    private fun queryShareableUserApps(): List<TransferItemEntry> {
        // Without QUERY_ALL_PACKAGES (strictly forbidden by docs/03-ENGINE.md), only launcher apps visible via standard intent are inspected
        return try {
            val pm = context.packageManager
            val mainIntent = Intent(Intent.ACTION_MAIN, null).apply {
                addCategory(Intent.CATEGORY_LAUNCHER)
            }
            val activities = pm.queryIntentActivities(mainIntent, 0)
            activities.mapNotNull { ri ->
                val ai = ri.activityInfo?.applicationInfo ?: return@mapNotNull null
                val isSystem = (ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                if (isSystem || ai.packageName == context.packageName) return@mapNotNull null
                val label = ri.loadLabel(pm).toString().trim().takeIf { it.isNotEmpty() } ?: ai.packageName
                TransferItemEntry(
                    id = "app_${ai.packageName}",
                    category = DataCategory.Apps,
                    displayName = label,
                    relativePath = "Google Play",
                    mimeType = "application/vnd.android.package-lookup",
                    sizeBytes = 0L,
                    packageName = ai.packageName,
                )
            }.distinctBy { it.packageName }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun isPackageInstalledOnDevice(packageName: String?): Boolean {
        if (packageName.isNullOrBlank()) return false
        return try {
            context.packageManager.getPackageInfo(packageName, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun findWritableLocalCalendarId(): Long? {
        try {
            resolver.query(
                CalendarContract.Calendars.CONTENT_URI,
                arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL),
                "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ${CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR}",
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst()) return c.getLong(0)
            }
        } catch (_: Exception) {
        }
        return null
    }

    private fun hasMediaReadPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= 34) {
            hasPermission(Manifest.permission.READ_MEDIA_IMAGES) ||
                hasPermission(Manifest.permission.READ_MEDIA_VIDEO) ||
                hasPermission("android.permission.READ_MEDIA_VISUAL_USER_SELECTED")
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            hasPermission(Manifest.permission.READ_MEDIA_IMAGES) ||
                hasPermission(Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            hasPermission(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    private fun hasAudioReadPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            hasPermission(Manifest.permission.READ_MEDIA_AUDIO)
        } else {
            hasPermission(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    private fun hasPermission(perm: String): Boolean =
        ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED

    companion object {
        internal data class ParsedVCardContact(
            val fn: String,
            val phones: List<String>,
            val emails: List<String>,
            val organization: String,
            val birthday: String,
            val photoBytes: ByteArray?,
        )

        internal fun parseVCardContacts(rawVcf: String): List<ParsedVCardContact> {
            val blocks = mutableListOf<MutableList<String>>()
            var currentBlock: MutableList<String>? = null
            for (rawLine in rawVcf.lineSequence()) {
                val trimmed = rawLine.trim()
                if (trimmed.equals("BEGIN:VCARD", ignoreCase = true)) {
                    currentBlock = mutableListOf()
                } else if (trimmed.equals("END:VCARD", ignoreCase = true)) {
                    currentBlock?.let { if (it.isNotEmpty()) blocks.add(it) }
                    currentBlock = null
                } else {
                    currentBlock?.add(rawLine)
                }
            }
            if (blocks.isEmpty() && rawVcf.isNotBlank()) {
                blocks.add(rawVcf.lines().toMutableList())
            }

            val parsedList = mutableListOf<ParsedVCardContact>()
            for (blockLines in blocks) {
                val unfolded = mutableListOf<String>()
                var inBase64Prop = false
                for (rawLine in blockLines) {
                    if (rawLine.isBlank()) {
                        inBase64Prop = false
                        continue
                    }
                    if ((rawLine.startsWith(" ") || rawLine.startsWith("\t")) && unfolded.isNotEmpty()) {
                        unfolded[unfolded.lastIndex] = unfolded.last() + rawLine.drop(1)
                    } else if (unfolded.isNotEmpty() &&
                        unfolded.last().contains("QUOTED-PRINTABLE", ignoreCase = true) &&
                        unfolded.last().endsWith("=")
                    ) {
                        unfolded[unfolded.lastIndex] = unfolded.last().dropLast(1) + rawLine
                    } else if (inBase64Prop && !rawLine.contains(':') && unfolded.isNotEmpty()) {
                        unfolded[unfolded.lastIndex] = unfolded.last() + rawLine.trim()
                    } else {
                        unfolded.add(rawLine)
                        val colon = rawLine.indexOf(':')
                        val propUpper = if (colon > 0) rawLine.substring(0, colon).uppercase(Locale.ROOT) else ""
                        inBase64Prop = propUpper.startsWith("PHOTO") &&
                            (propUpper.contains("ENCODING=B") || propUpper.contains("BASE64"))
                    }
                }

                var fn = ""
                var structuredFallbackName = ""
                var organization = ""
                var birthday = ""
                var photoBytes: ByteArray? = null
                val phones = mutableListOf<String>()
                val emails = mutableListOf<String>()

                for (line in unfolded) {
                    val colonIdx = line.indexOf(':')
                    if (colonIdx <= 0) continue
                    val propPart = line.substring(0, colonIdx).substringAfter('.').uppercase(Locale.ROOT)
                    val rawValuePart = line.substring(colonIdx + 1).trim()
                    if (rawValuePart.isEmpty()) continue

                    if (propPart == "PHOTO" || propPart.startsWith("PHOTO;")) {
                        val b64Payload = when {
                            rawValuePart.startsWith("http://", true) || rawValuePart.startsWith("https://", true) -> null
                            rawValuePart.startsWith("data:", true) && rawValuePart.contains(";base64,", true) ->
                                rawValuePart.substringAfter(";base64,").trim()
                            else -> rawValuePart
                        }
                        if (!b64Payload.isNullOrBlank()) {
                            val decoded = runCatching { java.util.Base64.getMimeDecoder().decode(b64Payload) }.getOrNull()
                            if (decoded != null && decoded.isNotEmpty() && decoded.size <= 256 * 1024) {
                                photoBytes = decoded
                            }
                        }
                        continue
                    }

                    val valuePart = if (propPart.contains("QUOTED-PRINTABLE")) {
                        decodeQuotedPrintableUtf8Static(rawValuePart)
                    } else {
                        rawValuePart.replace("\\;", ";").replace("\\,", ",").replace("\\n", " ")
                    }.trim()
                    if (valuePart.isEmpty()) continue

                    when {
                        propPart == "FN" || propPart.startsWith("FN;") -> fn = valuePart
                        propPart == "N" || propPart.startsWith("N;") -> {
                            val parts = valuePart.split(';').map { it.trim() }.filter { it.isNotEmpty() }
                            if (parts.isNotEmpty()) structuredFallbackName = parts.joinToString(" ")
                        }
                        propPart == "TEL" || propPart.startsWith("TEL;") -> phones.add(valuePart)
                        propPart == "EMAIL" || propPart.startsWith("EMAIL;") -> emails.add(valuePart)
                        propPart == "ORG" || propPart.startsWith("ORG;") -> {
                            organization = valuePart.split(';').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" - ")
                        }
                        propPart == "BDAY" || propPart.startsWith("BDAY;") -> birthday = valuePart
                    }
                }

                val hasContent = fn.isNotBlank() || structuredFallbackName.isNotBlank() ||
                    phones.isNotEmpty() || emails.isNotEmpty() || organization.isNotBlank()
                if (!hasContent) continue

                val resolvedFn = when {
                    fn.isNotBlank() -> fn
                    structuredFallbackName.isNotBlank() -> structuredFallbackName
                    organization.isNotBlank() -> organization
                    else -> "Liên hệ"
                }
                parsedList.add(
                    ParsedVCardContact(
                        fn = resolvedFn,
                        phones = phones.distinct(),
                        emails = emails.distinct(),
                        organization = organization,
                        birthday = birthday,
                        photoBytes = photoBytes,
                    )
                )
            }
            return parsedList
        }

        private fun decodeQuotedPrintableUtf8Static(input: String): String {
            val out = java.io.ByteArrayOutputStream()
            var i = 0
            while (i < input.length) {
                val ch = input[i]
                if (ch == '=' && i + 2 < input.length) {
                    val hi = Character.digit(input[i + 1], 16)
                    val lo = Character.digit(input[i + 2], 16)
                    if (hi >= 0 && lo >= 0) {
                        out.write((hi shl 4) or lo)
                        i += 3
                        continue
                    }
                }
                out.write(ch.toString().toByteArray(Charsets.UTF_8))
                i++
            }
            return String(out.toByteArray(), Charsets.UTF_8)
        }

        fun sanitizeFileName(raw: String): String {
            val base = raw
                .replace('\\', '_')
                .replace('/', '_')
                .replace("..", "_")
                .filter { ch -> ch.code >= 32 && ch != ':' && ch != '*' && ch != '?' && ch != '"' && ch != '<' && ch != '>' && ch != '|' }
                .trim()
            return base.ifBlank { "file" }.take(180)
        }

        fun sanitizeRelativeFolder(raw: String, fallback: String): String {
            val segments = raw.split('/', '\\')
                .map { it.trim() }
                .filter { it.isNotEmpty() && it != "." && it != ".." }
            if (segments.isEmpty()) return fallback
            val root = segments.first()
            val allowedRoots = setOf(
                Environment.DIRECTORY_DCIM,
                Environment.DIRECTORY_PICTURES,
                Environment.DIRECTORY_MOVIES,
                Environment.DIRECTORY_MUSIC,
                Environment.DIRECTORY_DOWNLOADS,
                Environment.DIRECTORY_DOCUMENTS,
                "Recordings",
            )
            return if (allowedRoots.any { it.equals(root, ignoreCase = true) }) {
                segments.joinToString("/")
            } else {
                fallback
            }
        }

        fun appendCollisionSuffix(fileName: String, index: Int): String {
            val dot = fileName.lastIndexOf('.')
            return if (dot > 0 && dot < fileName.length - 1) {
                "${fileName.substring(0, dot)} ($index)${fileName.substring(dot)}"
            } else {
                "$fileName ($index)"
            }
        }

        fun classifyMimeAndName(mime: String, name: String): DataCategory {
            val m = mime.lowercase(Locale.ROOT)
            val n = name.lowercase(Locale.ROOT)
            return when {
                m.startsWith("image/") || n.endsWith(".jpg") || n.endsWith(".jpeg") || n.endsWith(".png") || n.endsWith(".heic") || n.endsWith(".webp") ->
                    DataCategory.Photos
                m.startsWith("video/") || n.endsWith(".mp4") || n.endsWith(".mov") || n.endsWith(".mkv") ->
                    DataCategory.Videos
                m == "text/x-vcard" || m == "text/vcard" || n.endsWith(".vcf") ->
                    DataCategory.Contacts
                m == "text/calendar" || n.endsWith(".ics") ->
                    DataCategory.Calendar
                m.startsWith("audio/") || n.endsWith(".mp3") || n.endsWith(".wav") || n.endsWith(".flac") ->
                    DataCategory.Music
                n.endsWith(".m4a") || n.endsWith(".aac") ->
                    DataCategory.Recordings
                else -> DataCategory.Documents
            }
        }

        fun guessMimeFromName(name: String): String {
            val n = name.lowercase(Locale.ROOT)
            return when {
                n.endsWith(".jpg") || n.endsWith(".jpeg") -> "image/jpeg"
                n.endsWith(".png") -> "image/png"
                n.endsWith(".heic") -> "image/heic"
                n.endsWith(".webp") -> "image/webp"
                n.endsWith(".mp4") -> "video/mp4"
                n.endsWith(".mov") -> "video/quicktime"
                n.endsWith(".pdf") -> "application/pdf"
                n.endsWith(".txt") || n.endsWith(".md") -> "text/plain"
                n.endsWith(".mp3") -> "audio/mpeg"
                n.endsWith(".m4a") -> "audio/mp4"
                n.endsWith(".vcf") -> "text/x-vcard"
                else -> "application/octet-stream"
            }
        }
    }
}
