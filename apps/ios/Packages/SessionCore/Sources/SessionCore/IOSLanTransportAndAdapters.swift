import Foundation
import Darwin
import CommonCrypto
import CryptoKit
import Network
import Security
import SQLite3

// MARK: - Durable SQLite Journal (contracts/journal.sql)

public final class IOSSessionJournal: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()

    public init(databasePath: String) throws {
        if sqlite3_open(databasePath, &db) != SQLITE_OK {
            throw NSError(domain: "MoveLookJournal", code: 1)
        }
        try exec("""
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA foreign_keys = ON;
        CREATE TABLE IF NOT EXISTS session(
         id TEXT PRIMARY KEY NOT NULL, role TEXT NOT NULL CHECK(role IN ('send','receive')),
         peer_ref TEXT NOT NULL, phase TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>=0),
         last_event INTEGER NOT NULL DEFAULT 0, updated_ms INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS item(
         sid TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE, revision INTEGER NOT NULL, id TEXT NOT NULL,
         kind TEXT NOT NULL, source_ref TEXT NOT NULL, target_ref TEXT, expected_bytes INTEGER CHECK(expected_bytes>=0),
         state TEXT NOT NULL CHECK(state IN ('pending','staging','staged','writing','checking','verified','existing','failed','excluded')),
         verified_ref TEXT, reason TEXT, retries INTEGER NOT NULL DEFAULT 0 CHECK(retries>=0),
         PRIMARY KEY(sid,revision,id),
         CHECK(state NOT IN ('verified','existing') OR (verified_ref IS NOT NULL AND target_ref IS NOT NULL)),
         CHECK(state NOT IN ('failed','excluded') OR reason IS NOT NULL)
        );
        CREATE TABLE IF NOT EXISTS chunk(
         sid TEXT NOT NULL, revision INTEGER NOT NULL, item_id TEXT NOT NULL, idx INTEGER NOT NULL CHECK(idx>=0),
         offset_bytes INTEGER NOT NULL CHECK(offset_bytes>=0), length_bytes INTEGER NOT NULL CHECK(length_bytes>0),
         digest BLOB NOT NULL, durable INTEGER NOT NULL CHECK(durable IN(0,1)),
         PRIMARY KEY(sid,revision,item_id,idx),
         FOREIGN KEY(sid,revision,item_id) REFERENCES item(sid,revision,id) ON DELETE CASCADE
        );
        CREATE TABLE IF NOT EXISTS followup(
         sid TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE, revision INTEGER NOT NULL,
         id TEXT NOT NULL, reason TEXT NOT NULL, guide_key TEXT NOT NULL,
         origin TEXT NOT NULL CHECK(origin IN ('system','user','provider')),
         user_marked_ms INTEGER, evidence_ref TEXT, PRIMARY KEY(sid,revision,id)
        );
        CREATE VIEW IF NOT EXISTS totals AS SELECT s.id,COUNT(i.id) AS listed,
         COUNT(CASE WHEN i.state='verified' THEN 1 END) AS saved,
         COUNT(CASE WHEN i.state='existing' THEN 1 END) AS existing_count,
         COUNT(CASE WHEN i.state='failed' THEN 1 END) AS failed,
         COUNT(CASE WHEN i.state='excluded' THEN 1 END) AS excluded,
         COUNT(CASE WHEN i.state IN ('pending','staging','staged','writing','checking') THEN 1 END) AS pending
         FROM session s LEFT JOIN item i ON s.id=i.sid AND i.revision=s.revision GROUP BY s.id;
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
        );
        """)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func exec(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error"
            sqlite3_free(errMsg)
            throw NSError(domain: "MoveLookJournal", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    public func upsertSession(
        id: String,
        role: String,
        peerRef: String,
        phase: String,
        revision: Int
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        let normalizedRole = (role == "send" || role == "sender") ? "send" : "receive"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let sql = """
        INSERT INTO session(id, role, peer_ref, phase, revision, last_event, updated_ms)
        VALUES (?, ?, ?, ?, ?, 0, ?)
        ON CONFLICT(id) DO UPDATE SET
         peer_ref=excluded.peer_ref,
         phase=excluded.phase,
         revision=excluded.revision,
         updated_ms=excluded.updated_ms;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "MoveLookJournal", code: 3)
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, id, -1, transient)
        sqlite3_bind_text(stmt, 2, normalizedRole, -1, transient)
        sqlite3_bind_text(stmt, 3, peerRef, -1, transient)
        sqlite3_bind_text(stmt, 4, phase, -1, transient)
        sqlite3_bind_int(stmt, 5, Int32(revision))
        sqlite3_bind_int64(stmt, 6, nowMs)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw NSError(domain: "MoveLookJournal", code: 4)
        }
    }

    public func registerPlannedItem(
        sessionId: String,
        revision: Int,
        itemId: String,
        kind: String,
        sourceRef: String,
        expectedBytes: Int64
    ) {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT OR REPLACE INTO item(sid, revision, id, kind, source_ref, expected_bytes, state, retries)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', 0);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, sessionId, -1, transient)
        sqlite3_bind_int(stmt, 2, Int32(revision))
        sqlite3_bind_text(stmt, 3, itemId, -1, transient)
        sqlite3_bind_text(stmt, 4, kind, -1, transient)
        sqlite3_bind_text(stmt, 5, sourceRef, -1, transient)
        sqlite3_bind_int64(stmt, 6, max(0, expectedBytes))
        _ = sqlite3_step(stmt)
    }

    public func recordDurableChunk(
        sessionId: String,
        revision: Int,
        itemId: String,
        chunkIdx: Int,
        offsetBytes: Int64,
        lengthBytes: Int,
        digest: Data
    ) {
        guard lengthBytes > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT OR REPLACE INTO chunk(sid, revision, item_id, idx, offset_bytes, length_bytes, digest, durable)
        VALUES (?, ?, ?, ?, ?, ?, ?, 1);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, sessionId, -1, transient)
        sqlite3_bind_int(stmt, 2, Int32(revision))
        sqlite3_bind_text(stmt, 3, itemId, -1, transient)
        sqlite3_bind_int(stmt, 4, Int32(chunkIdx))
        sqlite3_bind_int64(stmt, 5, max(0, offsetBytes))
        sqlite3_bind_int(stmt, 6, Int32(lengthBytes))
        _ = digest.withUnsafeBytes { ptr in
            sqlite3_bind_blob(stmt, 7, ptr.baseAddress, Int32(digest.count), transient)
        }
        _ = sqlite3_step(stmt)
    }

    public func markItemVerified(
        sessionId: String,
        revision: Int,
        itemId: String,
        targetRef: String,
        verifiedProofRef: String,
        actualBytes: Int64,
        isExistingDuplicate: Bool
    ) {
        lock.lock()
        defer { lock.unlock() }
        let state = isExistingDuplicate ? "existing" : "verified"
        let sql = """
        UPDATE item SET state=?, target_ref=?, verified_ref=?, expected_bytes=?, reason=NULL
        WHERE sid=? AND revision=? AND id=?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, state, -1, transient)
        sqlite3_bind_text(stmt, 2, targetRef.isEmpty ? "local://verified" : targetRef, -1, transient)
        sqlite3_bind_text(stmt, 3, verifiedProofRef.isEmpty ? "verified" : verifiedProofRef, -1, transient)
        sqlite3_bind_int64(stmt, 4, max(0, actualBytes))
        sqlite3_bind_text(stmt, 5, sessionId, -1, transient)
        sqlite3_bind_int(stmt, 6, Int32(revision))
        sqlite3_bind_text(stmt, 7, itemId, -1, transient)
        _ = sqlite3_step(stmt)
    }

    public func markItemFailed(
        sessionId: String,
        revision: Int,
        itemId: String,
        reasonCode: String,
        incrementRetry: Bool = false
    ) {
        lock.lock()
        defer { lock.unlock() }
        let sql = incrementRetry
            ? "UPDATE item SET state='failed', reason=?, retries=retries+1 WHERE sid=? AND revision=? AND id=?;"
            : "UPDATE item SET state='failed', reason=? WHERE sid=? AND revision=? AND id=?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, reasonCode.isEmpty ? "WRITE_DENIED" : reasonCode, -1, transient)
        sqlite3_bind_text(stmt, 2, sessionId, -1, transient)
        sqlite3_bind_int(stmt, 3, Int32(revision))
        sqlite3_bind_text(stmt, 4, itemId, -1, transient)
        _ = sqlite3_step(stmt)
    }

    public func readTotals(sessionId: String) -> (listed: Int, saved: Int, existingCount: Int, failed: Int)? {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT listed, saved, existing_count, failed FROM totals WHERE id=?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, sessionId, -1, transient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return (
            Int(sqlite3_column_int(stmt, 0)),
            Int(sqlite3_column_int(stmt, 1)),
            Int(sqlite3_column_int(stmt, 2)),
            Int(sqlite3_column_int(stmt, 3))
        )
    }

    public struct HistoryRow: Identifiable, Sendable {
        public var id: String { sessionId }
        public let sessionId: String
        public let role: DeviceRole
        public let peerName: String
        public let createdMs: Int64
        public let dateLabel: String
        public let savedBytes: Int64
        public let savedCount: Int
        public let existingCount: Int
        public let failedCount: Int
        public let headline: String
    }

    public func saveHistorySummary(
        sessionId: String,
        role: DeviceRole,
        peerName: String,
        savedBytes: Int64,
        savedCount: Int,
        existingCount: Int,
        failedCount: Int,
        headline: String
    ) {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        INSERT OR REPLACE INTO report_history(sid, role, peer_name, created_ms, saved_bytes, saved_count, existing_count, failed_count, headline)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let roleStr = role == .sender ? "send" : "receive"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        sqlite3_bind_text(stmt, 1, sessionId, -1, transient)
        sqlite3_bind_text(stmt, 2, roleStr, -1, transient)
        sqlite3_bind_text(stmt, 3, peerName, -1, transient)
        sqlite3_bind_int64(stmt, 4, nowMs)
        sqlite3_bind_int64(stmt, 5, max(0, savedBytes))
        sqlite3_bind_int(stmt, 6, Int32(max(0, savedCount)))
        sqlite3_bind_int(stmt, 7, Int32(max(0, existingCount)))
        sqlite3_bind_int(stmt, 8, Int32(max(0, failedCount)))
        sqlite3_bind_text(stmt, 9, headline, -1, transient)
        _ = sqlite3_step(stmt)
    }

    public func loadHistorySummaries() -> [HistoryRow] {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT sid, role, peer_name, created_ms, saved_bytes, saved_count, existing_count, failed_count, headline FROM report_history ORDER BY created_ms DESC LIMIT 20;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm · dd/MM"
        var out = [HistoryRow]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let sid = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let roleStr = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "receive"
            let peer = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let ts = sqlite3_column_int64(stmt, 3)
            let bytes = sqlite3_column_int64(stmt, 4)
            let savedCnt = Int(sqlite3_column_int(stmt, 5))
            let existCnt = Int(sqlite3_column_int(stmt, 6))
            let failCnt = Int(sqlite3_column_int(stmt, 7))
            let head = sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? ""
            let dateStr = ts > 0 ? fmt.string(from: Date(timeIntervalSince1970: Double(ts) / 1000.0)) : "Gần đây"
            out.append(HistoryRow(
                sessionId: sid,
                role: roleStr == "send" ? .sender : .receiver,
                peerName: peer,
                createdMs: ts,
                dateLabel: dateStr,
                savedBytes: bytes,
                savedCount: savedCnt,
                existingCount: existCnt,
                failedCount: failCnt,
                headline: head
            ))
        }
        return out
    }

    public func clearHistorySummaries() {
        try? exec("DELETE FROM report_history;")
    }
}

// MARK: - Ephemeral In-Memory EC P-256 X.509v3 Certificate & SecIdentity Generator

public struct IOSEphemeralTlsIdentity: @unchecked Sendable {
    public let secIdentity: SecIdentity
    public let certificateDer: Data
    public let certificateSha256Hex: String
    fileprivate let keychainTag: String?
    fileprivate let tempKeychainURL: URL?
    fileprivate let tempKeychainRef: AnyObject?

    public static func generate() throws -> IOSEphemeralTlsIdentity {
        let privateKey = P256.Signing.PrivateKey()
        let pubKeySha1 = Data(Insecure.SHA1.hash(data: privateKey.publicKey.x963Representation))
        let certDer = try buildSelfSignedEcP256CertDer(privateKey: privateKey, pubKeySha1: pubKeySha1)
        let pkcs8Der = buildPkcs8EcP256PrivateKeyDer(privateKey: privateKey)
        let certShaHex = SHA256.hash(data: certDer).map { String(format: "%02x", $0) }.joined()

        // Strategy 1: Standard RFC 7292 PKCS#12 import via public SecPKCS12Import with pkcs8ShroudedKeyBag
        let passphrase = UUID().uuidString
        let p12Data = try buildPkcs12Der(
            pkcs8PrivateKeyDer: pkcs8Der,
            certDer: certDer,
            localKeyId: pubKeySha1,
            passphrase: passphrase
        )
        let importOpts: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        var importedItems: CFArray?
        let status = SecPKCS12Import(p12Data as CFData, importOpts as CFDictionary, &importedItems)
        if status == errSecSuccess,
           let arr = importedItems as? [[String: Any]],
           let first = arr.first,
           let identObj = first[kSecImportItemIdentity as String] {
            let cfRef = identObj as CFTypeRef
            if CFGetTypeID(cfRef) == SecIdentityGetTypeID() {
                let ident = unsafeBitCast(cfRef, to: SecIdentity.self)
                return IOSEphemeralTlsIdentity(
                    secIdentity: ident,
                    certificateDer: certDer,
                    certificateSha256Hex: certShaHex,
                    keychainTag: nil,
                    tempKeychainURL: nil,
                    tempKeychainRef: nil
                )
            }
        }

        #if os(macOS)
        // Headless macOS CI runner fallback: import PKCS#12 into an isolated temporary keychain in NSTemporaryDirectory()
        let kcURL = FileManager.default.temporaryDirectory.appendingPathComponent("movelook_ephem_\(UUID().uuidString).keychain-db")
        var tempKc: SecKeychain?
        let kcPass = UUID().uuidString
        if SecKeychainCreate(kcURL.path, UInt32(kcPass.utf8.count), kcPass, false, nil, &tempKc) == errSecSuccess,
           let kc = tempKc {
            let macOpts: [String: Any] = [
                kSecImportExportPassphrase as String: passphrase,
                kSecImportExportKeychain as String: kc
            ]
            var macItems: CFArray?
            if SecPKCS12Import(p12Data as CFData, macOpts as CFDictionary, &macItems) == errSecSuccess,
               let arr = macItems as? [[String: Any]],
               let first = arr.first,
               let identObj = first[kSecImportItemIdentity as String] {
                let cfRef = identObj as CFTypeRef
                if CFGetTypeID(cfRef) == SecIdentityGetTypeID() {
                    return IOSEphemeralTlsIdentity(
                        secIdentity: unsafeBitCast(cfRef, to: SecIdentity.self),
                        certificateDer: certDer,
                        certificateSha256Hex: certShaHex,
                        keychainTag: nil,
                        tempKeychainURL: kcURL,
                        tempKeychainRef: kc as AnyObject
                    )
                }
            }
            SecKeychainDelete(kc)
            try? FileManager.default.removeItem(at: kcURL)
        }
        #endif

        // Strategy 2: Ephemeral tagged Keychain pairing fallback with explicit public-key SHA-1 kSecAttrApplicationLabel
        guard let secCert = SecCertificateCreateWithData(nil, certDer as CFData) else {
            throw NSError(domain: "MoveLookTLS", code: 10, userInfo: [NSLocalizedDescriptionKey: "Invalid X.509 DER"])
        }
        let keyAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits as String: 256
        ]
        var err: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(privateKey.x963Representation as CFData, keyAttrs as CFDictionary, &err) else {
            throw NSError(domain: "MoveLookTLS", code: 11, userInfo: [NSLocalizedDescriptionKey: "SecKeyCreateWithData failed: \(status)"])
        }
        let tag = "com.movelook.ephemeral.\(UUID().uuidString)"
        let tagData = Data(tag.utf8)

        _ = SecItemAdd([
            kSecAttrApplicationTag as String: tagData,
            kSecAttrApplicationLabel as String: pubKeySha1,
            kSecAttrLabel as String: tag,
            kSecValueRef as String: secKey
        ] as CFDictionary, nil)

        _ = SecItemAdd([
            kSecAttrLabel as String: tag,
            kSecValueRef as String: secCert
        ] as CFDictionary, nil)

        var matchedIdentity: CFTypeRef?
        let copyStatus = SecItemCopyMatching([
            kSecClass as String: kSecClassIdentity,
            kSecAttrLabel as String: tag,
            kSecReturnRef as String: true
        ] as CFDictionary, &matchedIdentity)

        guard copyStatus == errSecSuccess,
              let identObj = matchedIdentity,
              CFGetTypeID(identObj) == SecIdentityGetTypeID() else {
            cleanupKeychain(tag: tag)
            throw NSError(
                domain: "MoveLookTLS",
                code: Int(status != errSecSuccess ? status : copyStatus),
                userInfo: [NSLocalizedDescriptionKey: "Unable to create SecIdentity (p12=\(status), kc=\(copyStatus))"]
            )
        }
        return IOSEphemeralTlsIdentity(
            secIdentity: unsafeBitCast(identObj, to: SecIdentity.self),
            certificateDer: certDer,
            certificateSha256Hex: certShaHex,
            keychainTag: tag,
            tempKeychainURL: nil,
            tempKeychainRef: nil
        )
    }

    public func cleanup() {
        if let tag = keychainTag {
            Self.cleanupKeychain(tag: tag)
        }
        #if os(macOS)
        if let kcObj = tempKeychainRef {
            let kc = unsafeBitCast(kcObj, to: SecKeychain.self)
            SecKeychainDelete(kc)
        }
        #endif
        if let kcURL = tempKeychainURL {
            try? FileManager.default.removeItem(at: kcURL)
        }
    }

    private static func buildPkcs8EcP256PrivateKeyDer(privateKey: P256.Signing.PrivateKey) -> Data {
        // Canonical 138-byte RFC 5958 PKCS#8 PrivateKeyInfo (no duplicate namedCurve inside inner ECPrivateKey)
        let sec1 = derSequence([
            derInteger(Data([0x01])),
            derOctetString(privateKey.rawRepresentation),
            derExplicit(1, derBitString(privateKey.publicKey.x963Representation))
        ])
        return derSequence([
            derInteger(Data([0x00])),
            derSequence([
                derOid([1, 2, 840, 10045, 2, 1]),
                derOid([1, 2, 840, 10045, 3, 1, 7])
            ]),
            derOctetString(sec1)
        ])
    }

    private static func cleanupKeychain(tag: String) {
        let tagData = Data(tag.utf8)
        SecItemDelete([
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tagData
        ] as CFDictionary)
        SecItemDelete([
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: tag
        ] as CFDictionary)
    }

    // MARK: - ASN.1 DER X.509v3 Self-Signed ECDSA-SHA256 Certificate Builder

    private static func buildSelfSignedEcP256CertDer(
        privateKey: P256.Signing.PrivateKey,
        pubKeySha1: Data
    ) throws -> Data {
        let now = Date()
        let notBefore = now.addingTimeInterval(-300)
        let notAfter = now.addingTimeInterval(86_400)

        var serial = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, serial.count, &serial)
        serial[0] = max(1, serial[0] & 0x7F)

        // ecdsa-with-SHA256 (1.2.840.10045.4.3.2)
        let sigAlgId = derSequence([derOid([1, 2, 840, 10045, 4, 3, 2])])

        // CN=MoveLookSession (2.5.4.3)
        let dn = derSequence([
            derSet([
                derSequence([
                    derOid([2, 5, 4, 3]),
                    derUtf8String("MoveLookSession")
                ])
            ])
        ])

        let validity = derSequence([
            derUtcTime(notBefore),
            derUtcTime(notAfter)
        ])

        // SubjectPublicKeyInfo for P-256 (ecPublicKey 1.2.840.10045.2.1 + prime256v1 1.2.840.10045.3.1.7)
        let spki = derSequence([
            derSequence([
                derOid([1, 2, 840, 10045, 2, 1]),
                derOid([1, 2, 840, 10045, 3, 1, 7])
            ]),
            derBitString(privateKey.publicKey.x963Representation)
        ])

        // Extensions: SubjectKeyIdentifier (2.5.29.14), BasicConstraints (CA=FALSE), KeyUsage (digitalSignature)
        let skiExt = derSequence([
            derOid([2, 5, 29, 14]),
            derOctetString(derOctetString(pubKeySha1))
        ])
        let basicConstraintsExt = derSequence([
            derOid([2, 5, 29, 19]),
            derOctetString(derSequence([]))
        ])
        let keyUsageBits = Data([0x07, 0x80]) // 7 unused bits, bit 0 (digitalSignature) = 1
        let keyUsageExt = derSequence([
            derOid([2, 5, 29, 15]),
            derTag(0x01, Data([0xFF])),
            derOctetString(derTag(0x03, keyUsageBits))
        ])
        let extensions = derExplicit(3, derSequence([skiExt, basicConstraintsExt, keyUsageExt]))

        let tbsCert = derSequence([
            derExplicit(0, derInteger(Data([0x02]))), // v3
            derInteger(Data(serial)),
            sigAlgId,
            dn,
            validity,
            dn,
            spki,
            extensions
        ])

        let signatureDer = try privateKey.signature(for: tbsCert).derRepresentation
        return derSequence([
            tbsCert,
            sigAlgId,
            derBitString(signatureDer)
        ])
    }

    // MARK: - RFC 7292 PKCS#12 PFX Container Builder (pkcs8ShroudedKeyBag + certBag + HMAC-SHA1 MacData)

    private static func buildPkcs12Der(
        pkcs8PrivateKeyDer: Data,
        certDer: Data,
        localKeyId: Data,
        passphrase: String
    ) throws -> Data {
        let iterations = 2048
        let iterDer = derPositiveInt(iterations)

        let localKeyIdAttr = derSequence([
            derOid([1, 2, 840, 113549, 1, 9, 21]),
            derSet([derOctetString(localKeyId)])
        ])
        let friendlyNameAttr = derSequence([
            derOid([1, 2, 840, 113549, 1, 9, 20]),
            derSet([derBmpString("movelook")])
        ])
        let bagAttrs = derSet([localKeyIdAttr, friendlyNameAttr])

        // Encrypt PKCS#8 private key with pbeWithSHAAnd3-KeyTripleDES-CBC (1.2.840.113549.1.12.1.3)
        // required by Apple SecPKCS12Import across iOS 16+ and macOS 13+ (unencrypted keyBag is skipped by libsecurity_pkcs12).
        var keySalt = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, keySalt.count, &keySalt)
        let keySaltData = Data(keySalt)
        let des3Key = derivePkcs12Sha1Bytes(passphrase: passphrase, salt: keySaltData, iterations: iterations, idByte: 1, outputLength: 24)
        let des3Iv = derivePkcs12Sha1Bytes(passphrase: passphrase, salt: keySaltData, iterations: iterations, idByte: 2, outputLength: 8)
        let encryptedPkcs8 = try tripleDesCbcEncrypt(plaintext: pkcs8PrivateKeyDer, key24: des3Key, iv8: des3Iv)

        let encryptedPrivateKeyInfo = derSequence([
            derSequence([
                derOid([1, 2, 840, 113549, 1, 12, 1, 3]),
                derSequence([
                    derOctetString(keySaltData),
                    iterDer
                ])
            ]),
            derOctetString(encryptedPkcs8)
        ])

        // pkcs8ShroudedKeyBag (1.2.840.113549.1.12.10.1.2)
        let shroudedKeyBag = derSequence([
            derOid([1, 2, 840, 113549, 1, 12, 10, 1, 2]),
            derExplicit(0, encryptedPrivateKeyInfo),
            bagAttrs
        ])

        // certBag (1.2.840.113549.1.12.10.1.3) -> x509Certificate (1.2.840.113549.1.9.22.1)
        let x509CertBagVal = derSequence([
            derOid([1, 2, 840, 113549, 1, 9, 22, 1]),
            derExplicit(0, derOctetString(certDer))
        ])
        let certBag = derSequence([
            derOid([1, 2, 840, 113549, 1, 12, 10, 1, 3]),
            derExplicit(0, x509CertBagVal),
            bagAttrs
        ])

        let safeContents = derSequence([shroudedKeyBag, certBag])
        let dataContentInfo = derSequence([
            derOid([1, 2, 840, 113549, 1, 7, 1]),
            derExplicit(0, derOctetString(safeContents))
        ])
        let authSafeBytes = derSequence([dataContentInfo])

        var macSalt = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, macSalt.count, &macSalt)
        let macSaltData = Data(macSalt)
        let macKey = derivePkcs12Sha1Bytes(passphrase: passphrase, salt: macSaltData, iterations: iterations, idByte: 3, outputLength: 20)
        let macTag = Data(HMAC<Insecure.SHA1>.authenticationCode(for: authSafeBytes, using: SymmetricKey(data: macKey)))

        // DigestInfo { AlgorithmIdentifier { id-sha1 (1.3.14.3.2.26), NULL }, OCTET STRING macTag }
        let digestInfo = derSequence([
            derSequence([
                derOid([1, 3, 14, 3, 2, 26]),
                derTag(0x05, Data())
            ]),
            derOctetString(macTag)
        ])
        let macData = derSequence([
            digestInfo,
            derOctetString(macSaltData),
            iterDer
        ])

        let outerAuthSafe = derSequence([
            derOid([1, 2, 840, 113549, 1, 7, 1]),
            derExplicit(0, derOctetString(authSafeBytes))
        ])

        return derSequence([
            derInteger(Data([0x03])),
            outerAuthSafe,
            macData
        ])
    }

    private static func tripleDesCbcEncrypt(plaintext: Data, key24: Data, iv8: Data) throws -> Data {
        let outCap = plaintext.count + kCCBlockSize3DES
        var outBuf = [UInt8](repeating: 0, count: outCap)
        var outMoved: Int = 0
        let cryptStatus = plaintext.withUnsafeBytes { ptPtr in
            key24.withUnsafeBytes { keyPtr in
                iv8.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithm3DES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        kCCKeySize3DES,
                        ivPtr.baseAddress,
                        ptPtr.baseAddress,
                        plaintext.count,
                        &outBuf,
                        outCap,
                        &outMoved
                    )
                }
            }
        }
        guard cryptStatus == kCCSuccess else {
            throw NSError(domain: "MoveLookTLS", code: Int(cryptStatus), userInfo: [NSLocalizedDescriptionKey: "PKCS#12 3DES wrap failed"])
        }
        return Data(bytes: outBuf, count: outMoved)
    }

    private static func derPositiveInt(_ value: Int) -> Data {
        var v = value
        var arr = [UInt8]()
        if v == 0 {
            arr.append(0)
        } else {
            while v > 0 {
                arr.insert(UInt8(v & 0xFF), at: 0)
                v >>= 8
            }
        }
        return derInteger(Data(arr))
    }

    /// RFC 7292 Appendix B.2 General Multi-Block PKCS#12 KDF for SHA-1 (v=64, u=20; ID=1 key, ID=2 IV, ID=3 MAC).
    private static func derivePkcs12Sha1Bytes(
        passphrase: String,
        salt: Data,
        iterations: Int,
        idByte: UInt8,
        outputLength: Int
    ) -> Data {
        let v = 64
        let u = 20
        let d = [UInt8](repeating: idByte, count: v)
        var passBytes = [UInt8]()
        for cu in passphrase.utf16 {
            passBytes.append(UInt8((cu >> 8) & 0xFF))
            passBytes.append(UInt8(cu & 0xFF))
        }
        passBytes.append(0)
        passBytes.append(0)

        let saltArr = Array(salt)
        let sLen = v * ((saltArr.count + v - 1) / v)
        var s = [UInt8](repeating: 0, count: sLen)
        for idx in 0..<sLen { s[idx] = saltArr[idx % saltArr.count] }

        let pLen = v * ((passBytes.count + v - 1) / v)
        var p = [UInt8](repeating: 0, count: pLen)
        for idx in 0..<pLen { p[idx] = passBytes[idx % passBytes.count] }

        var iBuf = s + p
        let c = (outputLength + u - 1) / u
        var derived = Data(capacity: outputLength)

        for blk in 1...c {
            var ai = Array(Insecure.SHA1.hash(data: Data(d + iBuf)))
            if iterations > 1 {
                for _ in 1..<iterations {
                    ai = Array(Insecure.SHA1.hash(data: Data(ai)))
                }
            }
            let take = min(u, outputLength - derived.count)
            derived.append(contentsOf: ai.prefix(take))

            if blk < c {
                var b = [UInt8](repeating: 0, count: v)
                for idx in 0..<v { b[idx] = ai[idx % u] }
                var j = 0
                while j < iBuf.count {
                    var carry: Int = 1
                    for k in stride(from: v - 1, through: 0, by: -1) {
                        let sum = Int(iBuf[j + k]) + Int(b[k]) + carry
                        iBuf[j + k] = UInt8(sum & 0xFF)
                        carry = sum >> 8
                    }
                    j += v
                }
            }
        }
        return derived
    }

    // MARK: - ASN.1 DER Helpers

    private static func derTag(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        let len = content.count
        if len < 128 {
            out.append(UInt8(len))
        } else {
            var tmp = len
            var lenBytes = [UInt8]()
            while tmp > 0 {
                lenBytes.insert(UInt8(tmp & 0xFF), at: 0)
                tmp >>= 8
            }
            out.append(0x80 | UInt8(lenBytes.count))
            out.append(contentsOf: lenBytes)
        }
        out.append(content)
        return out
    }

    private static func derSequence(_ parts: [Data]) -> Data {
        var body = Data()
        for p in parts { body.append(p) }
        return derTag(0x30, body)
    }

    private static func derSet(_ parts: [Data]) -> Data {
        var body = Data()
        for p in parts { body.append(p) }
        return derTag(0x31, body)
    }

    private static func derExplicit(_ tagNo: UInt8, _ inner: Data) -> Data {
        derTag(0xA0 | tagNo, inner)
    }

    private static func derInteger(_ rawPositiveBytes: Data) -> Data {
        var bytes = Array(rawPositiveBytes)
        while bytes.count > 1 && bytes[0] == 0 && (bytes[1] & 0x80) == 0 {
            bytes.removeFirst()
        }
        if let first = bytes.first, (first & 0x80) != 0 {
            bytes.insert(0x00, at: 0)
        }
        return derTag(0x02, Data(bytes))
    }

    private static func derBitString(_ bytes: Data) -> Data {
        var body = Data([0x00])
        body.append(bytes)
        return derTag(0x03, body)
    }

    private static func derOctetString(_ bytes: Data) -> Data {
        derTag(0x04, bytes)
    }

    private static func derUtf8String(_ s: String) -> Data {
        derTag(0x0C, Data(s.utf8))
    }

    private static func derBmpString(_ s: String) -> Data {
        var body = Data()
        for cu in s.utf16 {
            body.append(UInt8((cu >> 8) & 0xFF))
            body.append(UInt8(cu & 0xFF))
        }
        return derTag(0x1E, body)
    }

    private static func derUtcTime(_ date: Date) -> Data {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyMMddHHmmss'Z'"
        return derTag(0x17, Data(fmt.string(from: date).utf8))
    }

    private static func derOid(_ nodes: [Int]) -> Data {
        var body = Data([UInt8(nodes[0] * 40 + nodes[1])])
        for idx in 2..<nodes.count {
            var v = nodes[idx]
            var stack = [UInt8(v & 0x7F)]
            v >>= 7
            while v > 0 {
                stack.append(0x80 | UInt8(v & 0x7F))
                v >>= 7
            }
            body.append(contentsOf: stack.reversed())
        }
        return derTag(0x06, body)
    }
}

// MARK: - Network Interface Discovery (USB Cable First -> Wi-Fi -> LAN)

public enum IOSNetworkDiscovery {
    public struct LocalInterfaceAddress: Sendable {
        public let interfaceName: String
        public let ipv4: String
        public let broadcastIpv4: String?
        public let priorityRank: Int // 0 = USB cable, 1 = Wi-Fi, 2 = LAN, 3 = USB link-local
    }

    public static func discoverInterfaces() -> [LocalInterfaceAddress] {
        var list = [LocalInterfaceAddress]()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let sa = ifa.ifa_addr else { continue }
            let flags = Int32(ifa.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard sa.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: ifa.ifa_name)
            if name.hasPrefix("pdp_ip") ||
                name.hasPrefix("utun") ||
                name.hasPrefix("ipsec") ||
                name.hasPrefix("llw") ||
                name.hasPrefix("awdl") ||
                name.hasPrefix("lo") {
                continue
            }

            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 else {
                continue
            }
            let ip = String(cString: hostBuf)
            guard !ip.isEmpty, ip != "127.0.0.1" else { continue }

            var bcastStr: String? = nil
            if (flags & IFF_BROADCAST) != 0, let dst = ifa.ifa_dstaddr, dst.pointee.sa_family == UInt8(AF_INET) {
                var bBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(dst, socklen_t(dst.pointee.sa_len), &bBuf, socklen_t(bBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    bcastStr = String(cString: bBuf)
                }
            }

            let isUsbSubnet = ip.hasPrefix("172.20.10.") || ip.hasPrefix("192.168.42.") || ip.hasPrefix("192.168.45.")
            let isUsbIface = name.hasPrefix("bridge") || (name.hasPrefix("en") && name != "en0")
            let isLinkLocal = ip.hasPrefix("169.254.")

            if isLinkLocal {
                if isUsbIface {
                    list.append(LocalInterfaceAddress(interfaceName: name, ipv4: ip, broadcastIpv4: bcastStr, priorityRank: 3))
                }
            } else {
                let rank: Int
                if isUsbSubnet || isUsbIface {
                    rank = 0
                } else if name == "en0" {
                    rank = 1
                } else {
                    rank = 2
                }
                list.append(LocalInterfaceAddress(interfaceName: name, ipv4: ip, broadcastIpv4: bcastStr, priorityRank: rank))
            }
        }
        return list.sorted { $0.priorityRank < $1.priorityRank }
    }

    public static func discoverPrioritizedIPv4s() -> [String] {
        var seen = Set<String>()
        var out = [String]()
        for item in discoverInterfaces() {
            if seen.insert(item.ipv4).inserted {
                out.append(item.ipv4)
            }
        }
        return out
    }
}

// MARK: - Wire Protocol Frame Envelopes & Buffered NWConnection Streamer

public struct IOSControlEnvelope: Sendable {
    public let version: Int
    public let sessionId: String
    public let seq: Int
    public let ack: Int
    public let revision: Int
    public let type: String
    public let payloadLength: Int
    public let payloadData: Data

    public func payloadDict() -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any]) ?? [:]
    }

    public static func serialize(
        sessionId: String,
        seq: Int,
        ack: Int,
        revision: Int,
        type: String,
        payload: [String: Any]
    ) throws -> Data {
        let payloadBytes = try JSONSerialization.data(withJSONObject: payload)
        let payloadObj = try JSONSerialization.jsonObject(with: payloadBytes)
        let root: [String: Any] = [
            "version": 1,
            "sessionId": sessionId,
            "seq": seq,
            "ack": ack,
            "revision": revision,
            "type": type,
            "payloadLength": payloadBytes.count,
            "payload": payloadObj
        ]
        return try JSONSerialization.data(withJSONObject: root)
    }

    public static func parse(_ data: Data) throws -> IOSControlEnvelope {
        guard data.count <= 1_052_672,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = (obj["version"] as? NSNumber)?.intValue, v == 1,
              let sid = obj["sessionId"] as? String, sid.count >= 16,
              let seq = (obj["seq"] as? NSNumber)?.intValue, seq >= 1,
              let ack = (obj["ack"] as? NSNumber)?.intValue, ack >= 0,
              let rev = (obj["revision"] as? NSNumber)?.intValue, rev >= 0,
              let type = obj["type"] as? String,
              let plen = (obj["payloadLength"] as? NSNumber)?.intValue,
              let payloadObj = obj["payload"] as? [String: Any] else {
            throw NSError(domain: "MoveLookWire", code: 100, userInfo: [NSLocalizedDescriptionKey: "Invalid control envelope"])
        }
        let pData = try JSONSerialization.data(withJSONObject: payloadObj)
        return IOSControlEnvelope(
            version: v,
            sessionId: sid,
            seq: seq,
            ack: ack,
            revision: rev,
            type: type,
            payloadLength: plen,
            payloadData: pData
        )
    }
}

public struct IOSChunkHeader: Sendable {
    public let sessionId: String
    public let revision: Int
    public let itemId: String
    public let chunkIndex: Int
    public let offsetBytes: Int64
    public let lengthBytes: Int
    public let chunkSha256Hex: String
    public let itemTotalBytes: Int64
    public let itemSha256Hex: String?
    public let prefixSha256Hex: String?

    public init(
        sessionId: String,
        revision: Int,
        itemId: String,
        chunkIndex: Int,
        offsetBytes: Int64,
        lengthBytes: Int,
        chunkSha256Hex: String,
        itemTotalBytes: Int64,
        itemSha256Hex: String?,
        prefixSha256Hex: String? = nil
    ) {
        self.sessionId = sessionId
        self.revision = revision
        self.itemId = itemId
        self.chunkIndex = chunkIndex
        self.offsetBytes = offsetBytes
        self.lengthBytes = lengthBytes
        self.chunkSha256Hex = chunkSha256Hex
        self.itemTotalBytes = itemTotalBytes
        self.itemSha256Hex = itemSha256Hex
        self.prefixSha256Hex = prefixSha256Hex
    }

    public func serialize() throws -> Data {
        var dict: [String: Any] = [
            "sid": sessionId,
            "rev": revision,
            "itemId": itemId,
            "idx": chunkIndex,
            "off": offsetBytes,
            "len": lengthBytes,
            "sha": chunkSha256Hex,
            "total": itemTotalBytes
        ]
        if let itemSha256Hex {
            dict["itemSha"] = itemSha256Hex
        }
        if let prefixSha256Hex {
            dict["pfxSha"] = prefixSha256Hex
        }
        return try JSONSerialization.data(withJSONObject: dict)
    }

    public static let maxChunkBytes: Int = 4 * 1024 * 1024
    public static let maxInFlightChunks: Int = 16
    public static let fsyncEveryChunks: Int = 16

    public static func parse(_ data: Data) throws -> IOSChunkHeader {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sid = o["sid"] as? String,
              let rev = (o["rev"] as? NSNumber)?.intValue,
              let itemId = o["itemId"] as? String,
              let idx = (o["idx"] as? NSNumber)?.intValue, idx >= 0,
              let off = (o["off"] as? NSNumber)?.int64Value, off >= 0,
              let len = (o["len"] as? NSNumber)?.intValue, len >= 0 && len <= maxChunkBytes,
              let sha = o["sha"] as? String,
              let total = (o["total"] as? NSNumber)?.int64Value, total >= 0,
              (total == 0 ? (off == 0 && len == 0) : (off + Int64(len) <= total)) else {
            throw NSError(domain: "MoveLookWire", code: 101, userInfo: [NSLocalizedDescriptionKey: "Invalid chunk header bounds"])
        }
        let itemSha = (o["itemSha"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let pfxSha = (o["pfxSha"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return IOSChunkHeader(
            sessionId: sid,
            revision: rev,
            itemId: itemId,
            chunkIndex: idx,
            offsetBytes: off,
            lengthBytes: len,
            chunkSha256Hex: sha,
            itemTotalBytes: total,
            itemSha256Hex: itemSha,
            prefixSha256Hex: pfxSha
        )
    }
}

public enum IOSIncomingFrame: Sendable {
    case control(IOSControlEnvelope)
    case chunk(IOSChunkHeader)
}

private actor AsyncFrameWriter {
    let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
    }

    func writeFrame(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume(returning: ())
                }
            })
        }
    }
}

/// Thread-safe framed reader/writer over NWConnection matching Android MoveLookProtocol framing byte-for-byte.
final class IOSFramedTlsConnection: @unchecked Sendable {
    let connection: NWConnection
    private let writer: AsyncFrameWriter
    private var readBuffer = Data()
    private let seqLock = NSLock()
    private var seqCounter: Int = 0
    private var lastAckSeq: Int = 0

    init(connection: NWConnection) {
        self.connection = connection
        self.writer = AsyncFrameWriter(connection: connection)
    }

    func updateAck(_ peerSeq: Int) {
        seqLock.lock()
        lastAckSeq = peerSeq
        seqLock.unlock()
    }

    private func nextSeqAndAck() -> (seq: Int, ack: Int) {
        seqLock.lock()
        defer { seqLock.unlock() }
        seqCounter += 1
        return (seqCounter, lastAckSeq)
    }

    func readExact(_ count: Int) async throws -> Data {
        if count == 0 { return Data() }
        while readBuffer.count < count {
            let needed = count - readBuffer.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                connection.receive(minimumIncompleteLength: 1, maximumLength: max(65_536, min(needed, 262_144))) { data, _, isComplete, error in
                    if let error {
                        cont.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else if isComplete {
                        cont.resume(throwing: NSError(domain: "MoveLookWire", code: 102, userInfo: [NSLocalizedDescriptionKey: "EOF"]))
                    } else {
                        cont.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty {
                throw NSError(domain: "MoveLookWire", code: 103, userInfo: [NSLocalizedDescriptionKey: "Empty read"])
            }
            readBuffer.append(chunk)
        }
        let slice = Data(readBuffer.prefix(count))
        readBuffer.removeFirst(count)
        return slice
    }

    func readFrameHeader() async throws -> IOSIncomingFrame {
        let prefix = try await readExact(5)
        let bytes = Array(prefix)
        let frameKind = bytes[0]
        let headerLen = (Int(bytes[1]) << 24) | (Int(bytes[2]) << 16) | (Int(bytes[3]) << 8) | Int(bytes[4])
        guard headerLen > 0 && headerLen <= 1_052_672 else {
            throw NSError(domain: "MoveLookWire", code: 104, userInfo: [NSLocalizedDescriptionKey: "Invalid headerLen \(headerLen)"])
        }
        let headerData = try await readExact(headerLen)
        switch frameKind {
        case 0x01:
            let env = try IOSControlEnvelope.parse(headerData)
            updateAck(env.seq)
            return .control(env)
        case 0x02:
            return .chunk(try IOSChunkHeader.parse(headerData))
        default:
            throw NSError(domain: "MoveLookWire", code: 105, userInfo: [NSLocalizedDescriptionKey: "Unknown frame kind \(frameKind)"])
        }
    }

    func drainBytes(_ count: Int) async throws {
        var remaining = count
        while remaining > 0 {
            let take = min(remaining, 65_536)
            _ = try await readExact(take)
            remaining -= take
        }
    }

    func streamChunkToDescriptor(
        fd: Int32,
        length: Int,
        expectedOffset: Int64,
        prefixSha256Hex: String?,
        flushToDisk: Bool
    ) async throws -> (sha256Hex: String, digestData: Data) {
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            try await drainBytes(length)
            throw NSError(domain: "MoveLookWire", code: 107, userInfo: [NSLocalizedDescriptionKey: "fstat failed"])
        }
        let currentSize = Int64(st.st_size)
        if expectedOffset > currentSize {
            try await drainBytes(length)
            throw NSError(domain: "MoveLookWire", code: 107, userInfo: [NSLocalizedDescriptionKey: "Non-contiguous chunk offset"])
        }
        if let prefixSha256Hex, expectedOffset > 0 {
            guard lseek(fd, 0, SEEK_SET) == 0 else {
                try await drainBytes(length)
                throw NSError(domain: "MoveLookWire", code: 109, userInfo: [NSLocalizedDescriptionKey: "lseek failed"])
            }
            var pfxHasher = SHA256()
            var vBuf = [UInt8](repeating: 0, count: 64 * 1024)
            var rem = expectedOffset
            while rem > 0 {
                let want = Int(min(Int64(vBuf.count), rem))
                let r = vBuf.withUnsafeMutableBytes { rawPtr -> Int in
                    guard let base = rawPtr.baseAddress else { return -1 }
                    return Darwin.read(fd, base, want)
                }
                if r < 0 && errno == EINTR { continue }
                if r <= 0 { break }
                vBuf.withUnsafeBytes { rawPtr in
                    pfxHasher.update(bufferPointer: UnsafeRawBufferPointer(start: rawPtr.baseAddress, count: r))
                }
                rem -= Int64(r)
            }
            let localPfxHex = pfxHasher.finalize().map { String(format: "%02x", $0) }.joined()
            if rem != 0 || localPfxHex.lowercased() != prefixSha256Hex.lowercased() {
                _ = ftruncate(fd, 0)
                try await drainBytes(length)
                throw NSError(domain: "MoveLookWire", code: 110, userInfo: [NSLocalizedDescriptionKey: "Resume prefix HASH_MISMATCH"])
            }
        }
        if expectedOffset < currentSize {
            _ = ftruncate(fd, off_t(expectedOffset))
        }
        guard lseek(fd, off_t(expectedOffset), SEEK_SET) == off_t(expectedOffset) else {
            try await drainBytes(length)
            throw NSError(domain: "MoveLookWire", code: 109, userInfo: [NSLocalizedDescriptionKey: "lseek offset failed"])
        }

        var hasher = SHA256()
        var remaining = length
        while remaining > 0 {
            let step = min(remaining, 65_536)
            let data = try await readExact(step)
            hasher.update(data: data)
            try data.withUnsafeBytes { rawPtr in
                guard let base = rawPtr.baseAddress else { return }
                var written = 0
                while written < data.count {
                    let w = Darwin.write(fd, base.advanced(by: written), data.count - written)
                    if w < 0 && errno == EINTR { continue }
                    if w <= 0 {
                        throw NSError(domain: "MoveLookWire", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "STORAGE_LOW"])
                    }
                    written += w
                }
            }
            remaining -= data.count
        }
        if flushToDisk {
            _ = fsync(fd)
        }
        let digest = Data(hasher.finalize())
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return (hex, digest)
    }

    func sendControl(
        sessionId: String,
        revision: Int,
        type: String,
        payload: [String: Any]
    ) async throws {
        let (seq, ack) = nextSeqAndAck()
        let body = try IOSControlEnvelope.serialize(
            sessionId: sessionId,
            seq: seq,
            ack: ack,
            revision: revision,
            type: type,
            payload: payload
        )
        var frame = Data(capacity: 5 + body.count)
        frame.append(0x01)
        let len = UInt32(body.count).bigEndian
        withUnsafeBytes(of: len) { frame.append(contentsOf: $0) }
        frame.append(body)
        try await writer.writeFrame(frame)
    }

    func sendBinaryChunk(header: IOSChunkHeader, chunkBytes: Data) async throws {
        let hdrBytes = try header.serialize()
        var frame = Data(capacity: 5 + hdrBytes.count + chunkBytes.count)
        frame.append(0x02)
        let len = UInt32(hdrBytes.count).bigEndian
        withUnsafeBytes(of: len) { frame.append(contentsOf: $0) }
        frame.append(hdrBytes)
        if !chunkBytes.isEmpty {
            frame.append(chunkBytes)
        }
        try await writer.writeFrame(frame)
    }

    func cancel() {
        connection.cancel()
    }
}

// MARK: - Full Bidirectional Authenticated TLS 1.3 LAN & USB Transport Engine

public protocol IOSLanTransportListener: AnyObject, Sendable {
    func onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind)
    func onCableSasConfirmationNeededOnSender(peerName: String, sasCode: String)
    func onPairingRejected(errorCode: String)
    func onManifestPageReceived(page: Int, items: [TransferItemModel])
    func onManifestCompleted(totalItems: Int)
    func onPlanReceivedOnSender(selectedIds: [String], revision: Int)
    func onTransferProgress(
        activeCategory: DataCategory,
        categoryDoneItems: Int,
        categoryTotalItems: Int,
        ackedBytes: Int64,
        totalBytes: Int64,
        durableItemsCount: Int,
        goodputBytesPerSec: Double
    )
    func onItemStagedOnReceiver(
        item: TransferItemModel,
        stagedFileURL: URL,
        expectedSha256Hex: String,
        revision: Int
    )
    func onItemSourceFailedOnReceiver(itemId: String, reasonCode: String, revision: Int)
    func onAllChunksStagedOnReceiver(revision: Int)
    func onSourceReleasedOnSender(sentBytes: Int64)
    func onRemotePaused(_ paused: Bool)
    func onRemoteCancelled()
    func onTransportDisconnected(errorCode: String)
}

public extension IOSLanTransportListener {
    func onCableSasConfirmationNeededOnSender(peerName: String, sasCode: String) {}
    func onItemSourceFailedOnReceiver(itemId: String, reasonCode: String, revision: Int) {}
}

public final class IOSLanTlsTransportEngine: @unchecked Sendable {
    public static let udpCablePort: UInt16 = 45130
    public static let cableProbePrefix = "MOVELOOK_CABLE_PROBE_V31"
    public static let cableOfferPrefix = "MOVELOOK_CABLE_OFFER_V31"

    private actor ChunkCreditGate {
        private var available: Int = IOSChunkHeader.maxInFlightChunks
        private var closed: Bool = false
        private var waiters: [CheckedContinuation<Bool, Never>] = []

        func reset() {
            available = IOSChunkHeader.maxInFlightChunks
            closed = false
            let pending = waiters
            waiters.removeAll()
            for w in pending { w.resume(returning: true) }
        }

        func acquire() async -> Bool {
            if closed { return false }
            if available > 0 {
                available -= 1
                return true
            }
            return await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }

        func releaseOne() {
            if !waiters.isEmpty {
                let next = waiters.removeFirst()
                next.resume(returning: !closed)
            } else if available < IOSChunkHeader.maxInFlightChunks {
                available += 1
            }
        }

        func closeAll() {
            closed = true
            let pending = waiters
            waiters.removeAll()
            for w in pending { w.resume(returning: false) }
        }
    }

    private final class RunToken: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false
        private var _paused = false
        private var _cableApproved = false
        let cableSem = DispatchSemaphore(value: 0)
        private var _cableSignaled = false
        let credits = ChunkCreditGate()

        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return _cancelled
        }
        func setCancelled(_ v: Bool) {
            lock.lock()
            _cancelled = v
            let shouldSignal = !_cableSignaled
            if shouldSignal { _cableSignaled = true }
            lock.unlock()
            if shouldSignal { cableSem.signal() }
            if v {
                Task { await credits.closeAll() }
            }
        }
        var isPaused: Bool {
            lock.lock(); defer { lock.unlock() }
            return _paused
        }
        func setPaused(_ v: Bool) {
            lock.lock(); _paused = v; lock.unlock()
        }
        var isCableApproved: Bool {
            lock.lock(); defer { lock.unlock() }
            return _cableApproved
        }
        func resolveCableApproval(_ approved: Bool) {
            lock.lock()
            _cableApproved = approved
            let shouldSignal = !_cableSignaled
            if shouldSignal { _cableSignaled = true }
            lock.unlock()
            if shouldSignal { cableSem.signal() }
        }
    }

    private let stateLock = NSLock()
    private let listenerQueue = DispatchQueue(label: "com.movelook.ios.tls.listener", qos: .userInitiated)
    private let connectionQueue = DispatchQueue(label: "com.movelook.ios.tls.conn", qos: .userInitiated)
    private var currentToken = RunToken()
    private var cableDiscoveryAllowed: Bool = false
    private var serverListener: NWListener?
    private var activeFramed: IOSFramedTlsConnection?
    private var activeIdentity: IOSEphemeralTlsIdentity?
    private var cableUdpFd: Int32 = -1
    private var ticketConsumed: Bool = false
    private var approvedPlanIdsOnReceiver: [String] = []
    private var approvedPlanSetOnReceiver: Set<String> = []
    private var priorCommittedBytesOnReceiver: Int64 = 0
    private var priorCommittedCountOnReceiver: Int = 0
    private var priorCategoryDoneOnReceiver: [DataCategory: Int] = [:]

    public init() {}

    @inline(__always)
    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    public func setCableDiscoveryEnabled(_ enabled: Bool) {
        stateLock.lock()
        cableDiscoveryAllowed = enabled
        stateLock.unlock()
    }

    private func isCableDiscoveryAllowed() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cableDiscoveryAllowed
    }

    public func resolveSenderCableSasApproval(_ approved: Bool) {
        stateLock.lock()
        let tok = currentToken
        stateLock.unlock()
        tok.resolveCableApproval(approved)
    }

    /// Starts authenticated TLS 1.3 server on iOS Sender and returns a 120s one-time PairingTicket.
    public func startSenderServer(
        sessionId: String,
        senderName: String,
        senderPlatform: PlatformKind = .ios,
        bindLoopbackOnlyForTest: Bool = false,
        onboardHttpPort: UInt16 = 0,
        manifestProvider: @escaping @Sendable () async -> [TransferItemModel],
        sourceFileProvider: @escaping @Sendable (TransferItemModel) async throws -> (fileURL: URL, cleanupAfterSend: Bool),
        listener: IOSLanTransportListener
    ) throws -> PairingTicket {
        closeQuietly()
        let ips = bindLoopbackOnlyForTest ? ["127.0.0.1"] : IOSNetworkDiscovery.discoverPrioritizedIPv4s()
        if ips.isEmpty {
            throw NSError(domain: "MoveLookTLS", code: 21, userInfo: ["code": "NO_NETWORK", NSLocalizedDescriptionKey: "NO_NETWORK"])
        }
        let token = RunToken()
        stateLock.lock()
        currentToken = token
        ticketConsumed = false
        stateLock.unlock()

        let identity = try IOSEphemeralTlsIdentity.generate()
        stateLock.lock()
        activeIdentity = identity
        stateLock.unlock()

        let tlsOpts = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tlsOpts.securityProtocolOptions, .TLSv12)
        if let secIdent = sec_identity_create(identity.secIdentity) {
            sec_protocol_options_set_local_identity(tlsOpts.securityProtocolOptions, secIdent)
        }
        let tcpOpts = NWProtocolTCP.Options()
        tcpOpts.noDelay = true
        tcpOpts.enableKeepalive = true
        tcpOpts.keepaliveIdle = 20
        tcpOpts.keepaliveInterval = 10
        tcpOpts.keepaliveCount = 4
        let params = NWParameters(tls: tlsOpts, tcp: tcpOpts)
        let nwListener = try NWListener(using: params, on: .any)
        stateLock.lock()
        serverListener = nwListener
        stateLock.unlock()

        let readySem = DispatchSemaphore(value: 0)
        final class PortBox: @unchecked Sendable {
            var port: UInt16 = 0
            var failedError: Error?
            var signaled = false
        }
        let portBox = PortBox()

        nwListener.stateUpdateHandler = { [weak nwListener] st in
            switch st {
            case .ready:
                if !portBox.signaled {
                    portBox.port = nwListener?.port?.rawValue ?? 0
                    portBox.signaled = true
                    readySem.signal()
                }
            case .failed(let err):
                if !portBox.signaled {
                    portBox.failedError = err
                    portBox.signaled = true
                    readySem.signal()
                }
            case .cancelled:
                if !portBox.signaled {
                    portBox.signaled = true
                    readySem.signal()
                }
            default:
                break
            }
        }

        let nonceHex = PairingTicket.generateRandomHex(byteCount: 16)
        let expMs = Int64(Date().timeIntervalSince1970 * 1000.0) + PairingTicket.qrTtlMs

        // Set newConnectionHandler ONCE before nwListener.start(queue:) (Network.framework requirement)
        let baseTicket = PairingTicket(
            sessionId: sessionId,
            addresses: ips,
            port: 0,
            certSha256Hex: identity.certificateSha256Hex,
            nonceHex: nonceHex,
            expiresAtEpochMs: expMs,
            senderName: senderName,
            senderOs: senderPlatform.rawValue,
            onboardHttpPort: onboardHttpPort
        )

        nwListener.newConnectionHandler = { [weak self] incomingConn in
            guard let self else {
                incomingConn.cancel()
                return
            }
            self.handleIncomingSenderConnection(
                token: token,
                conn: incomingConn,
                ticket: baseTicket,
                senderName: senderName,
                senderPlatform: senderPlatform,
                manifestProvider: manifestProvider,
                sourceFileProvider: sourceFileProvider,
                listener: listener
            )
        }

        nwListener.start(queue: listenerQueue)
        _ = readySem.wait(timeout: .now() + 5.0)
        if let err = portBox.failedError {
            throw err
        }
        guard portBox.port > 0 else {
            throw NSError(domain: "MoveLookTLS", code: 20, userInfo: [NSLocalizedDescriptionKey: "TLS listener failed to bind port"])
        }

        let ticketSnapshot = PairingTicket(
            sessionId: sessionId,
            addresses: ips,
            port: portBox.port,
            certSha256Hex: identity.certificateSha256Hex,
            nonceHex: nonceHex,
            expiresAtEpochMs: expMs,
            senderName: senderName,
            senderOs: senderPlatform.rawValue,
            onboardHttpPort: onboardHttpPort
        )

        if !bindLoopbackOnlyForTest {
            startSenderCableUdpResponder(token: token, ticket: ticketSnapshot)
        }

        return ticketSnapshot
    }

    private func handleIncomingSenderConnection(
        token: RunToken,
        conn: NWConnection,
        ticket: PairingTicket,
        senderName: String,
        senderPlatform: PlatformKind,
        manifestProvider: @escaping @Sendable () async -> [TransferItemModel],
        sourceFileProvider: @escaping @Sendable (TransferItemModel) async throws -> (fileURL: URL, cleanupAfterSend: Bool),
        listener: IOSLanTransportListener
    ) {
        if ticket.isExpired() {
            conn.cancel()
            listener.onPairingRejected(errorCode: "PAIR_EXPIRED")
            return
        }

        var firstClaim = false
        stateLock.lock()
        if !ticketConsumed {
            ticketConsumed = true
            firstClaim = true
        }
        stateLock.unlock()

        let framed = IOSFramedTlsConnection(connection: conn)
        let queue = connectionQueue

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let isReady = await Self.waitConnectionReady(conn: conn, queue: queue, timeoutSec: 10.0)
            guard isReady else {
                conn.cancel()
                return
            }

            if !firstClaim {
                try? await framed.sendControl(
                    sessionId: ticket.sessionId,
                    revision: 0,
                    type: "ERROR",
                    payload: ["code": "PEER_MISMATCH"]
                )
                conn.cancel()
                return
            }

            // Close listener & UDP cable responder now that the single peer is accepted
            self.withStateLock {
                self.serverListener?.cancel()
                self.serverListener = nil
                self.activeFramed = framed
                self.closeCableUdpLocked()
            }

            await self.runAuthenticatedSenderLoop(
                token: token,
                framed: framed,
                ticket: ticket,
                senderName: senderName,
                senderPlatform: senderPlatform,
                manifestProvider: manifestProvider,
                sourceFileProvider: sourceFileProvider,
                listener: listener
            )
        }
    }

    private func runAuthenticatedSenderLoop(
        token: RunToken,
        framed: IOSFramedTlsConnection,
        ticket: PairingTicket,
        senderName: String,
        senderPlatform: PlatformKind,
        manifestProvider: @escaping @Sendable () async -> [TransferItemModel],
        sourceFileProvider: @escaping @Sendable (TransferItemModel) async throws -> (fileURL: URL, cleanupAfterSend: Bool),
        listener: IOSLanTransportListener
    ) async {
        do {
            // 1. Verify Receiver HELLO proof
            let first = try await framed.readFrameHeader()
            guard case .control(let helloEnv) = first,
                  helloEnv.type == "HELLO",
                  helloEnv.sessionId == ticket.sessionId else {
                try? await framed.sendControl(sessionId: ticket.sessionId, revision: 0, type: "ERROR", payload: ["code": "PEER_MISMATCH"])
                framed.cancel()
                listener.onPairingRejected(errorCode: "PEER_MISMATCH")
                return
            }
            let helloDict = helloEnv.payloadDict()
            let providedProof = (helloDict["proof"] as? String) ?? ""
            let expectedProof = PairingTicket.computeHandshakeProofHex(
                nonceHex: ticket.nonceHex,
                sessionId: ticket.sessionId,
                role: "receive"
            )
            guard constantTimeEquals(providedProof.lowercased(), expectedProof.lowercased()) else {
                try? await framed.sendControl(sessionId: ticket.sessionId, revision: 0, type: "ERROR", payload: ["code": "PEER_MISMATCH"])
                framed.cancel()
                listener.onPairingRejected(errorCode: "PEER_MISMATCH")
                return
            }

            let receiverName = String(((helloDict["deviceName"] as? String) ?? "Thiết bị nhận").prefix(64))
            let receiverOsStr = (helloDict["os"] as? String) ?? "Android"
            let receiverPlatform: PlatformKind = receiverOsStr.caseInsensitiveCompare("iOS") == .orderedSame ? .ios : .android
            let viaCable = (helloDict["viaCable"] as? Bool) ?? false

            // Reply with Sender HELLO proof
            let senderProof = PairingTicket.computeHandshakeProofHex(
                nonceHex: ticket.nonceHex,
                sessionId: ticket.sessionId,
                role: "send"
            )
            try await framed.sendControl(
                sessionId: ticket.sessionId,
                revision: 0,
                type: "HELLO",
                payload: [
                    "deviceName": senderName,
                    "os": senderPlatform.rawValue,
                    "proof": senderProof
                ]
            )

            // K06 Mutual 6-digit SAS verification when paired over Cable discovery (zero manifest before owner approval!)
            if viaCable {
                let sas = PairingTicket.computeSasCode6Digits(certSha256Hex: ticket.certSha256Hex, sessionId: ticket.sessionId)
                listener.onCableSasConfirmationNeededOnSender(peerName: receiverName, sasCode: sas)
                let approved: Bool = await withCheckedContinuation { cont in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let waitRes = token.cableSem.wait(timeout: .now() + 90.0)
                        cont.resume(returning: waitRes == .success && token.isCableApproved && !token.isCancelled)
                    }
                }
                guard approved else {
                    try? await framed.sendControl(sessionId: ticket.sessionId, revision: 0, type: "ERROR", payload: ["code": "PEER_MISMATCH"])
                    framed.cancel()
                    if !token.isCancelled {
                        listener.onPairingRejected(errorCode: "PEER_MISMATCH")
                    }
                    return
                }
            }

            listener.onPeerAuthenticated(peerName: receiverName, peerPlatform: receiverPlatform)

            // 2. Stream paginated manifest (50 items per page)
            let allItems = await manifestProvider()
            var itemMap = [String: TransferItemModel]()
            for item in allItems { itemMap[item.id] = item }

            var pageIdx = 0
            var cursor = 0
            while cursor < allItems.count {
                let end = min(cursor + 50, allItems.count)
                let batch = allItems[cursor..<end]
                pageIdx += 1
                cursor = end
                let arr: [[String: Any]] = batch.map { item in
                    var d: [String: Any] = [
                        "id": item.id,
                        "kind": item.category.iconName,
                        "catIdx": item.category.rawValue,
                        "name": item.displayName,
                        "relPath": item.relativePath,
                        "mime": item.mimeType,
                        "bytes": item.sizeBytes,
                        "modMs": item.modifiedEpochMs
                    ]
                    if let pkg = item.packageName, !pkg.isEmpty {
                        d["pkg"] = pkg
                    }
                    return d
                }
                try await framed.sendControl(
                    sessionId: ticket.sessionId,
                    revision: 1,
                    type: "MANIFEST_PAGE",
                    payload: [
                        "page": pageIdx,
                        "items": arr
                    ]
                )
            }
            try await framed.sendControl(
                sessionId: ticket.sessionId,
                revision: 1,
                type: "MANIFEST_END",
                payload: ["totalItems": allItems.count]
            )

            // 3. Control loop on Sender
            var approvedIds = [String]()
            var planRevision = 1
            var totalPlannedBytes: Int64 = 0
            var ackedBytes: Int64 = 0
            var ackedChunks = Set<String>()
            var ewmaBps: Double = 0
            var lastSpeedTick = Date().timeIntervalSince1970
            var windowBytes: Int64 = 0

            while !token.isCancelled {
                let frame = try await framed.readFrameHeader()
                guard case .control(let env) = frame else { continue }
                guard env.sessionId == ticket.sessionId else { continue }
                let p = env.payloadDict()

                switch env.type {
                case "PLAN":
                    planRevision = env.revision
                    let rawIds = (p["itemIds"] as? [Any])?.compactMap { $0 as? String } ?? []
                    let validIds = rawIds.filter { itemMap[$0] != nil }
                    var resumeMap = [String: Int64]()
                    if let ro = p["resumeOffsets"] as? [String: Any] {
                        for (k, v) in ro {
                            if let off = (v as? NSNumber)?.int64Value, off > 0, itemMap[k] != nil {
                                resumeMap[k] = off
                            }
                        }
                    }
                    let priorBytes = max(0, (p["priorBytes"] as? NSNumber)?.int64Value ?? 0)
                    approvedIds = validIds
                    let chosenItems = validIds.compactMap { itemMap[$0] }.filter { $0.category != .apps }
                    let resumedPrefixBytes = chosenItems.reduce(Int64(0)) { acc, item in
                        acc + min(max(0, item.sizeBytes), max(0, resumeMap[item.id] ?? 0))
                    }
                    totalPlannedBytes = priorBytes + chosenItems.reduce(0) { $0 + $1.sizeBytes }
                    ackedBytes = priorBytes + resumedPrefixBytes
                    ackedChunks.removeAll()
                    await token.credits.reset()

                    listener.onPlanReceivedOnSender(selectedIds: validIds, revision: planRevision)
                    try await framed.sendControl(
                        sessionId: ticket.sessionId,
                        revision: planRevision,
                        type: "READY",
                        payload: [
                            "acceptedCount": validIds.count,
                            "resumedBytes": resumedPrefixBytes
                        ]
                    )
                    let revCopy = planRevision
                    let resumeCopy = resumeMap
                    Task.detached(priority: .userInitiated) { [weak self] in
                        await self?.streamItemsToReceiver(
                            token: token,
                            framed: framed,
                            sessionId: ticket.sessionId,
                            revision: revCopy,
                            items: chosenItems,
                            resumeOffsets: resumeCopy,
                            sourceFileProvider: sourceFileProvider,
                            listener: listener
                        )
                    }

                case "CHUNK_ACK":
                    await token.credits.releaseOne()
                    let itemId = (p["itemId"] as? String) ?? ""
                    let idx = (p["idx"] as? NSNumber)?.intValue ?? 0
                    let chunkBytes = (p["bytes"] as? NSNumber)?.int64Value ?? 0
                    if let updatedTotal = (p["totalBytes"] as? NSNumber)?.int64Value, updatedTotal > 0 {
                        totalPlannedBytes = updatedTotal
                    }
                    let durable = (p["durable"] as? Bool) ?? false
                    let key = "\(planRevision):\(itemId):\(idx)"
                    if durable && ackedChunks.insert(key).inserted {
                        ackedBytes += chunkBytes
                        windowBytes += chunkBytes
                        let now = Date().timeIntervalSince1970
                        let dt = now - lastSpeedTick
                        if dt >= 0.5 {
                            let inst = Double(windowBytes) / dt
                            ewmaBps = ewmaBps <= 0 ? inst : (0.2 * inst + 0.8 * ewmaBps)
                            windowBytes = 0
                            lastSpeedTick = now
                        }
                        let cat = itemMap[itemId]?.category ?? .documents
                        let catTotal = max(1, approvedIds.compactMap { itemMap[$0] }.filter { $0.category == cat }.count)
                        let durableItems = (p["durableItems"] as? NSNumber)?.intValue ?? 0
                        let catDone = (p["catDoneItems"] as? NSNumber)?.intValue ?? min(durableItems, catTotal)
                        listener.onTransferProgress(
                            activeCategory: cat,
                            categoryDoneItems: min(catDone, catTotal),
                            categoryTotalItems: catTotal,
                            ackedBytes: ackedBytes,
                            totalBytes: max(ackedBytes, totalPlannedBytes),
                            durableItemsCount: durableItems,
                            goodputBytesPerSec: ewmaBps
                        )
                    }

                case "PAUSE":
                    token.setPaused(true)
                    listener.onRemotePaused(true)

                case "RESUME":
                    token.setPaused(false)
                    lastSpeedTick = Date().timeIntervalSince1970
                    windowBytes = 0
                    listener.onRemotePaused(false)

                case "CANCEL":
                    token.setCancelled(true)
                    listener.onRemoteCancelled()
                    closeQuietly()
                    return

                case "SOURCE_RELEASE":
                    try? await framed.sendControl(
                        sessionId: ticket.sessionId,
                        revision: env.revision,
                        type: "SOURCE_RELEASE_ACK",
                        payload: ["released": true]
                    )
                    let reportedSentBytes = ackedBytes > 0 ? ackedBytes : 0
                    listener.onSourceReleasedOnSender(sentBytes: reportedSentBytes)
                    closeQuietly()
                    return

                default:
                    break
                }
            }
        } catch {
            if !token.isCancelled {
                listener.onTransportDisconnected(errorCode: "LINK_LOST")
            }
        }
    }

    private func acquireSenderChunkCredit(_ token: RunToken) async -> Bool {
        while token.isPaused && !token.isCancelled {
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        if token.isCancelled { return false }
        let ok = await token.credits.acquire()
        if !ok || token.isCancelled { return false }
        while token.isPaused && !token.isCancelled {
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        return !token.isCancelled
    }

    private func streamItemsToReceiver(
        token: RunToken,
        framed: IOSFramedTlsConnection,
        sessionId: String,
        revision: Int,
        items: [TransferItemModel],
        resumeOffsets: [String: Int64],
        sourceFileProvider: @escaping @Sendable (TransferItemModel) async throws -> (fileURL: URL, cleanupAfterSend: Bool),
        listener: IOSLanTransportListener
    ) async {
        let priorityOrder: [DataCategory] = [
            .contacts, .calendar, .notes, .wallpaper, .documents, .recordings, .music, .photos, .videos
        ]
        let ordered = items.sorted { a, b in
            let ia = priorityOrder.firstIndex(of: a.category) ?? 99
            let ib = priorityOrder.firstIndex(of: b.category) ?? 99
            return ia < ib
        }

        do {
            for item in ordered {
                if token.isCancelled { return }
                let rawResume = resumeOffsets[item.id] ?? 0
                let alignedResume = (rawResume / Int64(PairingTicket.defaultChunkSize)) * Int64(PairingTicket.defaultChunkSize)

                let sourcePair: (fileURL: URL, cleanupAfterSend: Bool)
                do {
                    sourcePair = try await sourceFileProvider(item)
                } catch {
                    try? await framed.sendControl(
                        sessionId: sessionId,
                        revision: revision,
                        type: "VERIFY_RESULT",
                        payload: [
                            "itemId": item.id,
                            "ok": false,
                            "reason": "SOURCE_CHANGED"
                        ]
                    )
                    continue
                }
                let fileURL = sourcePair.fileURL
                let shouldCleanup = sourcePair.cleanupAfterSend
                defer {
                    if shouldCleanup {
                        try? FileManager.default.removeItem(at: fileURL)
                    }
                }

                let fd = open(fileURL.path, O_RDONLY)
                guard fd >= 0 else {
                    try? await framed.sendControl(
                        sessionId: sessionId,
                        revision: revision,
                        type: "VERIFY_RESULT",
                        payload: [
                            "itemId": item.id,
                            "ok": false,
                            "reason": "SOURCE_CHANGED"
                        ]
                    )
                    continue
                }
                defer { close(fd) }

                var st = stat()
                guard fstat(fd, &st) == 0, st.st_size >= 0 else {
                    try? await framed.sendControl(
                        sessionId: sessionId,
                        revision: revision,
                        type: "VERIFY_RESULT",
                        payload: [
                            "itemId": item.id,
                            "ok": false,
                            "reason": "SOURCE_CHANGED"
                        ]
                    )
                    continue
                }
                let actualLen = Int64(st.st_size)

                if actualLen == 0 {
                    guard await acquireSenderChunkCredit(token) else { return }
                    let emptySha = SHA256.hash(data: Data()).map { String(format: "%02x", $0) }.joined()
                    let hdr = IOSChunkHeader(
                        sessionId: sessionId,
                        revision: revision,
                        itemId: item.id,
                        chunkIndex: 0,
                        offsetBytes: 0,
                        lengthBytes: 0,
                        chunkSha256Hex: emptySha,
                        itemTotalBytes: 0,
                        itemSha256Hex: emptySha
                    )
                    try await framed.sendBinaryChunk(header: hdr, chunkBytes: Data())
                    continue
                }

                var fullHasher = SHA256()
                var readBuf = [UInt8](repeating: 0, count: PairingTicket.defaultChunkSize)
                let effectiveResume = (alignedResume > 0 && alignedResume < actualLen) ? alignedResume : 0
                var prefixShaHex: String? = nil

                if effectiveResume > 0 {
                    var prefixHasher = SHA256()
                    var skipped: Int64 = 0
                    while skipped < effectiveResume && !token.isCancelled {
                        let step = Int(min(Int64(readBuf.count), effectiveResume - skipped))
                        let r = readBuf.withUnsafeMutableBytes { rawPtr -> Int in
                            guard let base = rawPtr.baseAddress else { return -1 }
                            return Darwin.read(fd, base, step)
                        }
                        if r < 0 && errno == EINTR { continue }
                        if r <= 0 { break }
                        readBuf.withUnsafeBytes { rawPtr in
                            let slice = UnsafeRawBufferPointer(start: rawPtr.baseAddress, count: r)
                            fullHasher.update(bufferPointer: slice)
                            prefixHasher.update(bufferPointer: slice)
                        }
                        skipped += Int64(r)
                    }
                    if skipped == effectiveResume {
                        prefixShaHex = prefixHasher.finalize().map { String(format: "%02x", $0) }.joined()
                    } else {
                        _ = lseek(fd, 0, SEEK_SET)
                        fullHasher = SHA256()
                    }
                }

                var offset: Int64 = (prefixShaHex != nil) ? effectiveResume : 0
                var chunkIdx = Int(offset / Int64(PairingTicket.defaultChunkSize))
                var firstSent = true
                var prematureEof = false

                while offset < actualLen && !token.isCancelled {
                    guard await acquireSenderChunkCredit(token) else { return }
                    let want = Int(min(Int64(PairingTicket.defaultChunkSize), actualLen - offset))
                    var got = 0
                    while got < want {
                        let r = readBuf.withUnsafeMutableBytes { rawPtr -> Int in
                            guard let base = rawPtr.baseAddress else { return -1 }
                            return Darwin.read(fd, base.advanced(by: got), want - got)
                        }
                        if r < 0 && errno == EINTR { continue }
                        if r <= 0 { break }
                        got += r
                    }
                    if got <= 0 {
                        prematureEof = true
                        break
                    }

                    let chunkData = Data(bytes: readBuf, count: got)
                    fullHasher.update(data: chunkData)
                    let chunkSha = SHA256.hash(data: chunkData).map { String(format: "%02x", $0) }.joined()
                    let isLast = (offset + Int64(got)) >= actualLen
                    let finalItemSha = isLast ? fullHasher.finalize().map { String(format: "%02x", $0) }.joined() : nil
                    let pfxToAttach = firstSent ? prefixShaHex : nil
                    firstSent = false
                    let hdr = IOSChunkHeader(
                        sessionId: sessionId,
                        revision: revision,
                        itemId: item.id,
                        chunkIndex: chunkIdx,
                        offsetBytes: offset,
                        lengthBytes: got,
                        chunkSha256Hex: chunkSha,
                        itemTotalBytes: actualLen,
                        itemSha256Hex: finalItemSha,
                        prefixSha256Hex: pfxToAttach
                    )
                    try await framed.sendBinaryChunk(header: hdr, chunkBytes: chunkData)
                    offset += Int64(got)
                    chunkIdx += 1
                }

                if prematureEof && offset == 0 {
                    try? await framed.sendControl(
                        sessionId: sessionId,
                        revision: revision,
                        type: "VERIFY_RESULT",
                        payload: [
                            "itemId": item.id,
                            "ok": false,
                            "reason": "SOURCE_CHANGED"
                        ]
                    )
                } else if prematureEof {
                    throw NSError(domain: "MoveLookWire", code: 108, userInfo: [NSLocalizedDescriptionKey: "Source truncated mid-stream"])
                }
            }
        } catch {
            if !token.isCancelled {
                listener.onTransportDisconnected(errorCode: "LINK_LOST")
            }
        }
    }

    // MARK: - Receiver Connection & Streaming Verification

    public func connectReceiverToSender(
        ticket: PairingTicket,
        receiverName: String,
        receiverPlatform: PlatformKind = .ios,
        viaCable: Bool = false,
        stagingFileProvider: @escaping @Sendable (String) -> URL,
        onChunkDurableRecord: @escaping @Sendable (Int, String, Int, Int64, Int, Data) -> Void,
        listener: IOSLanTransportListener
    ) {
        closeQuietly()
        let token = RunToken()
        stateLock.lock()
        currentToken = token
        approvedPlanIdsOnReceiver = []
        approvedPlanSetOnReceiver = []
        priorCommittedBytesOnReceiver = 0
        priorCommittedCountOnReceiver = 0
        priorCategoryDoneOnReceiver = [:]
        stateLock.unlock()

        if ticket.isExpired() {
            listener.onPairingRejected(errorCode: "PAIR_EXPIRED")
            return
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            var connectedConn: NWConnection? = nil
            for (ipIdx, ip) in ticket.addresses.enumerated() {
                if token.isCancelled { return }
                // Give primary LAN IP 12.0s so first-time iOS Local Network permission prompt never times out while user reads & taps "Allow"!
                let timeoutSec: TimeInterval = (ipIdx == 0) ? (viaCable ? 8.0 : 12.0) : 4.0
                if let c = await self.tryConnectPinnedTls(host: ip, port: ticket.port, expectedCertSha256Hex: ticket.certSha256Hex, timeoutSec: timeoutSec) {
                    connectedConn = c
                    break
                }
            }
            guard let conn = connectedConn else {
                if !token.isCancelled {
                    listener.onTransportDisconnected(errorCode: "LINK_LOST")
                }
                return
            }

            let framed = IOSFramedTlsConnection(connection: conn)
            self.withStateLock {
                self.activeFramed = framed
            }

            await self.runAuthenticatedReceiverLoop(
                token: token,
                framed: framed,
                ticket: ticket,
                receiverName: receiverName,
                receiverPlatform: receiverPlatform,
                viaCable: viaCable,
                stagingFileProvider: stagingFileProvider,
                onChunkDurableRecord: onChunkDurableRecord,
                listener: listener
            )
        }
    }

    private static func waitConnectionReady(
        conn: NWConnection,
        queue: DispatchQueue,
        timeoutSec: TimeInterval
    ) async -> Bool {
        await withCheckedContinuation { cont in
            final class OnceGate: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func resumeOnce(_ val: Bool, cont: CheckedContinuation<Bool, Never>) {
                    lock.lock()
                    let first = !resumed
                    if first { resumed = true }
                    lock.unlock()
                    if first { cont.resume(returning: val) }
                }
            }
            let gate = OnceGate()
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    gate.resumeOnce(true, cont: cont)
                case .failed, .cancelled:
                    gate.resumeOnce(false, cont: cont)
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSec) {
                gate.resumeOnce(false, cont: cont)
            }
        }
    }

    private func tryConnectPinnedTls(
        host: String,
        port: UInt16,
        expectedCertSha256Hex: String,
        timeoutSec: TimeInterval
    ) async -> NWConnection? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let params = IOSTlsPinning.makePinnedTlsParameters(expectedCertSha256Hex: expectedCertSha256Hex)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let ok = await Self.waitConnectionReady(conn: conn, queue: connectionQueue, timeoutSec: timeoutSec)
        if !ok {
            conn.cancel()
            return nil
        }
        return conn
    }

    private func runAuthenticatedReceiverLoop(
        token: RunToken,
        framed: IOSFramedTlsConnection,
        ticket: PairingTicket,
        receiverName: String,
        receiverPlatform: PlatformKind,
        viaCable: Bool,
        stagingFileProvider: @escaping @Sendable (String) -> URL,
        onChunkDurableRecord: @escaping @Sendable (Int, String, Int, Int64, Int, Data) -> Void,
        listener: IOSLanTransportListener
    ) async {
        do {
            // 1. Send Receiver HELLO proof
            let receiverProof = PairingTicket.computeHandshakeProofHex(
                nonceHex: ticket.nonceHex,
                sessionId: ticket.sessionId,
                role: "receive"
            )
            var helloPayload: [String: Any] = [
                "deviceName": receiverName,
                "os": receiverPlatform.rawValue,
                "proof": receiverProof
            ]
            if viaCable {
                helloPayload["viaCable"] = true
            }
            try await framed.sendControl(
                sessionId: ticket.sessionId,
                revision: 0,
                type: "HELLO",
                payload: helloPayload
            )

            // 2. Verify Sender HELLO response
            let reply = try await framed.readFrameHeader()
            guard case .control(let replyEnv) = reply else {
                framed.cancel()
                listener.onPairingRejected(errorCode: "PEER_MISMATCH")
                return
            }
            let replyDict = replyEnv.payloadDict()
            if replyEnv.type == "ERROR" {
                let code = (replyDict["code"] as? String) ?? "PEER_MISMATCH"
                framed.cancel()
                listener.onPairingRejected(errorCode: code)
                return
            }
            let expectedSenderProof = PairingTicket.computeHandshakeProofHex(
                nonceHex: ticket.nonceHex,
                sessionId: ticket.sessionId,
                role: "send"
            )
            let actualSenderProof = (replyDict["proof"] as? String) ?? ""
            guard replyEnv.type == "HELLO",
                  constantTimeEquals(actualSenderProof.lowercased(), expectedSenderProof.lowercased()) else {
                framed.cancel()
                listener.onPairingRejected(errorCode: "PEER_MISMATCH")
                return
            }

            let senderName = (replyDict["deviceName"] as? String) ?? ticket.senderName
            let senderOsStr = (replyDict["os"] as? String) ?? ticket.senderOs
            let senderPlatform: PlatformKind = senderOsStr.caseInsensitiveCompare("iOS") == .orderedSame ? .ios : .android
            listener.onPeerAuthenticated(peerName: senderName, peerPlatform: senderPlatform)

            // 3. Receiver main frame loop
            var manifestMap = [String: TransferItemModel]()
            var expectedBinaryItemCount = 0
            var stagedItemsCount = 0
            var sourceFailedItemsCount = 0
            var stagedItemIds = Set<String>()
            var sourceFailedItemIds = Set<String>()
            var reconciledSizeIds = Set<String>()
            var doneByCategory = [DataCategory: Int]()
            var durableChunkKeys = Set<String>()
            var totalPlannedBytes: Int64 = 0
            var receivedDurableBytes: Int64 = 0
            var ewmaBps: Double = 0
            var lastSpeedTick = Date().timeIntervalSince1970
            var windowBytes: Int64 = 0
            var openWriterItemId: String? = nil
            var openWriterFd: Int32 = -1
            var openWriterChunksSinceSync: Int = 0

            func closeOpenWriter(forceSync: Bool) {
                if openWriterFd >= 0 {
                    if forceSync { _ = fsync(openWriterFd) }
                    close(openWriterFd)
                    openWriterFd = -1
                }
                openWriterItemId = nil
                openWriterChunksSinceSync = 0
            }
            defer { closeOpenWriter(forceSync: false) }

            while !token.isCancelled {
                let frame = try await framed.readFrameHeader()
                switch frame {
                case .control(let env):
                    guard env.sessionId == ticket.sessionId else { continue }
                    let p = env.payloadDict()
                    switch env.type {
                    case "ERROR":
                        let code = (p["code"] as? String) ?? "PEER_MISMATCH"
                        closeOpenWriter(forceSync: false)
                        framed.cancel()
                        listener.onPairingRejected(errorCode: code)
                        return

                    case "MANIFEST_PAGE":
                        let page = (p["page"] as? NSNumber)?.intValue ?? 1
                        let arr = (p["items"] as? [[String: Any]]) ?? []
                        var parsed = [TransferItemModel]()
                        for o in arr {
                            guard let id = o["id"] as? String else { continue }
                            let catIdx = (o["catIdx"] as? NSNumber)?.intValue ?? 3
                            let cat = DataCategory.fromIndex(catIdx)
                            let name = (o["name"] as? String) ?? "file"
                            let relPath = (o["relPath"] as? String) ?? ""
                            let mime = (o["mime"] as? String) ?? "application/octet-stream"
                            let bytes = (o["bytes"] as? NSNumber)?.int64Value ?? 0
                            let modMs = (o["modMs"] as? NSNumber)?.int64Value ?? 0
                            let pkg = (o["pkg"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                            let entry = TransferItemModel(
                                id: id,
                                category: cat,
                                displayName: name,
                                relativePath: relPath,
                                mimeType: mime,
                                sizeBytes: bytes,
                                modifiedEpochMs: modMs,
                                packageName: pkg
                            )
                            manifestMap[id] = entry
                            parsed.append(entry)
                        }
                        listener.onManifestPageReceived(page: page, items: parsed)

                    case "MANIFEST_END":
                        listener.onManifestCompleted(totalItems: manifestMap.count)

                    case "READY":
                        closeOpenWriter(forceSync: false)
                        let (approvedIds, priorBytes, priorCount, priorCats) = withStateLock {
                            (approvedPlanIdsOnReceiver, priorCommittedBytesOnReceiver, priorCommittedCountOnReceiver, priorCategoryDoneOnReceiver)
                        }
                        let resumedBytes = max(0, (p["resumedBytes"] as? NSNumber)?.int64Value ?? 0)
                        let approvedBinary = approvedIds.compactMap { manifestMap[$0] }.filter { $0.category != .apps }
                        expectedBinaryItemCount = approvedBinary.count
                        totalPlannedBytes = priorBytes + approvedBinary.reduce(0) { $0 + $1.sizeBytes }
                        stagedItemsCount = priorCount
                        sourceFailedItemsCount = 0
                        stagedItemIds.removeAll()
                        sourceFailedItemIds.removeAll()
                        reconciledSizeIds.removeAll()
                        doneByCategory = priorCats
                        durableChunkKeys.removeAll()
                        receivedDurableBytes = priorBytes + resumedBytes
                        lastSpeedTick = Date().timeIntervalSince1970
                        windowBytes = 0
                        if expectedBinaryItemCount == 0 {
                            listener.onAllChunksStagedOnReceiver(revision: env.revision)
                        }

                    case "VERIFY_RESULT":
                        let itemId = (p["itemId"] as? String) ?? ""
                        let ok = (p["ok"] as? Bool) ?? true
                        let (isApprovedItem, priorCount) = withStateLock {
                            (approvedPlanSetOnReceiver.contains(itemId), priorCommittedCountOnReceiver)
                        }
                        if !ok && isApprovedItem && sourceFailedItemIds.insert(itemId).inserted {
                            if openWriterItemId == itemId { closeOpenWriter(forceSync: false) }
                            sourceFailedItemsCount = sourceFailedItemIds.count
                            if let failedItem = manifestMap[itemId] {
                                totalPlannedBytes = max(receivedDurableBytes, totalPlannedBytes - failedItem.sizeBytes)
                            }
                            let reason = (p["reason"] as? String) ?? "SOURCE_CHANGED"
                            listener.onItemSourceFailedOnReceiver(itemId: itemId, reasonCode: reason, revision: env.revision)
                            if ((stagedItemsCount - priorCount) + sourceFailedItemsCount) >= expectedBinaryItemCount {
                                listener.onAllChunksStagedOnReceiver(revision: env.revision)
                            }
                        }

                    case "PAUSE":
                        token.setPaused(true)
                        listener.onRemotePaused(true)

                    case "RESUME":
                        token.setPaused(false)
                        lastSpeedTick = Date().timeIntervalSince1970
                        windowBytes = 0
                        listener.onRemotePaused(false)

                    case "CANCEL":
                        token.setCancelled(true)
                        closeOpenWriter(forceSync: false)
                        listener.onRemoteCancelled()
                        closeQuietly()
                        return

                    case "SOURCE_RELEASE_ACK":
                        closeOpenWriter(forceSync: false)
                        closeQuietly()
                        return

                    default:
                        break
                    }

                case .chunk(let hdr):
                    let (isApproved, approvedIds, priorCount, priorCats) = withStateLock {
                        (approvedPlanSetOnReceiver.contains(hdr.itemId), approvedPlanIdsOnReceiver, priorCommittedCountOnReceiver, priorCategoryDoneOnReceiver)
                    }

                    guard hdr.sessionId == ticket.sessionId,
                          isApproved,
                          var item = manifestMap[hdr.itemId] else {
                        try await framed.drainBytes(hdr.lengthBytes)
                        try? await framed.sendControl(
                            sessionId: ticket.sessionId,
                            revision: hdr.revision,
                            type: "CHUNK_ACK",
                            payload: [
                                "itemId": hdr.itemId,
                                "idx": hdr.chunkIndex,
                                "durable": false,
                                "bytes": 0
                            ]
                        )
                        continue
                    }

                    if reconciledSizeIds.insert(hdr.itemId).inserted && hdr.itemTotalBytes != item.sizeBytes {
                        totalPlannedBytes = max(0, totalPlannedBytes + (hdr.itemTotalBytes - item.sizeBytes))
                        item.sizeBytes = hdr.itemTotalBytes
                        manifestMap[hdr.itemId] = item
                    }

                    if let curId = openWriterItemId, curId != hdr.itemId {
                        closeOpenWriter(forceSync: true)
                    }
                    let stageURL = stagingFileProvider(hdr.itemId)
                    let isFirstChunk = (hdr.chunkIndex == 0 && hdr.offsetBytes == 0)
                    if isFirstChunk {
                        closeOpenWriter(forceSync: false)
                        if FileManager.default.fileExists(atPath: stageURL.path) {
                            try? FileManager.default.removeItem(at: stageURL)
                        }
                    }

                    if openWriterFd < 0 {
                        let flags = O_RDWR | O_CREAT
                        let fd = open(stageURL.path, flags, S_IRUSR | S_IWUSR)
                        guard fd >= 0 else {
                            try await framed.drainBytes(hdr.lengthBytes)
                            throw NSError(domain: "MoveLookWire", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Cannot open staging file"])
                        }
                        openWriterFd = fd
                        openWriterItemId = hdr.itemId
                        openWriterChunksSinceSync = 0
                    }

                    openWriterChunksSinceSync += 1
                    let fileComplete = (hdr.offsetBytes + Int64(hdr.lengthBytes)) >= hdr.itemTotalBytes
                    let shouldPeriodicFlush = openWriterChunksSinceSync >= IOSChunkHeader.fsyncEveryChunks
                    let flushNow = fileComplete || shouldPeriodicFlush

                    let (actualChunkSha, digestData) = try await framed.streamChunkToDescriptor(
                        fd: openWriterFd,
                        length: hdr.lengthBytes,
                        expectedOffset: hdr.offsetBytes,
                        prefixSha256Hex: hdr.prefixSha256Hex,
                        flushToDisk: flushNow
                    )

                    if hdr.lengthBytes > 0 && actualChunkSha.lowercased() != hdr.chunkSha256Hex.lowercased() {
                        closeOpenWriter(forceSync: false)
                        try? FileManager.default.removeItem(at: stageURL)
                        throw NSError(domain: "MoveLookWire", code: 106, userInfo: [NSLocalizedDescriptionKey: "HASH_MISMATCH on chunk \(hdr.chunkIndex)"])
                    }

                    if fileComplete {
                        closeOpenWriter(forceSync: false) // Already fsynced inside streamChunkToDescriptor(flushToDisk: true)
                    } else if shouldPeriodicFlush {
                        openWriterChunksSinceSync = 0
                    }

                    if flushNow && hdr.lengthBytes > 0 {
                        onChunkDurableRecord(
                            hdr.revision,
                            hdr.itemId,
                            hdr.chunkIndex,
                            hdr.offsetBytes,
                            hdr.lengthBytes,
                            digestData
                        )
                    }

                    if fileComplete, let itemSha = hdr.itemSha256Hex {
                        item.sizeBytes = hdr.itemTotalBytes
                        manifestMap[hdr.itemId] = item
                        if stagedItemIds.insert(hdr.itemId).inserted {
                            stagedItemsCount = priorCount + stagedItemIds.count
                            doneByCategory[item.category, default: 0] += 1
                        }
                        listener.onItemStagedOnReceiver(
                            item: item,
                            stagedFileURL: stageURL,
                            expectedSha256Hex: itemSha,
                            revision: hdr.revision
                        )
                    }

                    let chunkKey = "\(hdr.revision):\(hdr.itemId):\(hdr.chunkIndex)"
                    if durableChunkKeys.insert(chunkKey).inserted {
                        receivedDurableBytes += Int64(hdr.lengthBytes)
                        windowBytes += Int64(hdr.lengthBytes)
                    }
                    let now = Date().timeIntervalSince1970
                    let dt = now - lastSpeedTick
                    if dt >= 0.5 {
                        let inst = Double(windowBytes) / dt
                        ewmaBps = ewmaBps <= 0 ? inst : (0.2 * inst + 0.8 * ewmaBps)
                        windowBytes = 0
                        lastSpeedTick = now
                    }

                    let catDoneCount = doneByCategory[item.category, default: 0]
                    let effectiveTotal = max(receivedDurableBytes, totalPlannedBytes)
                    try await framed.sendControl(
                        sessionId: ticket.sessionId,
                        revision: hdr.revision,
                        type: "CHUNK_ACK",
                        payload: [
                            "itemId": hdr.itemId,
                            "idx": hdr.chunkIndex,
                            "durable": true,
                            "bytes": hdr.lengthBytes,
                            "durableItems": stagedItemsCount,
                            "catDoneItems": catDoneCount,
                            "totalBytes": effectiveTotal
                        ]
                    )

                    let priorCatTotal = priorCats[item.category] ?? 0
                    let catTotal = max(1, priorCatTotal + approvedIds.compactMap { manifestMap[$0] }.filter { $0.category == item.category }.count)
                    listener.onTransferProgress(
                        activeCategory: item.category,
                        categoryDoneItems: min(catDoneCount, catTotal),
                        categoryTotalItems: catTotal,
                        ackedBytes: receivedDurableBytes,
                        totalBytes: effectiveTotal,
                        durableItemsCount: stagedItemsCount,
                        goodputBytesPerSec: ewmaBps
                    )

                    if fileComplete && ((stagedItemsCount - priorCount) + sourceFailedItemsCount) >= expectedBinaryItemCount {
                        listener.onAllChunksStagedOnReceiver(revision: hdr.revision)
                    }
                }
            }
        } catch {
            if !token.isCancelled {
                listener.onTransportDisconnected(errorCode: "LINK_LOST")
            }
        }
    }

    public func sendApprovedPlanFromReceiver(
        sessionId: String,
        revision: Int,
        selectedIds: [String],
        resumeOffsets: [String: Int64] = [:],
        priorCommittedBytes: Int64 = 0,
        priorCommittedCount: Int = 0,
        priorCategoryDone: [DataCategory: Int] = [:]
    ) {
        stateLock.lock()
        approvedPlanIdsOnReceiver = selectedIds
        approvedPlanSetOnReceiver = Set(selectedIds)
        priorCommittedBytesOnReceiver = priorCommittedBytes
        priorCommittedCountOnReceiver = priorCommittedCount
        priorCategoryDoneOnReceiver = priorCategoryDone
        let framed = activeFramed
        stateLock.unlock()

        guard let framed else { return }
        var payload: [String: Any] = ["itemIds": selectedIds]
        let cleanResume = resumeOffsets.filter { $0.value > 0 }
        if !cleanResume.isEmpty {
            payload["resumeOffsets"] = cleanResume
        }
        if priorCommittedBytes > 0 {
            payload["priorBytes"] = priorCommittedBytes
        }
        let sendPayload = payload
        Task.detached(priority: .userInitiated) {
            try? await framed.sendControl(
                sessionId: sessionId,
                revision: revision,
                type: "PLAN",
                payload: sendPayload
            )
        }
    }

    public func sendSourceReleaseFromReceiver(sessionId: String, revision: Int, verifiedAll: Bool = true) {
        stateLock.lock()
        let framed = activeFramed
        stateLock.unlock()
        guard let framed else { return }
        Task.detached(priority: .userInitiated) {
            try? await framed.sendControl(
                sessionId: sessionId,
                revision: revision,
                type: "SOURCE_RELEASE",
                payload: ["verifiedAll": verifiedAll]
            )
        }
    }

    public func setPaused(sessionId: String, revision: Int, paused: Bool) {
        stateLock.lock()
        let tok = currentToken
        let framed = activeFramed
        stateLock.unlock()
        tok.setPaused(paused)
        guard let framed else { return }
        Task.detached(priority: .userInitiated) {
            try? await framed.sendControl(
                sessionId: sessionId,
                revision: revision,
                type: paused ? "PAUSE" : "RESUME",
                payload: [:]
            )
        }
    }

    public func cancelActiveSession(sessionId: String, revision: Int) {
        stateLock.lock()
        let tok = currentToken
        let framed = activeFramed
        stateLock.unlock()
        tok.setCancelled(true)
        tok.setPaused(false)
        if let framed, sessionId.count >= 16 {
            Task.detached(priority: .userInitiated) { [weak self] in
                try? await framed.sendControl(
                    sessionId: sessionId,
                    revision: revision,
                    type: "CANCEL",
                    payload: [:]
                )
                self?.closeQuietly()
            }
        } else {
            closeQuietly()
        }
    }

    public func closeQuietly() {
        stateLock.lock()
        let tok = currentToken
        let framed = activeFramed
        activeFramed = nil
        let srv = serverListener
        serverListener = nil
        let ident = activeIdentity
        activeIdentity = nil
        closeCableUdpLocked()
        stateLock.unlock()

        tok.setCancelled(true)
        tok.setPaused(false)
        framed?.cancel()
        srv?.cancel()
        ident?.cleanup()
    }

    private func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= (ab[i] ^ bb[i])
        }
        return diff == 0
    }

    // MARK: - POSIX UDP Broadcast Cable Discovery (Port 45130 — Android <-> iOS Interoperable)

    private func closeCableUdpLocked() {
        if cableUdpFd >= 0 {
            close(cableUdpFd)
            cableUdpFd = -1
        }
    }

    private func startSenderCableUdpResponder(token: RunToken, ticket: PairingTicket) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.udpCablePort.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            close(fd)
            return
        }

        stateLock.lock()
        cableUdpFd = fd
        stateLock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var buf = [UInt8](repeating: 0, count: 2048)
            while let self, !token.isCancelled {
                var peerAddr = sockaddr_in()
                var peerLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &peerAddr) { pPtr in
                    pPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        recvfrom(fd, &buf, buf.count, 0, sa, &peerLen)
                    }
                }
                if n <= 0 { break }
                // Security invariant: ONLY respond to UDP cable probes when Sender is explicitly on the USB Cable screen!
                if !self.isCableDiscoveryAllowed() || ticket.isExpired() { continue }
                let msg = String(decoding: buf[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard msg.hasPrefix(Self.cableProbePrefix) else { continue }

                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let peerIp: String = withUnsafePointer(to: &peerAddr) { pPtr in
                    pPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        if getnameinfo(sa, peerLen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                            return String(cString: hostBuf)
                        }
                        return ""
                    }
                }
                let prefix = peerIp.split(separator: ".").dropLast().joined(separator: ".")
                var copyTicket = ticket
                if !prefix.isEmpty {
                    let same = ticket.addresses.filter { $0.hasPrefix("\(prefix).") }
                    let rest = ticket.addresses.filter { !$0.hasPrefix("\(prefix).") }
                    if !same.isEmpty {
                        copyTicket.addresses = same + rest
                    }
                }
                let reply = "\(Self.cableOfferPrefix)|\(copyTicket.encodeQrString())"
                let replyBytes = Array(reply.utf8)
                _ = withUnsafePointer(to: &peerAddr) { pPtr in
                    pPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, replyBytes, replyBytes.count, 0, sa, peerLen)
                    }
                }
            }
        }
    }

    public static func discoverSenderOverCableOrLink(timeoutMs: Int = 3500) async -> PairingTicket? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
                guard fd >= 0 else {
                    cont.resume(returning: nil)
                    return
                }
                defer { close(fd) }

                var yes: Int32 = 1
                _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
                var tv = timeval(tv_sec: 0, tv_usec: 450_000)
                _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                var targets = [String]()
                var seen = Set<String>()
                func addTarget(_ ip: String) {
                    if !ip.isEmpty && seen.insert(ip).inserted {
                        targets.append(ip)
                    }
                }

                for iface in IOSNetworkDiscovery.discoverInterfaces() {
                    if let b = iface.broadcastIpv4 { addTarget(b) }
                    let parts = iface.ipv4.split(separator: ".")
                    if parts.count == 4 {
                        let pfx = parts.dropLast().joined(separator: ".")
                        addTarget("\(pfx).1")
                        addTarget("\(pfx).129")
                        addTarget("\(pfx).255")
                    }
                }
                addTarget("172.20.10.1")
                addTarget("172.20.10.15")
                addTarget("192.168.42.129")
                addTarget("192.168.42.1")
                addTarget("192.168.42.255")
                addTarget("192.168.45.1")
                addTarget("192.168.45.255")
                addTarget("255.255.255.255")

                let probeBytes = Array(cableProbePrefix.utf8)
                let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
                var recvBuf = [UInt8](repeating: 0, count: 4096)

                while Date() < deadline {
                    for host in targets {
                        var dst = sockaddr_in()
                        dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                        dst.sin_family = sa_family_t(AF_INET)
                        dst.sin_port = udpCablePort.bigEndian
                        guard inet_pton(AF_INET, host, &dst.sin_addr) == 1 else { continue }
                        _ = withUnsafePointer(to: &dst) { pPtr in
                            pPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                sendto(fd, probeBytes, probeBytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }

                    let roundEnd = Date().addingTimeInterval(0.5)
                    while Date() < roundEnd && Date() < deadline {
                        var src = sockaddr_in()
                        var srcLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                        let n = withUnsafeMutablePointer(to: &src) { pPtr in
                            pPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                recvfrom(fd, &recvBuf, recvBuf.count, 0, sa, &srcLen)
                            }
                        }
                        if n <= 0 { break }
                        let text = String(decoding: recvBuf[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard text.hasPrefix("\(cableOfferPrefix)|") else { continue }
                        let qr = String(text.dropFirst(cableOfferPrefix.count + 1))
                        if var parsed = PairingTicket.parseQrString(qr), !parsed.isExpired() {
                            var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                            let senderIp: String = withUnsafePointer(to: &src) { pPtr in
                                pPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                    if getnameinfo(sa, srcLen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                                        return String(cString: hostBuf)
                                    }
                                    return ""
                                }
                            }
                            if !senderIp.isEmpty {
                                parsed.addresses = [senderIp] + parsed.addresses.filter { $0 != senderIp }
                            }
                            cont.resume(returning: parsed)
                            return
                        }
                    }
                }
                cont.resume(returning: nil)
            }
        }
    }
}

// MARK: - H04 Onboarding Local HTTP Responder

public final class IOSOnboardingHttpServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.movelook.h04.http", qos: .utility)

    public init() {}

    public func start(senderName: String, onReady: @escaping @Sendable (UInt16) -> Void) {
        stop()
        guard let lst = try? NWListener(using: .tcp, on: .any) else {
            onReady(0)
            return
        }
        self.listener = lst
        let safeName = senderName
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        final class OncePort: @unchecked Sendable { var done = false }
        let once = OncePort()
        lst.stateUpdateHandler = { [weak lst] state in
            switch state {
            case .ready:
                if !once.done {
                    once.done = true
                    onReady(lst?.port?.rawValue ?? 0)
                }
            case .failed, .cancelled:
                if !once.done {
                    once.done = true
                    onReady(0)
                }
            default:
                break
            }
        }
        lst.newConnectionHandler = { [queue] conn in
            conn.start(queue: queue)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                let html = """
                <!doctype html><html lang="vi"><head><meta charset="utf-8">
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
                .cta,.alt{display:flex;align-items:center;justify-content:center;min-height:54px;border-radius:22px;font-weight:700;font-size:16px;text-decoration:none;width:100%}
                .cta{background:#155fe8;color:#fff}
                .alt{background:#edf5ff;color:#1e54ab}
                small{display:block;text-align:center;font-size:13px;color:#586e86;margin-top:6px;line-height:1.5}
                </style></head><body>
                <div class="mid">
                <svg class="mark" viewBox="-145 -145 290 290" aria-hidden="true"><defs>
                <linearGradient id="g0" x2=".6" y2="1"><stop stop-color="#a6e3ff"/><stop offset="1" stop-color="#51b5fc"/></linearGradient>
                <linearGradient id="g1" x2=".6" y2="1"><stop stop-color="#397dfb"/><stop offset="1" stop-color="#104fce"/></linearGradient>
                <mask id="m0" maskUnits="userSpaceOnUse" x="-500" y="-500" width="1000" height="1000"><rect x="-500" y="-500" width="1000" height="1000" fill="white"/><path d="M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63H260V-63Z" fill="black"/></mask>
                <mask id="m1" maskUnits="userSpaceOnUse" x="-500" y="-500" width="1000" height="1000"><rect x="-500" y="-500" width="1000" height="1000" fill="white"/><path d="M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63 L-2 63 Q8 63 16 54 L53.95 6.3 Q59.8 0 53.95 -6.3 L12 -55 Q5 -63 -4 -63Z" fill="black"/></mask>
                </defs><g mask="url(#m1)"><g transform="translate(41 32) skewX(-8.53)"><path d="M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z" fill="url(#g1)"/></g></g>
                <g mask="url(#m0)"><g transform="translate(-41 -32) skewX(-8.53)"><path d="M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z" fill="url(#g0)"/></g></g></svg>
                <h1>Mở bằng MoveLook</h1>
                <p>Máy gửi: <b>\(safeName)</b>.<br>Cài ứng dụng MoveLook rồi quét lại mã QR nếu phiên đã hết hạn.</p></div>
                <div class="foot">
                <a id="openApp" class="cta" href="movelook://pair">Đã cài ứng dụng · Mở MoveLook</a>
                <a class="alt" href="https://github.com/mon2k3nd/Fulook/releases/latest" rel="noreferrer noopener">Tải bản cài đặt iOS (.ipa) / Android (.apk)</a>
                <small>Kết nối trực tiếp qua mạng nội bộ TLS 1.3 · Không tải dữ liệu lên đám mây.</small></div>
                <script>(function(){var h=location.hash||"";var b=document.getElementById("openApp");if(b&&h)b.href="movelook://pair"+h;})();</script>
                </body></html>
                """
                let body = Data(html.utf8)
                let hdr = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                var resp = Data(hdr.utf8)
                resp.append(body)
                conn.send(content: resp, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
        lst.start(queue: queue)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }
}

// MARK: - Destination File Commitment & SHA-256 Read-Back Verifier

public enum IOSDestinationVerifier {
    public struct CommitResult: Sendable {
        public let success: Bool
        public let isExistingDuplicate: Bool
        public let destinationURL: URL?
        public let targetReference: String
        public let actualFolder: String
        public let verifiedBytes: Int64
        public let readBackSha256Hex: String
        public let errorCode: String?

        public init(
            success: Bool,
            isExistingDuplicate: Bool,
            destinationURL: URL?,
            targetReference: String = "",
            actualFolder: String = "",
            verifiedBytes: Int64,
            readBackSha256Hex: String,
            errorCode: String?
        ) {
            self.success = success
            self.isExistingDuplicate = isExistingDuplicate
            self.destinationURL = destinationURL
            self.targetReference = targetReference.isEmpty ? (destinationURL?.path ?? "") : targetReference
            self.actualFolder = actualFolder
            self.verifiedBytes = verifiedBytes
            self.readBackSha256Hex = readBackSha256Hex
            self.errorCode = errorCode
        }
    }

    public static func appendCollisionSuffix(fileName: String, index: Int) -> String {
        let ns = fileName as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        if !ext.isEmpty {
            return "\(base) (\(index)).\(ext)"
        }
        return "\(fileName) (\(index))"
    }

    public static func sha256Hex(of url: URL) throws -> (hex: String, bytes: Int64) {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else {
            throw NSError(domain: "MoveLookStorage", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Cannot open file for SHA-256"])
        }
        defer { close(fd) }
        var hasher = SHA256()
        var total: Int64 = 0
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = buf.withUnsafeMutableBytes { rawPtr -> Int in
                guard let base = rawPtr.baseAddress else { return -1 }
                return Darwin.read(fd, base, 64 * 1024)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw NSError(domain: "MoveLookStorage", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Read error during SHA-256"])
            }
            if n == 0 { break }
            buf.withUnsafeBytes { rawPtr in
                let slice = UnsafeRawBufferPointer(start: rawPtr.baseAddress, count: n)
                hasher.update(bufferPointer: slice)
            }
            total += Int64(n)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (hex, total)
    }

    public static func commitDocumentAndVerify(
        stagedURL: URL,
        fileName: String,
        subfolderName: String = "Documents",
        expectedBytes: Int64,
        expectedSha256Hex: String,
        documentsDirectory: URL,
        skipDuplicates: Bool = true
    ) -> CommitResult {
        let fm = FileManager.default
        let rootFolder = documentsDirectory.appendingPathComponent("MoveLook", isDirectory: true)
        let targetFolder = subfolderName.isEmpty
            ? rootFolder
            : rootFolder.appendingPathComponent(subfolderName, isDirectory: true)
        try? fm.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        let folderDisplay = subfolderName.isEmpty ? "Tệp · MoveLook" : "Tệp · MoveLook/\(subfolderName)"

        guard let (stagedSha, stagedBytes) = try? sha256Hex(of: stagedURL),
              (expectedBytes <= 0 || stagedBytes == expectedBytes),
              stagedSha.lowercased() == expectedSha256Hex.lowercased() else {
            return CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: folderDisplay,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "HASH_MISMATCH"
            )
        }

        let cleanName = fileName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseFileName = cleanName.isEmpty ? "file" : cleanName
        var candidate = targetFolder.appendingPathComponent(baseFileName)
        var idx = 1
        while fm.fileExists(atPath: candidate.path) {
            if let (existingSha, existingLen) = try? sha256Hex(of: candidate),
               existingLen == stagedBytes,
               existingSha.lowercased() == expectedSha256Hex.lowercased(),
               skipDuplicates {
                try? fm.removeItem(at: stagedURL)
                return CommitResult(
                    success: true,
                    isExistingDuplicate: true,
                    destinationURL: candidate,
                    targetReference: candidate.absoluteString,
                    actualFolder: folderDisplay,
                    verifiedBytes: existingLen,
                    readBackSha256Hex: existingSha,
                    errorCode: nil
                )
            }
            candidate = targetFolder.appendingPathComponent(appendCollisionSuffix(fileName: baseFileName, index: idx))
            idx += 1
        }

        do {
            try fm.moveItem(at: stagedURL, to: candidate)
            let fd = open(candidate.path, O_RDONLY)
            if fd >= 0 {
                _ = fsync(fd)
                close(fd)
            }
            let (readBackSha, readBackLen) = try sha256Hex(of: candidate)
            guard readBackLen == stagedBytes,
                  readBackSha.lowercased() == expectedSha256Hex.lowercased() else {
                try? fm.removeItem(at: candidate)
                return CommitResult(
                    success: false,
                    isExistingDuplicate: false,
                    destinationURL: nil,
                    actualFolder: folderDisplay,
                    verifiedBytes: readBackLen,
                    readBackSha256Hex: readBackSha,
                    errorCode: "HASH_MISMATCH"
                )
            }
            return CommitResult(
                success: true,
                isExistingDuplicate: false,
                destinationURL: candidate,
                targetReference: candidate.absoluteString,
                actualFolder: folderDisplay,
                verifiedBytes: readBackLen,
                readBackSha256Hex: readBackSha,
                errorCode: nil
            )
        } catch {
            return CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: folderDisplay,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
    }
}

// MARK: - Certificate-Pinned TLS 1.3 Client Parameters

public enum IOSTlsPinning {
    public static func makePinnedTlsParameters(expectedCertSha256Hex: String) -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_verify_block(
            tlsOptions.securityProtocolOptions,
            { _, trustRef, complete in
                let secTrust = sec_trust_copy_ref(trustRef).takeRetainedValue()
                guard let chainRef = SecTrustCopyCertificateChain(secTrust),
                      CFArrayGetCount(chainRef) > 0,
                      let rawPtr = CFArrayGetValueAtIndex(chainRef, 0) else {
                    complete(false)
                    return
                }
                let leaf = unsafeBitCast(rawPtr, to: SecCertificate.self)
                let der = SecCertificateCopyData(leaf) as Data
                let actualHex = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
                complete(actualHex.lowercased() == expectedCertSha256Hex.lowercased())
            },
            DispatchQueue.global(qos: .userInitiated)
        )
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 20
        tcpOptions.keepaliveInterval = 10
        tcpOptions.keepaliveCount = 4
        return NWParameters(tls: tlsOptions, tcp: tcpOptions)
    }
}
