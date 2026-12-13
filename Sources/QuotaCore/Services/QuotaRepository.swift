import CryptoKit
import Foundation

public enum QuotaRepositoryError: LocalizedError, Equatable {
    case antigravityAccountMismatch
    case antigravityAlreadyConnected
    case accountAlreadyExists
    case accountKindChangeNotAllowed
    case accountNotFound
    case credentialSaveFailedAccountRetained
    case credentialRequired
    case invalidResolvedAccountKind
    case invalidReading
    case snapshotSourceMismatch

    public var errorDescription: String? {
        switch self {
        case .antigravityAccountMismatch:
            "The Antigravity CLI sign-in has changed or could not be verified. Switch back to the original Google account and refresh."
        case .antigravityAlreadyConnected:
            "This Google account is already connected to Antigravity in Quota."
        case .accountAlreadyExists:
            "An account with this identifier already exists."
        case .accountKindChangeNotAllowed:
            "An existing account cannot change its connection type. Remove it and add a new account instead."
        case .accountNotFound:
            "The account no longer exists."
        case .credentialSaveFailedAccountRetained:
            "The account was saved, but its admin API key was not. Add the key by editing the account, or remove it and try again."
        case .credentialRequired:
            "This account needs an admin API key."
        case .invalidReading:
            "The provider returned an invalid usage reading. Quota kept the previous reading."
        case .invalidResolvedAccountKind:
            "The provider returned an account plan that does not match this connection."
        case .snapshotSourceMismatch:
            "The usage reading came from a different provider connection."
        }
    }
}

public struct AccountRemovalResult: Sendable, Equatable {
    public let state: PersistentState
    public let credentialCleanupFailed: Bool

    public init(state: PersistentState, credentialCleanupFailed: Bool) {
        self.state = state
        self.credentialCleanupFailed = credentialCleanupFailed
    }
}

protocol PersistentStateStoring: Sendable {
    var directoryURL: URL { get }
    func load() async throws -> PersistentState
    func save(_ state: PersistentState) async throws
}

extension LocalDataStore: PersistentStateStoring {}

public actor QuotaRepository {
    private struct StateTransactionWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let dataStore: any PersistentStateStoring
    private let credentialStore: any CredentialStoring
    private var loadedState: PersistentState?
    private var accountIDsPendingRemoval: Set<UUID> = []
    private var accountRemovalGenerations: [UUID: UInt64] = [:]
    private var stateTransactionIsActive = false
    private var stateTransactionWaiters: [StateTransactionWaiter] = []

    public nonisolated var dataDirectoryURL: URL {
        dataStore.directoryURL
    }

    public init(
        dataStore: LocalDataStore,
        credentialStore: any CredentialStoring = KeychainCredentialStore()
    ) {
        self.dataStore = dataStore
        self.credentialStore = credentialStore
    }

    init(
        dataStore: any PersistentStateStoring,
        credentialStore: any CredentialStoring = KeychainCredentialStore()
    ) {
        self.dataStore = dataStore
        self.credentialStore = credentialStore
    }

    public func load() async throws -> PersistentState {
        try await acquireStateTransaction()
        defer { releaseStateTransaction() }
        return try await loadState()
    }

    private func loadState() async throws -> PersistentState {
        if let loadedState {
            return loadedState
        }
        let state = try await dataStore.load()
        loadedState = state
        return state
    }

    public func addAntigravity(account: ConnectedAccount, reading: ProviderFetchResult) async throws -> PersistentState {
        guard account.kind == .antigravity, reading.snapshot.source == .antigravity,
              let key = reading.providerIdentityKey, !key.isEmpty else {
            throw QuotaRepositoryError.antigravityAccountMismatch
        }
        var bound = account
        bound.antigravityIdentityDigest = Data(SHA256.hash(data: Data(key.utf8)))
        return try await add(account: bound, credential: nil, initialSnapshot: reading.snapshot)
    }

    public func add(
        account: ConnectedAccount,
        credential: ProviderCredential?,
        initialSnapshot: UsageSnapshot? = nil
    ) async throws -> PersistentState {
        try await acquireStateTransaction()
        defer { releaseStateTransaction() }

        let previousState = try await loadState()
        var state = previousState
        guard !state.accounts.contains(where: { $0.id == account.id }) else {
            throw QuotaRepositoryError.accountAlreadyExists
        }
        if account.kind == .antigravity {
            guard let digest = account.antigravityIdentityDigest else {
                throw QuotaRepositoryError.antigravityAccountMismatch
            }
            guard !state.accounts.contains(where: { $0.antigravityIdentityDigest == digest }) else {
                throw QuotaRepositoryError.antigravityAlreadyConnected
            }
        }
        if account.kind.requiresCredential, credential == nil {
            throw QuotaRepositoryError.credentialRequired
        }
        if let initialSnapshot {
            guard initialSnapshot.accountID == account.id else {
                throw QuotaRepositoryError.accountNotFound
            }
            guard initialSnapshot.source.isCompatible(with: account.kind) else {
                throw QuotaRepositoryError.snapshotSourceMismatch
            }
        }

        state.accounts.append(try account.validated())
        if let initialSnapshot {
            state.snapshots.append(initialSnapshot)
        }

        // Persist the reconnectable account record before its secret. A crash can therefore leave
        // an account that asks for its key again, but can never leave an invisible Keychain item
        // with no owning account or in-app removal path.
        try await dataStore.save(state)
        loadedState = state

        guard let credential else {
            return state
        }

        do {
            try credentialStore.save(credential, for: account.id)
            return state
        } catch let credentialError {
            do {
                try await dataStore.save(previousState)
                loadedState = previousState
            } catch {
                // The durable account remains the security-safe state: it is visible, contains no
                // credential, and can be repaired or removed. Surface that outcome explicitly.
                throw QuotaRepositoryError.credentialSaveFailedAccountRetained
            }
            throw credentialError
        }
    }

    public func update(
        account: ConnectedAccount,
        replacementCredential: ProviderCredential?
    ) async throws -> PersistentState {
        guard !accountIDsPendingRemoval.contains(account.id) else {
            throw QuotaRepositoryError.accountNotFound
        }
        try await acquireStateTransaction()
        defer { releaseStateTransaction() }

        var state = try await loadState()
        guard
            !accountIDsPendingRemoval.contains(account.id),
            let accountIndex = state.accounts.firstIndex(where: { $0.id == account.id })
        else {
            throw QuotaRepositoryError.accountNotFound
        }
        let existingAccount = state.accounts[accountIndex]
        // An account ID owns credentials and provider state for exactly one connection type.
        // Provider-discovered subscription tiers use the separate atomic `record` path below.
        guard account.kind == existingAccount.kind else {
            throw QuotaRepositoryError.accountKindChangeNotAllowed
        }
        let previousCredential: ProviderCredential? = if existingAccount.kind.requiresCredential {
            try credentialStore.credential(for: account.id)
        } else {
            nil
        }
        if let replacementCredential {
            try credentialStore.save(replacementCredential, for: account.id)
        }
        state.accounts[accountIndex] = try account.validated()
        state.accounts[accountIndex].antigravityIdentityDigest = existingAccount.antigravityIdentityDigest

        do {
            try await dataStore.save(state)
            loadedState = state
            return state
        } catch {
            if replacementCredential != nil {
                if let previousCredential {
                    try? credentialStore.save(previousCredential, for: account.id)
                } else {
                    try? credentialStore.deleteCredential(for: account.id)
                }
            }
            throw error
        }
    }

    public func record(
        snapshot: UsageSnapshot,
        resolvedAccountKind: AccountKind? = nil
    ) async throws -> PersistentState {
        guard !accountIDsPendingRemoval.contains(snapshot.accountID) else {
            throw QuotaRepositoryError.accountNotFound
        }
        let result = ProviderFetchResult(snapshot: snapshot, resolvedAccountKind: resolvedAccountKind)
        let batch = try await recordRefreshes([snapshot.accountID: result])
        if let failure = batch.failures[snapshot.accountID] { throw failure }
        return batch.state
    }

    /// One atomic write for a group of provider replies. An invalid or removed account must
    /// not discard good readings from other accounts that happened to finish at the same time.
    public func recordRefreshes(
        _ results: [UUID: ProviderFetchResult]
    ) async throws -> (state: PersistentState, failures: [UUID: QuotaRepositoryError]) {
        try await acquireStateTransaction()
        defer { releaseStateTransaction() }

        var state = try await loadState()
        let generations = accountRemovalGenerations
        var failures: [UUID: QuotaRepositoryError] = [:]
        let latestIndices = state.latestSnapshotIndicesByAccount
        var snapshotIDs = Set(state.snapshots.map(\.id))
        var changed = false
        for (id, result) in results {
            guard !accountIDsPendingRemoval.contains(id),
                  let index = state.accounts.firstIndex(where: { $0.id == id }) else {
                failures[id] = .accountNotFound
                continue
            }
            let account = state.accounts[index]
            let snapshot = result.snapshot
            guard snapshot.accountID == id, snapshot.source.isCompatible(with: account.kind) else {
                failures[id] = .snapshotSourceMismatch
                continue
            }
            if account.kind == .antigravity {
                guard let key = result.providerIdentityKey, !key.isEmpty,
                      account.antigravityIdentityDigest == Data(SHA256.hash(data: Data(key.utf8))) else {
                    failures[id] = .antigravityAccountMismatch
                    continue
                }
            }
            let latestIndex = latestIndices[id]
            if snapshot.source != .manual, let latestIndex,
               snapshot.capturedAt <= state.snapshots[latestIndex].capturedAt {
                continue
            }
            do {
                try LocalDataStore.validateMetrics(snapshot)
            } catch {
                failures[id] = .invalidReading
                continue
            }
            guard !snapshotIDs.contains(snapshot.id) else {
                failures[id] = .invalidReading
                continue
            }
            if let kind = result.resolvedAccountKind, kind != account.kind {
                guard account.kind.isManagedSubscription, kind.isManagedSubscription,
                      account.kind.dataSource == kind.dataSource else {
                    failures[id] = .invalidResolvedAccountKind
                    continue
                }
                state.accounts[index] = try ConnectedAccount(
                    id: id,
                    displayName: account.displayName,
                    kind: kind,
                    organizationIdentifier: account.organizationIdentifier,
                    createdAt: account.createdAt,
                    subscriptionBilling: account.subscriptionBilling
                )
            }
            if let latestIndex, snapshot.source != .manual,
               shouldReplace(state.snapshots[latestIndex], with: snapshot) {
                state.snapshots[latestIndex] = snapshot
            } else {
                state.snapshots.append(snapshot)
            }
            snapshotIDs.insert(snapshot.id)
            changed = true
        }

        if changed {
            try await dataStore.save(state)
            loadedState = state
            for id in results.keys where accountIDsPendingRemoval.contains(id)
                || accountRemovalGenerations[id] != generations[id] {
                failures[id] = .accountNotFound
            }
        }
        return (state, failures)
    }

    public func remove(accountID: UUID) async throws -> AccountRemovalResult {
        guard !accountIDsPendingRemoval.contains(accountID) else {
            throw QuotaRepositoryError.accountNotFound
        }
        accountIDsPendingRemoval.insert(accountID)
        accountRemovalGenerations[accountID, default: 0] &+= 1
        defer { accountIDsPendingRemoval.remove(accountID) }

        try await acquireStateTransaction()
        defer { releaseStateTransaction() }

        var state = try await loadState()
        guard state.accounts.contains(where: { $0.id == accountID }) else {
            throw QuotaRepositoryError.accountNotFound
        }

        let accountRequiresCredential = state.accounts
            .first(where: { $0.id == accountID })?
            .kind.requiresCredential ?? false
        if accountRequiresCredential {
            // Delete the secret before removing its owning account record. If Keychain refuses the
            // deletion, the account and history remain durable and the user can retry. A crash or
            // state-save failure after this point leaves a visible, reconnectable account rather
            // than an orphaned credential with no in-app removal path.
            try credentialStore.deleteCredential(for: accountID)
        }

        state.accounts.removeAll { $0.id == accountID }
        state.snapshots.removeAll { $0.accountID == accountID }
        try await dataStore.save(state)
        loadedState = state

        return AccountRemovalResult(
            state: state,
            credentialCleanupFailed: false
        )
    }

    /// Mutations copy the current value before persisting it. Actor isolation alone is insufficient
    /// because awaiting the data store makes the repository reentrant, allowing a second mutation
    /// to derive from and later publish the same old value. This FIFO transaction gate keeps the
    /// complete load-transform-save-publish sequence linear while still allowing a cancelled waiter
    /// to leave the queue promptly without blocking the operations behind it.
    private func acquireStateTransaction() async throws {
        try Task.checkCancellation()
        guard stateTransactionIsActive else {
            stateTransactionIsActive = true
            return
        }

        let waiterID = UUID()
        let acquired = await withTaskCancellationHandler {
            if Task.isCancelled {
                return false
            }
            return await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    stateTransactionWaiters.append(
                        StateTransactionWaiter(id: waiterID, continuation: continuation)
                    )
                }
            }
        } onCancel: {
            Task {
                await self.cancelStateTransactionWaiter(id: waiterID)
            }
        }

        guard acquired else {
            throw CancellationError()
        }
        if Task.isCancelled {
            releaseStateTransaction()
            throw CancellationError()
        }
    }

    private func releaseStateTransaction() {
        guard !stateTransactionWaiters.isEmpty else {
            stateTransactionIsActive = false
            return
        }
        let next = stateTransactionWaiters.removeFirst()
        next.continuation.resume(returning: true)
    }

    private func cancelStateTransactionWaiter(id: UUID) {
        guard let index = stateTransactionWaiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let waiter = stateTransactionWaiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }

    /// Internal visibility gives deterministic concurrency tests a scheduling barrier without
    /// exposing transaction mechanics in Quota's public API.
    func pendingStateTransactionCount() -> Int {
        stateTransactionWaiters.count
    }

    private func shouldReplace(_ latest: UsageSnapshot, with newSnapshot: UsageSnapshot) -> Bool {
        let oldResetSignature = resetSignature(for: latest)
        let newResetSignature = resetSignature(for: newSnapshot)
        if !oldResetSignature.isEmpty || !newResetSignature.isEmpty {
            return oldResetSignature == newResetSignature
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.isDate(latest.capturedAt, inSameDayAs: newSnapshot.capturedAt)
    }

    private func resetSignature(for snapshot: UsageSnapshot) -> [String] {
        (snapshot.quotaWindows.value ?? [])
            .compactMap { window in
                window.resetsAt.map {
                    "\(window.identifier)|\(Int($0.timeIntervalSince1970))"
                }
            }
            .sorted()
    }
}
