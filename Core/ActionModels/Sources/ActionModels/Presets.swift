import Foundation

extension ChatCompletionsActionModel {
    /// How long inkling-2-small reasons before it answers. Reasoning always stays on: with it
    /// off, the model leaked its thinking into the answer.
    public enum InklingReasoning: String, Sendable {
        /// The endpoint's default effort. The most accurate setting measured.
        case standard
        /// `reasoning_effort` "low": about 300 ms faster, but in testing it often answered with
        /// no action or a mis-aimed point tap.
        case low
        /// `reasoning_effort` "minimal": faster still, and less reliable than `low`.
        case minimal
    }

    /// inkling-2-small on Cerebras, the primary when there is no OpenRouter key. `max_tokens` leaves room for about 1,000
    /// reasoning tokens plus the answer.
    /// `cacheKey` is sent as `prompt_cache_key`: a routing hint that sends this phone's requests
    /// to the same Cerebras backend, so the shared start of every request (the system prompt, then
    /// within a task the instruction and steps taken) is read from Cerebras' prompt cache. Cached
    /// tokens do not count toward the free trial's 30K uncached tokens a minute.
    public static func inkling(apiKey: String, reasoning: InklingReasoning = .standard, cacheKey: String? = nil) -> ChatCompletionsActionModel {
        // Cerebras reserves the input plus max_tokens against the per-minute limit before it runs a
        // request, so keep max_tokens near what a reply needs (replies measured 40-480 tokens).
        var extraBody: [String: JSONValue] = ["max_tokens": 1200, "stream_options": ["include_usage": true]]
        if reasoning != .standard { extraBody["reasoning_effort"] = .string(reasoning.rawValue) }
        if let cacheKey { extraBody["prompt_cache_key"] = .string(String(cacheKey.prefix(64))) }
        return ChatCompletionsActionModel(Configuration(
            endpoint: URL(string: "https://api.cerebras.ai/v1/chat/completions")!,
            apiKey: apiKey,
            model: "inkling-2-small",
            name: reasoning == .standard ? "inkling-2-small" : "inkling-2-small (\(reasoning.rawValue) reasoning)",
            extraBody: extraBody,
            timeout: 10,
            // On an unclear screen it often decides in its reasoning and then answers nothing
            // (3 of 3 times on Stardive's own screen). The reminder alone fixed 2 of 3.
            answerReminder: "Now reply with the action lines only, at least one.",
            salvagesReasoning: true
        ))
    }

    /// The OpenRouter endpoint every OpenRouter preset posts to.
    private static let openRouter = URL(string: "https://openrouter.ai/api/v1/chat/completions")!

    /// DeepSeek V4.1 Flash (the December 14 build) through OpenRouter, the fast primary: about
    /// 0.3 to 0.5 s to its first action, with its default reasoning (some 30 tokens a look).
    ///
    /// Only the providers' fast tiers are used, quickest first; all three were equally accurate.
    /// The ordinary tiers of the same model run at a third of the speed, so a request is never
    /// routed to them: when all three fast tiers are down the request fails and the caller's
    /// fallback model answers.
    public static func deepSeekFlash(apiKey: String) -> ChatCompletionsActionModel {
        ChatCompletionsActionModel(Configuration(
            endpoint: openRouter,
            apiKey: apiKey,
            model: "deepseek/deepseek-v4.1-flash-1214",
            name: "deepseek-v4.1-flash",
            extraBody: [
                "max_tokens": 2000,
                "usage": ["include": true],
                "provider": [
                    "order": ["modal/fast", "fireworks/ultrafast", "particle-ai/us/fast"],
                    "allow_fallbacks": false,
                ],
            ],
            timeout: 8
        ))
    }

    /// openai/gpt-6.1-terra on OpenAI's priority tier through OpenRouter: accurate, about 1.1 s
    /// to its first action. Falls back to OpenAI's ordinary tier when the priority one is down.
    public static func terraFast(apiKey: String) -> ChatCompletionsActionModel {
        ChatCompletionsActionModel(Configuration(
            endpoint: openRouter,
            apiKey: apiKey,
            model: "openai/gpt-6.1-terra",
            name: "gpt-6.1-terra",
            extraBody: [
                "max_tokens": 2000,
                "usage": ["include": true],
                "provider": ["order": ["openai/fast", "openai"], "allow_fallbacks": false],
            ],
            timeout: 15
        ))
    }

    /// openai/gpt-6.1-terra on GMI Cloud: accurate, but takes about 3 to 5 seconds. Used only
    /// when there is no OpenRouter key.
    public static func terra(apiKey: String) -> ChatCompletionsActionModel {
        ChatCompletionsActionModel(Configuration(
            endpoint: URL(string: "https://api.gmi-serving.com/v1/chat/completions")!,
            apiKey: apiKey,
            model: "openai/gpt-6.1-terra",
            name: "gpt-6.1-terra",
            extraBody: ["stream_options": ["include_usage": true]]
        ))
    }

    /// google/gemini-3.5-flash-lite on GMI Cloud. It writes tap points as 0-1000 of the screen
    /// whatever the prompt says, so it is shown and read positions that way.
    public static func flashLite(apiKey: String) -> ChatCompletionsActionModel {
        ChatCompletionsActionModel(Configuration(
            endpoint: URL(string: "https://api.gmi-serving.com/v1/chat/completions")!,
            apiKey: apiKey,
            model: "google/gemini-3.5-flash-lite",
            name: "gemini-3.5-flash-lite",
            extraBody: ["stream_options": ["include_usage": true]],
            coordinates: .normalized1000
        ))
    }
}
