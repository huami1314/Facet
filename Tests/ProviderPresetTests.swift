// SPDX-License-Identifier: GPL-3.0-only
// Standalone Foundation checks. Run scripts/test-provider-presets.sh.
import Foundation

@main
struct ProviderPresetTests {
    static func main() {
        let ids = providerPresets.map(\.id)
        precondition(Set(ids).count == ids.count, "preset ids must be unique")

        // Every preset talks HTTPS, and the request paths stay on the preset's own host.
        for preset in providerPresets {
            let base = URL(string: preset.baseURL)
            precondition(base?.scheme == "https", "\(preset.id) must use https")
            precondition(!preset.defaultModel.isEmpty, "\(preset.id) needs a default model")
            for path in ["/chat/completions", "/models"] {
                let url = URL(string: normalizedBaseURL(preset.baseURL) + path)
                precondition(url?.host == base?.host, "\(preset.id) \(path) left its host")
            }
        }

        guard let aiml = providerPresets.first(where: { $0.id == "aimlapi" }) else {
            preconditionFailure("AI/ML API preset is missing")
        }
        precondition(aiml.name == "AI/ML API")
        precondition(aiml.baseURL == "https://api.aimlapi.com/v1")
        precondition(aiml.defaultModel == "openai/gpt-4.1-mini")
        // Exact host, not a lookalike such as api.aimlapi.com.example.net.
        precondition(URL(string: normalizedBaseURL(aiml.baseURL) + "/chat/completions")?.host == "api.aimlapi.com")
        precondition(URL(string: normalizedBaseURL(aiml.baseURL) + "/models")?.absoluteString
            == "https://api.aimlapi.com/v1/models")

        // Adding a preset must not change the existing ones: each keeps its URL and model.
        let existing: [(String, String, String)] = [
            ("deepseek", "https://api.deepseek.com/v1", "deepseek-chat"),
            ("deepseek-r1", "https://api.deepseek.com/v1", "deepseek-reasoner"),
            ("openai", "https://api.openai.com/v1", "gpt-4o-mini"),
            ("openrouter", "https://openrouter.ai/api/v1", "deepseek/deepseek-r1"),
            ("gemini", "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-2.5-flash"),
        ]
        for (id, url, model) in existing {
            guard let preset = providerPresets.first(where: { $0.id == id }) else {
                preconditionFailure("\(id) preset disappeared")
            }
            precondition(preset.baseURL == url && preset.defaultModel == model, "\(id) preset changed")
        }
        precondition(ids.firstIndex(of: "aimlapi")! == ids.firstIndex(of: "openrouter")! + 1,
                     "AI/ML API sits next to OpenRouter")

        print("Presets: \(ids.joined(separator: ", "))")
    }
}
