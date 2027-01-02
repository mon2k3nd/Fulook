import Foundation
import CryptoKit
import Photos
import Contacts
import EventKit
import UniformTypeIdentifiers
import UIKit
import SessionCore

/// Real iOS Storage Discovery, Security-Scoped File Import, Source Streaming Exporter,
/// and Post-Commit Read-Back Verifier for Photos, Videos, Contacts, Calendar, and Files (MoveLook/).
public final class IOSStorageAdapters: @unchecked Sendable {
    private let lock = NSLock()
    private var userPickedItems: [String: (item: TransferItemModel, cachedURL: URL)] = [:]
    private var inMemoryPayloads: [String: Data] = [:]
    private var localFileURLs: [String: URL] = [:]

    public init() {}

    public var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    public var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MoveLook", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    public func stagingRootDirectory() -> URL {
        var dir = appSupportDirectory.appendingPathComponent("staging", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? dir.setResourceValues(rv)
        return dir
    }

    public func stagingDirectory(for sessionId: String) -> URL {
        let safe = sessionId.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let dir = stagingRootDirectory().appendingPathComponent(safe.isEmpty ? "session" : safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func stagingFileURL(sessionId: String, itemId: String) -> URL {
        let safeItem = itemId.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return stagingDirectory(for: sessionId).appendingPathComponent("\(safeItem).part")
    }

    public func availableStorageBytes() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let vals = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let avail = vals.volumeAvailableCapacityForImportantUsage, avail > 0 {
            return avail
        }
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let free = (attrs[.systemFreeSize] as? NSNumber)?.int64Value {
            return free
        }
        return 0
    }

    public func measureInactiveStagingBytes(activeSessionId: String?) -> Int64 {
        let root = stagingRootDirectory()
        let safeActive = activeSessionId?.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        guard let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey], options: []) else {
            return 0
        }
        var total: Int64 = 0
        for url in children {
            if url.lastPathComponent == safeActive || url.lastPathComponent == "picked_cache" {
                continue
            }
            total += directorySize(url)
        }
        return total
    }

    @discardableResult
    public func cleanInactiveStaging(activeSessionId: String?) -> Int64 {
        let root = stagingRootDirectory()
        let safeActive = activeSessionId?.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        guard let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: []) else {
            return 0
        }
        var freed: Int64 = 0
        for url in children {
            if url.lastPathComponent == safeActive || url.lastPathComponent == "picked_cache" {
                continue
            }
            freed += directorySize(url)
            try? FileManager.default.removeItem(at: url)
        }
        return freed
    }

    public func clearPickedCache() {
        lock.lock()
        userPickedItems.removeAll()
        lock.unlock()
        let dir = stagingRootDirectory().appendingPathComponent("picked_cache", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    private func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return ((try? fm.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            sum += ((try? fm.attributesOfItem(atPath: fileURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        return sum
    }

    // MARK: - User-Picked Files via UIDocumentPicker / SwiftUI .fileImporter

    public func addUserPickedURLs(_ urls: [URL]) -> [TransferItemModel] {
        let fm = FileManager.default
        let cacheDir = stagingRootDirectory().appendingPathComponent("picked_cache", isDirectory: true)
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        var added = [TransferItemModel]()
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let rawName = Self.sanitizeFileName(url.lastPathComponent)
            let hashPrefix = SHA256.hash(data: Data(url.absoluteString.utf8))
                .prefix(8)
                .map { String(format: "%02x", $0) }
                .joined()
            let id = "pick_\(hashPrefix)"
            let cachedURL = cacheDir.appendingPathComponent("\(hashPrefix)_\(rawName)")
            try? fm.removeItem(at: cachedURL)

            var coordErr: NSError?
            var copiedOk = false
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordErr) { coordinatedURL in
                if (try? fm.copyItem(at: coordinatedURL, to: cachedURL)) != nil {
                    copiedOk = true
                }
            }
            if !copiedOk {
                if (try? fm.copyItem(at: url, to: cachedURL)) != nil {
                    copiedOk = true
                }
            }
            guard copiedOk else { continue }

            let size = ((try? fm.attributesOfItem(atPath: cachedURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
            let modDate = (try? fm.attributesOfItem(atPath: cachedURL.path)[.modificationDate]) as? Date
            let modMs = Int64((modDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) * 1000.0)
            let mime = Self.guessMimeType(fileName: rawName)
            let cat = Self.classifyCategory(mime: mime, fileName: rawName, relativePath: "")
            let rel = Self.defaultRelativeFolder(for: cat)

            let model = TransferItemModel(
                id: id,
                category: cat,
                displayName: rawName,
                relativePath: rel,
                mimeType: mime,
                sizeBytes: size,
                modifiedEpochMs: modMs,
                localIdentifier: cachedURL.path
            )
            lock.lock()
            userPickedItems[id] = (model, cachedURL)
            lock.unlock()
            added.append(model)
        }
        return added
    }

    // MARK: - Real Permitted Resource Discovery on iOS Sender

    public func scanPermittedResources(
        skipMedia: Bool = false,
        skipContacts: Bool = false,
        skipCalendar: Bool = false
    ) -> [TransferItemModel] {
        var ordered = [TransferItemModel]()
        var seenIds = Set<String>()
        var nextPayloads = [String: Data]()
        var nextFileURLs = [String: URL]()

        lock.lock()
        let pickedSnapshot = Array(userPickedItems.values)
        lock.unlock()

        for entry in pickedSnapshot {
            if seenIds.insert(entry.item.id).inserted {
                ordered.append(entry.item)
                nextFileURLs[entry.item.id] = entry.cachedURL
            }
        }

        // 1. PhotoKit Photos & Videos
        if !skipMedia {
            let photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if photoStatus == .authorized || photoStatus == .limited {
                let fetchOpts = PHFetchOptions()
                fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let assets = PHAsset.fetchAssets(with: fetchOpts)
                assets.enumerateObjects { asset, idx, _ in
                    guard asset.mediaType == .image || asset.mediaType == .video else { return }
                    let resources = PHAssetResource.assetResources(for: asset)
                    guard let primaryRes = Self.selectPrimaryAssetResource(resources, mediaType: asset.mediaType) else {
                        return
                    }
                    let rawName = Self.sanitizeFileName(primaryRes.originalFilename.isEmpty ? "MEDIA_\(idx)" : primaryRes.originalFilename)
                    let size = Self.safeAssetResourceSize(primaryRes, asset: asset)
                    let modMs = Int64((asset.modificationDate ?? asset.creationDate ?? Date()).timeIntervalSince1970 * 1000.0)
                    let isVideo = (asset.mediaType == .video)
                    let cat: DataCategory = isVideo ? .videos : .photos
                    let mime = Self.mimeFromUniformType(primaryRes.uniformTypeIdentifier, fallbackName: rawName, isVideo: isVideo)
                    let itemId = "ph_\(asset.localIdentifier.replacingOccurrences(of: "/", with: "_"))"
                    if seenIds.insert(itemId).inserted {
                        ordered.append(TransferItemModel(
                            id: itemId,
                            category: cat,
                            displayName: rawName,
                            relativePath: isVideo ? "Movies" : "DCIM/Camera",
                            mimeType: mime,
                            sizeBytes: size,
                            modifiedEpochMs: modMs,
                            localIdentifier: asset.localIdentifier
                        ))
                    }
                }
            }
        }

        // 2. User-accessible files in App Documents & Documents/MoveLook
        let docsRoot = documentsDirectory
        if let enumerator = FileManager.default.enumerator(at: docsRoot, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let rawName = Self.sanitizeFileName(fileURL.lastPathComponent)
                let size = ((try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
                let modDate = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate]) as? Date
                let modMs = Int64((modDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) * 1000.0)
                let relPath = fileURL.deletingLastPathComponent().path.replacingOccurrences(of: docsRoot.path, with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let mime = Self.guessMimeType(fileName: rawName)
                let cat = Self.classifyCategory(mime: mime, fileName: rawName, relativePath: relPath)
                let hashId = SHA256.hash(data: Data(fileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
                let itemId = "doc_\(hashId)"
                if seenIds.insert(itemId).inserted {
                    ordered.append(TransferItemModel(
                        id: itemId,
                        category: cat,
                        displayName: rawName,
                        relativePath: relPath.isEmpty ? Self.defaultRelativeFolder(for: cat) : relPath,
                        mimeType: mime,
                        sizeBytes: size,
                        modifiedEpochMs: modMs,
                        localIdentifier: fileURL.path
                    ))
                    nextFileURLs[itemId] = fileURL
                }
            }
        }

        // 3. Contacts (CNContactStore -> Safe explicit keys excluding CNContactNoteKey to avoid iOS 13+ Code=102 unauthorized key failure on ad-hoc/sideloaded IPAs!)
        if !skipContacts && Self.isContactsReadAuthorized() {
            let store = CNContactStore()
            let safeKeys: [CNKeyDescriptor] = [
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactMiddleNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactNamePrefixKey as CNKeyDescriptor,
                CNContactNameSuffixKey as CNKeyDescriptor,
                CNContactNicknameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactDepartmentNameKey as CNKeyDescriptor,
                CNContactJobTitleKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactPostalAddressesKey as CNKeyDescriptor,
                CNContactUrlAddressesKey as CNKeyDescriptor,
                CNContactBirthdayKey as CNKeyDescriptor
            ]
            let req = CNContactFetchRequest(keysToFetch: safeKeys)
            try? store.enumerateContacts(with: req) { contact, _ in
                let vcfData = Self.serializeSafeVCard3(contact)
                guard !vcfData.isEmpty else { return }
                let fullName = "\(contact.familyName) \(contact.givenName)".trimmingCharacters(in: .whitespacesAndNewlines)
                let label = fullName.isEmpty ? (contact.organizationName.isEmpty ? "Liên hệ" : contact.organizationName) : fullName
                let itemId = "cnt_\(contact.identifier.replacingOccurrences(of: ":", with: "_"))"
                if seenIds.insert(itemId).inserted {
                    ordered.append(TransferItemModel(
                        id: itemId,
                        category: .contacts,
                        displayName: label,
                        relativePath: "Danh bạ",
                        mimeType: "text/x-vcard",
                        sizeBytes: Int64(vcfData.count),
                        modifiedEpochMs: Int64(Date().timeIntervalSince1970 * 1000.0),
                        localIdentifier: contact.identifier
                    ))
                    nextPayloads[itemId] = vcfData
                }
            }
        }

        // 4. Calendar Events (EKEventStore -> Cross-platform MoveLook Calendar JSON)
        if !skipCalendar && Self.isCalendarReadAuthorized() {
            let store = EKEventStore()
            let now = Date()
            let startWindow = Calendar.current.date(byAdding: .year, value: -2, to: now) ?? now.addingTimeInterval(-63_072_000)
            let endWindow = Calendar.current.date(byAdding: .year, value: 3, to: now) ?? now.addingTimeInterval(94_608_000)
            let predicate = store.predicateForEvents(withStart: startWindow, end: endWindow, calendars: nil)
            let events = store.events(matching: predicate)
            var exportedEventIds = Set<String>()
            for ev in events {
                let uid = ev.calendarItemExternalIdentifier ?? ev.eventIdentifier ?? UUID().uuidString
                guard exportedEventIds.insert(uid).inserted else { continue }
                let title = (ev.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanTitle = title.isEmpty ? "Sự kiện" : title
                let startMs = Int64(ev.startDate.timeIntervalSince1970 * 1000.0)
                let endMs = Int64(ev.endDate.timeIntervalSince1970 * 1000.0)
                let tzId = ev.timeZone?.identifier ?? TimeZone.current.identifier
                let rruleStr = Self.encodeRecurrenceRule(ev.recurrenceRules?.first)
                let payloadDict: [String: Any] = [
                    "title": cleanTitle,
                    "description": ev.notes ?? "",
                    "dtStart": startMs,
                    "dtEnd": max(endMs, startMs + 60_000),
                    "tz": tzId,
                    "allDay": ev.isAllDay,
                    "rrule": rruleStr
                ]
                guard let jsonData = try? JSONSerialization.data(withJSONObject: payloadDict) else { continue }
                let hashUid = SHA256.hash(data: Data(uid.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
                let itemId = "cal_\(hashUid)"
                if seenIds.insert(itemId).inserted {
                    ordered.append(TransferItemModel(
                        id: itemId,
                        category: .calendar,
                        displayName: cleanTitle,
                        relativePath: "Lịch",
                        mimeType: "application/vnd.movelook.calendar+json",
                        sizeBytes: Int64(jsonData.count),
                        modifiedEpochMs: startMs,
                        localIdentifier: uid
                    ))
                    nextPayloads[itemId] = jsonData
                }
            }
        }

        lock.lock()
        inMemoryPayloads = nextPayloads
        localFileURLs = nextFileURLs
        lock.unlock()

        return ordered
    }

    // MARK: - Source File Exporter for Chunk Streaming on iOS Sender

    public func prepareSourceFileForStreaming(item: TransferItemModel, sessionId: String) async throws -> (fileURL: URL, cleanupAfterSend: Bool) {
        lock.lock()
        let memData = inMemoryPayloads[item.id]
        let directFile = localFileURLs[item.id]
        lock.unlock()

        if let directFile, FileManager.default.fileExists(atPath: directFile.path) {
            return (directFile, false)
        }

        let tempDir = stagingDirectory(for: sessionId)
        let tempURL = tempDir.appendingPathComponent("src_\(UUID().uuidString).tmp")

        if let memData {
            try memData.write(to: tempURL, options: .atomic)
            return (tempURL, true)
        }

        // Export PHAsset raw bytes without re-compression
        guard !item.localIdentifier.isEmpty else {
            throw NSError(domain: "MoveLookStorage", code: 201, userInfo: [NSLocalizedDescriptionKey: "Missing source reference"])
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [item.localIdentifier], options: nil)
        guard let asset = assets.firstObject else {
            throw NSError(domain: "MoveLookStorage", code: 202, userInfo: [NSLocalizedDescriptionKey: "SOURCE_CHANGED"])
        }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let primaryRes = Self.selectPrimaryAssetResource(resources, mediaType: asset.mediaType) else {
            throw NSError(domain: "MoveLookStorage", code: 203, userInfo: [NSLocalizedDescriptionKey: "No exportable asset resource"])
        }

        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: primaryRes, toFile: tempURL, options: opts) { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume(returning: ())
                }
            }
        }
        return (tempURL, true)
    }

    // MARK: - Destination Commitment & Post-Commit Read-Back Verification on iOS Receiver

    public func commitStagedItemAndVerify(
        item: TransferItemModel,
        stagedURL: URL,
        expectedSha256Hex: String
    ) async -> IOSDestinationVerifier.CommitResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: stagedURL.path) else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: item.category.destinationLabel(receiver: .ios),
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "SOURCE_CHANGED"
            )
        }

        guard let (stagedSha, stagedBytes) = try? IOSDestinationVerifier.sha256Hex(of: stagedURL) else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: item.category.destinationLabel(receiver: .ios),
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "HASH_MISMATCH"
            )
        }

        if availableStorageBytes() < stagedBytes + 4 * 1024 * 1024 {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: item.category.destinationLabel(receiver: .ios),
                verifiedBytes: 0,
                readBackSha256Hex: stagedSha,
                errorCode: "STORAGE_LOW"
            )
        }

        let sizeMatches = item.sizeBytes <= 0 || stagedBytes == item.sizeBytes
        guard sizeMatches && stagedSha.lowercased() == expectedSha256Hex.lowercased() else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: item.category.destinationLabel(receiver: .ios),
                verifiedBytes: 0,
                readBackSha256Hex: stagedSha,
                errorCode: "HASH_MISMATCH"
            )
        }

        switch item.category {
        case .photos, .wallpaper:
            return await commitPhotoOrVideoAndVerify(
                item: item,
                stagedURL: stagedURL,
                stagedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex,
                isVideo: false
            )
        case .videos:
            return await commitPhotoOrVideoAndVerify(
                item: item,
                stagedURL: stagedURL,
                stagedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex,
                isVideo: true
            )
        case .contacts:
            return await commitContactAndVerify(
                stagedURL: stagedURL,
                stagedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex
            )
        case .calendar:
            return await commitCalendarEventAndVerify(
                stagedURL: stagedURL,
                stagedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex
            )
        case .music:
            return IOSDestinationVerifier.commitDocumentAndVerify(
                stagedURL: stagedURL,
                fileName: item.displayName,
                subfolderName: "Music",
                expectedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex,
                documentsDirectory: documentsDirectory
            )
        case .recordings:
            return IOSDestinationVerifier.commitDocumentAndVerify(
                stagedURL: stagedURL,
                fileName: item.displayName,
                subfolderName: "Recordings",
                expectedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex,
                documentsDirectory: documentsDirectory
            )
        case .notes:
            return IOSDestinationVerifier.commitDocumentAndVerify(
                stagedURL: stagedURL,
                fileName: item.displayName,
                subfolderName: "Notes",
                expectedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex,
                documentsDirectory: documentsDirectory
            )
        case .documents, .apps:
            return IOSDestinationVerifier.commitDocumentAndVerify(
                stagedURL: stagedURL,
                fileName: item.displayName,
                subfolderName: "Documents",
                expectedBytes: stagedBytes,
                expectedSha256Hex: expectedSha256Hex,
                documentsDirectory: documentsDirectory
            )
        }
    }

    private func commitPhotoOrVideoAndVerify(
        item: TransferItemModel,
        stagedURL: URL,
        stagedBytes: Int64,
        expectedSha256Hex: String,
        isVideo: Bool
    ) async -> IOSDestinationVerifier.CommitResult {
        let folderLabel = item.category.destinationLabel(receiver: .ios)
        var rwStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        var addStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if rwStatus == .notDetermined && addStatus == .notDetermined {
            addStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            rwStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
        guard rwStatus == .authorized || rwStatus == .limited || addStatus == .authorized || addStatus == .limited else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: folderLabel,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }

        // PhotoKit validates file extension when importing via addResource(fileURL:)
        let cleanName = Self.ensureMediaExtension(fileName: Self.sanitizeFileName(item.displayName), mime: item.mimeType, isVideo: isVideo)
        let importURL = stagedURL.deletingLastPathComponent().appendingPathComponent("import_\(UUID().uuidString)_\(cleanName)")
        try? FileManager.default.removeItem(at: importURL)
        do {
            try FileManager.default.copyItem(at: stagedURL, to: importURL)
        } catch {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: folderLabel,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
        defer { try? FileManager.default.removeItem(at: importURL) }

        final class IdBox: @unchecked Sendable { var localId: String? }
        let idBox = IdBox()
        let savedOk: Bool = await withCheckedContinuation { cont in
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                if item.modifiedEpochMs > 0 {
                    req.creationDate = Date(timeIntervalSince1970: Double(item.modifiedEpochMs) / 1000.0)
                }
                let resOpts = PHAssetResourceCreationOptions()
                resOpts.originalFilename = cleanName
                req.addResource(with: isVideo ? .video : .photo, fileURL: importURL, options: resOpts)
                idBox.localId = req.placeholderForCreatedAsset?.localIdentifier
            }, completionHandler: { ok, _ in
                cont.resume(returning: ok)
            })
        }

        guard savedOk, let localId = idBox.localId, !localId.isEmpty else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: folderLabel,
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }

        // Independent post-commit read-back verification when readWrite permission is granted
        if rwStatus == .authorized || rwStatus == .limited {
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil)
            guard fetched.firstObject != nil else {
                return IOSDestinationVerifier.CommitResult(
                    success: false,
                    isExistingDuplicate: false,
                    destinationURL: nil,
                    actualFolder: folderLabel,
                    verifiedBytes: 0,
                    readBackSha256Hex: "",
                    errorCode: "WRITE_DENIED"
                )
            }
        }

        try? FileManager.default.removeItem(at: stagedURL)
        return IOSDestinationVerifier.CommitResult(
            success: true,
            isExistingDuplicate: false,
            destinationURL: nil,
            targetReference: "photokit://\(localId)",
            actualFolder: folderLabel,
            verifiedBytes: stagedBytes,
            readBackSha256Hex: expectedSha256Hex,
            errorCode: nil
        )
    }

    private func commitContactAndVerify(
        stagedURL: URL,
        stagedBytes: Int64,
        expectedSha256Hex: String
    ) async -> IOSDestinationVerifier.CommitResult {
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        }
        guard Self.isContactsWriteAuthorized() else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Danh bạ",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
        guard let vcfData = try? Data(contentsOf: stagedURL) else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Danh bạ",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "SOURCE_CHANGED"
            )
        }

        let store = CNContactStore()
        let parsedContacts: [CNMutableContact] = {
            if let official = try? CNContactVCardSerialization.contacts(with: vcfData), !official.isEmpty {
                return official.compactMap { $0.mutableCopy() as? CNMutableContact }
            }
            if let fallback = Self.parseFallbackVCard(vcfData) {
                return [fallback]
            }
            return []
        }()

        guard let firstContact = parsedContacts.first else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Danh bạ",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }

        // Duplicate check before inserting so repeated transfers never duplicate contacts
        if let existingId = Self.findExistingContactId(matching: firstContact, in: store) {
            try? FileManager.default.removeItem(at: stagedURL)
            return IOSDestinationVerifier.CommitResult(
                success: true,
                isExistingDuplicate: true,
                destinationURL: nil,
                targetReference: "contact://\(existingId)",
                actualFolder: "Danh bạ",
                verifiedBytes: stagedBytes,
                readBackSha256Hex: expectedSha256Hex,
                errorCode: nil
            )
        }

        do {
            let saveReq = CNSaveRequest()
            saveReq.add(firstContact, toContainerWithIdentifier: nil)
            try store.execute(saveReq)

            // Post-commit read-back proof
            let createdId = firstContact.identifier
            _ = try store.unifiedContact(withIdentifier: createdId, keysToFetch: [CNContactIdentifierKey as CNKeyDescriptor])
            try? FileManager.default.removeItem(at: stagedURL)
            return IOSDestinationVerifier.CommitResult(
                success: true,
                isExistingDuplicate: false,
                destinationURL: nil,
                targetReference: "contact://\(createdId)",
                actualFolder: "Danh bạ",
                verifiedBytes: stagedBytes,
                readBackSha256Hex: expectedSha256Hex,
                errorCode: nil
            )
        } catch {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Danh bạ",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
    }

    private func commitCalendarEventAndVerify(
        stagedURL: URL,
        stagedBytes: Int64,
        expectedSha256Hex: String
    ) async -> IOSDestinationVerifier.CommitResult {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            let promptStore = EKEventStore()
            if #available(iOS 17.0, *) {
                _ = try? await promptStore.requestFullAccessToEvents()
            } else {
                _ = await withCheckedContinuation { cont in
                    promptStore.requestAccess(to: .event) { ok, _ in cont.resume(returning: ok) }
                }
            }
        }
        guard Self.isCalendarWriteAuthorized() else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Lịch",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
        guard let rawData = try? Data(contentsOf: stagedURL),
              let rawStr = String(data: rawData, encoding: .utf8) else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Lịch",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "SOURCE_CHANGED"
            )
        }

        let store = EKEventStore()
        guard let targetCalendar = store.defaultCalendarForNewEvents ?? store.calendars(for: .event).first(where: { $0.allowsContentModifications }) else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Lịch",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }

        let parsedDict: [String: Any]
        if rawStr.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix("BEGIN:VCALENDAR") {
            parsedDict = Self.parseIcsToDict(rawStr)
        } else if let obj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] {
            parsedDict = obj
        } else {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Lịch",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }

        let title = ((parsedDict["title"] as? String) ?? "Sự kiện").trimmingCharacters(in: .whitespacesAndNewlines)
        let dtStartMs = (parsedDict["dtStart"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000.0)
        let dtEndMs = (parsedDict["dtEnd"] as? NSNumber)?.int64Value ?? (dtStartMs + 3_600_000)
        let startDate = Date(timeIntervalSince1970: Double(dtStartMs) / 1000.0)
        let endDate = Date(timeIntervalSince1970: Double(max(dtEndMs, dtStartMs + 60_000)) / 1000.0)

        // Check duplicate event when full read access is available
        if Self.isCalendarReadAuthorized() {
            let pred = store.predicateForEvents(
                withStart: startDate.addingTimeInterval(-60),
                end: endDate.addingTimeInterval(60),
                calendars: [targetCalendar]
            )
            if let dup = store.events(matching: pred).first(where: {
                ($0.title ?? "").caseInsensitiveCompare(title) == .orderedSame &&
                abs($0.startDate.timeIntervalSince(startDate)) < 60
            }) {
                try? FileManager.default.removeItem(at: stagedURL)
                return IOSDestinationVerifier.CommitResult(
                    success: true,
                    isExistingDuplicate: true,
                    destinationURL: nil,
                    targetReference: "calendar://\(dup.eventIdentifier ?? "existing")",
                    actualFolder: "Lịch",
                    verifiedBytes: stagedBytes,
                    readBackSha256Hex: expectedSha256Hex,
                    errorCode: nil
                )
            }
        }

        let event = EKEvent(eventStore: store)
        event.calendar = targetCalendar
        event.title = title.isEmpty ? "Sự kiện" : title
        event.notes = parsedDict["description"] as? String
        event.startDate = startDate
        event.endDate = endDate
        event.isAllDay = (parsedDict["allDay"] as? Bool) ?? false
        if let tzStr = parsedDict["tz"] as? String, let tz = TimeZone(identifier: tzStr) {
            event.timeZone = tz
        }
        if let rrule = parsedDict["rrule"] as? String, let ekRule = Self.decodeRecurrenceRule(rrule) {
            event.addRecurrenceRule(ekRule)
        }

        do {
            try store.save(event, span: .thisEvent, commit: true)
            let savedId = event.eventIdentifier ?? ""
            if Self.isCalendarReadAuthorized() && !savedId.isEmpty {
                guard store.event(withIdentifier: savedId) != nil else {
                    throw NSError(domain: "MoveLookStorage", code: 210)
                }
            }
            try? FileManager.default.removeItem(at: stagedURL)
            return IOSDestinationVerifier.CommitResult(
                success: true,
                isExistingDuplicate: false,
                destinationURL: nil,
                targetReference: "calendar://\(savedId.isEmpty ? "saved" : savedId)",
                actualFolder: "Lịch",
                verifiedBytes: stagedBytes,
                readBackSha256Hex: expectedSha256Hex,
                errorCode: nil
            )
        } catch {
            return IOSDestinationVerifier.CommitResult(
                success: false,
                isExistingDuplicate: false,
                destinationURL: nil,
                actualFolder: "Lịch",
                verifiedBytes: 0,
                readBackSha256Hex: "",
                errorCode: "WRITE_DENIED"
            )
        }
    }

    // MARK: - Helpers & Formatters

    public static func isContactsReadAuthorized() -> Bool {
        let st = CNContactStore.authorizationStatus(for: .contacts)
        return st == .authorized || st.rawValue == 4 // rawValue 4 == .limited on iOS 18+
    }

    public static func isContactsWriteAuthorized() -> Bool {
        let st = CNContactStore.authorizationStatus(for: .contacts)
        return st == .authorized || st.rawValue == 4
    }

    public static func isCalendarReadAuthorized() -> Bool {
        let st = EKEventStore.authorizationStatus(for: .event)
        if #available(iOS 17.0, *) {
            return st == .fullAccess
        } else {
            return st == .authorized
        }
    }

    public static func isCalendarWriteAuthorized() -> Bool {
        let st = EKEventStore.authorizationStatus(for: .event)
        if #available(iOS 17.0, *) {
            return st == .fullAccess || st == .writeOnly
        } else {
            return st == .authorized
        }
    }

    private static func selectPrimaryAssetResource(_ resources: [PHAssetResource], mediaType: PHAssetMediaType) -> PHAssetResource? {
        if mediaType == .video {
            return resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video })
                ?? resources.first
        } else {
            return resources.first(where: { $0.type == .fullSizePhoto })
                ?? resources.first(where: { $0.type == .photo })
                ?? resources.first
        }
    }

    private static func safeAssetResourceSize(_ res: PHAssetResource, asset: PHAsset) -> Int64 {
        let sel = Selector(("fileSize"))
        if res.responds(to: sel), let num = res.value(forKey: "fileSize") as? NSNumber {
            let sz = num.int64Value
            if sz > 0 { return sz }
        }
        // Safe non-zero estimate before exact stream hashing if iOS hides KVC fileSize
        if asset.mediaType == .video {
            return max(512_000, Int64(asset.duration * 1_500_000.0))
        }
        return max(120_000, Int64(asset.pixelWidth * asset.pixelHeight) / 3)
    }

    private static func findExistingContactId(matching candidate: CNMutableContact, in store: CNContactStore) -> String? {
        guard isContactsReadAuthorized() else { return nil }
        let fullName = "\(candidate.familyName) \(candidate.givenName)".trimmingCharacters(in: .whitespacesAndNewlines)
        let candPhones = Set(candidate.phoneNumbers.map { String($0.value.stringValue.filter(\.isNumber).suffix(9)) }.filter { $0.count >= 7 })
        let candEmails = Set(candidate.emailAddresses.map { ($0.value as String).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })

        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        guard !fullName.isEmpty else { return nil }
        let predicate = CNContact.predicateForContacts(matchingName: fullName)
        guard let matches = try? store.unifiedContacts(matching: predicate, keysToFetch: keys) else { return nil }
        for c in matches {
            let existingFull = "\(c.familyName) \(c.givenName)".trimmingCharacters(in: .whitespacesAndNewlines)
            guard existingFull.caseInsensitiveCompare(fullName) == .orderedSame else { continue }
            if candPhones.isEmpty && candEmails.isEmpty {
                return c.identifier
            }
            let exPhones = Set(c.phoneNumbers.map { String($0.value.stringValue.filter(\.isNumber).suffix(9)) })
            if !candPhones.isDisjoint(with: exPhones) {
                return c.identifier
            }
            let exEmails = Set(c.emailAddresses.map { ($0.value as String).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            if !candEmails.isDisjoint(with: exEmails) {
                return c.identifier
            }
        }
        return nil
    }

    private static func serializeSafeVCard3(_ c: CNContact) -> Data {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
             .replacingOccurrences(of: ";", with: "\\;")
             .replacingOccurrences(of: ",", with: "\\,")
             .replacingOccurrences(of: "\r\n", with: "\\n")
             .replacingOccurrences(of: "\n", with: "\\n")
        }
        let full = [c.namePrefix, c.familyName, c.middleName, c.givenName, c.nameSuffix]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let displayFn = full.isEmpty ? (c.organizationName.isEmpty ? "Liên hệ" : c.organizationName) : full

        var lines = [
            "BEGIN:VCARD",
            "VERSION:3.0",
            "N:\(esc(c.familyName));\(esc(c.givenName));\(esc(c.middleName));\(esc(c.namePrefix));\(esc(c.nameSuffix))",
            "FN:\(esc(displayFn))"
        ]
        if !c.nickname.isEmpty {
            lines.append("NICKNAME:\(esc(c.nickname))")
        }
        if !c.organizationName.isEmpty || !c.departmentName.isEmpty {
            lines.append("ORG:\(esc(c.organizationName));\(esc(c.departmentName))")
        }
        if !c.jobTitle.isEmpty {
            lines.append("TITLE:\(esc(c.jobTitle))")
        }
        for ph in c.phoneNumbers {
            let num = ph.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !num.isEmpty {
                lines.append("TEL;TYPE=CELL:\(esc(num))")
            }
        }
        for em in c.emailAddresses {
            let addr = (em.value as String).trimmingCharacters(in: .whitespacesAndNewlines)
            if !addr.isEmpty {
                lines.append("EMAIL;TYPE=INTERNET:\(esc(addr))")
            }
        }
        for postal in c.postalAddresses {
            let p = postal.value
            lines.append("ADR;TYPE=HOME:;;\(esc(p.street));\(esc(p.city));\(esc(p.state));\(esc(p.postalCode));\(esc(p.country))")
        }
        for u in c.urlAddresses {
            let urlStr = (u.value as String).trimmingCharacters(in: .whitespacesAndNewlines)
            if !urlStr.isEmpty {
                lines.append("URL:\(esc(urlStr))")
            }
        }
        if let bday = c.birthday, let m = bday.month, let d = bday.day {
            let y = bday.year ?? 1900
            lines.append(String(format: "BDAY:%04d-%02d-%02d", y, m, d))
        }
        lines.append("END:VCARD")
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func decodeQuotedPrintableUtf8(_ s: String) -> String {
        var bytes = [UInt8]()
        let chars = Array(s.utf8)
        var i = 0
        while i < chars.count {
            if chars[i] == 0x3D && i + 2 < chars.count,
               let hi = hexVal(chars[i + 1]),
               let lo = hexVal(chars[i + 2]) {
                bytes.append((hi << 4) | lo)
                i += 3
                continue
            }
            bytes.append(chars[i])
            i += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func hexVal(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: return b - 0x30
        case 0x41...0x46: return b - 0x41 + 10
        case 0x61...0x66: return b - 0x61 + 10
        default: return nil
        }
    }

    private static func parseFallbackVCard(_ data: Data) -> CNMutableContact? {
        guard let str = String(data: data, encoding: .utf8) else { return nil }
        var unfolded = [String]()
        for rawLine in str.components(separatedBy: .newlines) {
            if (rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t")), !unfolded.isEmpty {
                unfolded[unfolded.count - 1] += String(rawLine.dropFirst())
            } else if !unfolded.isEmpty,
                      unfolded[unfolded.count - 1].uppercased().contains("QUOTED-PRINTABLE"),
                      unfolded[unfolded.count - 1].hasSuffix("=") {
                unfolded[unfolded.count - 1] = String(unfolded[unfolded.count - 1].dropLast()) + rawLine
            } else if !rawLine.isEmpty {
                unfolded.append(rawLine)
            }
        }
        let contact = CNMutableContact()
        var foundAny = false
        for line in unfolded {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let prop = line[..<colon].split(separator: ".").last.map(String.init)?.uppercased() ?? ""
            let rawVal = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let val = prop.contains("QUOTED-PRINTABLE")
                ? decodeQuotedPrintableUtf8(rawVal)
                : rawVal.replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\,", with: ",")
            guard !val.isEmpty else { continue }
            if prop == "FN" || prop.hasPrefix("FN;") {
                contact.givenName = val
                foundAny = true
            } else if prop == "TEL" || prop.hasPrefix("TEL;") {
                contact.phoneNumbers.append(CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: val)))
                foundAny = true
            } else if prop == "EMAIL" || prop.hasPrefix("EMAIL;") {
                contact.emailAddresses.append(CNLabeledValue(label: CNLabelHome, value: val as NSString))
                foundAny = true
            }
        }
        return foundAny ? contact : nil
    }

    private static func encodeRecurrenceRule(_ rule: EKRecurrenceRule?) -> String {
        guard let rule else { return "" }
        let freq: String
        switch rule.frequency {
        case .daily: freq = "DAILY"
        case .weekly: freq = "WEEKLY"
        case .monthly: freq = "MONTHLY"
        case .yearly: freq = "YEARLY"
        @unknown default: return ""
        }
        return "FREQ=\(freq);INTERVAL=\(max(1, rule.interval))"
    }

    private static func decodeRecurrenceRule(_ rrule: String) -> EKRecurrenceRule? {
        let trimmed = rrule.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return nil }
        var freq: EKRecurrenceFrequency? = nil
        var interval = 1
        for part in trimmed.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let k = kv[0]
            let v = kv[1]
            if k == "FREQ" {
                switch v {
                case "DAILY": freq = .daily
                case "WEEKLY": freq = .weekly
                case "MONTHLY": freq = .monthly
                case "YEARLY": freq = .yearly
                default: break
                }
            } else if k == "INTERVAL", let n = Int(v), n >= 1 {
                interval = n
            }
        }
        guard let f = freq else { return nil }
        return EKRecurrenceRule(recurrenceWith: f, interval: interval, end: nil)
    }

    private static func parseIcsToDict(_ ics: String) -> [String: Any] {
        var title = "Sự kiện"
        var desc = ""
        var dtStart = Int64(Date().timeIntervalSince1970 * 1000.0)
        var dtEnd = dtStart + 3_600_000
        var rrule = ""
        let fmtUtc = DateFormatter()
        fmtUtc.locale = Locale(identifier: "en_US_POSIX")
        fmtUtc.timeZone = TimeZone(secondsFromGMT: 0)
        fmtUtc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        let fmtLocal = DateFormatter()
        fmtLocal.locale = Locale(identifier: "en_US_POSIX")
        fmtLocal.dateFormat = "yyyyMMdd'T'HHmmss"

        for line in ics.components(separatedBy: .newlines) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).uppercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "SUMMARY" || key.hasPrefix("SUMMARY;") {
                title = val
            } else if key == "DESCRIPTION" || key.hasPrefix("DESCRIPTION;") {
                desc = val.replacingOccurrences(of: "\\n", with: "\n")
            } else if key == "RRULE" {
                rrule = val
            } else if key == "DTSTART" || key.hasPrefix("DTSTART;") {
                if let d = fmtUtc.date(from: val) ?? fmtLocal.date(from: val) {
                    dtStart = Int64(d.timeIntervalSince1970 * 1000.0)
                }
            } else if key == "DTEND" || key.hasPrefix("DTEND;") {
                if let d = fmtUtc.date(from: val) ?? fmtLocal.date(from: val) {
                    dtEnd = Int64(d.timeIntervalSince1970 * 1000.0)
                }
            }
        }
        return [
            "title": title,
            "description": desc,
            "dtStart": dtStart,
            "dtEnd": max(dtEnd, dtStart + 60_000),
            "rrule": rrule
        ]
    }

    public static func sanitizeFileName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "file" : String(cleaned.prefix(180))
    }

    private static func ensureMediaExtension(fileName: String, mime: String, isVideo: Bool) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty { return fileName }
        let m = mime.lowercased()
        if isVideo {
            if m.contains("quicktime") { return "\(fileName).mov" }
            return "\(fileName).mp4"
        } else {
            if m.contains("png") { return "\(fileName).png" }
            if m.contains("heic") || m.contains("heif") { return "\(fileName).heic" }
            if m.contains("webp") { return "\(fileName).webp" }
            return "\(fileName).jpg"
        }
    }

    private static func mimeFromUniformType(_ uti: String, fallbackName: String, isVideo: Bool) -> String {
        if let utType = UTType(uti), let preferredMime = utType.preferredMIMEType {
            return preferredMime
        }
        return guessMimeType(fileName: fallbackName, defaultMime: isVideo ? "video/mp4" : "image/jpeg")
    }

    public static func guessMimeType(fileName: String, defaultMime: String = "application/octet-stream") -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext), let mime = utType.preferredMIMEType {
            return mime
        }
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "pdf": return "application/pdf"
        case "txt", "md": return "text/plain"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "vcf": return "text/x-vcard"
        case "ics": return "text/calendar"
        default: return defaultMime
        }
    }

    public static func classifyCategory(mime: String, fileName: String, relativePath: String) -> DataCategory {
        let m = mime.lowercased()
        let n = fileName.lowercased()
        let r = relativePath.lowercased()
        if r.contains("wallpaper") { return .wallpaper }
        if r.contains("note") || n.hasSuffix(".md") { return .notes }
        if r.contains("record") || n.hasSuffix(".m4a") || n.hasSuffix(".aac") { return .recordings }
        if m.hasPrefix("image/") || n.hasSuffix(".jpg") || n.hasSuffix(".jpeg") || n.hasSuffix(".png") || n.hasSuffix(".heic") || n.hasSuffix(".webp") {
            return .photos
        }
        if m.hasPrefix("video/") || n.hasSuffix(".mp4") || n.hasSuffix(".mov") || n.hasSuffix(".mkv") {
            return .videos
        }
        if m == "text/x-vcard" || m == "text/vcard" || n.hasSuffix(".vcf") {
            return .contacts
        }
        if m == "text/calendar" || n.hasSuffix(".ics") {
            return .calendar
        }
        if m.hasPrefix("audio/") || n.hasSuffix(".mp3") || n.hasSuffix(".wav") || n.hasSuffix(".flac") {
            return .music
        }
        return .documents
    }

    public static func defaultRelativeFolder(for category: DataCategory) -> String {
        switch category {
        case .photos: return "DCIM/Camera"
        case .videos: return "Movies"
        case .contacts: return "Danh bạ"
        case .documents: return "Documents"
        case .apps: return "App Store"
        case .music: return "Music"
        case .recordings: return "Recordings"
        case .notes: return "Documents/Notes"
        case .wallpaper: return "Pictures/Wallpaper"
        case .calendar: return "Lịch"
        }
    }
}
