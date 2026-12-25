import EventKit
import Foundation

@MainActor
final class MeetingSource {
    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var refused: Bool { [.denied, .restricted, .writeOnly].contains(EKEventStore.authorizationStatus(for: .event)) }

    func watch(_ changed: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
    }

    func ask() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    func upcoming(now: Date = .now) -> [Meeting] {
        guard allowed else { return [] }
        let range = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(12 * 3600), calendars: nil)
        return store.events(matching: range)
            .filter { event in
                !event.isAllDay && event.status != .canceled &&
                    !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
            }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                Meeting(id: "\(event.eventIdentifier ?? "")@\(event.startDate.timeIntervalSince1970)",
                        title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                        link: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
            }
    }
}

enum MeetingLink {
    static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com"]

    /// Invites come from other people, so only https links to known meeting services count.
    static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme == "https", let host = url.host()?.lowercased() else { continue }
                if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}
