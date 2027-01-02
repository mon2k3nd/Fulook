import XCTest
import CryptoKit
@testable import SessionCore

final class SessionCoreTests: XCTestCase {
    func testMlCopyBridgeInvariants() {
        let resZero = MlCopyBridge.copyStream(length: 0, read: { _, _ in 0 }, write: { _, n in Int64(n) })
        XCTAssertEqual(resZero.status, 0)
        XCTAssertEqual(resZero.written, 0)

        let resNeg = MlCopyBridge.copyStream(length: -1, read: { _, _ in 0 }, write: { _, _ in 0 })
        XCTAssertEqual(resNeg.status, 1)

        let payload = Array("hello".utf8)
        var pos = 0
        let resCancel = MlCopyBridge.copyStream(
            length: 5,
            read: { buf, want in
                let n = min(want, payload.count - pos)
                for i in 0..<n { buf[i] = payload[pos + i] }
                pos += n
                return Int64(n)
            },
            write: { _, _ in 1 },
            shouldCancel: { written in written >= 2 }
        )
        XCTAssertEqual(resCancel.status, 5)
        XCTAssertEqual(resCancel.written, 2)
    }

    func testCollisionSuffixNeverOverwrites() {
        XCTAssertEqual(
            IOSDestinationVerifier.appendCollisionSuffix(fileName: "Lịch trình.pdf", index: 1),
            "Lịch trình (1).pdf"
        )
    }

    func testPairingTicketQrRoundtripAndChunkHeaderValidation() {
        let certHex = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let nonceHex = "fedcba9876543210fedcba9876543210"
        let sid = "ml31-crossplatform-sas-0001"
        let sas = PairingTicket.computeSasCode6Digits(certSha256Hex: certHex, sessionId: sid)
        XCTAssertEqual(sas.count, 7)
        XCTAssertEqual(sas, PairingTicket.computeSasCode6Digits(certSha256Hex: certHex.uppercased(), sessionId: sid))

        let ticket = PairingTicket(
            sessionId: sid,
            addresses: ["192.168.1.25", "172.20.10.1"],
            port: 45131,
            certSha256Hex: certHex,
            nonceHex: nonceHex,
            expiresAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000.0) + 120_000,
            senderName: "iPhone 15 Pro",
            senderOs: "iOS",
            onboardHttpPort: 45132
        )
        let qr = ticket.encodeQrString()
        XCTAssertTrue(qr.hasPrefix("http://192.168.1.25:45132/ml#"))
        XCTAssertFalse(qr.components(separatedBy: "#")[0].contains("?"))

        let parsed = PairingTicket.parseQrString(qr)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.sessionId, sid)
        XCTAssertEqual(parsed?.port, 45131)
        XCTAssertEqual(parsed?.certSha256Hex, certHex)
        XCTAssertEqual(parsed?.nonceHex, nonceHex)

        // Reject negative offset & oversized chunks > 4 MiB
        XCTAssertThrowsError(try IOSChunkHeader.parse(Data("""
        {"sid":"\(sid)","rev":1,"itemId":"x","idx":0,"off":-1,"len":10,"sha":"aa","total":100}
        """.utf8)))
        XCTAssertThrowsError(try IOSChunkHeader.parse(Data("""
        {"sid":"\(sid)","rev":1,"itemId":"x","idx":0,"off":0,"len":9999999,"sha":"aa","total":10000000}
        """.utf8)))
        XCTAssertThrowsError(try IOSChunkHeader.parse(Data("""
        {"sid":"\(sid)","rev":1,"itemId":"x","idx":0,"off":90,"len":20,"sha":"aa","total":100}
        """.utf8)))
    }

    func testLivePinnedTlsTransferMultiChunkFaultIsolationAndDestinationCommit() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("movelook_ios_tls_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let srcDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        let stageDir = tempRoot.appendingPathComponent("stage", isDirectory: true)
        let docsDir = tempRoot.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)

        let vcfBytes = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Nguyễn Văn A\r\nTEL:0901234567\r\nEND:VCARD\r\n".utf8)
        let pdfPayload = Data(("%PDF-1.7\n" + String(repeating: "MoveLookV31iOSRealTransferLine\n", count: 22_000) + "%%EOF").utf8) // > 680 KB -> 3 chunks

        let vcfURL = srcDir.appendingPathComponent("contact.vcf")
        let pdfURL = srcDir.appendingPathComponent("contract.pdf")
        try vcfBytes.write(to: vcfURL)
        try pdfPayload.write(to: pdfURL)

        let expectedVcfSha = SHA256.hash(data: vcfBytes).map { String(format: "%02x", $0) }.joined()
        let expectedPdfSha = SHA256.hash(data: pdfPayload).map { String(format: "%02x", $0) }.joined()

        let manifestItems: [TransferItemModel] = [
            TransferItemModel(id: "cnt_01", category: .contacts, displayName: "Nguyễn Văn A.vcf", relativePath: "Danh bạ", mimeType: "text/x-vcard", sizeBytes: Int64(vcfBytes.count)),
            TransferItemModel(id: "missing_02", category: .photos, displayName: "Deleted.jpg", relativePath: "DCIM", mimeType: "image/jpeg", sizeBytes: 250_000),
            TransferItemModel(id: "doc_03", category: .documents, displayName: "HopDong.pdf", relativePath: "Documents", mimeType: "application/pdf", sizeBytes: 120_000) // underestimated to test dynamic reconciliation!
        ]

        final class TestListener: IOSLanTransportListener, @unchecked Sendable {
            let lock = NSLock()
            let manifestExp: XCTestExpectation?
            let stagedExp: XCTestExpectation?
            let releasedExp: XCTestExpectation?
            let rejectedExp: XCTestExpectation?
            var stagedFiles: [String: (URL, String, Int64)] = [:]
            var sourceFailed: [String: String] = [:]

            init(
                manifestExp: XCTestExpectation? = nil,
                stagedExp: XCTestExpectation? = nil,
                releasedExp: XCTestExpectation? = nil,
                rejectedExp: XCTestExpectation? = nil
            ) {
                self.manifestExp = manifestExp
                self.stagedExp = stagedExp
                self.releasedExp = releasedExp
                self.rejectedExp = rejectedExp
            }

            func onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
            func onPairingRejected(errorCode: String) { rejectedExp?.fulfill() }
            func onManifestPageReceived(page: Int, items: [TransferItemModel]) {}
            func onManifestCompleted(totalItems: Int) { manifestExp?.fulfill() }
            func onPlanReceivedOnSender(selectedIds: [String], revision: Int) {}
            func onTransferProgress(
                activeCategory: DataCategory,
                categoryDoneItems: Int,
                categoryTotalItems: Int,
                ackedBytes: Int64,
                totalBytes: Int64,
                durableItemsCount: Int,
                goodputBytesPerSec: Double
            ) {}
            func onItemStagedOnReceiver(item: TransferItemModel, stagedFileURL: URL, expectedSha256Hex: String, revision: Int) {
                lock.lock()
                stagedFiles[item.id] = (stagedFileURL, expectedSha256Hex, item.sizeBytes)
                lock.unlock()
            }
            func onItemSourceFailedOnReceiver(itemId: String, reasonCode: String, revision: Int) {
                lock.lock()
                sourceFailed[itemId] = reasonCode
                lock.unlock()
            }
            func onAllChunksStagedOnReceiver(revision: Int) { stagedExp?.fulfill() }
            func onSourceReleasedOnSender(sentBytes: Int64) { releasedExp?.fulfill() }
            func onRemotePaused(_ paused: Bool) {}
            func onRemoteCancelled() {}
            func onTransportDisconnected(errorCode: String) { rejectedExp?.fulfill() }
        }

        let manifestExp = expectation(description: "Manifest received")
        let stagedExp = expectation(description: "Chunks staged")
        let releasedExp = expectation(description: "Sender released")
        let replayRejectedExp = expectation(description: "Replay rejected")

        let senderEngine = IOSLanTlsTransportEngine()
        let receiverEngine = IOSLanTlsTransportEngine()
        let replayEngine = IOSLanTlsTransportEngine()
        defer {
            senderEngine.closeQuietly()
            receiverEngine.closeQuietly()
            replayEngine.closeQuietly()
        }

        let senderListener = TestListener(releasedExp: releasedExp)
        let receiverListener = TestListener(manifestExp: manifestExp, stagedExp: stagedExp)

        let ticket = try senderEngine.startSenderServer(
            sessionId: "ml31-ios-live-tls-test-0001",
            senderName: "iPhone Sender",
            senderPlatform: .ios,
            bindLoopbackOnlyForTest: true,
            manifestProvider: { manifestItems },
            sourceFileProvider: { item in
                switch item.id {
                case "cnt_01": return (vcfURL, false)
                case "doc_03": return (pdfURL, false)
                default:
                    throw NSError(domain: "Test", code: 404, userInfo: [NSLocalizedDescriptionKey: "Deleted"])
                }
            },
            listener: senderListener
        )

        let journal = try IOSSessionJournal(databasePath: tempRoot.appendingPathComponent("test.sqlite").path)
        try journal.upsertSession(id: ticket.sessionId, role: "receive", peerRef: "iPhone Sender", phase: "run", revision: 2)
        for item in manifestItems {
            journal.registerPlannedItem(sessionId: ticket.sessionId, revision: 2, itemId: item.id, kind: item.category.iconName, sourceRef: item.id, expectedBytes: item.sizeBytes)
        }

        receiverEngine.connectReceiverToSender(
            ticket: ticket,
            receiverName: "iPhone Receiver",
            receiverPlatform: .ios,
            stagingFileProvider: { id in stageDir.appendingPathComponent("\(id).part") },
            onChunkDurableRecord: { rev, id, idx, off, len, digest in
                journal.recordDurableChunk(sessionId: ticket.sessionId, revision: rev, itemId: id, chunkIdx: idx, offsetBytes: off, lengthBytes: len, digest: digest)
            },
            listener: receiverListener
        )

        wait(for: [manifestExp], timeout: 10.0)

        // Second attacker scan of same one-time ticket must be rejected!
        replayEngine.connectReceiverToSender(
            ticket: ticket,
            receiverName: "Intruder",
            receiverPlatform: .android,
            stagingFileProvider: { id in stageDir.appendingPathComponent("bad_\(id).part") },
            onChunkDurableRecord: { _, _, _, _, _, _ in },
            listener: TestListener(rejectedExp: replayRejectedExp)
        )
        wait(for: [replayRejectedExp], timeout: 6.0)

        // Approve all 3 items: cnt_01 and doc_03 must succeed while missing_02 reports SOURCE_CHANGED without dropping TLS!
        receiverEngine.sendApprovedPlanFromReceiver(
            sessionId: ticket.sessionId,
            revision: 2,
            selectedIds: manifestItems.map(\.id)
        )
        wait(for: [stagedExp], timeout: 15.0)

        XCTAssertEqual(receiverListener.sourceFailed["missing_02"], "SOURCE_CHANGED")
        XCTAssertEqual(receiverListener.stagedFiles["cnt_01"]?.1, expectedVcfSha)
        XCTAssertEqual(receiverListener.stagedFiles["doc_03"]?.1, expectedPdfSha)
        XCTAssertEqual(receiverListener.stagedFiles["doc_03"]?.2, Int64(pdfPayload.count))

        // Commit doc_03 to MoveLook/Documents and verify SHA-256 read-back + duplicate detection!
        if let docStaged = receiverListener.stagedFiles["doc_03"] {
            let commit1 = IOSDestinationVerifier.commitDocumentAndVerify(
                stagedURL: docStaged.0,
                fileName: "HopDong.pdf",
                subfolderName: "Documents",
                expectedBytes: docStaged.2,
                expectedSha256Hex: docStaged.1,
                documentsDirectory: docsDir
            )
            XCTAssertTrue(commit1.success)
            XCTAssertFalse(commit1.isExistingDuplicate)
            XCTAssertEqual(commit1.readBackSha256Hex, expectedPdfSha)

            // Re-committing identical bytes -> flagged as existing duplicate without duplicating file!
            let dupStage = stageDir.appendingPathComponent("dup.part")
            try pdfPayload.write(to: dupStage)
            let commitDup = IOSDestinationVerifier.commitDocumentAndVerify(
                stagedURL: dupStage,
                fileName: "HopDong.pdf",
                subfolderName: "Documents",
                expectedBytes: Int64(pdfPayload.count),
                expectedSha256Hex: expectedPdfSha,
                documentsDirectory: docsDir
            )
            XCTAssertTrue(commitDup.success)
            XCTAssertTrue(commitDup.isExistingDuplicate)
        }

        receiverEngine.sendSourceReleaseFromReceiver(sessionId: ticket.sessionId, revision: 2)
        wait(for: [releasedExp], timeout: 6.0)
    }

    func testChunkLevelResumeWithPrefixShaAndCreditWindowBackpressure() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("movelook_ios_resume_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 5.55 MB (> 21 chunks -> exercises 16-chunk ChunkCreditGate & batched 4 MiB fsync!)
        var fullBytes = [UInt8](repeating: 0, count: 5_550_000)
        for i in 0..<fullBytes.count {
            fullBytes[i] = UInt8((i * 31 + 17) & 0xFF)
        }
        let fullData = Data(fullBytes)
        let expectedFullSha = SHA256.hash(data: fullData).map { String(format: "%02x", $0) }.joined()

        let srcURL = tempRoot.appendingPathComponent("source_4k.mp4")
        try fullData.write(to: srcURL)

        let alignedPrefix = 6 * PairingTicket.defaultChunkSize // 1.5 MiB durable
        let partURL = tempRoot.appendingPathComponent("vid_resume_01.part")
        // Pre-populate 6 complete chunks + 9,999 unaligned trailing bytes from a mid-chunk disconnect
        try fullData.subdata(in: 0..<(alignedPrefix + 9_999)).write(to: partURL)

        let videoItem = TransferItemModel(
            id: "vid_resume_01",
            category: .videos,
            displayName: "4K_Clip.mp4",
            relativePath: "Movies",
            mimeType: "video/quicktime",
            sizeBytes: Int64(fullData.count)
        )

        final class ResumeTestListener: IOSLanTransportListener, @unchecked Sendable {
            let lock = NSLock()
            let manifestExp: XCTestExpectation
            let stagedExp: XCTestExpectation
            var lastAckedBytes: Int64 = 0
            var stagedSha: String = ""

            init(manifestExp: XCTestExpectation, stagedExp: XCTestExpectation) {
                self.manifestExp = manifestExp
                self.stagedExp = stagedExp
            }

            func onPeerAuthenticated(peerName: String, peerPlatform: PlatformKind) {}
            func onPairingRejected(errorCode: String) {}
            func onManifestPageReceived(page: Int, items: [TransferItemModel]) {}
            func onManifestCompleted(totalItems: Int) { manifestExp.fulfill() }
            func onPlanReceivedOnSender(selectedIds: [String], revision: Int) {}
            func onTransferProgress(
                activeCategory: DataCategory,
                categoryDoneItems: Int,
                categoryTotalItems: Int,
                ackedBytes: Int64,
                totalBytes: Int64,
                durableItemsCount: Int,
                goodputBytesPerSec: Double
            ) {
                lock.lock()
                lastAckedBytes = ackedBytes
                lock.unlock()
            }
            func onItemStagedOnReceiver(item: TransferItemModel, stagedFileURL: URL, expectedSha256Hex: String, revision: Int) {
                if let (sha, _) = try? IOSDestinationVerifier.sha256Hex(of: stagedFileURL) {
                    lock.lock()
                    stagedSha = sha
                    lock.unlock()
                }
            }
            func onAllChunksStagedOnReceiver(revision: Int) { stagedExp.fulfill() }
            func onSourceReleasedOnSender(sentBytes: Int64) {}
            func onRemotePaused(_ paused: Bool) {}
            func onRemoteCancelled() {}
            func onTransportDisconnected(errorCode: String) {}
        }

        let manifestExp = expectation(description: "Resume manifest")
        let stagedExp = expectation(description: "Resume staged")

        let senderEngine = IOSLanTlsTransportEngine()
        let receiverEngine = IOSLanTlsTransportEngine()
        defer {
            senderEngine.closeQuietly()
            receiverEngine.closeQuietly()
        }

        let noopExp1 = XCTestExpectation(description: "noop1")
        let noopExp2 = XCTestExpectation(description: "noop2")
        let senderListener = ResumeTestListener(manifestExp: noopExp1, stagedExp: noopExp2)
        let receiverListener = ResumeTestListener(manifestExp: manifestExp, stagedExp: stagedExp)

        let ticket = try senderEngine.startSenderServer(
            sessionId: "ml31-ios-chunk-resume-0001",
            senderName: "iPhone Sender",
            senderPlatform: .ios,
            bindLoopbackOnlyForTest: true,
            manifestProvider: { [videoItem] },
            sourceFileProvider: { _ in (srcURL, false) },
            listener: senderListener
        )

        final class FirstChunkBox: @unchecked Sendable {
            let lock = NSLock()
            var firstIdx: Int? = nil
        }
        let chunkBox = FirstChunkBox()

        receiverEngine.connectReceiverToSender(
            ticket: ticket,
            receiverName: "iPhone Receiver",
            receiverPlatform: .ios,
            stagingFileProvider: { _ in partURL },
            onChunkDurableRecord: { _, _, idx, _, len, _ in
                if len > 0 {
                    chunkBox.lock.lock()
                    if chunkBox.firstIdx == nil { chunkBox.firstIdx = idx }
                    chunkBox.lock.unlock()
                }
            },
            listener: receiverListener
        )

        wait(for: [manifestExp], timeout: 10.0)

        receiverEngine.sendApprovedPlanFromReceiver(
            sessionId: ticket.sessionId,
            revision: 3,
            selectedIds: [videoItem.id],
            resumeOffsets: [videoItem.id: Int64(alignedPrefix)],
            priorCommittedBytes: 500_000,
            priorCommittedCount: 2,
            priorCategoryDone: [.photos: 2]
        )

        wait(for: [stagedExp], timeout: 15.0)
        XCTAssertEqual(receiverListener.stagedSha, expectedFullSha)
        let finalSize = ((try? fm.attributesOfItem(atPath: partURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        XCTAssertEqual(finalSize, Int64(fullData.count))
        XCTAssertEqual(receiverListener.lastAckedBytes, 500_000 + Int64(fullData.count))
        XCTAssertGreaterThanOrEqual(chunkBox.firstIdx ?? -1, 6)
    }
}
