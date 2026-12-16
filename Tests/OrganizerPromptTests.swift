// SPDX-License-Identifier: GPL-3.0-only
// Standalone Foundation checks. Run scripts/test-organizer-prompt.sh.
import Foundation

@main
struct OrganizerPromptTests {
    static func main() {
        for blank in ["", "  \t\r\n", "　\n"] {
            var draft = OrganizerPromptDraft(text: blank)
            precondition(!draft.hasText)
            precondition(draft.take(isGenerating: false, hasMarkedText: false) == nil)
            precondition(draft.text == blank)
        }

        var draft = OrganizerPromptDraft(text: "把 she jiao")
        precondition(draft.take(isGenerating: false, hasMarkedText: true) == nil)
        precondition(draft.text == "把 she jiao")

        // Candidate selection can change just the marked range. Neither the first tap
        // during composition nor a tap during generation should consume the draft.
        let committed = "把社交放在第一页\n保留文件夹 📂"
        draft.text = committed
        precondition(draft.hasText)
        precondition(draft.take(isGenerating: false, hasMarkedText: true) == nil)
        precondition(draft.take(isGenerating: true, hasMarkedText: false) == nil)
        precondition(draft.take(isGenerating: false, hasMarkedText: false) == committed)
        precondition(draft.text.isEmpty && !draft.hasText)
        precondition(draft.take(isGenerating: false, hasMarkedText: false) == nil)

        draft.text = "Keep games together"
        precondition(draft.take(isGenerating: false, hasMarkedText: false) == "Keep games together")
        print("Organizer prompt checks passed")
    }
}
