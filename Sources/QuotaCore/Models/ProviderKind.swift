import Foundation

public enum ProviderKind: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case openAI
    case anthropic
    case google

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI:
            "OpenAI"
        case .anthropic:
            "Anthropic"
        case .google:
            "Google"
        }
    }
}

public enum UsageDataSourceKind: String, Codable, Sendable {
    case manual
    case antigravity
    case chatGPTAppServer
    case claudeCodeOAuth
    case openAIAdminAPI
    case anthropicAdminAPI
}

public enum AccountKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case chatGPTPlus
    case chatGPTPro
    /// Migrated from the old account type, which labeled every ChatGPT subscription "Pro".
    case chatGPTSubscription
    case claudePro
    case claudeMax
    /// Migrated from the old ambiguous "Claude Pro / Max" account type.
    case claudeSubscription
    case openAIAPI
    case anthropicAPI
    case antigravity
    case geminiApps
    case googleAIUltraAgents

    public static let allCases: [AccountKind] = [
        .chatGPTPlus,
        .chatGPTPro,
        .openAIAPI,
        .claudePro,
        .claudeMax,
        .anthropicAPI,
        .antigravity,
        .geminiApps,
        .googleAIUltraAgents
    ]

    public var id: String { rawValue }

    public var provider: ProviderKind {
        switch self {
        case .chatGPTPlus, .chatGPTPro, .chatGPTSubscription, .openAIAPI:
            .openAI
        case .claudePro, .claudeMax, .claudeSubscription, .anthropicAPI:
            .anthropic
        case .antigravity, .geminiApps, .googleAIUltraAgents:
            .google
        }
    }

    public var dataSource: UsageDataSourceKind {
        switch self {
        case .chatGPTPlus, .chatGPTPro, .chatGPTSubscription:
            .chatGPTAppServer
        case .claudePro, .claudeMax, .claudeSubscription:
            .claudeCodeOAuth
        case .openAIAPI:
            .openAIAdminAPI
        case .anthropicAPI:
            .anthropicAdminAPI
        case .antigravity:
            .antigravity
        case .geminiApps, .googleAIUltraAgents:
            .manual
        }
    }

    public var displayName: String {
        switch self {
        case .chatGPTPlus:
            "ChatGPT Plus"
        case .chatGPTPro:
            "ChatGPT Pro"
        case .chatGPTSubscription:
            "ChatGPT subscription"
        case .claudePro:
            "Claude Pro"
        case .claudeMax:
            "Claude Max"
        case .claudeSubscription:
            "Claude subscription"
        case .openAIAPI:
            "OpenAI API organization"
        case .anthropicAPI:
            "Anthropic API organization"
        case .antigravity:
            "Google Antigravity"
        case .geminiApps:
            "Google Gemini Apps"
        case .googleAIUltraAgents:
            "Google AI Ultra · Coding agents"
        }
    }

    public var shortName: String {
        switch self {
        case .chatGPTPlus:
            "ChatGPT Plus"
        case .chatGPTPro:
            "ChatGPT Pro"
        case .chatGPTSubscription:
            "ChatGPT subscription"
        case .claudePro:
            "Claude Pro"
        case .claudeMax:
            "Claude Max"
        case .claudeSubscription:
            "Claude subscription"
        case .openAIAPI:
            "OpenAI API"
        case .anthropicAPI:
            "Anthropic API"
        case .antigravity:
            "Antigravity"
        case .geminiApps:
            "Gemini Apps"
        case .googleAIUltraAgents:
            "Ultra agents"
        }
    }

    public var requiresCredential: Bool {
        switch dataSource {
        case .openAIAdminAPI, .anthropicAdminAPI:
            true
        case .manual, .chatGPTAppServer, .claudeCodeOAuth, .antigravity:
            false
        }
    }

    public var isChatGPTSubscription: Bool {
        dataSource == .chatGPTAppServer
    }

    public var isClaudeSubscription: Bool {
        dataSource == .claudeCodeOAuth
    }

    public var isManagedSubscription: Bool {
        isChatGPTSubscription || isClaudeSubscription
    }

    public var isSubscription: Bool {
        isManagedSubscription || provider == .google
    }

    public var reportsIdentity: Bool {
        isManagedSubscription || self == .antigravity
    }

    public var canRefresh: Bool { dataSource != .manual }

    public var isAPIOrganization: Bool {
        dataSource == .openAIAdminAPI || dataSource == .anthropicAdminAPI
    }
}

public struct ConnectedAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var displayName: String
    public let kind: AccountKind
    public var organizationIdentifier: String?
    public let createdAt: Date
    public let subscriptionBilling: SubscriptionBillingDetails?
    // Antigravity uses the system CLI profile. Bind its readings without storing a raw email.
    var antigravityIdentityDigest: Data?

    public init(
        id: UUID = UUID(),
        displayName: String,
        kind: AccountKind,
        organizationIdentifier: String? = nil,
        createdAt: Date = Date(),
        subscriptionBilling: SubscriptionBillingDetails? = nil
    ) throws {
        let normalizedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw DomainValidationError.emptyAccountName
        }

        self.id = id
        self.displayName = normalizedName
        self.kind = kind
        let normalizedOrganizationIdentifier = organizationIdentifier?.nilIfBlank
        if let normalizedOrganizationIdentifier {
            let allowedCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
            guard normalizedOrganizationIdentifier.unicodeScalars.allSatisfy(allowedCharacters.contains) else {
                throw DomainValidationError.invalidOrganizationIdentifier
            }
        }
        self.organizationIdentifier = normalizedOrganizationIdentifier
        self.createdAt = createdAt
        if kind.isSubscription, let subscriptionBilling {
            let details = try SubscriptionBillingDetails(
                planName: subscriptionBilling.planName,
                renewalDate: subscriptionBilling.renewalDate,
                costCADCents: subscriptionBilling.costCADCents
            )
            self.subscriptionBilling = details.isEmpty ? nil : details
        } else {
            self.subscriptionBilling = nil
        }
    }

    public func validated() throws -> ConnectedAccount {
        var account = try ConnectedAccount(
            id: id,
            displayName: displayName,
            kind: kind,
            organizationIdentifier: organizationIdentifier,
            createdAt: createdAt,
            subscriptionBilling: subscriptionBilling
        )
        account.antigravityIdentityDigest = antigravityIdentityDigest
        return account
    }
}

public enum DomainValidationError: LocalizedError, Equatable {
    case emptyAccountName
    case nonFiniteUsage
    case negativeUsage
    case invalidLimit
    case invalidReportingPeriod
    case invalidOrganizationIdentifier
    case emptyQuotaWindowName
    case invalidUsagePercentage
    case invalidWindowDuration
    case invalidWindowActivation
    case invalidBankedResetCredits
    case invalidSubscriptionCost

    public var errorDescription: String? {
        switch self {
        case .emptyAccountName:
            "Enter a name for this account."
        case .nonFiniteUsage:
            "Usage values must be finite numbers."
        case .negativeUsage:
            "Usage cannot be negative."
        case .invalidLimit:
            "The limit must be greater than zero."
        case .invalidReportingPeriod:
            "The reporting period must end after it starts."
        case .invalidOrganizationIdentifier:
            "The organization identifier contains unsupported characters."
        case .emptyQuotaWindowName:
            "Enter a name for the usage window."
        case .invalidUsagePercentage:
            "Used percentage must be a non-negative number."
        case .invalidWindowDuration:
            "Window duration must be greater than zero."
        case .invalidWindowActivation:
            "A window that starts on first use must be unused, unscheduled, and have a duration."
        case .invalidBankedResetCredits:
            "Banked reset data contains an invalid count or expiry time."
        case .invalidSubscriptionCost:
            "Enter a non-negative CAD amount, using a decimal point and up to two decimal places."
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let normalized = trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
