import Foundation

/// Measured by Mobile Dive's makers on December 22, 2026, through OpenRouter:
/// two rounds of seven requests in Apple's own apps on an iPhone 18 Pro
/// simulator. Right means the phone showed the result and the answer came within
/// 50 seconds. `pace` is the median until a whole step arrives, from a separate
/// test of 21 taps. Haiku was measured without thinking. A direct connection
/// hasn't been measured yet. Terra did its requests on the standard tier, which is
/// slower, and ran out of time twice. More in Docs/Checks.md.
extension RouterModel {
    static func tested(_ service: RouterService) -> [RouterModel] { service == .claude ? direct : routed }
    private static let direct = [
        RouterModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", maker: "Anthropic", pixels: true, pace: 1.1, passed: 11, cents: 6),
        RouterModel(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", maker: "Anthropic", pixels: true, pace: 1.3, passed: 14, cents: 69),
        RouterModel(id: "claude-opus-5-6", name: "Claude Opus 5.6", maker: "Anthropic", pixels: true, pace: 1.8, passed: 14, cents: 123),
    ]
    private static let routed = [
        RouterModel(id: "openai/gpt-6.1-terra", name: "GPT-6.1 Terra", maker: "OpenAI", pixels: true, chains: true,
                    reasoning: #"{"effort":"none"}"#, extra: #"{"service_tier":"priority"}"#, pace: 0.8, passed: 12, cents: 50),
        RouterModel(id: "deepseek/deepseek-v4.1-flash-1214", name: "DeepSeek V4.1 Flash", maker: "DeepSeek", pixels: false,
                    reasoning: #"{"enabled":false}"#, pace: 0.5, passed: 10, cents: 20),
        RouterModel(id: "anthropic/claude-sonnet-5.6", name: "Claude Sonnet 5.6", maker: "Anthropic", pixels: true,
                    reasoning: #"{"effort":"low"}"#, pace: 1.3, passed: 14, cents: 69),
        RouterModel(id: "anthropic/claude-opus-5.6", name: "Claude Opus 5.6", maker: "Anthropic", pixels: true,
                    reasoning: #"{"effort":"low"}"#, pace: 1.8, passed: 14, cents: 123),
        RouterModel(id: "anthropic/claude-haiku-5.5", name: "Claude Haiku 5.5", maker: "Anthropic", pixels: true,
                    reasoning: #"{"enabled":false}"#, pace: 1.1, passed: 11, cents: 6),
    ]
    static let trials = 14
}
extension RouterSetup.Preset {
    func model(_ service: RouterService) -> RouterModel {
        let tested = RouterModel.tested(service)
        switch (service, self) {
        case (.claude, _): return tested[rawValue]
        case (.openRouter, .fastest): return tested[0]
        case (.openRouter, .balanced): return tested[2]
        case (.openRouter, .careful): return tested[3]
        }
    }
}
