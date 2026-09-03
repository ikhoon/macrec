import Foundation

// MARK: - the Today dashboard's pure core (see DESIGN-today.md)

// macrec's recurring failure is the SILENT one — a muted tap, a metric that scored all audio 0 s,
// a discarded segment — invisible until a human noticed hours later. todayHealth() turns each
// class into a visible verdict. It is PURE: everything sampled from the world arrives in
// HealthInputs, so the whole panel is selftestable without a GUI, audio, or the network. The view
// is a dumb renderer of the returned rows.

/// Everything the dashboard needs, sampled from the world and injected (never read inside).
struct HealthInputs {
    var audioGranted = false
    var micGranted = false
    var calendarGranted = false
    var recording = false
    var paused = false
    var micLevel: Float = 0 // 0…1 live input meter
    var sysLevel: Float = 0
    // Passively we CANNOT tell a quiet room from a muted tap (Core Audio tracks ~48 audio
    // processes at all times, so "is anything playing?" can't be read cheaply). The definitive
    // muted-tap check is the Test… button, which runs the real tap-probe; its verdict lands here.
    var captureTest: CaptureTest = .untested
    var modelReady = false
    var modelName = ""
    var modelDownloading = false
    var whisperResolved = false
    var runnerResolved = false
    var runnerName = ""
    var summary: SummaryActivity = .off
    /// The transcript whose summary failed — the file "Retry" would re-run. Empty when there is
    /// nothing to re-run (a failed daily digest, or a failure this process didn't see).
    var summaryFailedTranscript = ""
    var transcriptsToday = 0
    var summariesToday = 0
    var digestEnabled = false
    var digestTime = "20:00"
    var digestRanToday = false
    // A silent outage detected on this run's start (the recorder was dead for a stretch while the mac
    // was awake) — seconds, or 0 when there's nothing to report. Surfaced so a past gap isn't invisible.
    var outageSeconds: Double = 0
    // A run's live mic scored pure silence across consecutive segments earlier today (muted/dead
    // input) — everything was discarded and nothing transcribed. Day-keyed; clears the next day.
    var capturedSilenceToday = false
    var tapFallbackToday = false
    // macOS notification authorization is DEFINITIVELY denied (not merely undetermined). When it is, the
    // outage/health push alerts silently never arrive — the user must be told in-app, or they trust a
    // safety net that isn't there. Default false (assume ok until the async query says otherwise).
    var notificationsDenied = false
    var now = Date()
}

enum HealthLevel: Int, Comparable {
    case ok, warn, bad
    static func < (l: HealthLevel, r: HealthLevel) -> Bool { l.rawValue < r.rawValue }
}

/// The result of the on-demand capture test (the Test… button running tap-probe). Passive sampling
/// can't produce `.silent` — only the real test can, so a quiet room never reads as broken.
enum CaptureTest: Equatable { case untested, captured, silent }

/// What a red/amber row lets the user DO — a control that is shown must act (codebase rule).
enum HealthAction: Equatable {
    case none
    case grantPermissions
    /// The Settings pane to land on, by its exact title. Naming a pane that doesn't exist is the same
    /// defect as not naming one — `paneTitleForTest` asserts every name here resolves. The window used
    /// to throw this away and open whatever pane was last selected, so "Settings…" on a whisper row and
    /// on a summaries row went to the same place.
    case openSettings(pane: String)
    /// 다시 돌릴 트랜스크립트의 경로를 실어 나른다. 경로 없는 "다시 시도"는 무엇을 다시 할지
    /// 모르므로 버튼이 아니다 — 예전에는 이 행동이 실패한 요약이 아니라 지금 녹음 중인 구간을
    /// 전사했다. 누를 수 있는 것과 그것이 하는 일은 한 값에서 나온다.
    case retrySummary(transcript: String)
    case testCapture
    case showLog                    // open the app log (where the #27 "was DOWN" detail lives)
    case openNotificationSettings   // System Settings > Notifications (alerts are off)
}

struct HealthRow: Equatable {
    let group: String
    let title: String
    let detail: String
    let level: HealthLevel
    let action: HealthAction
    // #32: this condition already has its OWN proactive surface (the pipeline's failure notification;
    // the OS permission prompt + tray Grant item), so the closed-window health alert must NOT also push
    // it — else it double-signals. Data-driven so a new self-surfacing row opts out at construction.
    var suppressBackgroundAlert = false
}

/// The whole panel, derived purely. Rows are grouped Capture / Permissions / Pipeline / Today.
/// Every verdict here is pinned by a selftest reproducing the real incident it guards.
func todayHealth(_ i: HealthInputs) -> [HealthRow] {
    var rows: [HealthRow] = []

    // ---- Capture ----
    if i.paused {
        rows.append(HealthRow(group: "Capture", title: "Paused", detail: "Recording is paused.",
                              level: .warn, action: .none))
    } else if !i.recording {
        rows.append(HealthRow(group: "Capture", title: "Not recording",
                              detail: "The engine isn't capturing.", level: .bad, action: .none))
    } else if i.captureTest == .silent {
        // The muted-tap P0 (#132), CONFIRMED by the on-demand test — not a passive guess.
        rows.append(HealthRow(group: "Capture", title: "System audio is silent",
                              detail: "The capture test played a tone but the tap heard nothing — check output routing.",
                              level: .bad, action: .testCapture))
    } else {
        let tested = i.captureTest == .captured ? " · capture verified" : ""
        rows.append(HealthRow(group: "Capture", title: "Recording",
                              detail: String(format: "mic %.0f%% · system %.0f%%%@", i.micLevel * 100, i.sysLevel * 100, tested),
                              level: .ok, action: .testCapture))
    }
    // A past outage detected today — recording is fine NOW, but a gap earlier was invisible until this
    // row (#27). Warn, not bad: the current state is healthy; this is a heads-up that a window was missed.
    if i.outageSeconds > 0 {
        rows.append(HealthRow(group: "Capture", title: "Recorder was down earlier",
                              detail: "No recording for ~\(humanDuration(i.outageSeconds)) today — a meeting in that window may not have been captured. Open the log for details.",
                              level: .warn, action: .showLog))
    }
    // The engine already pushed once at detection, so the row opts out of the background alert.
    if i.capturedSilenceToday {
        rows.append(HealthRow(group: "Capture", title: "Recorded silence earlier",
                              detail: "Some recording earlier today captured no mic audio at all — a muted or wrong input device drops every segment. Check Sound → Input; open the log for details.",
                              level: .warn, action: .showLog, suppressBackgroundAlert: true))
    }
    // The tap-only canary condemned the unbound capture and re-bound the output device (#181's
    // #136 guard). Recording is healthy NOW; this surfaces that the safer shape gave way today.
    if i.tapFallbackToday {
        rows.append(HealthRow(group: "Capture", title: "System-audio capture fell back",
                              detail: "The unbound capture stopped delivering while other apps were playing, so recording re-bound the output device for this run. Open the log for details.",
                              level: .warn, action: .showLog, suppressBackgroundAlert: true))
    }

    // ---- Permissions ----
    for (name, granted) in [("System Audio Recording", i.audioGranted),
                            ("Microphone", i.micGranted),
                            ("Calendar", i.calendarGranted)] {
        // Calendar is optional (titles only) — its absence is a warning, the audio ones are fatal.
        let fatal = name != "Calendar"
        rows.append(HealthRow(group: "Permissions", title: name,
                              detail: granted ? "Granted." : (fatal ? "Denied — capture can't work." : "Denied — transcripts won't get calendar titles."),
                              level: granted ? .ok : (fatal ? .bad : .warn),
                              action: granted ? .none : .grantPermissions,
                              // The OS prompt fires the moment a grant is missing, and the tray Grant item
                              // stays visible — a background push would double-signal (and can't tell a
                              // still-open prompt from a real denial). Let those surfaces own it.
                              suppressBackgroundAlert: true))
    }
    // Notifications OFF means the outage (#27) and health (#32) push alerts silently never arrive — say
    // so in-app (this can't be a push, obviously). suppressBackgroundAlert for that same reason.
    if i.notificationsDenied {
        rows.append(HealthRow(group: "Permissions", title: "Notifications",
                              detail: "Off — macrec's outage and health alerts won't reach you. Turn them on in System Settings.",
                              level: .warn, action: .openNotificationSettings, suppressBackgroundAlert: true))
    }

    // ---- Pipeline ----
    if i.modelReady {
        rows.append(HealthRow(group: "Pipeline", title: "Model", detail: healthDetail(i.modelName, "ready"),
                              level: .ok, action: .none))
    } else {
        rows.append(HealthRow(group: "Pipeline", title: "Model",
                              detail: healthDetail(i.modelName, i.modelDownloading ? "downloading…" : "not downloaded"),
                              level: i.modelDownloading ? .warn : .bad,
                              action: i.modelDownloading ? .none : .openSettings(pane: "Transcription")))
    }
    if !i.whisperResolved {
        rows.append(HealthRow(group: "Pipeline", title: "whisper-cli", detail: "Not found on PATH.",
                              level: .bad, action: .openSettings(pane: "Transcription")))
    }
    // The summary runner row — only meaningful when summaries are on.
    switch i.summary {
    case .off:
        break
    case .idle:
        rows.append(pipelineRunnerRow(i, detail: "after the next transcript"))
    case .running(let f):
        rows.append(HealthRow(group: "Pipeline", title: "Summary", detail: "running… \(f)",
                              level: .warn, action: .none))
    case .done(let f, _):
        rows.append(HealthRow(group: "Pipeline", title: "Summary", detail: "last: \(f)",
                              level: .ok, action: .none))
    case .failed(let f, _, let reason):
        rows.append(HealthRow(group: "Pipeline", title: "Summary FAILED",
                              detail: "\(f) — \(reason ?? "unknown reason")", level: .bad,
                              action: i.summaryFailedTranscript.isEmpty
                                  ? .none : .retrySummary(transcript: i.summaryFailedTranscript),
                              suppressBackgroundAlert: true))   // the pipeline already pushes its own "Summary failed"
    }

    // ---- Today ----
    rows.append(HealthRow(group: "Today", title: "Transcribed",
                          detail: "\(i.transcriptsToday) transcript\(i.transcriptsToday == 1 ? "" : "s"), \(i.summariesToday) summarized",
                          level: .ok, action: .none))
    if i.digestEnabled {
        let overdue = digestOverdue(now: i.now, time: i.digestTime, ranToday: i.digestRanToday)
        rows.append(HealthRow(group: "Today", title: "Daily digest",
                              detail: i.digestRanToday ? "written today"
                                  : overdue ? "overdue (due \(i.digestTime))" : "due at \(i.digestTime)",
                              level: overdue ? .warn : .ok, action: .none))
    }
    return rows
}

/// Which BAD health conditions are NEW alerts to push so a CLOSED Today window still warns (#32).
/// DEBOUNCED: a condition must be bad on TWO consecutive samples before it alerts, so a legitimate
/// transient — an engine restart on a schedule/calendar resume momentarily has `engine == nil`, a boot
/// state still settling — rides over without a false alert (it clears by the next tick and is never
/// confirmed). A condition alerts once; it must clear and recur to alert again (no spam). Rows that
/// self-surface elsewhere (`suppressBackgroundAlert`: the pipeline's own failure push, the OS
/// permission prompt) never alert here. Returns the new alerts + the two sets to carry forward.
/// Pure + selftested; the caller adds a startup grace and suppresses while the window is visible.
func healthAlerts(rows: [HealthRow], lastBad: Set<String>, alerted: Set<String>)
    -> (new: [HealthRow], bad: Set<String>, alerted: Set<String>) {
    func key(_ r: HealthRow) -> String { "\(r.group)/\(r.title)" }
    let badRows = rows.filter { $0.level == .bad && !$0.suppressBackgroundAlert }
    let bad = Set(badRows.map(key))
    let confirmed = bad.intersection(lastBad)                       // bad for two consecutive samples
    let new = badRows.filter { confirmed.contains(key($0)) && !alerted.contains(key($0)) }
    let stillAlerted = alerted.intersection(bad).union(Set(new.map(key)))   // a cleared condition drops → can re-alert
    return (new, bad, stillAlerted)
}

private func pipelineRunnerRow(_ i: HealthInputs, detail: String) -> HealthRow {
    i.runnerResolved
        ? HealthRow(group: "Pipeline", title: "Summary runner", detail: healthDetail(i.runnerName, detail),
                    level: .ok, action: .none)
        : HealthRow(group: "Pipeline", title: "Summary runner", detail: "\(i.runnerName) not found on PATH.",
                    level: .bad, action: .openSettings(pane: "Summaries"))
}

/// The tray menu's one-line health verdict for the menu-bar user who may never open Today — and, with
/// notifications off, gets no push either (the menu is the surface they DO see). The worst BAD
/// condition by name, with a count when several; "" when nothing is broken (the row then hides, so a
/// healthy menu stays clean). Only `.bad` (broken, act-now) — warns live in Today. Pure + selftested.
func menuHealthLine(_ rows: [HealthRow]) -> String {
    let bad = rows.filter { $0.level == .bad }
    guard let worst = bad.first else { return "" }
    return bad.count == 1 ? "⚠︎ \(worst.title)" : "⚠︎ \(worst.title) (+\(bad.count - 1) more)"
}

/// The digest is overdue when now is past today's HH:mm and it hasn't run yet. Pure (mirrors
/// dailyDigestDue's boundary without the last-run string coupling).
func digestOverdue(now: Date, time: String, ranToday: Bool, calendar: Calendar = .current) -> Bool {
    guard !ranToday else { return false }
    let hm = time.split(separator: ":").compactMap { Int($0) }
    guard hm.count == 2, (0 ..< 24).contains(hm[0]), (0 ..< 60).contains(hm[1]) else { return false }
    let mins = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
    return mins >= hm[0] * 60 + hm[1]
}

/// yyyy-MM-dd for `now` (the digest last-run marker's format).
func todayString(_ now: Date = Date(), calendar: Calendar = .current) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"
    return f.string(from: now)
}

/// How many transcripts/summaries carry today's date — count file NAMES, so the panel doesn't read
/// a byte of content. A transcript stem is `YYYY-MM-DD-HHMM…` (a time follows the date), so the
/// bare-date daily-digest file (`YYYY-MM-DD`) and side-by-side `-sum` summaries are excluded.
/// `sideBySide` = the summary dir IS the transcript tree (the default): then a summary is a `-sum`
/// file, mirroring LibraryIndex — otherwise every transcript would count as its own summary.
func todayOutputCounts(transcriptStems: [String], summaryStems: [String], day: String,
                       summariesSideBySide: Bool) -> (transcripts: Int, summaries: Int) {
    func timestampedToday(_ s: String) -> Bool { s.hasPrefix(day + "-") } // has a time after the date
    let transcripts = transcriptStems.filter { timestampedToday($0) && !$0.hasSuffix("-sum") }.count
    let summaries = summaryStems.filter {
        timestampedToday($0) && (summariesSideBySide ? $0.hasSuffix("-sum") : !$0.hasSuffix("-sum"))
    }.count
    return (transcripts, summaries)
}

/// "뭔가 잘못됐나"에 한 줄로 답한다. 모든 줄이 점을 달고 있으면 정작 봐야 할 한 줄이 나머지 열
/// 줄과 똑같이 생기므로, 판정은 맨 위에서 한 번만 하고 아래 줄들은 그 경쟁에서 빠진다.
/// 건강하면 지금 살아 있는 숫자를, 아니면 가장 나쁜 줄을 머리로 올리고 나머지는 세기만 한다.
struct HealthHero: Equatable {
    let headline: String
    let detail: String
    let level: HealthLevel
    let action: HealthAction
    /// 머리로 올린 줄의 자리. 화면은 그 줄을 아래에서 빼야 한다 — 같은 제목과 같은 버튼을 두 뼘
    /// 아래에 한 번 더 그리는 것은 요약이 아니라 소음이다. 건강하면 올릴 줄이 없으므로 nil.
    let promotedIndex: Int?
}

/// "name · state", or just the state when there is no name. Interpolating a name straight in front of
/// the separator wrote a status line that began " · not downloaded" — a dangling middle dot reads as a
/// missing word, and the reader can't tell whether the name failed to load or was never there.
/// Pure + selftested.
func healthDetail(_ name: String, _ state: String) -> String {
    let n = name.trimmingCharacters(in: .whitespaces)
    return n.isEmpty ? state : "\(n) · \(state)"
}

func healthHero(_ rows: [HealthRow]) -> HealthHero {
    // 레벨이 같으면 먼저 온 줄이 이긴다 — todayHealth가 정한 순서(Capture가 앞)를 정렬이 뒤집지 않게.
    let worst = rows.enumerated().max {
        $0.element.level != $1.element.level ? $0.element.level < $1.element.level : $0.offset > $1.offset
    }
    guard let worst, worst.element.level != .ok else {
        return HealthHero(headline: t("All good"), detail: "\(rows.count) \(t("checks"))",
                          level: .ok, action: .none, promotedIndex: nil)
    }
    let row = worst.element
    let others = rows.filter { $0.level != .ok }.count - 1
    return HealthHero(headline: row.title,
                      // 접미사가 창의 언어를 따른다. 한국어로 박아 두었더니 영어 화면에
                      // "The engine isn't capturing. · 5건 더 있음"이 떴다.
                      detail: others > 0 ? "\(row.detail) · \(others) \(t("more"))" : row.detail,
                      level: row.level, action: row.action, promotedIndex: worst.offset)
}

/// 상태 줄의 행동을 화면이 쓸 수 있는 형태로. `id`는 웹 페이지가 돌려보내는 주소이고 `title`은
/// 버튼 글자다. 한 함수가 둘 다 내므로 "버튼은 보이는데 눌러도 아무 데도 안 가는" 행동이 생길 수
/// 없다 — 이 앱에서 반복된 결함이 정확히 그것이다.
func healthActionChip(_ action: HealthAction) -> (id: String, title: String)? {
    switch action {
    case .none: return nil
    case .grantPermissions: return ("grant", "Grant…")
    case .openSettings: return ("settings", "Settings…")
    case .retrySummary: return ("retry", "Retry")   // id는 페이로드와 무관하게 고정 — 주소가 아니라 줄이 대상을 안다
    case .testCapture: return ("test", "Test…")
    case .showLog: return ("log", "Open log")
    case .openNotificationSettings: return ("notifications", "Settings…")
    }
}
