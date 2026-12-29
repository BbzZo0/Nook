import Foundation

/// One-shot suggestions shared across displays. Check them only when opening
/// the island. No timers, retained images, message bodies or automatic launches.
final class SceneHints {
    private var image: (id: UUID, expires: Date)?
    private var seenMeetings = [String: Date]()

    func clear() {
        image = nil
        seenMeetings.removeAll()
    }

    func copied(_ clip: Clip) {
        guard clip.isImage else { return }
        image = (clip.id, clip.captured.addingTimeInterval(15))
    }

    func next(store: Store, inbox: CodexInbox, agendaBanner: Bool, now: Date = Date()) -> Page? {
        guard store.smartScenes else { return nil }
        let agenda = store.agenda
        if agendaBanner && agenda.enabled && agenda.alerts && agenda.state == .ready { return .agenda }
        if let image {
            if now < image.expires, store.clipboard.recording, store.clipboard.screenshot(image.id) != nil {
                return .screenshots
            }
            self.image = nil
        }
        if upcoming(agenda, now: now) != nil { return .agenda }
        return inbox.suggestedChat == nil ? nil : .codex
    }

    func openedScreenshots() { image = nil }

    func upcoming(_ agenda: Agenda, now: Date = Date()) -> AgendaEntry? {
        guard agenda.enabled, agenda.alerts, agenda.state == .ready else { return nil }
        seenMeetings = seenMeetings.filter { $0.value > now }
        return agenda.entries.first {
            !$0.allDay && $0.meeting != nil && $0.start > now && $0.start.timeIntervalSince(now) <= AgendaPlan.lead
                && seenMeetings[$0.key] == nil
        }
    }

    func openedMeeting(_ entry: AgendaEntry) { seenMeetings[entry.key] = entry.start }
}
