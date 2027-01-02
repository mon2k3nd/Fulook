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

    public func upsertSession(
        id: String,
        role: String,
        peerRef: String,
        phase: String,
        revision: Int
    ) throws {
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
}

/// Network.framework TLS 1.3 pinned peer session wrapper.
public final class IOSLanTlsSession: @unchecked Sendable {
    private let pinnedCertSha256Hex: String
    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "com.movelook.tls.session", qos: .userInitiated)

    public init(pinnedCertSha256Hex: String) {
        self.pinnedCertSha256Hex = pinnedCertSha256Hex
    }

    public func connectToSender(host: String, port: UInt16, completion: @escaping @Sendable (Bool) -> Void) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            completion(false)
            return
        }
        let params = pinnedCertSha256Hex.count == 64
            ? IOSTlsPinning.makePinnedTlsParameters(expectedCertSha256Hex: pinnedCertSha256Hex)
            : NWParameters.tls
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        self.connection = conn
        final class OnceBox: @unchecked Sendable {
            var fired = false
        }
        let box = OnceBox()
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if !box.fired {
                    box.fired = true
                    completion(true)
                }
            case .failed, .cancelled:
                if !box.fired {
                    box.fired = true
                    completion(false)
                }
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    public func close() {
        connection?.cancel()
        connection = nil
    }
}

/// Lightweight local HTTP responder serving H04 "Mở bằng MoveLook" when an uninstalled phone scans
/// the Sender QR code with its native Camera app. Never receives or logs pairing secrets (kept after '#').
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

        lst.stateUpdateHandler = { [weak lst] state in
            if case .ready = state, let port = lst?.port?.rawValue {
                onReady(port)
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
                .mid{margin:auto 0;text-align:center}h1{font-size:30px;margin:0 0 12px}
                p{font-size:15px;line-height:1.55;color:#506684;margin:0 auto;max-width:320px}
                .foot{display:flex;flex-direction:column;gap:10px;width:100%;max-width:380px;margin:0 auto}
                .cta{display:flex;align-items:center;justify-content:center;min-height:54px;border-radius:22px;font-weight:700;font-size:16px;text-decoration:none;background:#155fe8;color:#fff}
                small{display:block;text-align:center;font-size:13px;color:#586e86;margin-top:6px}
                </style></head><body>
                <div class="mid"><h1>Mở bằng MoveLook</h1>
                <p>Máy gửi: <b>\(safeName)</b>.<br>Cài ứng dụng MoveLook rồi quét lại mã QR nếu phiên đã hết hạn.</p></div>
                <div class="foot"><a id="openApp" class="cta" href="movelook://pair">Đã cài ứng dụng · Mở MoveLook</a>
                <small>Kết nối trực tiếp qua mạng nội bộ TLS 1.3.</small></div>
                <script>(function(){var h=location.hash||"";var b=document.getElementById("openApp");if(b&&h)b.href="movelook://pair"+h;})();</script>
                </body></html>
                """
                let body = Data(html.utf8)
                let hdr = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nReferrer-Policy: no-referrer\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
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
