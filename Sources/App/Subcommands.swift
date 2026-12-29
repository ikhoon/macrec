import AppKit
import AVFoundation
import WebKit
import Foundation

// MARK: - diagnostic / test-kit subcommands (bodies moved verbatim out of App.main)

// App.main had grown into a 300-line switchboard with every subcommand inlined; each body now
// lives here as a Never-returning function and main stays a thin dispatcher. Behavior-preserving
// moves (headers became /// docs and the formatter reflowed whitespace — the executable tokens,
// indexing and exit codes are unchanged); semantic drift in this file's history is a review flag.

/// tap-probe [seconds] — QA/diagnostic: start ONLY the system-audio tap and report whether its
/// IOProc delivers anything — built for the day capture went silent and nothing in the logs could
/// say WHERE the audio path died. The aggregate delivers NOTHING while no tapped process renders
/// audio (measured 2026-07-15: 2 s probe in silence → 0 buffers; the same probe with a sound
/// playing → 369 buffers), so the probe plays its own test tone — via CHILD afplay processes,
/// because the tap always excludes our own pid. See tapProbeVerdict for the outcomes.
/// TCC gotcha: run it via launchd (or an already-granted terminal) — a shell without the
/// System Audio Recording grant gets callbacks full of ZEROS, which reads as "tap muted"
/// but is only attribution (2026-07-31: three probe runs misread before perm-status told).
func runTapProbeSubcommand(_ args: [String]) -> Never {
    let opts = tapProbeOptions(args)
    if let bad = opts.badDuration {
        print("tap-probe: ignoring non-numeric duration '\(bad)' — using 6s")
    }
    let secs = opts.secs   // <1 s can't even play the tone (floored in tapProbeOptions)
    let lock = NSLock()
    var buffers = 0
    var peak: Float = 0
    let tap = SystemAudioTap(excludeBundleIds: []) { buf in
        lock.lock(); defer { lock.unlock() }
        buffers += 1
        if let ch = buf.floatChannelData?[0] {
            for i in 0..<Int(buf.frameLength) { peak = max(peak, abs(ch[i])) }
        }
    }
    do { try tap.start(bindOutputDevice: !opts.tapOnly) } catch {
        print("tap-probe: start failed (\(opts.tapOnly ? "tap-only" : "device-bound")) — \(error)")
        exit(1)
    }
    var tonePlayed = false
    var toneErrorShown = false
    let deadline = Date().addingTimeInterval(secs)
    while true {
        let remaining = deadline.timeIntervalSinceNow
        if remaining < 0.2 { break }
        let play = Process()
        play.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        // -v 0.3: loud enough for the tap (captured peak ~0.1 ≫ the 0.001 silence bar), quiet
        // enough not to blast a sonar ping at whoever is next to a live call.
        play.arguments = ["-v", "0.3", "-t", String(format: "%.1f", min(remaining, 1.5)),
                          "/System/Library/Sounds/Submarine.aiff"]
        let began = Date()
        do { try play.run() } catch {
            print("tap-probe: could not launch afplay — \(error)")   // a diagnostic must diagnose itself
            break
        }
        // Watchdog: a wedged afplay must not hang the probe — the audio stack is exactly what
        // this tool exists to diagnose, so assume the worst of it.
        let killer = DispatchWorkItem { if play.isRunning { play.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + min(remaining, 1.5) + 2.0, execute: killer)
        play.waitUntilExit()
        killer.cancel()
        if play.terminationStatus == 0, Date().timeIntervalSince(began) >= 0.3 {
            tonePlayed = true
        } else {
            if !toneErrorShown {   // first failure: say WHY the tone isn't playing, once
                toneErrorShown = true
                print("tap-probe: afplay exited \(play.terminationStatus) after "
                    + String(format: "%.2fs", Date().timeIntervalSince(began)))
            }
            Thread.sleep(forTimeInterval: 0.3)   // afplay unusable — report it, don't spin
        }
    }
    tap.stop()
    lock.lock(); let b = buffers, p = peak; lock.unlock()
    let v = tapProbeVerdict(buffers: b, peak: p, tonePlayed: tonePlayed)
    print(String(format: "tap-probe(%@): %.1fs — buffers=%d peak=%.4f tone=%@ → %@",
                 opts.tapOnly ? "tap-only" : "device-bound", secs, b, p,
                 tonePlayed ? "played" : "UNPLAYABLE", v.line))
    exit(v.code)
}

/// sweep — run one retention/archive pass now (WAV→AAC tiers + expiry) and exit. The tray app
/// does this on start and after each segment; this is for manual runs and the integration smoke
/// test. Saved Settings BEAT env vars everywhere in this app, so the flags exist to aim a one-off
/// sweep at an explicit layout without touching the real library.
func runSweepSubcommand(_ args: [String]) -> Never {
    var cfg = EngineConfig.load()
    var it = args.dropFirst().makeIterator()
    // A malformed value must ABORT, not silently proceed with saved settings — this command
    // irreversibly compresses/deletes whatever library the resolved config points at.
    func value(_ flag: String) -> String {
        guard let v = it.next() else { print("sweep: \(flag) needs a value"); exit(2) }
        return v
    }
    func intValue(_ flag: String) -> Int {
        let v = value(flag)
        guard let n = Int(v), n >= 0 else { print("sweep: \(flag) needs a non-negative integer, got '\(v)'"); exit(2) }
        return n
    }
    while let a = it.next() {
        switch a {
        case "--audio-dir": cfg.audioDir = URL(fileURLWithPath: value(a))
        case "--transcripts-dir": cfg.transcriptsDir = URL(fileURLWithPath: value(a))
        case "--raw-days": cfg.audioRawDays = intValue(a)
        case "--keep-days": cfg.audioRetentionDays = intValue(a)
        default: print("unknown sweep option: \(a) (see: help)"); exit(2)
        }
    }
    RecordingEngine(cfg: cfg).runRetentionSweep()
    exit(0)
}

/// settings-snapshot <dir> — render every Settings pane to a PNG and exit.
/// The UI test kit: LOOK at what was built. Needs a GUI session (run locally, not in CI).
@MainActor
func runSettingsSnapshotSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-settings-shots")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let wc = SettingsWindowController(onSave: {})
    let files = wc.snapshotAllPanes(to: dir)
    for f in files { print(f.path) }
    print(files.isEmpty ? "snapshot: FAILED (no panes rendered)" : "snapshot: \(files.count) panes → \(dir.path)")
    exit(files.isEmpty ? 1 : 0)
}

/// The snapshot fixture documents — between them they exercise the whole markdown subset.
/// `md` is a transcript (stamped lines, tables, a raw block); `summaryMD` is what the runner writes
/// beside it, so the doc switch has two real documents to swap between.
enum SnapshotFixture {
    static let md = """
# project kickoff

> Auto-transcribed fixture (speakers: Me = microphone, Them = system audio).

- Time: 2026-03-02 14:00–15:00 (60 min)
- Speech: mic 812.0s · sys 1340.0s · Model: `ggml-fixture.bin`
- Audio: [recording](library-fixture.wav)
- Meeting link: https://example.com/meet/kickoff
- Attendees: alex@example.com, sam@example.com, me@example.com
- Docs: https://example.com/kickoff-notes

## Decisions

1. Ship **increment one** first, polish later.
2. Keep the tray menu; the desktop window is additive.
   - nested detail line

## Action items

- [ ] draft the rollout plan — alex
- [x] book the follow-up — sam

| Owner | Item | Due |
|---|---|---|
| alex | rollout plan | Fri |
| sam | follow-up | done |

## Transcript

[14:01:12] Me: 킥오프 시작하겠습니다.
[14:01:30] Them: *좋습니다* — 아젠다부터 볼까요?

```
raw block: -::~:~:: pasted calendar art must stay verbatim ::~:~::-
```
"""

    /// 요약 — 러너가 트랜스크립트 옆에 써 두는 문서. 트랜스크립트와 생김새가 달라야 문서 전환이
    /// 무엇을 바꾸는지 한눈에 보인다.
    static let summaryMD = """
# project kickoff — summary

2026-03-02 14:00–15:00 · 60 min · 3 participants

## What was decided

- **Increment one ships first.** Polish moves to the following sprint; the tray menu stays as-is
  and the desktop window is additive rather than a replacement.
- The rollout lands **Thursday**, gated on the schema review coming back clean.

## Open questions

- Who owns the migration once increment one is out?
- Does the follow-up meeting need the whole group, or just the two owners?

## Action items

- [ ] draft the rollout plan — alex
- [x] book the follow-up — sam
- [ ] request the schema review — me
"""
}

/// caption-snapshot — render the live overlay at several opacities over a checkerboard.
/// The one thing to LOOK for: the background fades, the captions never do.
@MainActor
func runCaptionSnapshotSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-caption-shots")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    guard #available(macOS 26, *) else { print("caption-snapshot: needs macOS 26"); exit(1) }
    // Both presentations, at both extremes: the log view and the subtitle view have different
    // failure modes, and the transparent end is the one that used to hide the captions entirely.
    // Writing the pref is safe — Pref.d is a throwaway suite under any test subcommand.
    var files: [URL] = []
    for subtitle in [false, true] {
        Pref.d.set(subtitle, forKey: Pref.liveSubtitle)
        let w = LiveCaptionWindow(onClose: {}, onReconfigure: {}, onRestyle: {})
        let sub = dir.appendingPathComponent(subtitle ? "subtitle" : "log")
        files += w.snapshotOpacities([1.0, 0.6, 0.0], to: sub)
    }
    for f in files { print(f.path) }
    if files.isEmpty {
        print("caption-snapshot: FAILED — the overlay rendered to nothing, so no PNG was written. "
            + "Something in the panel is composited by the window server again (a vibrancy material, "
            + "or the .hudWindow style mask); an offscreen render cannot see those.")
    } else {
        print("caption-snapshot: \(files.count) shots → \(dir.path)")
    }
    exit(files.isEmpty ? 1 : 0)
}

/// icon-snapshot — render the menu-bar brand mark's states to PNGs on a gray backdrop (the tray
/// icon has no other snapshot; UI test kit per CLAUDE.md). LOOK at these after any change.
@MainActor
func runIconSnapshotSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-icon-shots")
    _ = NSApplication.shared
    NSApplication.shared.setActivationPolicy(.accessory)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let states: [(String, Bool, Bool)] = [("recording-voice", true, true), ("recording-quiet", true, false), ("paused", false, false)]
    let side: CGFloat = 18, scale = 10, pad: CGFloat = 6
    var wrote = 0
    for (name, rec, voice) in states {
        let mark = brandMarkImage(side: side, recording: rec, voice: voice)
        let w = mark.size.width + pad * 2, h = mark.size.height + pad * 2   // fit the glyph's natural aspect
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w) * scale, pixelsHigh: Int(h) * scale,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
        rep.size = NSSize(width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.16, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()   // menu-bar-ish backdrop
        mark.draw(in: NSRect(x: pad, y: pad, width: mark.size.width, height: mark.size.height))
        NSGraphicsContext.restoreGraphicsState()
        if let png = rep.representation(using: .png, properties: [:]) {
            let u = dir.appendingPathComponent("icon-\(name).png"); try? png.write(to: u); print(u.path); wrote += 1
        }
    }
    print(wrote == 0 ? "icon-snapshot: FAILED" : "icon-snapshot: \(wrote) states → \(dir.path)")
    exit(wrote == 0 ? 1 : 0)
}

/// webview-spike <dir> — renders the document surface offscreen at three widths in both
/// appearances, plus a long mixed-language stress document, and proves the capture is real
/// (snapshotIsBlank gates every shot). The W0 side-by-side against the retired NSTextView
/// renderer is gone with it; this is now the page's own design harness.
@MainActor
func runWebviewSpikeSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-webview-spike")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let size = NSSize(width: 780, height: 1080)
    var pending = 0
    var failed = false
    var saved = 0
    func save(_ image: NSImage?, _ name: String) {
        defer { pending -= 1 }
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              !snapshotIsBlank(rep), let png = rep.representation(using: .png, properties: [:]) else {
            print("webview-spike: \(name) BLANK or FAILED")
            failed = true
            return
        }
        try? png.write(to: dir.appendingPathComponent(name))
        saved += 1
        print("webview-spike: \(name) ✓")
    }
    // THREE widths per appearance: a single size hid real breakage on the month grid once.
    let html = WebDetail.page(SnapshotFixture.md)
    try? html.write(to: dir.appendingPathComponent("detail.html"), atomically: true, encoding: .utf8)
    var renderers: [WebSpikeRenderer] = []   // keep them alive until their callbacks fire
    for width in [560, 840, 1280] {
        for (label, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            pending += 1
            let r = WebSpikeRenderer()
            renderers.append(r)
            r.render(html: html, size: NSSize(width: CGFloat(width), height: size.height),
                     appearance: name) { save($0, "web-\(label)-w\(width).png") }
        }
    }
    // Stress document: odd meta count, a 12-turn mixed-language transcript, long wrapped lines —
    // the fixture's two tidy turns can't show whether the rhythm holds on a REAL meeting.
    let stress = """
    # weekly sync — voice pipeline

    > Auto-transcribed fixture (speakers: Me = microphone, Them = system audio).

    - Time: 2026-03-09 10:00–11:00 (60 min)
    - Model: `large-v3`
    - Docs: https://example.com/pipeline-notes

    ## Transcript

    [10:00:04] Me: 지난주에 이야기한 스트리밍 파이프라인 개선안부터 볼까요? 지연이 컸던 부분이 어디였는지 먼저 정리해 주시면 좋겠습니다.
    [10:00:21] Them: The main regression came from the resampler — we were converting twice on the hot path, once in the tap and once in the writer.
    [10:00:39] Me: 두 번 변환이면 CPU도 CPU지만 버퍼 정렬이 어긋날 수 있겠네요. *특히* 48k에서 16k로 내릴 때요.
    [10:00:58] Them: Right. I moved the conversion into the writer only, and the tap now hands through the device format untouched.
    [10:01:15] Me: 좋습니다. 그럼 에코 캔슬러 쪽 레퍼런스 타이밍은 어떻게 맞추셨어요?
    [10:01:33] Them: The reference tap feeds the canceller before the filtered mix — ordering is guaranteed by the queue, not by timestamps.
    [10:01:52] Me: 큐 순서 보장이면 타임스탬프 드리프트 걱정은 없겠네요. 다음 주까지 실측 한번 돌려보고 결과 공유 부탁드립니다.
    [10:02:10] Them: Will do. One more thing — the summary prompt occasionally drops the attendee list when the calendar has no matching event.
    [10:02:29] Me: 그건 제가 프롬프트 쪽을 볼게요. 캘린더 매칭이 없을 때의 폴백 문구가 애매했던 기억이 나요.
    [10:02:47] Them: Thanks. Last item: retention — the archive tier kicked in a day early on the 1st, worth a look at the day-boundary math.
    [10:03:05] Me: 월경계 off-by-one이면 예전에 고친 적 있는 패턴이네요. 회귀 테스트가 안 잡았다면 테스트부터 추가하겠습니다.
    [10:03:24] Them: Perfect. That's everything from my side.
    """
    let stressHTML = WebDetail.page(stress)
    for (label, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        pending += 1
        let r = WebSpikeRenderer()
        renderers.append(r)
        r.render(html: stressHTML, size: NSSize(width: 840, height: 1400),
                 appearance: name) { save($0, "web-stress-\(label).png") }
    }
    let deadline = Date().addingTimeInterval(20)
    while pending > 0, Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
    }
    if pending > 0 { print("webview-spike: TIMED OUT with \(pending) renders outstanding"); failed = true }
    print(failed ? "webview-spike: FAILED" : "webview-spike: \(saved) shots → \(dir.path)")
    exit(failed ? 1 : 0)
}

/// web-window <dir> — render the NEW web window offscreen at real window sizes.
///
/// The whole point of the rewrite is that a design can be looked at before it is believed, so this
/// renders the actual page the app will show — same builder, same CSS — over fixture data. Fixture
/// only: a shot must never carry a real meeting name.
@MainActor
func runWebWindowSnapshotSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-web-window")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    NSApplication.shared.setActivationPolicy(.accessory)
    // --real: 픽스처가 아니라 이 기계의 실제 라이브러리를 그린다. 픽스처는 여섯 줄이고 실제는
    // 수백 줄이라, 긴 제목·많은 날짜·스크롤에서만 나오는 결함은 픽스처로 영원히 안 보인다.
    // 경로는 MR_TRANSCRIPTS_DIR 등 환경변수로 온다(스냅샷은 일회용 저장소를 쓴다).
    if args.contains("--real") { renderRealLibrary(to: dir) }
    let days = libraryFixtureDays()
    // 첫날의 두 번째 행(킥오프)을 고른 상태로 — 자리로 지목한다.
    // 두 화면 다 — 목록의 문서는 악보 트랜스크립트, 그리고 다이제스트는 공간안.
    // 창이 조립하는 그대로 — 머리 + 악보, 그리고 그 위의 행동 줄. 스냅샷이 다른 조립을 하면
    // 그 PNG는 실제로 뜨는 화면을 검증하지 않는다.
    let docKey = WebChrome.rowKey(day: days[0].day, index: 1)
    let body = WebChrome.docActions(rowKey: docKey, canExport: true, pendingDelete: false,
                                    tabs: docTabs, currentTab: "transcript")
        + WebChrome.transcriptDocHTML(title: "project kickoff", day: "2026-03-02",
                                      text: SnapshotFixture.md, audioDuration: 3600,
                                      elapsed: true, showSilence: true, seekable: true)
        // 재생 막대까지 — 오디오가 있는 회의가 실제로 어떻게 보이는지가 이 화면의 절반이다.
        + WebChrome.playerHTML(duration: 3600, at: 742, playing: true)
    let sidecar = """
    {"date":"2026-03-02",
     "decisions":[{"text":"증분 1을 먼저 배포하고, 다듬기는 그다음으로 미룬다.","meeting":"프로젝트 킥오프"},
                  {"text":"트레이 메뉴는 유지하고 데스크톱 창은 그 위에 얹는다.","meeting":"프로젝트 킥오프"},
                  {"text":"배포는 이번 주 목요일로 잡는다.","meeting":"데일리 스탠드업"}],
     "actionItems":[{"text":"배포 계획 초안 작성","owner":"alex","done":false},
                    {"text":"후속 미팅 잡기","owner":"sam","done":true},
                    {"text":"스키마 검토 요청","owner":"나","done":false}],
     "facts":{"recordedSeconds":11520,
              "meetings":[{"title":"오케스트레이션 개발 워크숍","startSeconds":32400,"seconds":2520},
                          {"title":"데일리 스탠드업","startSeconds":37800,"seconds":1020},
                          {"title":"프로젝트 킥오프","startSeconds":50400,"seconds":3600},
                          {"title":"(제목 없음)","startSeconds":57600,"seconds":840},
                          {"title":"1:1","startSeconds":64320,"seconds":1740}],
              "speech":[{"speaker":"나","seconds":4380},{"speaker":"상대","seconds":7140}]}}
    """
    let digest = parseDigestSidecar(sidecar).map { WebChrome.digestSpaceHTML($0) } ?? "<p>사이드카 파싱 실패</p>"
    // 타임라인은 같은 하루의 다른 읽기다. 표에만 있고 화면이 없어서 고르면 공간안이 나오던 갈래라,
    // 렌더해서 눈으로 봐야 다시 죽지 않는다.
    let timeline = parseDigestSidecar(sidecar).map { WebChrome.digestTimelineHTML($0) } ?? ""
    let html = WebChrome.libraryPage(days: days, selectedKey: WebChrome.rowKey(day: days[0].day, index: 1), body: body,
                                     today: "2026-03-02", yesterday: "2026-03-01",
                                     capture: ("녹음 중 · 마이크 40%", "ok"))
    let dhtml = WebChrome.libraryPage(days: days, selectedKey: WebChrome.rowKey(day: days[0].day, index: 0),
                                      body: digest, today: "2026-03-02", yesterday: "2026-03-01",
                                      capture: ("녹음 중 · 마이크 40%", "ok"))
    try? html.write(to: dir.appendingPathComponent("window.html"), atomically: true, encoding: .utf8)
    try? dhtml.write(to: dir.appendingPathComponent("digest.html"), atomically: true, encoding: .utf8)
    var pending = 0, saved = 0, failed = false
    var keep: [WebSpikeRenderer] = []
    // 빈 라이브러리 — 실제 사용자가 처음 보는 화면이다. 픽스처만 렌더하면 이 화면을 영원히
    // 안 보게 된다.
    // 빈 라이브러리 — 실제 사용자가 처음 보는 화면이다. 픽스처만 렌더하면 이 화면을 영원히 안 보게
    // 된다. 막고 있는 것이 있는 상태(권한 없음 등)로 그린다 — 그게 이 화면이 실제로 답해야 하는 것.
    let emptyRows = todayHealth(HealthInputs())
    let empty = WebChrome.libraryPage(days: [], selectedKey: nil, body: nil,
                                      today: "2026-08-14", yesterday: "2026-08-13",
                                      capture: ("Not recording", "bad"),
                                      empty: .never, healthRows: emptyRows)
    // 걸러서 빈 화면 — 빠져나갈 길이 있어야 한다.
    let noMatch = WebChrome.libraryPage(days: [], selectedKey: nil, body: nil,
                                        today: "2026-03-02", yesterday: "2026-03-01",
                                        capture: ("Recording · mic 40%", "ok"),
                                        query: "budget", empty: .noMatch("budget"))
    let month = WebChrome.libraryPage(days: days, selectedKey: nil, body: nil,
                                      today: "2026-03-02", yesterday: "2026-03-01",
                                      capture: ("녹음 중 · 마이크 40%", "ok"),
                                      monthGrid: WebChrome.monthHTML(
                                          month: "2026-03", entriesByDay: entriesByDayMap(days),
                                          today: "2026-03-02", selectedKey: nil))
    // 보기 — 옵션 표가 실제로 화면이 된 자리. 표만 늘리고 화면을 안 붙였던 것을 여기서 눈으로 본다.
    let viewPage = WebChrome.libraryPage(section: "view", days: [], selectedKey: nil,
                                         body: WebChrome.viewOptionsHTML { _ in nil },
                                         today: "2026-03-02", yesterday: "2026-03-01",
                                         capture: ("녹음 중 · 마이크 40%", "ok"))
    // 상태 — 아무 권한도 없는 최악의 상태. 빨간 줄마다 버튼이 붙어 있어야 한다.
    // 요약이 실패한 줄과 조용히 쌓인 백로그도 함께 — 둘 다 실제로 사람을 물었던 상태이고,
    // 픽스처에 없으면 그 줄은 아무도 눈으로 본 적 없는 화면으로 남는다.
    var badIn = HealthInputs()
    badIn.summary = .failed("2026-03-02-1400-project-kickoff.md", Date(), reason: "Not logged in")
    badIn.summaryFailedTranscript = "/tx/2026-03/2026-03-02-1400-project-kickoff.md"
    badIn.summaryRetryable = true
    badIn.unsummarized = ["/tx/2026-03/2026-03-02-1400-project-kickoff.md",
                          "/tx/2026-03/2026-03-01-1600-weekly.md",
                          "/tx/2026-02/2026-02-27-0930-standup.md"]
    let badRows = todayHealth(badIn)
    let statusPage = WebChrome.libraryPage(section: "status", days: [], selectedKey: nil,
                                           body: WebChrome.statusHTML(badRows, hero: healthHero(badRows)),
                                           today: "2026-03-02", yesterday: "2026-03-01",
                                           capture: ("녹음 안 함", "bad"))
    // 요약이 있는 회의 — 문서 전환 세그먼트가 붙은 화면. 사용자가 "요약만 보인다"고 한 자리다.
    let sumKey = WebChrome.rowKey(day: days[0].day, index: 1)
    let sumPage = WebChrome.libraryPage(days: days, selectedKey: sumKey,
                                        body: WebChrome.docActions(rowKey: sumKey, canExport: true,
                                                                   pendingDelete: false,
                                                                   tabs: docTabs, currentTab: "summary",
                                                                   summary: librarySummarySlot(
                                                                       kind: .transcript, hasInvocation: true,
                                                                       writesSummaryFile: true, hasSummary: true,
                                                                       phase: .failed("runner exited 1")))
                                            + WebDetail.renderBody(SnapshotFixture.summaryMD,
                                                                   baseURL: URL(fileURLWithPath: "/tmp/s.md")),
                                        today: "2026-03-02", yesterday: "2026-03-01",
                                        capture: ("녹음 중 · 마이크 40%", "ok"))
    // 한국어 화면. 페이지를 만드는 동안만 언어를 바꾼다 — 스냅샷은 일회용 저장소를 쓰므로
    // 사용자의 설정을 건드리지 않는다.
    Pref.d.set("ko", forKey: UILang.key)
    let koreanPage = WebChrome.libraryPage(days: days, selectedKey: WebChrome.rowKey(day: days[0].day, index: 1),
                                           body: WebChrome.docActions(rowKey: sumKey, canExport: true,
                                                                      pendingDelete: false,
                                                                      tabs: docTabs, currentTab: "transcript")
                                               + WebChrome.transcriptDocHTML(
                                                   title: "프로젝트 킥오프", day: "2026-03-02",
                                                   text: SnapshotFixture.md, audioDuration: 3600,
                                                   elapsed: true, showSilence: true, seekable: true)
                                               + WebChrome.playerHTML(duration: 3600, at: 742, playing: true),
                                           today: "2026-03-02", yesterday: "2026-03-01",
                                           capture: ("녹음 중 · 마이크 40%", "ok"))
    Pref.d.set("en", forKey: UILang.key)
    for (label, size, page) in [("empty", NSSize(width: 1320, height: 860), empty),
                                ("month", NSSize(width: 1320, height: 900), month),
                                ("default", NSSize(width: 1320, height: 860), html),
                                ("small", NSSize(width: 900, height: 560), html),
                                // 문서 머리에 칩이 다 나온 좁은 창 — 전환 + 요약 다시 + 실패 이유 +
                                // 내보내기 + 삭제. 겹치거나 넘치는지는 이 조합에서만 보인다.
                                ("crowded", NSSize(width: 820, height: 620),
                                 WebChrome.libraryPage(days: days, selectedKey: sumKey,
                                                       body: WebChrome.docActions(
                                                           rowKey: sumKey, canExport: true, pendingDelete: false,
                                                           tabs: docTabs, currentTab: "summary",
                                                           summary: librarySummarySlot(
                                                               kind: .transcript, hasInvocation: true,
                                                               writesSummaryFile: true, hasSummary: true,
                                                               phase: .failed("runner exited 1")))
                                                           + WebDetail.renderBody(SnapshotFixture.summaryMD,
                                                                                  baseURL: URL(fileURLWithPath: "/tmp/s.md")),
                                                       today: "2026-03-02", yesterday: "2026-03-01",
                                                       capture: ("Recording · mic 40%", "ok"))),
                                ("digest", NSSize(width: 1320, height: 900), dhtml),
                                // 좁은 폭으로 찍는다. 본문 폭이 900px로 묶여 있어(.sbody) 넓은 창은
                                // 같은 내용이 더 여유롭게 앉을 뿐이라, 깨진다면 좁은 쪽에서 깨진다.
                                ("view", NSSize(width: 820, height: 900), viewPage),
                                // 한국어로도 한 장. 영어만 렌더하면 번역이 화면에서 어떻게 앉는지를
                                // (줄바꿈, 폭, 잘림) 영원히 안 보게 된다 — 셀프테스트는 문자열만 본다.
                                ("korean", NSSize(width: 1320, height: 860), koreanPage),
                                ("nomatch", NSSize(width: 1320, height: 860), noMatch),
                                // 오디오만 있는 줄 — 전에는 "파일을 읽지 못했습니다"가 뜨던 자리.
                                ("audio", NSSize(width: 1320, height: 860),
                                 WebChrome.libraryPage(days: days,
                                                       selectedKey: WebChrome.rowKey(day: days[1].day, index: 0),
                                                       body: WebChrome.docActions(
                                                           rowKey: WebChrome.rowKey(day: days[1].day, index: 0),
                                                           canExport: false, pendingDelete: false)
                                                           + WebChrome.audioOnlyHTML(title: nil, day: days[1].day,
                                                                                     time: "17:52")
                                                           + WebChrome.playerHTML(duration: 1800, at: 0, playing: false),
                                                       today: "2026-03-02", yesterday: "2026-03-01",
                                                       capture: ("Recording · mic 40%", "ok"))),
                                ("timeline", NSSize(width: 1320, height: 900),
                                 WebChrome.libraryPage(days: days,
                                                       selectedKey: WebChrome.rowKey(day: days[0].day, index: 0),
                                                       body: timeline, today: "2026-03-02",
                                                       yesterday: "2026-03-01",
                                                       capture: ("Recording · mic 40%", "ok"))),
                                ("status", NSSize(width: 820, height: 900), statusPage),
                                ("summary", NSSize(width: 1320, height: 900), sumPage)]
    {
        pending += 1
        let r = WebSpikeRenderer()
        keep.append(r)
        r.render(html: page, size: size, appearance: .darkAqua) { img in
            defer { pending -= 1 }
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  !snapshotIsBlank(rep), let png = rep.representation(using: .png, properties: [:])
            else {
                print("web-window: \(label) BLANK or FAILED")   // a blank PNG would "verify" any bug
                failed = true
                return
            }
            try? png.write(to: dir.appendingPathComponent("\(label).png"))
            saved += 1
            print("web-window: \(label) ✓")
        }
    }
    let deadline = Date().addingTimeInterval(20)
    while pending > 0, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
    print(failed || saved == 0 ? "web-window: FAILED" : "web-window: \(saved) shots → \(dir.path)")
    exit(failed || saved == 0 ? 1 : 0)
}

/// 이 기계의 실제 라이브러리를 그린다. 픽스처로는 못 보는 것들 — 긴 제목이 어떻게 잘리는지, 날짜가
/// 수십 개일 때 목록이 어떤지, 실제 트랜스크립트의 머리가 읽히는지.
@MainActor
func renderRealLibrary(to dir: URL) -> Never {
    let days = scanRealLibrary()
    guard !days.isEmpty else {
        print("web-window --real: 라이브러리가 비어 있다 (MR_TRANSCRIPTS_DIR을 확인)")
        exit(1)
    }
    let entries = days.flatMap(\.entries)
    print("web-window --real: \(days.count)일 \(entries.count)건")
    // 가장 최근 트랜스크립트 하나를 연 화면. 실제 문서가 실제 머리와 함께 그려지는지가 요점이다.
    var body: String?
    var key: String?
    outer: for d in days {
        for (i, e) in d.entries.enumerated() where e.kind == .transcript {
            // 요약이 있는 회의를 고른다 — 요약 화면은 실제 파일에서만 보이는 문제가 있다(볼트의
            // 요약에는 파일 이름 H1과 러너 제목이 겹쳐 있다). 자리와 본문은 함께 정해진다:
            // 자리만 먼저 잡아 두면 본문 없는 행이 골라진 화면이 나온다.
            guard e.summaryURL != nil,
                  let text = try? String(contentsOf: e.url, encoding: .utf8) else { continue }
            key = WebChrome.rowKey(day: d.day, index: i)
            body = WebChrome.docActions(rowKey: key!, canExport: true, pendingDelete: false,
                                        tabs: docTabs, currentTab: "transcript")
                + WebChrome.transcriptDocHTML(title: e.title ?? t("(untitled)"), day: e.day, text: text,
                                              audioDuration: e.audioURL.flatMap { try? AVAudioPlayer(contentsOf: $0) }?.duration,
                                              elapsed: true, showSilence: true, seekable: e.audioURL != nil)
            break outer
        }
    }
    let today = WebWindow.dayString(Date())
    let page = WebChrome.libraryPage(days: days, selectedKey: key, body: body, today: today,
                                     yesterday: WebWindow.dayString(Date().addingTimeInterval(-86400)),
                                     capture: ("Recording", "ok"))
    // 같은 회의의 요약 화면. 실제 요약 파일이 어떻게 앉는지는 이것으로만 보인다.
    var summaryReal: String?
    if let k = key, let e = libraryEntry(at: k, in: days), let sum = e.summaryURL,
       let text = try? String(contentsOf: sum, encoding: .utf8)
    {
        summaryReal = WebChrome.libraryPage(
            days: days, selectedKey: k,
            body: WebChrome.docActions(rowKey: k, canExport: true, pendingDelete: false,
                                       tabs: docTabs, currentTab: "summary")
                + WebChrome.summaryDocHTML(text, url: sum),
            today: today, yesterday: "", capture: ("Recording", "ok"))
    }
    let month = WebChrome.libraryPage(days: days, selectedKey: nil, body: nil, today: today,
                                      yesterday: "", capture: ("Recording", "ok"),
                                      monthGrid: WebChrome.monthHTML(month: String(today.prefix(7)),
                                                                     entriesByDay: entriesByDayMap(days),
                                                                     today: today, selectedKey: nil))
    // 가장 최근 다이제스트. 사이드카가 있으면 공간안으로 — 이 창에서 가장 공들인 화면인데
    // 픽스처로만 봐 왔다.
    // 갈래는 둘 다 그린다. 타임라인은 결정을 회의 이름으로 맞춰 붙이는데, 그 맞춤이 어긋나면
    // "하루 종일 아무것도 정해지지 않았다"는 화면이 나온다 — 공간안만 봐서는 절대 안 보인다.
    var digestPage: String?
    var timelinePage: String?
    outerD: for d in days {
        for (i, e) in d.entries.enumerated() where e.kind == .digest {
            guard let side = try? String(contentsOfFile: structuredSidecarPath(digestPath: e.url.path),
                                         encoding: .utf8),
                let model = parseDigestSidecar(side) else { continue }
            func pageWith(_ body: String) -> String {
                WebChrome.libraryPage(days: days,
                                      selectedKey: WebChrome.rowKey(day: d.day, index: i),
                                      body: body, today: today,
                                      yesterday: "", capture: ("Recording", "ok"))
            }
            digestPage = pageWith(WebChrome.digestSpaceHTML(model))
            timelinePage = pageWith(WebChrome.digestTimelineHTML(model))
            break outerD
        }
    }
    if digestPage == nil { print("web-window --real: 사이드카가 붙은 다이제스트가 없다") }
    var pending = 0, failed = false
    var keep: [WebSpikeRenderer] = []
    for (label, size, html) in [("real", NSSize(width: 1320, height: 860), page),
                                ("real-narrow", NSSize(width: 820, height: 700), page),
                                ("real-month", NSSize(width: 1320, height: 900), month)]
        + (digestPage.map { [("real-digest", NSSize(width: 1320, height: 1100), $0)] } ?? [])
        + (timelinePage.map { [("real-timeline", NSSize(width: 1320, height: 1100), $0)] } ?? [])
        + (summaryReal.map { [("real-summary", NSSize(width: 1320, height: 900), $0)] } ?? [])
    {
        pending += 1
        let r = WebSpikeRenderer()
        keep.append(r)
        r.render(html: html, size: size, appearance: .darkAqua) { img in
            defer { pending -= 1 }
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  !snapshotIsBlank(rep), let png = rep.representation(using: .png, properties: [:])
            else {
                print("web-window --real: \(label) BLANK or FAILED")
                failed = true
                return
            }
            try? png.write(to: dir.appendingPathComponent("\(label).png"))
            print("web-window --real: \(label) ✓")
        }
    }
    let deadline = Date().addingTimeInterval(30)
    while pending > 0, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
    exit(failed ? 1 : 0)
}

/// web-click — 실제 WKWebView에 페이지를 싣고 JS로 진짜 클릭을 일으켜, 델리게이트가 이벤트를
/// 돌려주는지 본다.
///
/// 셀프테스트는 URL→이벤트 매핑만 본다. 그건 "우리가 만든 문자열을 우리가 해석한다"는 확인이지
/// 링크가 실제로 눌리는지, 스킴이 살아서 네비게이션까지 오는지는 말해주지 않는다. 이 앱에서 반복된
/// 결함이 "눌러도 아무 일 없음"이므로, 그 한 칸을 실제로 건넌다.
@MainActor
func runWebClickSubcommand(_ args: [String]) -> Never {
    _ = args
    NSApplication.shared.setActivationPolicy(.accessory)
    let days = libraryFixtureDays()
    let html = WebChrome.libraryPage(days: days, selectedKey: nil, body: nil,
                                     today: "2026-03-02", yesterday: "2026-03-01", capture: nil,
                                     query: "롤아웃",
                                     snippets: days.flatMap(\.entries).first.map {
                                         [$0.url: "…배포 계획 초안 — alex…"]
                                     } ?? [:])
    let probe = ClickProbe()
    // 각 컨트롤을 CSS 선택자로 집어 실제 click()을 부른다.
    let targets: [(String, String)] = [
        ("행", ".row"),
        ("레일", ".nav:not(.on)"),
        ("목록/월", ".seg a:not(.on)"),
        ("요약만", ".chip"),
    ]
    // 새 컨트롤은 반드시 여기에 추가한다. 화면에 보이는데 눌러도 아무 일 없는 것이 이 앱에서
    // 반복된 결함이고, 이 목록이 그 방어선이다.
    let sectionTargets = [("라이브 켜기", ".lbar .chip")]
    let docTargets = [("스탬프 seek", "a.t")]
    // 검색 필드는 form submit이라 click이 아니라 submit을 일으켜야 실제 경로를 탄다.
    probe.run(html: html, targets: targets)
    // Live 섹션은 목록 컬럼이 없는 다른 페이지라 따로 싣는다.
    let live = WebChrome.libraryPage(section: "live", days: [], selectedKey: nil,
                                     body: WebChrome.liveHTML(active: false, lines: ""),
                                     today: "", yesterday: "", capture: nil)
    let probe2 = ClickProbe()
    probe2.run(html: live, targets: sectionTargets)
    // 스탬프는 오디오가 있을 때만 링크다 — seekable:true로 그 경우를 싣는다.
    let doc = WebChrome.libraryPage(days: days, selectedKey: nil,
                                    body: WebChrome.scoreHTML(SnapshotFixture.md, startSeconds: 14 * 3600,
                                                              elapsed: true, showSilence: true, seekable: true),
                                    today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let probe3 = ClickProbe()
    probe3.run(html: doc, targets: docTargets)
    let probe4 = ClickProbe()
    probe4.run(html: html, targets: [("검색 제출", "form.srow")])
    // 월 그리드의 컨트롤도 실제로 눌러본다 — 칩, 다음 달, "+N".
    let monthPage = WebChrome.libraryPage(days: days, selectedKey: nil, body: nil,
                                          today: "2026-03-02", yesterday: "2026-03-01", capture: nil,
                                          monthGrid: WebChrome.monthHTML(
                                              month: "2026-03", entriesByDay: entriesByDayMap(days),
                                              today: "2026-03-02", selectedKey: nil))
    let probe5 = ClickProbe()
    probe5.run(html: monthPage, targets: [("월 칩", ".mchip"), ("달 이동", ".mnav")])
    // 문서 머리의 행동. 삭제 확인 전/후 두 화면을 각각 눌러본다 — 확인 화면의 "지웁니다"가
    // 실제로 도는지는 그 화면을 그려봐야 안다.
    let key = WebChrome.rowKey(day: days[0].day, index: 1)
    let actPage = WebChrome.libraryPage(days: days, selectedKey: key,
                                        body: WebChrome.docActions(rowKey: key, canExport: true,
                                                                   pendingDelete: false,
                                                                   tabs: docTabs, currentTab: "summary")
                                            + "<p>본문</p>",
                                        today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let askPage = WebChrome.libraryPage(days: days, selectedKey: key,
                                        body: WebChrome.docActions(rowKey: key, canExport: true,
                                                                   pendingDelete: true) + "<p>본문</p>",
                                        today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let probe6 = ClickProbe()
    probe6.run(html: actPage, targets: [("내보내기", ".dact .chip"), ("삭제 묻기", ".dact .chip:last-child"),
                                        ("문서 전환", ".docseg a:last-child")])
    // 요약 다시 — 요약이 실패한 회의를 되살리는 유일한 길이다.
    let rerunPage = WebChrome.libraryPage(
        days: days, selectedKey: key,
        body: WebChrome.docActions(rowKey: key, canExport: true, pendingDelete: false,
                                   summary: librarySummarySlot(kind: .transcript, hasInvocation: true,
                                                               writesSummaryFile: true, hasSummary: false,
                                                               phase: .failed("exit 1"))) + "<p>x</p>",
        today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let probe11 = ClickProbe()
    probe11.run(html: rerunPage, targets: [("요약 다시", "a[href^=\"macrec-rerun:\"]")])
    // 재생 막대. 시작만 있고 멈추지 못하던 자리라, 버튼 셋과 트랙이 실제로 이벤트를 만드는지 본다.
    let playPage = WebChrome.libraryPage(days: days, selectedKey: key,
                                         body: WebChrome.playerHTML(duration: 3600, at: 742, playing: true),
                                         today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let probe9 = ClickProbe()
    probe9.run(html: playPage, targets: [("재생/일시정지", ".pbtn.big"), ("15초 뒤로", ".player .pbtn"),
                                         ("트랙 짚기", ".ptrack .pt:nth-child(51)")])
    let probe7 = ClickProbe()
    probe7.run(html: askPage, targets: [("지웁니다", ".chip.danger"), ("그만두기", ".dact.warn .chip:last-child")])
    // 보기 화면. 옵션 표가 그린 세그먼트가 실제로 저장 이벤트를 만드는지 — 표만 늘리고 화면을
    // 안 붙였던 것이 이번에 잡힌 결함이라, 반대쪽(화면만 있고 안 눌리는 것)도 여기서 막는다.
    let viewPage = WebChrome.libraryPage(section: "view", days: [], selectedKey: nil,
                                         body: WebChrome.viewOptionsHTML { _ in nil },
                                         today: "", yesterday: "", capture: nil)
    // 빈 화면의 빠져나갈 길. 여기가 죽으면 검색에 안 걸린 사람이 갇힌다.
    let emptyProbe = WebChrome.libraryPage(days: [], selectedKey: nil, body: nil,
                                           today: "2026-03-02", yesterday: "2026-03-01", capture: nil,
                                           query: "budget", empty: .noMatch("budget"))
    let probe10 = ClickProbe()
    probe10.run(html: emptyProbe, targets: [("검색 지우기(빈 화면)", ".eact .chip")])
    let probe8 = ClickProbe()
    probe8.run(html: viewPage, targets: [("보기 옵션", ".orow .seg a:not(.on)"),
                                         ("레일 → 보기", ".nav[href=\"macrec-go:view\"]")])
    let longSummary = "# Long summary\n\n"
        + (1...60).map { "- Bullet item \($0) with enough text to overflow the viewport." }.joined(separator: "\n")
    let scrollPage = WebChrome.libraryPage(days: days, selectedKey: nil,
                                           body: WebDetail.renderBody(longSummary),
                                           today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let probe12 = ClickProbe()
    probe12.checkScroll(html: scrollPage)
    exit([probe, probe2, probe3, probe4, probe5, probe6, probe7, probe8, probe9, probe10, probe11, probe12]
        .contains { $0.failed } ? 1 : 0)
}

/// 오프스크린 웹뷰 + 델리게이트. 창을 띄우지 않고도 네비게이션 정책까지 실제로 탄다.
@MainActor
final class ClickProbe: NSObject, WKNavigationDelegate {
    private let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800),
                                configuration: WKWebViewConfiguration())
    private var got: WebEvent?
    private var loaded = false
    var failed = false

    func run(html: String, targets: [(String, String)]) {
        web.navigationDelegate = self
        web.loadHTMLString(html, baseURL: nil)
        pump { self.loaded }
        guard loaded else { print("web-click: 페이지가 실리지 않았다"); failed = true; return }
        for (name, selector) in targets {
            got = nil
            // form은 click이 아니라 submit이 실제 경로다 — 사용자가 Enter를 치는 것과 같게.
            let js = selector == "form.srow"
                ? "var f=document.querySelector('form.srow'); f.q.value='검색어'; f.submit(); 1"
                : "document.querySelector('\(selector)')?.click(); 1"
            web.evaluateJavaScript(js, completionHandler: nil)
            pump { self.got != nil }
            if let e = got {
                print("web-click: \(name) ✓ \(e)")
            } else {
                print("web-click: \(name) ✗ 클릭이 이벤트로 돌아오지 않음 (\(selector))")
                failed = true
            }
        }
        print(failed ? "web-click: FAILED" : "web-click: 모든 컨트롤이 이벤트를 돌려준다")
    }

    /// Verify long documents constrain `.doc` to the viewport so vertical scrolling actually works
    /// (missing `grid-template-rows: minmax(0,1fr)` + `min-height:0` stretched `.doc` past 100vh).
    func checkScroll(html: String) {
        loaded = false
        web.navigationDelegate = self
        web.loadHTMLString(html, baseURL: nil)
        pump { self.loaded }
        guard loaded else { print("web-click: scroll ✗ page failed to load"); failed = true; return }
        var metrics: [Int]?
        web.evaluateJavaScript(
            "var d=document.querySelector('.doc'); d ? [Math.round(d.clientHeight), Math.round(d.scrollHeight), Math.round(window.innerHeight)] : null"
        ) { val, _ in
            metrics = (val as? [NSNumber])?.map(\.intValue)
        }
        pump { metrics != nil }
        guard let m = metrics, m.count == 3, m[0] <= m[2], m[1] > m[0] else {
            print("web-click: scroll ✗ .doc cannot scroll (metrics=\(metrics?.description ?? "nil"))")
            failed = true
            return
        }
        print("web-click: scroll ✓ .doc client=\(m[0])px scroll=\(m[1])px viewport=\(m[2])px")
    }

    private func pump(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(6)
        while !done(), Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.03))
        }
    }

    func webView(_: WKWebView, didFinish _: WKNavigation!) { loaded = true }

    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void)
    {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.scheme == "about" { return decisionHandler(.allow) }
        got = webEvent(url)
        decisionHandler(.cancel)
    }
}
