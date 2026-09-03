import Foundation

// Today dashboard — the pure health verdicts, each pinned to the real incident it guards.
func todaySelftests(_ check: (String, Bool) -> Void) {
    // 판정은 맨 위에서 한 번만. 가장 나쁜 줄을 올리고, 나머지는 세기만 하고, 올린 줄의 자리를
    // 돌려줘 화면이 아래에서 뺄 수 있게 한다 — 같은 줄을 두 번 그리면 요약이 아니라 소음이다.
    do {
        var ok0 = HealthInputs()
        ok0.audioGranted = true; ok0.micGranted = true; ok0.calendarGranted = true
        ok0.recording = true; ok0.modelReady = true; ok0.whisperResolved = true; ok0.runnerResolved = true
        let healthy = healthHero(todayHealth(ok0))
        var bad0 = ok0; bad0.captureTest = .silent; bad0.calendarGranted = false
        let rows0 = todayHealth(bad0)
        let hero0 = healthHero(rows0)
        check("상태 요약: 가장 나쁜 줄을 한 번만 올리고 나머지는 센다",
              healthy.level == .ok && healthy.promotedIndex == nil
                  && hero0.level == .bad && hero0.promotedIndex.map { rows0[$0].level } == .bad
                  // 나머지 개수를 센다. 창의 언어를 따르므로 문구가 아니라 숫자로 못 박는다 —
                  // 예전에는 접미사가 한국어로 박혀 있어서 영어 화면에 "· 5건 더 있음"이 떴다.
                  && hero0.detail.contains(" · 1 ")
                  && hero0.detail.contains(t("more")))
    }

    // A healthy baseline: recording, all granted, model ready, runner idle, digest due later.
    var ok = HealthInputs()
    ok.audioGranted = true; ok.micGranted = true; ok.calendarGranted = true
    ok.recording = true; ok.micLevel = 0.4; ok.sysLevel = 0.3
    ok.modelReady = true; ok.modelName = "large-v3"; ok.whisperResolved = true
    ok.runnerResolved = true; ok.runnerName = "claude"; ok.summary = .idle
    ok.digestEnabled = true; ok.digestTime = "20:00"
    ok.now = dateAt(hour: 10, minute: 0)

    let okRows = todayHealth(ok)
    check("today: a healthy pipeline reports all-ok",
          okRows.allSatisfy { $0.level == .ok } && healthHero(okRows).level == .ok
              // 건강하면 머리로 올릴 줄이 없다 — 올릴 줄이 있다는 것은 볼 것이 있다는 뜻이다.
              && healthHero(okRows).promotedIndex == nil)

    // The muted-tap P0 (#132): only the CONFIRMED capture test flags it BAD — never a passive
    // guess. Core Audio tracks ~48 audio processes at all times, so "is anything playing?" can't
    // be read cheaply; a quiet room must never read as broken (the documented cry-wolf trap).
    var muted = ok; muted.captureTest = .silent
    let mutedRows = todayHealth(muted)
    let capture = mutedRows.first { $0.group == "Capture" }
    check("today: a confirmed-silent capture test is BAD with a re-test action",
          capture?.level == .bad && capture?.action == .testCapture
              && healthHero(mutedRows).level == .bad)
    // Untested (the passive default) and a quiet room are both fine — no cry-wolf.
    check("today: untested capture in a quiet room is not flagged",
          todayHealth(ok).first { $0.group == "Capture" }?.level == .ok
              && todayHealth(ok).first { $0.group == "Capture" }?.action == .testCapture)
    var verified = ok; verified.captureTest = .captured
    check("today: a passed capture test reads 'verified' and stays ok",
          todayHealth(verified).first { $0.group == "Capture" }?.detail.contains("verified") == true
              && todayHealth(verified).first { $0.group == "Capture" }?.level == .ok)

    // Permissions: audio/mic denial is fatal (bad + Grant); calendar denial is only a warning.
    var noPerm = ok; noPerm.audioGranted = false; noPerm.calendarGranted = false
    let permRows = todayHealth(noPerm).filter { $0.group == "Permissions" }
    check("today: audio denial is fatal, calendar denial is a warning, both offer Grant",
          permRows.first { $0.title == "System Audio Recording" }?.level == .bad
              && permRows.first { $0.title == "System Audio Recording" }?.action == .grantPermissions
              && permRows.first { $0.title == "Calendar" }?.level == .warn
              && healthHero(todayHealth(noPerm)).level == .bad)

    // Model: downloading is a warning, absent is bad with an Open-Settings action.
    var dl = ok; dl.modelReady = false; dl.modelDownloading = true
    var absent = ok; absent.modelReady = false; absent.modelDownloading = false
    check("today: model downloading=warn, absent=bad+settings",
          todayHealth(dl).first { $0.title == "Model" }?.level == .warn
              && todayHealth(absent).first { $0.title == "Model" }?.level == .bad
              && todayHealth(absent).first { $0.title == "Model" }?.action == .openSettings(pane: "Transcription"))
    // pane 이름이 실제 창의 pane과 맞아야 버튼이 "그 설정"으로 간다. 전에는 창이 pane을 통째로
    // 버려서 whisper 줄과 요약 줄의 "Settings…"가 같은 곳(마지막에 보던 pane)으로 갔고, 이름은
    // 셋 다 실제 pane 제목과 하나도 안 맞았다 — 고쳐도 안 맞으면 도로 아무 데나 열린다.
    do {
        var every = ok
        every.modelReady = false; every.whisperResolved = false; every.runnerResolved = false
        every.summary = .idle
        let asked = Set(todayHealth(every).compactMap { r -> String? in
            if case .openSettings(let pane) = r.action { return pane }
            return nil
        })
        let real = Set(SettingsWindowController.paneTitlesForTest)
        check("today: 상태 줄이 부르는 Settings pane은 실제로 있는 pane이다",
              !asked.isEmpty && asked.isSubset(of: real))
    }

    // Summary FAILED surfaces the runner's own reason + a Retry (the silent-post-process incident).
    var failed = ok
    failed.summary = .failed("2026-07-19-1400.md", dateAt(hour: 14, minute: 5), reason: "Not logged in")
    failed.summaryFailedTranscript = "/tx/2026-07/2026-07-19-1400.md"
    let fRow = todayHealth(failed).first { $0.title == "Summary FAILED" }
    // Retry가 무엇을 다시 돌릴지 들고 있어야 한다. 들고 있지 않던 동안 그 버튼은 실패한 요약이
    // 아니라 지금 녹음 중인 구간을 전사했다 — 글자와 하는 일이 다른 버튼이었다.
    var failedNoPath = failed; failedNoPath.summaryFailedTranscript = ""
    check("today: a failed summary shows the reason and a Retry that names the transcript",
          fRow?.level == .bad && fRow?.detail.contains("Not logged in") == true
              && fRow?.action == .retrySummary(transcript: "/tx/2026-07/2026-07-19-1400.md")
              // 다시 돌릴 것이 없으면 버튼도 없다 — 눌러도 아무 일 없는 버튼을 그리지 않는다.
              && todayHealth(failedNoPath).first { $0.title == "Summary FAILED" }?.action == HealthAction.none)

    // A runner that isn't on PATH is bad even while idle.
    var noRunner = ok; noRunner.runnerResolved = false
    check("today: an unresolvable summary runner is bad",
          todayHealth(noRunner).first { $0.title == "Summary runner" }?.level == .bad)

    // Digest overdue: past the time and not run → warn; ran today → ok regardless of time.
    var overdue = ok; overdue.now = dateAt(hour: 22, minute: 0); overdue.digestRanToday = false
    var ranAlready = overdue; ranAlready.digestRanToday = true
    check("today: digest overdue after its time, ok once it ran",
          todayHealth(overdue).first { $0.title == "Daily digest" }?.level == .warn
              && todayHealth(ranAlready).first { $0.title == "Daily digest" }?.level == .ok
              && !digestOverdue(now: dateAt(hour: 10, minute: 0), time: "20:00", ranToday: false)
              && digestOverdue(now: dateAt(hour: 20, minute: 0), time: "20:00", ranToday: false)
              && !digestOverdue(now: dateAt(hour: 22, minute: 0), time: "25:99", ranToday: false))

    // 머리로 올라가는 줄은 언제나 제일 나쁜 줄이다 — 트레이와 상태 화면이 서로 다른 말을 하면 안 된다.
    check("today: overall verdict names the worst row",
          healthHero(todayHealth(muted)).headline.contains("silent")
              && healthHero(todayHealth(muted)).level == .bad
              && healthHero(todayHealth(overdue)).level == .warn)

    // Output counts read file NAMES only. THE default config: summaries live side-by-side as
    // "-sum" in the SAME tree, so the sampler passes one identical listing for both — a summary
    // must be the "-sum" file, never every transcript (the incident: "5 transcripts, 10 summarized").
    // The bare-date daily-digest stem must count as neither.
    let shared = ["2026-07-19-1030-standup", "2026-07-19-1030-standup-sum",
                  "2026-07-19-1400", "2026-07-18-0900-old", "2026-07-19", "stray"]
    let beside = todayOutputCounts(transcriptStems: shared, summaryStems: shared,
                                   day: "2026-07-19", summariesSideBySide: true)
    check("today: side-by-side counts — transcripts exclude -sum & digest, summaries are only -sum",
          beside.transcripts == 2 && beside.summaries == 1)
    // A dedicated summary dir: summaries are plain <stem>.md there.
    let dedicated = todayOutputCounts(transcriptStems: ["2026-07-19-1030-standup", "2026-07-19-1400"],
                                      summaryStems: ["2026-07-19-1030-standup"],
                                      day: "2026-07-19", summariesSideBySide: false)
    check("today: dedicated-dir counts and other-day exclusion",
          dedicated == (2, 1)
              && todayOutputCounts(transcriptStems: shared, summaryStems: shared,
                                   day: "2026-07-17", summariesSideBySide: true) == (0, 0))

    // 요약이 조용히 사라진 것을 아무도 말하지 않았다. 회의별 요약은 재시도가 없고, 실패했다는
    // 사실은 메모리 슬롯 하나라 앱을 다시 켜면 없어진다 — 한 주가 지나 회의 셋의 요약이 통째로
    // 없어진 것을 우연히 발견하게 됐다. 디스크는 알고 있었다.
    do {
        let tx = ["2026-09-02-1100-review", "2026-09-02-1700-sync", "2026-09-03-0900-standup",
                  "2026-08-15-1000-old", "2026-09-02"]           // 마지막은 그날의 다이제스트
        let sums = ["2026-09-02-1100-review"]
        let missing = unsummarizedTranscripts(transcriptStems: tx, summaryStems: sums,
                                              from: "2026-08-20", until: "2026-09-03-0800",
                                              summariesSideBySide: false)
        check("today: 요약이 없는 최근 회의를 최신 것부터 센다 (다이제스트·유예·창 밖은 빼고)",
              missing == ["2026-09-02-1700-sync"]
                  // 09-03 09:00 회의는 유예(until) 안이라 아직 실패가 아니다.
                  && !missing.contains("2026-09-03-0900-standup")
                  // 08-15는 창(from) 밖이다 — 14일을 넘겨 거슬러 가지 않는다.
                  && !missing.contains("2026-08-15-1000-old")
                  // 시각 없는 이름은 그날의 다이제스트다. 요약이 붙지 않는다.
                  && !missing.contains("2026-09-02")
                  // 나란히 저장하는 설정에서는 "<stem>-sum"이 그 회의의 요약이다.
                  && unsummarizedTranscripts(transcriptStems: ["2026-09-02-1100-review"],
                                             summaryStems: ["2026-09-02-1100-review-sum"],
                                             from: "2026-08-20", until: "2026-09-03-0800",
                                             summariesSideBySide: true).isEmpty)
        // 창이 읽는 달은 최대 둘이다. 1 Hz 샘플러가 다달의 트리를 걷지 않는다는 약속은 여기 있다.
        check("today: 백로그 창은 달 폴더 둘을 넘지 않는다",
              summaryBacklogMonths(window: ("2026-09-01", "2026-09-03-0800")) == ["2026-09"]
                  && summaryBacklogMonths(window: ("2026-08-20", "2026-09-03-0800")) == ["2026-08", "2026-09"]
                  && transcriptPath(root: "/tx", stem: "2026-09-02-1700-sync")
                  == "/tx/2026-09/2026-09-02-1700-sync.md")
        var back = ok; back.unsummarized = ["/tx/2026-09/2026-09-02-1700-sync.md"]
        back.summary = .idle
        let bRow = todayHealth(back).first { $0.title == "Summaries missing" }
        var offBack = back; offBack.summary = .off
        check("today: 요약 백로그는 한 줄과 그 회의로 가는 버튼을 갖는다 (꺼 놨으면 줄도 없다)",
              bRow?.level == .warn
                  && bRow?.action == .openMeeting(transcript: "/tx/2026-09/2026-09-02-1700-sync.md")
                  && healthActionChip(bRow!.action)?.id == "meeting"
                  // 요약을 꺼 놨으면 없는 것이 정상이다 — 끄기로 한 기능을 고장이라 부르지 않는다.
                  && todayHealth(offBack).first { $0.title == "Summaries missing" } == nil)
    }

    // The dashboard drives the real view: rows render, layout is clean at BOTH the default and the
    // minimum window size, and each HealthAction maps to the RIGHT button (window wiring). One
    // input that exercises Test / Grant / Retry / no-button together.
    var mix = ok; mix.captureTest = .silent; mix.calendarGranted = false
    mix.summary = .failed("x.md", dateAt(hour: 14, minute: 0), reason: "Not logged in")
    mix.summaryFailedTranscript = "/tx/2026-07/x.md"   // Retry는 다시 돌릴 파일을 알아야 버튼이 된다
    mix.outageSeconds = 18 * 3600   // #27: a past outage row must render an "Open log" button, not a dead end
    mix.capturedSilenceToday = true // dropped-metric: a "Recorded silence earlier" row must also open the log
    mix.tapFallbackToday = true     // #181: the fallback row must open the log too
    mix.notificationsDenied = true  // #33: a "Notifications off" row must render a Settings… deep-link
    // 행동 → 버튼. 예전에는 AppKit 창에 물어봤지만, 이제 글자와 주소를 같이 내는 순수 함수가
    // 그 답의 주인이다(healthActionChip) — 화면에 뜨는 버튼과 눌렀을 때 가는 곳이 갈릴 수 없다.
    func buttonTitle(_ rows: [HealthRow], _ title: String) -> String? {
        rows.first { $0.title == title }.flatMap { healthActionChip($0.action)?.title }
    }
    let mixRows = todayHealth(mix)
    check("today: every row maps to the button it deserves, and a healthy row has none",
          buttonTitle(mixRows, "System audio is silent") == "Test…"
              && buttonTitle(mixRows, "Calendar") == "Grant…"
              && buttonTitle(mixRows, "Summary FAILED") == "Retry"
              && buttonTitle(mixRows, "Recorder was down earlier") == "Open log"   // not a dead affordance
              && buttonTitle(mixRows, "Recorded silence earlier") == "Open log"    // dropped-metric row
              && buttonTitle(mixRows, "Notifications") == "Settings…"              // #33 deep-link
              && buttonTitle(mixRows, "Microphone") == nil                         // granted → no button
              // 그리고 그 버튼이 실제로 화면에 그려지고 주소를 갖는다 — 창을 띄우지 않고 확인한다.
              && WebChrome.statusHTML(mixRows, hero: healthHero(mixRows)).contains("macrec-act:test"))
    // #33: the row shows ONLY on definitive denial (not undetermined), is a warn, and never background-alerts.
    check("today: notifications-off is a warn row, only when denied, and never a background alert",
          todayHealth({ var i = ok; i.notificationsDenied = true; return i }()).contains {
              $0.title == "Notifications" && $0.level == .warn && $0.suppressBackgroundAlert
          }
              && !todayHealth(ok).contains { $0.title == "Notifications" })   // default (not denied) → no row

    // #32: a closed window still warns — BAD conditions become notifications, DEBOUNCED (bad on two
    // consecutive samples) so a one-tick transient (an engine restart on schedule/calendar resume) never
    // alerts; deduped so a persistent one alerts once; a cleared condition can recur; rows that
    // self-surface (permissions via the OS prompt, Summary FAILED via the pipeline) never alert.
    let notRec = HealthRow(group: "Capture", title: "Not recording", detail: "The engine isn't capturing.", level: .bad, action: .none)
    let toolBad = HealthRow(group: "Pipeline", title: "whisper-cli", detail: "Not found on PATH.", level: .bad, action: .openSettings(pane: "Transcripts"))
    let micBad = HealthRow(group: "Permissions", title: "Microphone", detail: "Denied.", level: .bad, action: .grantPermissions, suppressBackgroundAlert: true)
    let sumFail = HealthRow(group: "Pipeline", title: "Summary FAILED", detail: "x — boom", level: .bad, action: .retrySummary(transcript: "/tx/x.md"), suppressBackgroundAlert: true)
    let paused = HealthRow(group: "Capture", title: "Paused", detail: "Recording is paused.", level: .warn, action: .none)
    let all = [notRec, toolBad, micBad, sumFail, paused]
    let (t1, bad1, al1) = healthAlerts(rows: all, lastBad: [], alerted: [])              // first sight: debounce holds
    let (t2, bad2, al2) = healthAlerts(rows: all, lastBad: bad1, alerted: al1)           // 2nd consecutive: confirm+alert
    let (t3, bad3, al3) = healthAlerts(rows: [notRec, toolBad], lastBad: bad2, alerted: al2)   // persistent: no repeat
    let (t4, bad4, al4) = healthAlerts(rows: [toolBad], lastBad: bad3, alerted: al3)     // notRec clears → drops
    let (t5, bad5, al5) = healthAlerts(rows: [notRec, toolBad], lastBad: bad4, alerted: al4)   // notRec recurs (1 tick)
    let (t6, _, _) = healthAlerts(rows: [notRec, toolBad], lastBad: bad5, alerted: al5)  // 2nd tick → re-alert
    check("health alerts: debounced (2 ticks), deduped, clear-then-recur, suppressed rows never alert",
          t1.isEmpty                                                     // one sample only → nothing yet
              && bad1 == ["Capture/Not recording", "Pipeline/whisper-cli"]   // mic + sumFail suppressed, paused warn
              && Set(t2.map(\.title)) == ["Not recording", "whisper-cli"]    // confirmed on 2nd tick
              && t3.isEmpty                                              // persistent → no repeat
              && al4 == ["Pipeline/whisper-cli"]                        // cleared notRec drops from alerted
              && t5.isEmpty                                             // recurrence needs 2 ticks again
              && t6.map(\.title) == ["Not recording"])                  // re-alerts after 2 consecutive
    // P0 regression (review): a ONE-tick transient — engine==nil for a single tick during a legitimate
    // schedule/calendar resume — must NEVER alert, because it clears before the debounce confirms it.
    let (x1, xbad1, xal1) = healthAlerts(rows: [notRec], lastBad: [], alerted: [])   // tick: transient bad
    let (x2, _, _) = healthAlerts(rows: [], lastBad: xbad1, alerted: xal1)           // next tick: gone
    check("health alerts: a one-tick transient (engine restarting) never alerts", x1.isEmpty && x2.isEmpty)
    // The Grant button must lead SOMEWHERE for every missing grant (the OS won't re-prompt a denial):
    // audio (fatal) wins, else mic, and mic-only-denied must NOT dead-end at no pane.
    check("permissions: deep-link pane picks the missing grant (audio first, then mic), nil when both ok",
          permissionDeepLinkPane(audioOK: false, micOK: true) == "Privacy_AudioCapture"
              && permissionDeepLinkPane(audioOK: true, micOK: false) == "Privacy_Microphone"   // was a dead end
              && permissionDeepLinkPane(audioOK: false, micOK: false) == "Privacy_AudioCapture"
              && permissionDeepLinkPane(audioOK: true, micOK: true) == nil)
    // The tray menu's health line (the menu-bar user's surface for a BROKEN pipeline): the worst BAD
    // condition by name, a count when several, "" (hidden) when nothing is broken.
    let mRec = HealthRow(group: "Capture", title: "Not recording", detail: "x", level: .bad, action: .none)
    let mTool = HealthRow(group: "Pipeline", title: "whisper-cli", detail: "x", level: .bad, action: .none)
    let mWarn = HealthRow(group: "Capture", title: "Paused", detail: "x", level: .warn, action: .none)
    let mOK = HealthRow(group: "Today", title: "Transcribed", detail: "x", level: .ok, action: .none)
    check("menu health line: worst bad by name, count when several, empty when healthy",
          menuHealthLine([mRec, mTool, mWarn]) == "⚠︎ Not recording (+1 more)"
              && menuHealthLine([mTool, mWarn]) == "⚠︎ whisper-cli"
              && menuHealthLine([mWarn, mOK]).isEmpty        // warns don't trip the menu line
              && menuHealthLine([mOK]).isEmpty)
    // WIRED (dead-affordance lesson): the real menu open sets the line from live health (no engine in
    // the selftest → "Not recording") and it's clickable → Today; consistency: hidden iff empty.
    if let m = AppController().healthMenuLineAfterMenuOpenForTest() {
        check("menu health line: real menu shows it when broken, clickable → Today, hidden⇔empty",
              !m.title.isEmpty && !m.hidden && m.opensToday && (m.hidden == m.title.isEmpty))
    } else {
        check("menu health line: the menu built for the wiring check", false)
    }
}

private func dateAt(hour: Int, minute: Int) -> Date {
    var c = DateComponents(); c.year = 2026; c.month = 7; c.day = 19; c.hour = hour; c.minute = minute
    return Calendar.current.date(from: c)!
}
