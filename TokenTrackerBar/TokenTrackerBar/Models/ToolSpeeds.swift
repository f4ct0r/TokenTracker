import Foundation

/// One tool's weighted generation speed from the local session analytics
/// (`/functions/tokentracker-session-insights?by_source_speed=1`).
///
/// Mirrors `sourceTimings()` in src/lib/session-performance.js: the rate is
/// `output_tokens / (duration_ms / 1000)` over every completed request the
/// session readers could time (Claude, Codex, ZCode, DeepSeek Harness,
/// PI-Desktop), so it is an aggregate speed for the day — never a single call.
struct ToolSpeed: Codable, Equatable {
    let source: String
    let outputTokens: Double?
    let durationMs: Double?
    let requests: Double?
    let tokensPerSecond: Double?
    /// Newest half-hour bucket that carried a timed request today (ISO-8601).
    /// Older local servers omit it, which leaves the auto slot on its
    /// busiest-tool fallback.
    let lastActivity: String?

    enum CodingKeys: String, CodingKey {
        case source
        case outputTokens = "output_tokens"
        case durationMs = "duration_ms"
        case requests
        case tokensPerSecond = "tokens_per_second"
        case lastActivity = "last_activity"
    }

    /// Positive rates only: a 0/null row is "no timed sample today", not a
    /// real 0 tok/s reading.
    var positiveRate: Double? {
        guard let rate = tokensPerSecond, rate.isFinite, rate > 0 else { return nil }
        return rate
    }

    /// `last_activity` as epoch milliseconds, nil when the server did not send
    /// one or the string does not parse.
    var lastActivityMs: Double? {
        guard let lastActivity, !lastActivity.isEmpty else { return nil }
        let date = Self.fractionalISOFormatter.date(from: lastActivity)
            ?? Self.plainISOFormatter.date(from: lastActivity)
        return date.map { $0.timeIntervalSince1970 * 1000 }
    }

    private static let fractionalISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

extension ToolSpeed {
    /// The tool whose timed request finished most recently today. Ties and
    /// servers that omit `last_activity` fall back to the busiest tool (highest
    /// output tokens), which is the order the local API already returns.
    static func mostRecent(in speeds: [ToolSpeed]) -> ToolSpeed? {
        var best: ToolSpeed?
        var bestRecency = -Double.infinity
        var bestTokens = -Double.infinity
        for speed in speeds {
            guard speed.positiveRate != nil else { continue }
            let recency = speed.lastActivityMs ?? -1
            let tokens = speed.outputTokens ?? 0
            if recency > bestRecency || (recency == bestRecency && tokens > bestTokens) {
                best = speed
                bestRecency = recency
                bestTokens = tokens
            }
        }
        return best
    }
}

struct ToolSpeedsResponse: Codable, Equatable {
    let sources: [ToolSpeed]
}

enum ToolSpeedFormat {
    /// Menu bar / island text. Sub-10 rates keep one decimal so a slow model
    /// does not collapse to "0 t/s".
    static func text(_ speed: Double) -> String {
        guard speed.isFinite, speed > 0 else { return "" }
        if speed >= 10 { return String(format: "%.0f t/s", speed) }
        return String(format: "%.1f t/s", speed)
    }
}
