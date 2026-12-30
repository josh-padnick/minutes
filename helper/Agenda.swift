import EventKit

/// Upcoming events from the calendars on this Mac, which include Google's once the account is added in System
/// Settings. Which of them are calls, and what to do about them, is up to the app.
enum Agenda {
    static func upcoming(days: Int) -> [String: Any] {
        let store = EKEventStore()
        store.refreshSourcesIfNecessary()
        // Holidays, birthdays and calendars the user can only look at hold nothing they were invited to that is
        // not on one of their own as well.
        let mine = store.calendars(for: .event).filter { $0.allowsContentModifications && $0.type != .birthday && $0.type != .subscription }
        let calendars = mine.map { ["id": identifier($0), "name": $0.title, "account": $0.source.title] }
        // Given no calendars, EventKit would search every one.
        guard !mine.isEmpty else { return ["calendars": calendars, "events": [Any]()] }
        let now = Date()
        let window = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(Double(days) * 86_400), calendars: mine)
        let events: [[String: Any]] = store.events(matching: window)
            .filter { !$0.isAllDay && $0.status != .canceled && $0.endDate > now && !isDeclined($0) }
            .map { event in
                let people = (event.attendees ?? []).filter { !$0.isCurrentUser && $0.participantType != .room && $0.participantType != .resource }
                return [
                    // A repeating event has one identifier, so the time tells its meetings apart.
                    "id": "\(event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier)/\(milliseconds(event.occurrenceDate ?? event.startDate))",
                    "calendar": identifier(event.calendar),
                    "title": event.title ?? "",
                    "start": milliseconds(event.startDate),
                    "end": milliseconds(event.endDate),
                    "people": people.compactMap(\.name),
                    // Where calendars keep the link to the call. Google puts Meet's in the notes.
                    "text": [event.url?.absoluteString, event.location, event.notes.map { String($0.prefix(8_000)) }].compactMap { $0 }.joined(separator: "\n"),
                ]
            }
        return ["calendars": calendars, "events": events]
    }

    /// macOS hands out new identifiers when an account is added again, so go by what the user sees.
    private static func identifier(_ calendar: EKCalendar) -> String { "\(calendar.source.title)/\(calendar.title)" }

    private static func isDeclined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1_000) }
}
