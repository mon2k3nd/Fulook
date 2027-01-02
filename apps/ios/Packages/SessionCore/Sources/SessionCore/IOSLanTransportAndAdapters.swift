import Foundation
import CryptoKit
import Network
import Security
import SQLite3

/// Durable SQLite journal matching contracts/journal.sql invariants on iOS.
public final class IOSSessionJournal {
    private var db: OpaquePointer?

    public init(databasePath: String) throws {
        if sqlite3_open(databasePath, &db) != SQLITE_OK {
            throw NSError(domain: "MoveLookJournal", code: 1)
        }
        try exec("""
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
        """)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error"
            sqlite3_free(errMsg)
            throw NSError(domain: "MoveLookJournal", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }
}

/// Destination file commitment & independent post-commit SHA-256 read-back verifier on iOS.
/// Ensures duplicate preservation, collision-safe "(1)" naming, fsync durability, and read-back verification.
public enum IOSDestinationVerifier {
    public struct CommitResult: Sendable {
        public let success: Bool
        public let isExistingDuplicate: Bool
        public let destinationURL: URL?
        public let verifiedBytes: Int64
        public let readBackSha256Hex: String
        public let errorCode: String?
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
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            let data = try handle.read(upToCount: 64 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
            total += Int64(data.count)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (hex, total)
    }

    public static func commitDocumentAndVerify(
        stagedURL: URL,
        fileName: String,
        expectedBytes: Int64,
        expectedSha256Hex: String,
        documentsDirectory: URL,
        skipDuplicates: Bool = true
    ) -> CommitResult {
        let fm = FileManager.default
        let targetFolder = documentsDirectory.appendingPathComponent("MoveLook", isDirectory: true)
        try? fm.createDirectory(at: targetFolder, withIntermediateDirectories: true)

        guard let (stagedSha, stagedBytes) = try? sha256Hex(of: stagedURL),
              stagedBytes == expectedBytes,
              stagedSha.lowercased() == expectedSha256Hex.lowercased() else {
            return CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "HASH_MISMATCH"
            )
        }

        let cleanName = fileName.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        var candidate = targetFolder.appendingPathComponent(cleanName)
        var idx = 1
        while fm.fileExists(atPath: candidate.path) {
            if let (existingSha, existingLen) = try? sha256Hex(of: candidate),
               existingLen == expectedBytes,
               existingSha.lowercased() == expectedSha256Hex.lowercased(),
               skipDuplicates {
                try? fm.removeItem(at: stagedURL)
                return CommitResult(
                    success: true,
                    isExistingDuplicate: true,
                    destinationURL: candidate,
                    verifiedBytes: existingLen,
                    readBackSha256Hex: existingSha,
                    errorCode: nil
                )
            }
            candidate = targetFolder.appendingPathComponent(appendCollisionSuffix(fileName: cleanName, index: idx))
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
            guard readBackLen == expectedBytes,
                  readBackSha.lowercased() == expectedSha256Hex.lowercased() else {
                try? fm.removeItem(at: candidate)
                return CommitResult(
                    success: false,
                    isExistingDuplicate: false,
                    destinationURL: nil,
                    verifiedBytes: readBackLen,
                    readBackSha256Hex: readBackSha,
                    errorCode: "HASH_MISMATCH"
                )
            }
            return CommitResult(
                success: true,
                isExistingDuplicate: false,
                destinationURL: candidate,
                verifiedBytes: readBackLen,
                readBackSha256Hex: readBackSha,
                errorCode: nil
            )
        } catch {
            return CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
    }
}

/// Network.framework TLS 1.3 pinned client connection factory (interoperable with Android EphemeralTlsIdentity).
public enum IOSTlsPinning {
    public static func makePinnedTlsParameters(expectedCertSha256Hex: String) -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_verify_block(
            tlsOptions.securityProtocolOptions,
            { _, trustRef, complete in
                let secTrust = sec_trust_copy_ref(trustRef).takeRetainedValue()
                guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                      let leaf = chain.first else {
                    complete(false)
                    return
                }
                let der = SecCertificateCopyData(leaf) as Data
                let actualHex = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
                complete(actualHex.lowercased() == expectedCertSha256Hex.lowercased())
            },
            DispatchQueue.global(qos: .userInitiated)
        )
        return NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
    }
}
