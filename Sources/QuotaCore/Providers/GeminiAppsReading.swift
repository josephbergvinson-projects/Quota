import Foundation

/// User-reviewed readings from gemini.google.com/usage. Never derive these limits
/// from Antigravity or the API, which have different usage pools.
public struct GeminiAppsReading: Sendable {
    public var current = ""
    public var weekly = ""
    public var currentReset: Date?
    public var weeklyReset: Date?
    public var credits = ""

    public init() {}

    public enum Failure: LocalizedError {
        case unsupportedText, invalidPercentage, invalidReset, missingUsage, invalidCredits

        public var errorDescription: String? {
            switch self {
            case .unsupportedText:
                "Copy both Current usage and Weekly limit from Gemini, or enter the percentages below."
            case .invalidPercentage:
                "Enter each percentage as a number from 0 to 100."
            case .invalidReset:
                "Include a percentage for each reset and choose a future date and time."
            case .missingUsage:
                "Enter at least one used percentage."
            case .invalidCredits:
                "Enter a non-negative number of Google AI credits."
            }
        }
    }

    private static func percentage(_ raw: String) throws -> Double {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = text.wholeMatch(of: /([0-9]{1,3}(?:[.,][0-9]+)?)\s*%?/),
              let value = Double(match.1.replacingOccurrences(of: ",", with: ".")),
              (0...100).contains(value) else { throw Failure.invalidPercentage }
        return value
    }

    /// One shared monthly allowance across eligible coding agents. The pilot end
    /// date is not a reported reset and a calendar month has no fixed duration.
    public static func agentSnapshot(
        accountID: UUID, remaining: String, resetAt: Date?, now: Date
    ) throws -> UsageSnapshot {
        if let resetAt, resetAt <= now { throw Failure.invalidReset }
        let window = try QuotaWindow(
            identifier: "google-ultra-agents-monthly", name: "Monthly limit · coding agents",
            usedPercent: 100 - percentage(remaining), resetsAt: resetAt, durationMinutes: nil
        )
        return .manual(
            accountID: accountID, allowance: nil, quotaWindows: [window], resetAt: resetAt, capturedAt: now
        )
    }

    private func quotaWindows(now: Date) throws -> [QuotaWindow] {
        var windows: [QuotaWindow] = []
        for (raw, reset, id, name, minutes) in [
            (current, currentReset, "gemini-apps-current", "Current usage · 5 hours", 300),
            (weekly, weeklyReset, "gemini-apps-weekly", "Weekly limit", 10_080)
        ] {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty && reset == nil { continue }
            if let reset, text.isEmpty || reset <= now { throw Failure.invalidReset }
            windows.append(try QuotaWindow(
                identifier: id, name: name, usedPercent: Self.percentage(text), resetsAt: reset, durationMinutes: minutes
            ))
        }
        guard !windows.isEmpty else { throw Failure.missingUsage }
        return windows
    }

    public func snapshot(accountID: UUID, now: Date) throws -> UsageSnapshot {
        let windows = try quotaWindows(now: now)
        let balance = credits.trimmingCharacters(in: .whitespacesAndNewlines)
        if !balance.isEmpty && balance.wholeMatch(of: /[0-9]{1,12}(?:\.[0-9]{1,6})?/) == nil {
            throw Failure.invalidCredits
        }
        return .manual(
            accountID: accountID, allowance: nil, quotaWindows: windows,
            resetAt: windows.compactMap(\.resetsAt).min(), capturedAt: now,
            usageCredits: balance.isEmpty ? nil : .balance(balance)
        )
    }

    // English labels can be copied with the reset before or after the percentage.
    // Unrecognized or ambiguous dates stay blank for the user to review.
    public mutating func importUsage(_ text: String, now: Date, timeZone: TimeZone = .current) throws {
        guard text.utf8.count <= 16_384 else { throw Failure.unsupportedText }
        let normalized = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: "a.m.", with: "am")
            .replacingOccurrences(of: "p.m.", with: "pm")
        let sections = normalized.components(separatedBy: "current usage")
        guard sections.count == 2 else { throw Failure.unsupportedText }
        let rows = sections[1].components(separatedBy: "weekly limit")
        guard rows.count == 2 else { throw Failure.unsupportedText }
        let weeklyRow = rows[1].components(separatedBy: "usage settings")[0]

        func percentage(_ row: String) throws -> String {
            let matches = row.matches(of: /(?:^|\s)([0-9]{1,3}(?:[.,][0-9]+)?)\s*%\s*used\b/)
            guard matches.count == 1, let match = matches.first else { throw Failure.unsupportedText }
            return String(match.1)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        func reset(_ row: String, weekly: Bool) -> Date? {
            guard row.components(separatedBy: "resets ").count == 2,
                  let match = row.firstMatch(
                of: /resets (?:(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec) ([0-9]{1,2}) )?at ([0-9]{1,2}):([0-9]{2}) ?(am|pm)\b/
            ), weekly == (match.1 != nil),
               let hour = Int(match.3), (1...12).contains(hour),
               let minute = Int(match.4), minute < 60 else { return nil }
            var components = DateComponents(hour: hour % 12 + (match.5 == "pm" ? 12 : 0), minute: minute)
            if let month = match.1, let day = match.2 {
                let months = calendar.shortMonthSymbols.map { $0.lowercased() }
                guard let index = months.firstIndex(of: String(month)) else { return nil }
                components.month = index + 1
                components.day = Int(day)
            }
            guard let date = calendar.nextDate(after: now, matching: components, matchingPolicy: .strict),
                  let latest = calendar.date(byAdding: weekly ? .day : .hour, value: weekly ? 7 : 5, to: now),
                  date <= latest else { return nil }
            return date
        }

        var draft = self
        draft.current = try percentage(rows[0])
        draft.weekly = try percentage(weeklyRow)
        draft.currentReset = reset(rows[0], weekly: false)
        draft.weeklyReset = reset(weeklyRow, weekly: true)
        _ = try draft.quotaWindows(now: now)
        self = draft
    }
}
