import AppIntents
import Observation

/// Siri chỉ mở được cuộc trò chuyện; phần nghe và trả lời là của trợ lý DeckLink.
@MainActor @Observable
final class SiriRequest { static let shared = SiriRequest(); var talk = false }

struct TalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Nói chuyện với trợ lý"
    static let description = IntentDescription("Mở DeckLink và bắt đầu trò chuyện ngay.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { SiriRequest.shared.talk = true; return .result() }
}

struct DeckLinkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkIntent(), phrases: ["Nói chuyện với \(.applicationName)", "Mở trợ lý \(.applicationName)", "Gọi \(.applicationName)"],
                    shortTitle: "Trợ lý", systemImageName: "waveform")
    }
}
