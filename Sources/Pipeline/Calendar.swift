import AppKit
import AVFoundation
import Compression
import EventKit
import Foundation

/// A calendar event reduced to what titling a recorded segment depends on — a pure stand-in for
/// `EKEvent` so the choice below is directly testable.
struct EventCandidate: Equatable {
    let title: String
    let start: Date
    let end: Date
    let hasLink: Bool   // a Zoom/Meet/Teams/Webex URL sits somewhere on the event
}

/// Seconds of the recorded segment `[segStart, segEnd]` the event actually covers.
func eventOverlap(_ e: EventCandidate, segStart: Date, segEnd: Date) -> TimeInterval {
    max(0, min(e.end, segEnd).timeIntervalSince(max(e.start, segStart)))
}

/// Can this event plausibly be what the segment recorded? It must overlap at least HALF of whichever
/// is shorter — itself, or the segment. Any positive overlap used to qualify, so the next meeting
/// bleeding two minutes into a 62-minute recording could title the whole thing. Half-of-the-shorter
/// still admits a one-minute tail that lies wholly inside a 90-minute meeting: that IS the meeting.
func explainsSegment(_ e: EventCandidate, segStart: Date, segEnd: Date) -> Bool {
    let ov = eventOverlap(e, segStart: segStart, segEnd: segEnd)
    guard ov > 0 else { return false }   // caught only by the ±padding: it belongs to a neighbour
    let shorter = min(e.end.timeIntervalSince(e.start), segEnd.timeIntervalSince(segStart))
    return ov * 2 >= shorter
}

/// Index of the event that best titles a recorded segment. Among the events that could plausibly BE
/// the segment, a meeting link decides: it separates a real online meeting from the all-day offsite
/// and the personal blocks sitting on top of it — a 32-minute "Service Mesh Weekly Sync" should win
/// over a 58-minute "인버터". Raw overlap cannot make that call, which is why the eligibility floor,
/// not the ordering, is what keeps a 2-minute sliver from stealing the name. Pure + selftested.
func bestEventIndex(segStart: Date, segEnd: Date, candidates: [EventCandidate]) -> Int? {
    func ov(_ e: EventCandidate) -> TimeInterval { eventOverlap(e, segStart: segStart, segEnd: segEnd) }
    return candidates.indices
        .filter { explainsSegment(candidates[$0], segStart: segStart, segEnd: segEnd) }
        .sorted { i, j in
            let a = candidates[i], b = candidates[j]
            if a.hasLink != b.hasLink { return a.hasLink }     // an online meeting beats a calendar block
            if ov(a) != ov(b) { return ov(a) > ov(b) }         // then the one that fills the segment
            if a.start != b.start { return a.start < b.start } // still tied → earliest, then by title,
            return a.title < b.title                           // so the pick never depends on EK order
        }
        .first
}

/// Is a calendar meeting live right now (± `padding`)? The gate for "record only during meetings":
/// `now` ∈ [start − pad, end + pad) for a real (end > start) event. A negative OR non-finite padding
/// is clamped to 0 (it must neither shrink nor blow the window open); zero-duration events are ignored.
func meetingActiveNow(_ events: [EventCandidate], now: Date, padding: TimeInterval) -> Bool {
    let pad = padding.isFinite ? max(0, padding) : 0
    return events.contains {
        $0.end > $0.start && now >= $0.start.addingTimeInterval(-pad) && now < $0.end.addingTimeInterval(pad)
    }
}

/// The calendar gate's padding in seconds, clamped to [0, 24h] so a huge pref value can't overflow the
/// `Int × 60` (Swift traps on overflow) nor make the gate absurdly always-on. Pure + selftested.
/// The calendar event's notes, prepared for embedding in a transcript: HTML flattened to text,
/// trimmed, nil when empty, and capped — meeting invites often carry pages of dial-in boilerplate
/// that would drown the transcript. Pure + selftested.
///
/// Invites arrive as HTML (a Zoom invite is a block of anchors and <br>), and a transcript is
/// markdown that people and LLMs read: the tags showed up as literal text everywhere the file was
/// rendered. Flatten at the door — every consumer (reader, summarizer, exporter) gets the same
/// clean text, and no surface has to decide whether to trust pasted markup.
func calendarNotesForTranscript(_ raw: String?, cap: Int = 4000) -> String? {
    guard let raw, !raw.isEmpty else { return nil }
    let t = flattenNoteHTML(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return nil }
    return t.count <= cap ? t : String(t.prefix(cap)) + "…"
}

/// HTML → readable text: line breaks become newlines, an anchor keeps its visible text (or its URL
/// when the text is empty), every other tag is dropped, and entities come back to characters.
/// Text that never was HTML passes through untouched. Pure + selftested.
func flattenNoteHTML(_ raw: String) -> String {
    var s = raw
    // <br>, </p>, </div>, </li> end a line; a bare <p>/<div> opening does too.
    // </li> is absent on purpose: the <li> opener already starts the line, and breaking on both
    // put a blank line between every bullet.
    s = s.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</tr>", with: "\n",
                               options: .regularExpression)
    s = s.replacingOccurrences(of: "(?i)<li[^>]*>", with: "\n- ", options: .regularExpression)
    // An anchor keeps what the reader saw; an empty label falls back to the href.
    s = s.replacingOccurrences(
        of: "(?is)<a[^>]*href=[\"']([^\"']*)[\"'][^>]*>(.*?)</a>",
        with: "$2", options: .regularExpression)
    s = s.replacingOccurrences(of: "(?s)<[^>]+>", with: "", options: .regularExpression)
    for (entity, char) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
                           ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")] {
        s = s.replacingOccurrences(of: entity, with: char)
    }
    // Collapse the runs of blank lines the tag removal leaves behind.
    s = s.replacingOccurrences(of: "[ \\t]+\n", with: "\n", options: .regularExpression)
    return s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
}

func calendarPadSeconds(_ minutes: Int) -> TimeInterval {
    TimeInterval(max(0, min(minutes, 1440)) * 60)
}

// MARK: - calendar lookup (title a transcript from the overlapping event)

/// Reads the user's calendars (EventKit): titles a transcript from the overlapping meeting, and gates
/// recording on a live meeting (the "record only during meetings" feature).
enum CalendarLookup {
    // Two stores so the main-thread recording gate never touches the SAME EKEventStore concurrently with
    // the pipeline's background match()/titling (EventKit permission is app-wide, so no extra prompt).
    static let store = EKEventStore()      // pipeline (background queue): match() + titling
    static let gateStore = EKEventStore()  // main thread: the recording gate (meetingLiveNow)

    static var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Trigger the one-time Calendar permission prompt (no-op if already decided).
    static func requestAccess() {
        store.requestFullAccessToEvents { ok, err in
            if let err = err { elog("calendar access: \(err)") } else { elog("calendar access granted=\(ok)") }
        }
    }

    /// Is a chosen-calendar meeting live right now (± `padMinutes`)? The calendar gate for "record only
    /// during meetings", over the same calendars titling uses (empty selection = all). All-day and
    /// zero-duration events are ignored. Returns false when unauthorized — the recording-window
    /// decision fails OPEN on `authorized`, so gating never silently stops recording without access.
    static func meetingLiveNow(padMinutes: Int) -> Bool {
        guard authorized else { return false }
        let now = Date()
        let pad = calendarPadSeconds(padMinutes)   // clamped [0, 24h] — overflow-safe (see the helper)
        // Tiny window (a few events) → a fast synchronous fetch; only runs when the user opted into gating.
        let pred = gateStore.predicateForEvents(withStart: now.addingTimeInterval(-pad - 60),
                                                end: now.addingTimeInterval(pad + 60),
                                                calendars: selectedCalendars(in: gateStore))
        let events = gateStore.events(matching: pred)
            .filter { !$0.isAllDay && !($0.title ?? "").isEmpty }
            .map { EventCandidate(title: $0.title, start: $0.startDate, end: $0.endDate, hasLink: false) }
        return meetingActiveNow(events, now: now, padding: pad)
    }

    /// `start` is the EVENT's start (not the segment's) — a transcript stamps itself with the meeting's
    /// time when one maps. See `transcriptStart`. `notes` is the event's body (agenda/메모), attached to
    /// the transcript so the summarizer gets the meeting's context alongside what was said.
    struct Match { let title: String; let link: String?; let attendees: [String]; let start: Date; let notes: String? }

    /// QA seam: when set, `match` selects from these candidates instead of querying EventKit — a scenario
    /// drives titling through the real `process()` path with deterministic events, no calendar access.
    /// The selection still goes through the real `bestEventIndex` (floor + ranking).
    nonisolated(unsafe) static var eventsOverrideForTest: [EventCandidate]?

    /// The event calendars the user chose to source titles from (by title). Empty selection — or a
    /// selection that matches nothing (e.g. a renamed calendar) — means "all calendars" (nil).
    static var selectedCalendars: [EKCalendar]? { selectedCalendars(in: store) }

    /// Calendars are store-scoped in EventKit (a predicate must use calendars from the store it queries),
    /// so the gate resolves its selection against its OWN store.
    private static func selectedCalendars(in store: EKEventStore) -> [EKCalendar]? {
        let names = (Pref.d.stringArray(forKey: Pref.calendars) ?? [])
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return nil }
        let want = Set(names)
        let cals = store.calendars(for: .event).filter { want.contains($0.title) }
        return cals.isEmpty ? nil : cals
    }

    /// Titles of all available event calendars (deduped, sorted) — for the Settings picker.
    static func availableCalendarNames() -> [String] {
        guard authorized else { return [] }
        return Array(Set(store.calendars(for: .event).map { $0.title })).sorted()
    }

    /// Calendars with the color the user assigned them in Calendar.app, so the picker reads like the
    /// calendar they already know. `EKCalendar.color` is normalized to sRGB before use — a calendar can
    /// carry a color in another space, and the components are only meaningful once converted (same
    /// approach as maccal's `hexColor`). Deduped by title (first color wins), sorted by title.
    static func availableCalendars() -> [(name: String, color: NSColor)] {
        guard authorized else { return [] }
        var byName: [String: NSColor] = [:]
        for c in store.calendars(for: .event) where byName[c.title] == nil {
            byName[c.title] = c.color?.usingColorSpace(.sRGB) ?? .secondaryLabelColor
        }
        return byName.keys.sorted().map { ($0, byName[$0]!) }
    }

    /// Best event overlapping [start, end] — the one that fills most of it (see `bestEventIndex`).
    static func match(start: Date, end: Date) -> Match? {
        if let ov = eventsOverrideForTest {
            guard let i = bestEventIndex(segStart: start, segEnd: end, candidates: ov) else { return nil }
            let c = ov[i]
            return Match(title: c.title, link: nil, attendees: [], start: c.start, notes: nil)
        }
        guard authorized else { return nil }
        let pred = store.predicateForEvents(withStart: start.addingTimeInterval(-300), end: end.addingTimeInterval(60), calendars: selectedCalendars)
        let events = store.events(matching: pred).filter { !$0.isAllDay && !($0.title ?? "").isEmpty }
        guard !events.isEmpty else { return nil }

        func link(_ e: EKEvent) -> String? {
            let hay = [e.location, e.notes, e.url?.absoluteString].compactMap { $0 }.joined(separator: "\n")
            let pats = ["zoom.us/j/", "zoom.us/my/", "zoom.us/s/", "meet.google.com/", "teams.microsoft.com/", "webex.com/"]
            for tok in hay.split(whereSeparator: { " \n\t\r<>\"'(),".contains($0) }) {
                let s = String(tok)
                if pats.contains(where: { s.lowercased().contains($0) }) { return s }
            }
            return nil
        }

        // An event caught only by the ±padding has zero true overlap: it belongs to the NEXT segment, and
        // since the event's start stamps the file name, keeping it makes two segments collide.
        let candidates = events.map {
            EventCandidate(title: $0.title, start: $0.startDate, end: $0.endDate, hasLink: link($0) != nil)
        }
        guard let i = bestEventIndex(segStart: start, segEnd: end, candidates: candidates) else { return nil }
        let chosen = events[i]
        let names = (chosen.attendees ?? []).compactMap { $0.name }.filter { !$0.isEmpty }
        return Match(title: chosen.title, link: link(chosen), attendees: names, start: chosen.startDate,
                     notes: chosen.notes)
    }
}
