import Foundation

// MARK: - the numbers the APP knows (never the runner's to invent)

// The structured sidecar splits ownership. The runner reads prose and returns meaning — decisions,
// action items, entities. It must NOT be asked how long a meeting ran or who talked more: it cannot
// know, and asked anyway it will produce a plausible number. Those come from the transcripts, which
// the app already has, so they are computed here and attached under a separate `facts` key the
// runner never writes. See DESIGN-web-window.md §6.

/// What one transcript says about its own shape. `seconds` is the span from its first stamp to its
/// last — the recording may be longer, but this is the part that produced text.
struct TranscriptFacts: Equatable {
    var seconds: Int
    var startSeconds: Int              // first stamp, as seconds past midnight
    var speech: [String: Int] = [:]    // speaker → seconds attributed
}

/// A single utterance credited to one speaker is capped at this. Without a cap, a lunch break between
/// two stamps would be attributed to whoever spoke last and the share would be fiction.
let digestUtteranceCapSeconds = 60

/// Derive a transcript's span and per-speaker share from its own stamped lines. Pure.
///
/// Each line is credited with the gap to the NEXT stamp (capped), which measures time rather than
/// counting characters — a fast talker and a slow one are then compared on the axis that matters.
/// The last line has no successor, so it is credited nothing rather than a guess.
func transcriptFacts(_ text: String) -> TranscriptFacts? {
    var stamps: [(at: Int, who: String)] = []
    for line in text.components(separatedBy: .newlines) {
        guard let parsed = transcriptLineStamp(line) else { continue }
        var rest = String(line.dropFirst(parsed.length)).trimmingCharacters(in: .whitespaces)
        var who = ""
        if let r = rest.range(of: #"^\S{1,12}:"#, options: .regularExpression) {
            who = String(rest[r].dropLast())
            rest = String(rest[r.upperBound...])
        }
        stamps.append((parsed.clockSeconds, who))
    }
    guard let first = stamps.first, let last = stamps.last, stamps.count > 1 else { return nil }
    var f = TranscriptFacts(seconds: wrappedGap(from: first.at, to: last.at), startSeconds: first.at)
    for i in 0..<(stamps.count - 1) where !stamps[i].who.isEmpty {
        let gap = min(wrappedGap(from: stamps[i].at, to: stamps[i + 1].at), digestUtteranceCapSeconds)
        f.speech[stamps[i].who, default: 0] += gap
    }
    return f
}

/// Seconds from `from` to `to`, rolling over midnight — a meeting that crosses 00:00 must not report
/// a negative length. A backwards jump of more than 12 h is treated as disorder, not a rollover.
func wrappedGap(from: Int, to: Int) -> Int {
    var d = to - from
    if d < 0 {
        d += 24 * 3600
        if d >= 12 * 3600 { return 0 }
    }
    return d
}

/// A meeting's name as a person reads it. `facts.meetings` was written straight from the file stem, so
/// the digest's timeline band labelled the day with "2026-09-02-1700-spec-gap-review" — the file
/// name leaking onto the app's most finished screen. A stem carries the same title with the date, the
/// time and the hyphens still in it; anything else is already a name and is left alone. Applied when the
/// sidecar is written AND when it is read, so the ones already on disk read right too. Pure + selftested.
func digestMeetingTitle(_ raw: String) -> String {
    guard let p = parseLibraryStem(raw) else { return raw }
    return p.title ?? ""
}

/// The app-owned block: total recorded time, each meeting's start and length, and the day's speaker
/// share. Every value here is measured, so the renderer can show a number without hedging it.
func digestFactsObject(meetings: [(title: String, facts: TranscriptFacts)]) -> [String: Any] {
    var speech: [String: Int] = [:]
    for m in meetings { for (who, s) in m.facts.speech { speech[who, default: 0] += s } }
    return [
        "recordedSeconds": meetings.reduce(0) { $0 + $1.facts.seconds },
        "meetings": meetings.map {
            ["title": $0.title, "startSeconds": $0.facts.startSeconds, "seconds": $0.facts.seconds]
        },
        // Sorted so the sidecar is stable and diffable, like validateStructuredDigest's sortedKeys.
        "speech": speech.sorted { $0.key < $1.key }.map { ["speaker": $0.key, "seconds": $0.value] },
    ]
}

/// Attach `facts` to an already-VALIDATED sidecar. Returns nil if the sidecar isn't parseable, so a
/// broken one is never silently rewritten; an existing `facts` is replaced, because the app's own
/// measurement is always the newer truth.
func attachDigestFacts(_ json: String, facts: [String: Any]) -> String? {
    guard let data = json.data(using: .utf8),
          var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    obj["facts"] = facts
    guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return nil }
    return String(decoding: out, as: UTF8.self)
}
