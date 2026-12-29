import Foundation

// MARK: - pure month-grid decisions (selftested)

/// The weeks of `month` ("yyyy-MM") as rows of seven "yyyy-MM-dd" cells, nil-padded before the 1st
/// and after the last day, honoring the calendar's firstWeekday. Pure — the view just renders it.
func monthGrid(_ month: String, calendar: Calendar = .current) -> [[String?]] {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM"
    guard let first = f.date(from: month),
          let days = calendar.range(of: .day, in: .month, for: first) else { return [] }
    let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    var cells = [String?](repeating: nil, count: lead)
    for d in days { cells.append(String(format: "%@-%02d", month, d)) }
    while cells.count % 7 != 0 { cells.append(nil) }
    return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0 ..< $0 + 7]) }
}

/// `month` ("yyyy-MM") shifted by `by` months — the ‹ › navigation. Pure.
func monthShift(_ month: String, by: Int, calendar: Calendar = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM"
    guard let d = f.date(from: month), let s = calendar.date(byAdding: .month, value: by, to: d) else { return month }
    return f.string(from: s)
}

/// Weekday header letters starting at the calendar's firstWeekday (e.g. S M T W T F S). Pure.
func weekdayHeaders(calendar: Calendar = .current) -> [String] {
    // 이름은 창의 언어를 따른다. Calendar에 물으면 기계의 로케일을 읽어, 창은 영어인데 요일만
    // 한국어인 달력이 나온다. 주 시작 요일은 사용자 설정 그대로 쓴다.
    uiWeekdayNames(firstWeekday: calendar.firstWeekday)
}

/// The grid's working calendar: always GREGORIAN — the library's "yyyy-MM-dd" stems are Gregorian
/// by construction, and a Buddhist/Japanese system calendar would mis-place every cell — with
/// English symbols to match the app's UI language, keeping the user's week start and timezone.
func libraryGridCalendar(from current: Calendar = .current) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.locale = Locale(identifier: "en_US_POSIX")
    c.firstWeekday = current.firstWeekday
    c.timeZone = current.timeZone
    return c
}

// MARK: - month-VIEW (the big Calendar.app-style grid: entries shown as chips inside each day cell)

/// The one-line label for a month-view chip. Pure so the cell text is selftested.
func monthChipLabel(_ e: LibraryEntry) -> String {
    switch e.kind {
    case .digest: return "Daily digest"
    case .audio: return "\(e.time ?? "--:--")  audio"
    case .transcript: return "\(e.time ?? "--:--")  \(e.title ?? "(untitled)")"
    }
}

/// What a day cell shows: the first `max` entries as chips, plus an overflow count for the rest (a
/// "+N" affordance). Entries arrive already ordered (digest first, then earliest→latest). Pure.
func monthCellChips(_ entries: [LibraryEntry], max: Int = 3) -> (chips: [LibraryEntry], overflow: Int) {
    let shown = Array(entries.prefix(max))
    return (shown, Swift.max(0, entries.count - shown.count))
}

/// Group day-rows into a "yyyy-MM-dd" → entries map for O(1) cell lookup while laying out the grid. Pure.
func entriesByDayMap(_ days: [LibraryDay]) -> [String: [LibraryEntry]] {
    Dictionary(days.map { ($0.day, $0.entries) }, uniquingKeysWith: { a, _ in a })
}
