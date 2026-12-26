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

    enum CodingKeys: String, CodingKey {
        case source
        case outputTokens = "output_tokens"
        case durationMs = "duration_ms"
        case requests
        case tokensPerSecond = "tokens_per_second"
    }

    /// Positive rates only: a 0/null row is "no timed sample today", not a
    /// real 0 tok/s reading.
    var positiveRate: Double? {
        guard let rate = tokensPerSecond, rate.isFinite, rate > 0 else { return nil }
        return rate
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
