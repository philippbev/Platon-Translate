import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

/// Gemma 4 through MLX. The weights stay in memory for as long as this object exists.
final class GemmaRuntime: TextGenerating {
    private let container: ModelContainer

    private init(container: ModelContainer) { self.container = container }

    /// Without a cache limit of zero, MLX would keep the buffers of the released model for reuse.
    static let memory = ModelMemory(used: { Memory.activeMemory + Memory.cacheMemory }) {
        Memory.cacheLimit = 0
        Memory.clearCache()
    }

    static func load(from directory: URL) async throws -> GemmaRuntime {
        Memory.cacheLimit = 512 * 1024 * 1024
        let runtime = GemmaRuntime(
            container: try await loadModelContainer(from: directory, using: LocalTokenizerLoader())
        )
        // The first run compiles the GPU kernels; do that before the user needs a result.
        _ = try await runtime.generate(
            instruction: "Translate from German to English. Output only the translation.", content: "Hallo")
        return runtime
    }

    func generate(instruction: String, content: String) async throws -> String {
        let prompt = "<bos><|turn>user\n\(Self.neutralized(instruction))\n\n\(Self.neutralized(content))"
            + "<turn|>\n<|turn>model\n"
        return try await container.perform { context in
            try Task.checkCancellation()
            let ids = context.tokenizer.encode(text: prompt, addSpecialTokens: false)
            var output: [Int] = []
            var reachedLimit = false
            let stream = try generateTokens(
                input: LMInput(tokens: MLXArray(ids)),
                parameters: GenerateParameters(maxTokens: max(256, ids.count * 3), temperature: 0),
                context: context
            )
            for await event in stream {
                // Leaving the loop ends the stream and with it the generation.
                if Task.isCancelled { break }
                switch event {
                case .token(let id): output.append(id)
                case .info(let info): if case .length = info.stopReason { reachedLimit = true }
                }
            }
            try Task.checkCancellation()
            if reachedLimit { throw LocalTranslationError.outputTooLong }
            return context.tokenizer.decode(tokenIds: output, skipSpecialTokens: true)
        }
    }

    /// Control tokens typed or pasted by the user must not end the turn or start a new one.
    static func neutralized(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"<(\|["a-z_]+\|?>|["a-z_]+\|>|\|"\|>|(?:bos|eos|pad|unk|mask)>)"#,
            with: "< $1", options: .regularExpression)
    }
}

private struct LocalTokenizerLoader: TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }
    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
    }
}
