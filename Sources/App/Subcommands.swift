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

/// The snapshot fixture document — exercises the whole markdown subset. Shared by
/// library-snapshot and webview-spike so both render the SAME content.
enum SnapshotFixture {
    static let md = """
# project kickoff

> Auto-transcribed fixture (speakers: Me = microphone, Them = system audio).

- Time: 2026-03-02 14:00–15:00 (60 min)
- Audio: [recording](library-fixture.wav) · Model: `ggml-fixture.bin`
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
}

/// library-snapshot <dir> — render the Library window over FIXTURE data to a PNG. Fixture-only on
/// purpose: a snapshot must never leak real meeting names, and the harness must not read the
/// user's vault.
@MainActor
func runLibrarySnapshotSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-library-shots")
    // Each day's entries in the SHIPPED list order (digest first, earliest→latest). The raw fixture
    // stays newest-first so the many index-addressed unit tests keep their positions, but the eyeball
    // snapshot must render exactly the order the real scan produces — else the PNG shows the opposite
    // order from what ships, for the very dimension a change may be altering (review finding).
    let sortedFixture = libraryFixtureDays().map { LibraryDay(day: $0.day, entries: librarySortedEntries($0.entries)) }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // The fixture entries all point at these files — give the preview pane something to
    // show that exercises the whole markdown subset, and a real (generated) wav so the
    // player bar proves its wiring with an actual duration.
    let fixtureMD = SnapshotFixture.md
    try? fixtureMD.write(toFile: "/tmp/library-fixture.md", atomically: true, encoding: .utf8)
    if let w = try? SourceWriter(url: URL(fileURLWithPath: "/tmp/library-fixture.wav")),
       let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
       let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 16000) {
        buf.frameLength = 16000
        for i in 0..<16000 { buf.floatChannelData![0][i] = sinf(Float(i) * 0.13) * 0.2 }
        w.append(buf)   // 1 s tone → the clock should read 0:00 / 0:01
    }
    // Built-in summary mode (in the throwaway test store): the Re-run summary button must
    // be laid out in the shot — hidden-by-prefs would leave the new control unseen forever.
    Pref.d.set("summary", forKey: Pref.postProcessMode)
    LibraryWindow.shared.loadFixtureForTest(sortedFixture)
    LibraryWindow.shared.primePlayerForTest()
    // Show the TRANSCRIPT view (not the default summary): the stamped lines render their
    // macrec-seek links there, and the PNG must show them.
    LibraryWindow.shared.pickDocForTest(1)
    // BOTH appearances (dark and light must each be looked at); a missing mode FAILS — partial
    // output would read as "covered both" when it didn't. Daily-scope shots ride the same loop.
    // A DISTINCT-file fixture for the content-search shot: "rollout" appears in only ONE body, so
    // exactly that row surfaces with its snippet (the shared-URL main fixture would over-match every
    // row and pick the wrong identity). Mock content only — no real names.
    let sA = "/tmp/mr-search-budget.md", sB = "/tmp/mr-search-planning.md"
    try? "# budget review\n\nWe went over the quarterly numbers and the hiring plan.".write(toFile: sA, atomically: true, encoding: .utf8)
    try? "# planning\n\nDecision: the rollout plan was approved and scheduled for next month.".write(toFile: sB, atomically: true, encoding: .utf8)
    let searchDays = [LibraryDay(day: "2026-03-02", entries: [
        LibraryEntry(day: "2026-03-02", time: "10:00", title: "budget review", kind: .transcript,
                     url: URL(fileURLWithPath: sA), summaryURL: nil, audioURL: nil),
        LibraryEntry(day: "2026-03-02", time: "14:00", title: "planning", kind: .transcript,
                     url: URL(fileURLWithPath: sB), summaryURL: nil, audioURL: nil),
    ])]

    var files: [URL] = []
    var missing = false
    for (mode, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
        NSApp.appearance = NSAppearance(named: name)
        let main = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode))
        LibraryWindow.shared.setScopeForTest(1)
        // The scope filter clears the selection — re-select so the Daily shot shows a digest.
        if let digest = sortedFixture.flatMap(\.entries).first(where: { $0.kind == .digest }) {
            LibraryWindow.shared.selectForTest(digest)
        }
        let daily = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("daily"))
        LibraryWindow.shared.setScopeForTest(0)
        // The Daily scope filtered the selected transcript out and CLEARED the selection — restore
        // it, or every later shot (the other appearance) renders an empty detail pane.
        LibraryWindow.shared.loadFixtureForTest(sortedFixture)
        LibraryWindow.shared.pickDocForTest(1)
        // The restore must leave a RENDERED detail — URL-exists alone would pass an empty pane.
        if !LibraryWindow.shared.docSurfaceIsWebForTest { missing = true }
        // The Live + Status sections, same both-modes contract (fixture data only).
        LibraryWindow.shared.switchSectionForTest(.live)
        LibraryWindow.shared.liveMirror(NSAttributedString(string: "10:00:01  Me    좋은 아침입니다.\n10:00:04  Them  회의 시작할까요?\n"))
        let live = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("live"))
        var fix = HealthInputs()
        fix.audioGranted = true; fix.micGranted = true; fix.calendarGranted = true
        fix.recording = true; fix.micLevel = 0.4; fix.sysLevel = 0.3
        fix.modelReady = true; fix.modelName = "large-v3"; fix.whisperResolved = true
        fix.runnerResolved = true; fix.runnerName = "claude"
        LibraryWindow.shared.healthSample = { fix }
        LibraryWindow.shared.switchSectionForTest(.status)
        let status = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("status"))
        LibraryWindow.shared.healthSample = nil
        LibraryWindow.shared.switchSectionForTest(.library)
        // Content search: on the distinct-file fixture, expand the field and query a term that lives
        // ONLY in the "planning" body ("rollout", not in any title) — exactly that row surfaces with its
        // snippet, and selecting it shows its transcript. Proves full-text search + snippet + the field.
        LibraryWindow.shared.loadFixtureForTest(searchDays)
        LibraryWindow.shared.expandSearchForTest("rollout")
        LibraryWindow.shared.selectForTest(searchDays[0].entries[1])   // the "planning" row (the sole match)
        let search = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("search"))
        LibraryWindow.shared.collapseSearchForTest()
        LibraryWindow.shared.loadFixtureForTest(sortedFixture)   // restore full list + selection for the next mode
        LibraryWindow.shared.pickDocForTest(1)
        // Month mode: the Calendar.app-style grid on the LEFT, the clicked recording's doc on the RIGHT
        // (a side panel, not a popover). Rendered at SEVERAL window sizes — a single size hid real
        // breakage at the user's own window dimensions.
        LibraryWindow.shared.setMonthModeForTest(true)
        // Fill the doc pane beside the grid. Select the kickoff row (its shared-fixture file IS the kickoff
        // note) so the header and body match in the shot; the real chip→doc wiring is covered by selftest.
        if let kickoff = sortedFixture.flatMap(\.entries).first(where: { $0.title == "project kickoff" }) {
            LibraryWindow.shared.selectForTest(kickoff)
        }
        let month = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("month"))
        let monthWide = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("month-wide"), size: NSSize(width: 1440, height: 760))
        let monthSmall = LibraryWindow.shared.snapshot(to: dir.appendingPathComponent(mode).appendingPathComponent("month-small"), size: NSSize(width: 720, height: 520))
        LibraryWindow.shared.setMonthModeForTest(false)
        // A second pass through the page pipeline, offscreen: same content, blank-gated.
        var webShot: [URL] = []
        var webPending = true
        let renderer = WebSpikeRenderer()
        renderer.render(html: WebDetail.page(SnapshotFixture.md),
                        size: NSSize(width: 840, height: 1060), appearance: name) { img in
            defer { webPending = false }
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  !snapshotIsBlank(rep), let png = rep.representation(using: .png, properties: [:]) else { return }
            let sub = dir.appendingPathComponent(mode).appendingPathComponent("summary")
            try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let u = sub.appendingPathComponent("library-web.png")
            try? png.write(to: u)
            webShot.append(u)
        }
        let webDeadline = Date().addingTimeInterval(10)
        while webPending, Date() < webDeadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }
        if [main, daily, live, status, search, month, monthWide, monthSmall, webShot].contains(where: \.isEmpty) { missing = true }
        files += main + daily + live + status + search + month + monthWide + monthSmall + webShot
    }
    if missing { print("library-snapshot: FAILED (a mode's shot is missing)"); exit(1) }
    for f in files { print(f.path) }
    print(files.isEmpty ? "library-snapshot: FAILED (nothing rendered)" : "library-snapshot: \(files.count) shots → \(dir.path)")
    exit(files.isEmpty ? 1 : 0)
}

/// today-snapshot <dir> — render the Today dashboard over FIXTURE health rows (a mix of ok/warn/bad
/// so the PNG shows every level and every action button). No live app read.
@MainActor
func runTodaySnapshotSubcommand(_ args: [String]) -> Never {
    let dir = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/macrec-today-shots")
    NSApplication.shared.setActivationPolicy(.accessory)
    var i = HealthInputs()
    i.audioGranted = true; i.micGranted = true; i.calendarGranted = false   // one warn
    i.recording = true; i.captureTest = .silent            // one bad (confirmed muted tap)
    i.micLevel = 0.4; i.sysLevel = 0
    i.modelReady = true; i.modelName = "large-v3"; i.whisperResolved = true
    i.runnerResolved = true; i.runnerName = "claude"
    i.summary = .failed("2026-07-19-1400.md", i.now, reason: "Not logged in")   // one bad + Retry
    i.transcriptsToday = 3; i.summariesToday = 2
    i.digestEnabled = true; i.digestTime = "20:00"
    i.notificationsDenied = true   // #33: exercise the "Notifications off" warn row + its Settings… button
    i.capturedSilenceToday = true  // dropped-metric: exercise the "Recorded silence earlier" warn row
    i.tapFallbackToday = true      // #181: exercise the "System-audio capture fell back" warn row
    TodayWindow.shared.loadFixtureForTest(todayHealth(i))
    // BOTH appearances; a missing mode FAILS rather than passing on partial output.
    var files: [URL] = []
    for (mode, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
        NSApp.appearance = NSAppearance(named: name)
        let shots = TodayWindow.shared.snapshot(to: dir.appendingPathComponent(mode))
        if shots.isEmpty { print("today-snapshot: FAILED (\(mode) shot missing)"); exit(1) }
        files += shots
    }
    for f in files { print(f.path) }
    print(files.isEmpty ? "today-snapshot: FAILED (nothing rendered)" : "today-snapshot: \(files.count) shot → \(dir.path)")
    exit(files.isEmpty ? 1 : 0)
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
    let days = libraryFixtureDays()
    // 첫날의 두 번째 행(킥오프)을 고른 상태로 — 자리로 지목한다.
    // 두 화면 다 — 목록의 문서는 악보 트랜스크립트, 그리고 다이제스트는 공간안.
    let body = WebChrome.scoreHTML(SnapshotFixture.md, startSeconds: 14 * 3600,
                                   elapsed: true, showSilence: true)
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
    let month = WebChrome.libraryPage(days: days, selectedKey: nil, body: nil,
                                      today: "2026-03-02", yesterday: "2026-03-01",
                                      capture: ("녹음 중 · 마이크 40%", "ok"),
                                      monthGrid: WebChrome.monthHTML(
                                          month: "2026-03", entriesByDay: entriesByDayMap(days),
                                          today: "2026-03-02", selectedKey: nil))
    for (label, size, page) in [("month", NSSize(width: 1320, height: 900), month),
                                ("default", NSSize(width: 1320, height: 860), html),
                                ("small", NSSize(width: 900, height: 560), html),
                                ("digest", NSSize(width: 1320, height: 900), dhtml)]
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
                                                                   pendingDelete: false) + "<p>본문</p>",
                                        today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let askPage = WebChrome.libraryPage(days: days, selectedKey: key,
                                        body: WebChrome.docActions(rowKey: key, canExport: true,
                                                                   pendingDelete: true) + "<p>본문</p>",
                                        today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
    let probe6 = ClickProbe()
    probe6.run(html: actPage, targets: [("내보내기", ".dact .chip"), ("삭제 묻기", ".dact .chip:last-child")])
    let probe7 = ClickProbe()
    probe7.run(html: askPage, targets: [("지웁니다", ".chip.danger"), ("그만두기", ".dact.warn .chip:last-child")])
    exit([probe, probe2, probe3, probe4, probe5, probe6, probe7].contains { $0.failed } ? 1 : 0)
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
