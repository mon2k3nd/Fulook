package com.movelook.core.journal

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.movelook.core.model.DeviceRole
import com.movelook.core.model.HistorySummaryEntry

/**
 * Durable SQLite session journal built on top of contracts/journal.sql with migration v2.
 * Enforces foreign keys, verification proof constraints, distinct item states, and
 * privacy-preserving report history (never storing secrets, tokens, or raw personal content).
 */
class SessionJournalDb(
    context: Context,
    dbName: String = "movelook_journal.db",
) : SQLiteOpenHelper(context, dbName, null, DATABASE_VERSION) {

    private val appContext = context.applicationContext ?: context

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.setForeignKeyConstraintsEnabled(true)
        runCatching { db.enableWriteAheadLogging() }
    }

    override fun onCreate(db: SQLiteDatabase) {
        val baseSql = try {
            appContext.assets.open("journal.sql").bufferedReader(Charsets.UTF_8).use { it.readText() }
        } catch (_: Exception) {
            FALLBACK_CONTRACT_SQL
        }
        baseSql.split(";")
            .map { it.trim() }
            .filter { it.isNotEmpty() && !it.startsWith("PRAGMA", ignoreCase = true) }
            .forEach { stmt -> db.execSQL(stmt) }

        applyV2Extensions(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            applyV2Extensions(db)
        }
    }

    private fun applyV2Extensions(db: SQLiteDatabase) {
        db.execSQL("ALTER TABLE session ADD COLUMN peer_name TEXT NOT NULL DEFAULT ''")
        db.execSQL("ALTER TABLE session ADD COLUMN peer_os TEXT NOT NULL DEFAULT 'Android'")
        db.execSQL("ALTER TABLE session ADD COLUMN elapsed_sec INTEGER NOT NULL DEFAULT 0")
        db.execSQL("ALTER TABLE item ADD COLUMN group_idx INTEGER NOT NULL DEFAULT 3")
        db.execSQL("ALTER TABLE item ADD COLUMN rel_folder TEXT NOT NULL DEFAULT ''")
        db.execSQL("ALTER TABLE item ADD COLUMN actual_bytes INTEGER NOT NULL DEFAULT 0")

        // Summary-only history table (no filenames, paths, thumbnails, or secrets)
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS report_history(
                sid TEXT PRIMARY KEY NOT NULL,
                role TEXT NOT NULL CHECK(role IN ('send','receive')),
                peer_name TEXT NOT NULL,
                created_ms INTEGER NOT NULL,
                saved_bytes INTEGER NOT NULL CHECK(saved_bytes >= 0),
                saved_count INTEGER NOT NULL CHECK(saved_count >= 0),
                existing_count INTEGER NOT NULL CHECK(existing_count >= 0),
                failed_count INTEGER NOT NULL CHECK(failed_count >= 0),
                headline TEXT NOT NULL
            )
            """.trimIndent()
        )
    }

    fun upsertSession(
        sessionId: String,
        role: DeviceRole,
        peerRef: String,
        peerName: String,
        peerOs: String,
        phase: String,
        revision: Int,
        elapsedSec: Int = 0,
    ) {
        val db = writableDatabase
        val cv = ContentValues().apply {
            put("id", sessionId)
            put("role", if (role == DeviceRole.Sender) "send" else "receive")
            put("peer_ref", peerRef)
            put("peer_name", peerName)
            put("peer_os", peerOs)
            put("phase", phase)
            put("revision", revision)
            put("last_event", System.currentTimeMillis())
            put("updated_ms", System.currentTimeMillis())
            put("elapsed_sec", elapsedSec)
        }
        db.insertWithOnConflict("session", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun registerPlannedItem(
        sessionId: String,
        revision: Int,
        itemId: String,
        kind: String,
        groupIdx: Int,
        relFolder: String,
        sourceRef: String,
        expectedBytes: Long,
    ) {
        val db = writableDatabase
        val cv = ContentValues().apply {
            put("sid", sessionId)
            put("revision", revision)
            put("id", itemId)
            put("kind", kind)
            put("group_idx", groupIdx)
            put("rel_folder", relFolder)
            put("source_ref", sourceRef)
            put("expected_bytes", expectedBytes.coerceAtLeast(0L))
            put("state", "pending")
            put("retries", 0)
        }
        db.insertWithOnConflict("item", null, cv, SQLiteDatabase.CONFLICT_IGNORE)
    }

    fun recordDurableChunk(
        sessionId: String,
        revision: Int,
        itemId: String,
        chunkIdx: Int,
        offsetBytes: Long,
        lengthBytes: Int,
        digestBytes: ByteArray,
    ) {
        if (lengthBytes <= 0) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            val cv = ContentValues().apply {
                put("sid", sessionId)
                put("revision", revision)
                put("item_id", itemId)
                put("idx", chunkIdx)
                put("offset_bytes", offsetBytes)
                put("length_bytes", lengthBytes)
                put("digest", digestBytes)
                put("durable", 1)
            }
            db.insertWithOnConflict("chunk", null, cv, SQLiteDatabase.CONFLICT_REPLACE)

            val itemUpdate = ContentValues().apply {
                put("state", "staging")
            }
            db.update(
                "item",
                itemUpdate,
                "sid=? AND revision=? AND id=? AND state='pending'",
                arrayOf(sessionId, revision.toString(), itemId),
            )
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun markItemVerified(
        sessionId: String,
        revision: Int,
        itemId: String,
        targetRef: String,
        verifiedProofRef: String,
        actualBytes: Long,
        isExistingDuplicate: Boolean = false,
    ) {
        require(targetRef.isNotBlank() && verifiedProofRef.isNotBlank()) {
            "Verified/existing state strictly requires non-blank target_ref and verified_ref"
        }
        val db = writableDatabase
        val cv = ContentValues().apply {
            put("state", if (isExistingDuplicate) "existing" else "verified")
            put("target_ref", targetRef)
            put("verified_ref", verifiedProofRef)
            put("actual_bytes", if (isExistingDuplicate) 0L else actualBytes.coerceAtLeast(0L))
        }
        db.update(
            "item",
            cv,
            "sid=? AND revision=? AND id=?",
            arrayOf(sessionId, revision.toString(), itemId),
        )
    }

    fun markItemFailed(
        sessionId: String,
        revision: Int,
        itemId: String,
        reasonCode: String,
        incrementRetry: Boolean = false,
    ) {
        require(reasonCode.isNotBlank()) { "Failed state strictly requires a reason" }
        val db = writableDatabase
        if (incrementRetry) {
            db.execSQL(
                "UPDATE item SET state='failed', reason=?, retries=retries+1 WHERE sid=? AND revision=? AND id=?",
                arrayOf<Any>(reasonCode, sessionId, revision, itemId),
            )
        } else {
            val cv = ContentValues().apply {
                put("state", "failed")
                put("reason", reasonCode)
            }
            db.update(
                "item",
                cv,
                "sid=? AND revision=? AND id=?",
                arrayOf(sessionId, revision.toString(), itemId),
            )
        }
    }

    data class JournalTotals(
        val sessionId: String,
        val listed: Int,
        val saved: Int,
        val existingCount: Int,
        val failed: Int,
        val excluded: Int,
        val pending: Int,
        val newSavedBytes: Long,
    )

    fun readTotals(sessionId: String): JournalTotals? {
        val db = readableDatabase
        var base: JournalTotals? = null
        db.rawQuery("SELECT * FROM totals WHERE id=?", arrayOf(sessionId)).use { c ->
            if (c.moveToFirst()) {
                base = JournalTotals(
                    sessionId = c.getString(0),
                    listed = c.getInt(1),
                    saved = c.getInt(2),
                    existingCount = c.getInt(3),
                    failed = c.getInt(4),
                    excluded = c.getInt(5),
                    pending = c.getInt(6),
                    newSavedBytes = 0L,
                )
            }
        }
        val b = base ?: return null
        var bytes = 0L
        db.rawQuery(
            """
            SELECT COALESCE(SUM(i.actual_bytes), 0)
            FROM session s JOIN item i ON s.id = i.sid AND s.revision = i.revision
            WHERE s.id = ? AND i.state = 'verified'
            """.trimIndent(),
            arrayOf(sessionId),
        ).use { c ->
            if (c.moveToFirst()) bytes = c.getLong(0)
        }
        return b.copy(newSavedBytes = bytes)
    }

    fun saveHistorySummary(
        sessionId: String,
        role: DeviceRole,
        peerName: String,
        savedBytes: Long,
        savedCount: Int,
        existingCount: Int,
        failedCount: Int,
        headline: String,
    ) {
        val db = writableDatabase
        val cv = ContentValues().apply {
            put("sid", sessionId)
            put("role", if (role == DeviceRole.Sender) "send" else "receive")
            put("peer_name", peerName)
            put("created_ms", System.currentTimeMillis())
            put("saved_bytes", savedBytes.coerceAtLeast(0L))
            put("saved_count", savedCount.coerceAtLeast(0))
            put("existing_count", existingCount.coerceAtLeast(0))
            put("failed_count", failedCount.coerceAtLeast(0))
            put("headline", headline)
        }
        db.insertWithOnConflict("report_history", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun loadHistorySummaries(formatSize: (Long) -> String): List<HistorySummaryEntry> {
        val db = readableDatabase
        val list = mutableListOf<HistorySummaryEntry>()
        val fmt = java.text.SimpleDateFormat("HH:mm · dd/MM", java.util.Locale.getDefault())
        db.rawQuery(
            "SELECT sid, role, peer_name, created_ms, saved_bytes, saved_count, existing_count, failed_count, headline FROM report_history ORDER BY created_ms DESC LIMIT 20",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                val sid = c.getString(0)
                val role = if (c.getString(1) == "send") DeviceRole.Sender else DeviceRole.Receiver
                val peer = c.getString(2)
                val ts = c.getLong(3)
                val bytes = c.getLong(4)
                val savedCnt = c.getInt(5)
                val existingCnt = c.getInt(6)
                val failedCnt = c.getInt(7)
                val head = c.getString(8)
                val dateStr = if (ts > 0L) fmt.format(java.util.Date(ts)) else "Gần đây"
                list.add(
                    HistorySummaryEntry(
                        sessionId = sid,
                        timestampEpochMs = ts,
                        dateLabel = dateStr,
                        peerName = peer,
                        role = role,
                        sizeText = formatSize(bytes),
                        headline = head,
                        report = null,
                        savedBytes = bytes,
                        savedCount = savedCnt,
                        existingCount = existingCnt,
                        failedCount = failedCnt,
                    )
                )
            }
        }
        return list
    }

    fun clearHistorySummaries() {
        writableDatabase.delete("report_history", null, null)
    }

    fun deleteSession(sessionId: String) {
        writableDatabase.delete("session", "id=?", arrayOf(sessionId))
    }

    companion object {
        private const val DATABASE_VERSION = 2

        private val FALLBACK_CONTRACT_SQL = """
            CREATE TABLE session(
             id TEXT PRIMARY KEY NOT NULL, role TEXT NOT NULL CHECK(role IN ('send','receive')),
             peer_ref TEXT NOT NULL, phase TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>=0),
             last_event INTEGER NOT NULL DEFAULT 0, updated_ms INTEGER NOT NULL
            );
            CREATE TABLE item(
             sid TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE, revision INTEGER NOT NULL, id TEXT NOT NULL,
             kind TEXT NOT NULL, source_ref TEXT NOT NULL, target_ref TEXT, expected_bytes INTEGER CHECK(expected_bytes>=0),
             state TEXT NOT NULL CHECK(state IN ('pending','staging','staged','writing','checking','verified','existing','failed','excluded')),
             verified_ref TEXT, reason TEXT, retries INTEGER NOT NULL DEFAULT 0 CHECK(retries>=0),
             PRIMARY KEY(sid,revision,id),
             CHECK(state NOT IN ('verified','existing') OR (verified_ref IS NOT NULL AND target_ref IS NOT NULL)),
             CHECK(state NOT IN ('failed','excluded') OR reason IS NOT NULL)
            );
            CREATE TABLE chunk(
             sid TEXT NOT NULL, revision INTEGER NOT NULL, item_id TEXT NOT NULL, idx INTEGER NOT NULL CHECK(idx>=0),
             offset_bytes INTEGER NOT NULL CHECK(offset_bytes>=0), length_bytes INTEGER NOT NULL CHECK(length_bytes>0),
             digest BLOB NOT NULL, durable INTEGER NOT NULL CHECK(durable IN(0,1)),
             PRIMARY KEY(sid,revision,item_id,idx),
             FOREIGN KEY(sid,revision,item_id) REFERENCES item(sid,revision,id) ON DELETE CASCADE
            );
            CREATE TABLE followup(
             sid TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE, revision INTEGER NOT NULL,
             id TEXT NOT NULL, reason TEXT NOT NULL, guide_key TEXT NOT NULL,
             origin TEXT NOT NULL CHECK(origin IN ('system','user','provider')),
             user_marked_ms INTEGER, evidence_ref TEXT, PRIMARY KEY(sid,revision,id)
            );
            CREATE VIEW totals AS SELECT s.id,COUNT(i.id) AS listed,
             COUNT(CASE WHEN i.state='verified' THEN 1 END) AS saved,
             COUNT(CASE WHEN i.state='existing' THEN 1 END) AS existing_count,
             COUNT(CASE WHEN i.state='failed' THEN 1 END) AS failed,
             COUNT(CASE WHEN i.state='excluded' THEN 1 END) AS excluded,
             COUNT(CASE WHEN i.state IN ('pending','staging','staged','writing','checking') THEN 1 END) AS pending
             FROM session s LEFT JOIN item i ON s.id=i.sid AND i.revision=s.revision GROUP BY s.id;
        """.trimIndent()
    }
}
