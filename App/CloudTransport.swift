import CloudKit
import Foundation

@MainActor
protocol CloudTransport {
    func account() async throws -> String
    func fetch() async throws -> CloudSnapshot
    func save(_ data: Data, replacing snapshot: CloudSnapshot) async throws
}

struct CloudSnapshot {
    var data: Data?
    var record: CKRecord? = nil
}

enum CloudTransportError: Error {
    case accountChanged, invalidSnapshot, missingSaveResult
}

#if DEBUG
/// Isolated UI fixture for an offline launch followed by a manual retry.
@MainActor final class CloudRetryFixture: CloudTransport {
    private var offline = true
    private var data: Data?

    func account() async throws -> String { "ui-fixture" }

    func fetch() async throws -> CloudSnapshot {
        if offline {
            offline = false
            throw CKError(.networkUnavailable)
        }
        return CloudSnapshot(data: data)
    }

    func save(_ data: Data, replacing snapshot: CloudSnapshot) async throws {
        self.data = data
    }
}
#endif

@MainActor
final class AppleCloudTransport: CloudTransport {
    private lazy var container = CKContainer(identifier: "iCloud.local.ration.Ritm")
    private let recordID = CKRecord.ID(recordName: "diary-v1")
    private let recordType = "RitmDiary"
    private var owner: String?
    // Retain only immutable values. CKRecord is mutable and holds staging URLs.
    private var cached: (owner: String, tag: String, data: Data)?

    // The diary also persists this ID to guard against account switches across launches.
    func account() async throws -> String {
        guard try await container.accountStatus() == .available else { throw CKError(.notAuthenticated) }
        let current = try await container.userRecordID().recordName
        guard owner == nil || owner == current else { throw CloudTransportError.accountChanged }
        owner = current
        return current
    }

    func fetch() async throws -> CloudSnapshot {
        let accountID = try await account()
        let database = container.privateCloudDatabase
        let record: CKRecord
        let previous = cached
        do {
            if let previous, previous.owner == accountID {
                let metadata = try await database.records(for: [recordID], desiredKeys: ["schema"])
                guard let result = metadata[recordID] else { throw CloudTransportError.invalidSnapshot }
                let head = try result.get()
                guard head.recordType == recordType, head["schema"] as? Int64 == 1 else {
                    throw CloudTransportError.invalidSnapshot
                }
                if head.recordChangeTag == previous.tag {
                    record = head
                } else {
                    record = try await database.record(for: recordID)
                }
            } else {
                record = try await database.record(for: recordID)
            }
        } catch let error as CKError where error.code == .unknownItem {
            cached = nil
            _ = try await account()
            return CloudSnapshot(data: nil)
        }
        guard record.recordType == recordType, let tag = record.recordChangeTag,
              record["schema"] as? Int64 == 1 else {
            throw CloudTransportError.invalidSnapshot
        }
        if let previous, previous.owner == accountID, previous.tag == tag {
            _ = try await account()
            return CloudSnapshot(data: previous.data, record: record)
        }
        guard let url = (record["payload"] as? CKAsset)?.fileURL else {
            throw CloudTransportError.invalidSnapshot
        }
        let data = try await Self.readAsset(url)
        _ = try await account()
        cached = (accountID, tag, data)
        return CloudSnapshot(data: data, record: record)
    }

    func save(_ data: Data, replacing snapshot: CloudSnapshot) async throws {
        cached = nil
        defer { cached = nil }
        guard !data.isEmpty else { throw CloudTransportError.invalidSnapshot }
        let record: CKRecord
        if let existing = snapshot.record {
            guard existing.recordID == recordID, existing.recordType == recordType,
                  existing.recordChangeTag != nil, existing["schema"] as? Int64 == 1,
                  snapshot.data != nil, let copy = existing.copy() as? CKRecord else {
                throw CloudTransportError.invalidSnapshot
            }
            record = copy
        } else {
            guard snapshot.data == nil else { throw CloudTransportError.invalidSnapshot }
            record = CKRecord(recordType: recordType, recordID: recordID)
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try await Self.stage(data, at: file)
        record["schema"] = Int64(1)
        record["payload"] = CKAsset(fileURL: file)
        _ = try await account()
        try Task.checkCancellation()
        // The default zone doesn't support atomic batches. Inspect the single result
        // so a racing writer forces the caller to re-fetch and merge.
        let result = try await container.privateCloudDatabase.modifyRecords(
            saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false
        )
        guard let saved = result.saveResults[recordID] else { throw CloudTransportError.missingSaveResult }
        _ = try saved.get()
        _ = try await account()
    }

    private nonisolated static func readAsset(_ url: URL) async throws -> Data {
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { throw CloudTransportError.invalidSnapshot }
        return data
    }

    private nonisolated static func stage(_ data: Data, at url: URL) async throws {
        var file = url
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }
}
