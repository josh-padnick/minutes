import EventKit

/// Upcoming events from the calendars on this Mac, which include Google's once the account is added in System
/// Settings. Which of them are calls, and what to do about them, is up to the app.
enum Agenda {
    static func upcoming(days: Int) -> [[String: Any]] {
        let store = EKEventStore()
        store.refreshSourcesIfNecessary()
        let now = Date()
        let window = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(Double(days) * 86_400), calendars: nil)
        return store.events(matching: window)
            .filter { !$0.isAllDay && $0.status != .canceled && $0.endDate > now && isMine($0) }
            .map { event in
                let people = (event.attendees ?? []).filter { !$0.isCurrentUser && $0.participantType != .room && $0.participantType != .resource }
                return [
                    // A repeating event has one identifier, so the time tells its meetings apart.
                    "id": "\(event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier)/\(milliseconds(event.occurrenceDate ?? event.startDate))",
                    "title": event.title ?? "",
                    "start": milliseconds(event.startDate),
                    "end": milliseconds(event.endDate),
                    "people": people.compactMap(\.name),
                    // Where calendars keep the link to the call. Google puts Meet's in the notes.
                    "text": [event.url?.absoluteString, event.location, event.notes.map { String($0.prefix(8_000)) }].compactMap { $0 }.joined(separator: "\n"),
                ]
            }
    }

    /// Leaves out what the user declined, and meetings on a colleague's calendar they can only look at.
    private static func isMine(_ event: EKEvent) -> Bool {
        if let me = event.attendees?.first(where: \.isCurrentUser) { return me.participantStatus != .declined }
        return event.calendar.allowsContentModifications
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1_000) }
}
