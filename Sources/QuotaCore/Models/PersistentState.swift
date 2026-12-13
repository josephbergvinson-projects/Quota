import Foundation

public struct PersistentState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var accounts: [ConnectedAccount]
    public var snapshots: [UsageSnapshot]

    public init(
        schemaVersion: Int = PersistentState.currentSchemaVersion,
        accounts: [ConnectedAccount] = [],
        snapshots: [UsageSnapshot] = []
    ) {
        self.schemaVersion = schemaVersion
        self.accounts = accounts
        self.snapshots = snapshots
    }

    public var latestSnapshotsByAccount: [UUID: UsageSnapshot] {
        latestSnapshotIndicesByAccount.mapValues { snapshots[$0] }
    }

    var latestSnapshotIndicesByAccount: [UUID: Int] {
        // Keep one index per account instead of copying every reading into temporary arrays.
        var latest: [UUID: Int] = [:]
        for index in snapshots.indices {
            let accountID = snapshots[index].accountID
            if let previous = latest[accountID], snapshots[previous].capturedAt >= snapshots[index].capturedAt {
                continue
            }
            latest[accountID] = index
        }
        return latest
    }

    public func snapshots(for accountID: UUID) -> [UsageSnapshot] {
        snapshots
            .filter { $0.accountID == accountID }
            .sorted { $0.capturedAt < $1.capturedAt }
    }
}
