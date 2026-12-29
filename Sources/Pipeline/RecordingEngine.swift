import AppKit
import AVFoundation
import Compression
import EventKit
import Foundation

// MARK: - recording engine (continuous, hourly rotation, mic-gated transcription)

/// The recording engine: rotates capture into segments, transcribes voiced ones, runs retention sweeps.
final class RecordingEngine {
    let cfg: EngineConfig
    let session: CaptureSession
    private let timerQueue = DispatchQueue(label: "macrec.timer")
    private let processQueue = DispatchQueue(label: "macrec.process")  // serial: transcribe one at a time
    private var timer: DispatchSourceTimer?
    private(set) var running = false
    private var recovering = false
    private var suspended = false   // true while the display/system is asleep
    private var exclusionRefresh: DispatchWorkItem?   // debounces the app-launch / output-change tap re-scan
    private var outputListenerRegistered = false      // register the default-output listener exactly once
    private var warnedDeadMic = false            // one dead-mic push per engine run (not per hour)
    private var silentSegmentStreak = 0          // consecutive live-mic pure-silence segments (dropped-metric)
    private var canaryStreakSeconds = 0.0        // consecutive rendering-elsewhere-but-tap-dead seconds (#181)
    private var canaryLastBuffersIn: Int?        // delivery marker from the previous canary sample
    private var canaryTask: Task<Void, Never>?
    /// Injectable for the selftest — production asks the HAL who is rendering, minus the tap's own exclusions.
    var renderingProbe: ([AudioObjectID]) -> Bool = { SystemAudioTap.anyOtherProcessRenderingOutput(excluding: $0) }
    private var warnedCapturedSilence = false    // one captured-silence push per engine run
    var onTranscriptSaved: ((String) -> Void)?   // (message) — for refreshing UI state
    var onTranscriptURL: ((URL) -> Void)?        // path of the saved transcript file — notification click → open file
    var onSegmentResult: ((String) -> Void)?      // (message) — notify even when dropped for no speech
    var micGrantedProbe: () -> Bool = { micAuthorized() }   // injectable: the selftest bundle has no TCC grant
    var postProcessRunner: (String, @escaping (Int32, String?) -> Void) -> Void = {
        runPostProcessCommandWithFailure($0, completion: $1)
    }
    var titleExtractionRunner: (String, @escaping (Int32, String) -> Void) -> Void = {
        runCommandCapturingOutput($0, completion: $1)
    }

    init(cfg: EngineConfig) {
        self.cfg = cfg
        self.session = CaptureSession(excludeBundleIds: cfg.excludeBundleIds, workDir: cfg.workDir)
    }

    /// Cut what's recorded so far and transcribe/save it immediately, without waiting for the on-the-hour
    /// rotation (tray "Transcribe now"). Manual = the hygiene gates step aside (see process).
    func flushNow() {
        guard running, let seg = session.rotate() else { return }
        processQueue.async { self.process(seg, manual: true) }
    }

    /// On sleep: stop the system-audio stream so we don't hold the display/audio while it powers down.
    private func suspendForSleep() {
        guard running, !suspended else { return }
        suspended = true
        elog("engine: lock/sleep → suspending capture (mic + system)")
        onSegmentResult?("Paused (locked/asleep)")
        Task { await session.suspendStream() }
    }

    /// On unlock/wake: clear suspension and rebuild the stream.
    private func wake() {
        guard running else { return }
        suspended = false
        elog("engine: unlock/wake → resuming capture")
        onSegmentResult?("Recording · mic + system audio")
        recover()
    }

    /// Current per-source input level (0..1) for the live menu meter — is audio coming in right now?
    func liveLevels() -> (mic: Float, sys: Float) {
        guard running else { return (0, 0) }
        // Writers are swapped/released ON rec.queue at every rotation; reading the refs off-queue
        // races that swap (review finding: the 1 Hz voice poll could catch the old writer's final
        // release → over-release). Snapshot on the queue — its work items are short buffer appends,
        // and nothing on rec.queue ever syncs back to main, so this can't deadlock.
        let rec = session.rec
        return rec.queue.sync { (rec.micWriter?.recentLevel ?? 0, rec.sysWriter?.recentLevel ?? 0) }
    }

    /// Coalesce a burst of launch/quit notifications OR a default-output-device change into one tap
    /// re-scan (the tap freezes both its exclusion set and its pinned output device).
    private func scheduleTapRefresh() {
        exclusionRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running, !self.suspended else { return }
            Task { await self.session.refreshTapIfStale() }
        }
        exclusionRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// A tap created before "System Audio Recording Only" was granted delivers muted (zero) buffers.
    /// Poll the grant for a few minutes; the moment it flips to authorized, rebuild the tap so real
    /// system audio starts flowing — no manual Resume needed after the user clicks Allow.
    func waitForAudioGrantThenRestart() {
        Task { [weak self] in
            for _ in 0..<90 {   // ~3 min
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.running, !self.suspended else { return }
                if audioCaptureAuthorized() {
                    elog("engine: System Audio Recording granted — rebuilding tap to capture audio")
                    // A start failure while unauthorized may have condemned tap-only; the grant
                    // changes the world, so the verdict resets ("the moment the user allows").
                    self.session.clearTapOnlyCondemnation()
                    _ = await self.session.restartStream()
                    return
                }
            }
        }
    }

    /// Rebuild the capture (tap + mic) if it stopped delivering — e.g. the default output device
    /// changed under the aggregate device. Retries every 2s. Called on wake/unlock.
    func recover() {
        guard running, !suspended, !recovering else { return }
        recovering = true
        Task { [weak self] in
            for attempt in 1...60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.running else { break }
                if await self.session.restartStream() {
                    elog("engine: capture stream recovered (attempt \(attempt))")
                    break
                }
            }
            self?.recovering = false
        }
    }

    func start() async throws {
        let audioOK = audioCaptureAuthorized()   // preflight == granted
        let micOK = micAuthorized()
        // Fire the consent prompts if anything is missing. From the .app bundle (which carries the
        // NSAudioCaptureUsageDescription), TCCAccessRequest surfaces the "System Audio Recording
        // Only" dialog; AVCaptureDevice surfaces the Microphone one. We do NOT hard-block on an
        // undetermined system-audio grant — we start the tap anyway (silent until granted) and
        // rebuild it the moment the user allows, so capture just begins with no manual restart.
        if !audioOK || !micOK {
            elog("engine: requesting permissions (system-audio granted=\(audioOK), mic=\(micOK))")
            _ = requestPermissions()
        }
        try await session.start()
        running = true
        elog("engine: recording (segment=\(Int(cfg.segmentSeconds))s, voiceMin=\(Int(cfg.voiceMinSeconds))s, exclude=\(cfg.excludeBundleIds.joined(separator: ",")))")
        if !audioOK { waitForAudioGrantThenRestart() }   // rebuild the muted tap once the user allows
        processQueue.async { [weak self] in self?.cleanupRetention() }   // tidy old files on start
        adoptOrphanSegments()   // a previous run's unprocessed segment files get their turn now
        // Sleep/wake: stop capture cleanly on sleep and resume on wake.
        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.suspendForSleep() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.wake() }
        }
        // An excluded app launching (or relaunching with a new pid) after the tap was built is NOT
        // excluded by it — the tap froze a set of process object IDs. Re-scan on launch/quit and rebuild
        // only when the set actually drifted. Debounced: an app's helper processes appear in a burst.
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleTapRefresh()
            }
        }
        // The tap's aggregate is pinned to the default output at creation; if that output moves mid-session
        // (headphones, a virtual/BlackHole device, a per-app router like SoundSource) the frozen aggregate
        // keeps pulling the OLD device and capture goes silent — the exact gap `recover()` only closed on
        // wake. Rebuild through the same debounced, staleness-guarded path. Registered once.
        if !outputListenerRegistered {
            outputListenerRegistered = true
            onDefaultOutputDeviceChange { [weak self] in
                DispatchQueue.main.async { self?.scheduleTapRefresh() }
            }
        }
        // Screen lock/unlock (distributed notifications) — pause while locked, too.
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.suspendForSleep() }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.wake() }
        // Clock alignment: snap the first rotation to a clock boundary (top of the hour, or a multiple of the segment size).
        // E.g. segment=3600 → next :00; 900 → next :00/:15/:30/:45.
        let cal = Calendar.current; let nowD = Date()
        let intoHour = Double(cal.component(.minute, from: nowD) * 60 + cal.component(.second, from: nowD))
        let firstDelay = cfg.segmentSeconds - intoHour.truncatingRemainder(dividingBy: cfg.segmentSeconds)
        elog("engine: first rotation in \(Int(firstDelay))s (clock-aligned), then every \(Int(cfg.segmentSeconds))s")
        let t = DispatchSource.makeTimerSource(queue: timerQueue)
        t.schedule(deadline: .now() + firstDelay, repeating: cfg.segmentSeconds)
        t.setEventHandler { [weak self] in
            // No rotation while suspended: the writers are fresh-but-empty during a lock, and the
            // resulting all-zero segments would both waste work and read as a dead capture.
            guard let self = self, !self.suspended, let seg = self.session.rotate() else { return }
            self.processQueue.async { self.process(seg); self.cleanupRetention() }
        }
        t.resume()
        timer = t
        // The tap-only canary (#181): sample every 10 s; two continuous minutes of "other apps are
        // rendering but the tap captured digital zero" is #136's shape → rebuild device-bound.
        canaryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await self?.canaryTick(sampleSeconds: 10)
            }
        }
    }

    /// One canary sample — internal so the selftest can drive the decision seam directly.
    func canaryTick(sampleSeconds: Double) async {
        // Unauthorized taps deliver zeros by TCC, not by shape (waitForAudioGrantThenRestart) —
        // judging those would condemn tap-only for the run before the user even clicks Allow.
        guard running, !suspended, session.tapIsTapOnly, audioCaptureAuthorized() else {
            canaryStreakSeconds = 0
            canaryLastBuffersIn = nil
            return
        }
        let rec = session.rec
        let (peak, buffers) = rec.queue.sync { (rec.sysWriter?.peak ?? 0, rec.sysWriter?.buffersIn ?? 0) }
        let stalled = tapDeliveryStalled(buffersIn: buffers, lastBuffersIn: canaryLastBuffersIn)
        canaryLastBuffersIn = buffers
        canaryStreakSeconds = tapOnlyCanaryStreak(prior: canaryStreakSeconds, sampleSeconds: sampleSeconds,
                                                  othersRendering: renderingProbe(session.liveTapExclusions),
                                                  sysPeakSinceRotation: peak, deliveryStalled: stalled)
        guard tapOnlyCanaryCondemns(streakSeconds: canaryStreakSeconds) else { return }
        elog("engine: tap-only showed no life for \(Int(canaryStreakSeconds))s while other apps rendered"
            + " — falling back to device-bound (#136 guard)")
        canaryStreakSeconds = 0
        canaryLastBuffersIn = nil
        TapFallback.record()
        if !(await session.condemnTapOnlyAndRebuild()) {
            recover()   // the rebuild failed — the existing bounded retry loop owns stream resurrection
        }
    }

    /// Finalize the current segment and stop the stream (called on shutdown). The trailing partial
    /// segment is discarded (not transcribed) to keep shutdown fast.
    func stop() async {
        running = false   // set first so the stream-stopped event during shutdown doesn't trigger recover()
        timer?.cancel(); timer = nil
        canaryTask?.cancel(); canaryTask = nil
        let seg = await session.stop()
        if let seg = seg {
            try? FileManager.default.removeItem(at: seg.sysURL)
            try? FileManager.default.removeItem(at: seg.micURL)
        }
        elog("engine: stopped (trailing partial segment discarded)")
    }

    /// CLI `sweep` entry — one retention/archive pass, synchronously.
    func runRetentionSweep() { cleanupRetention() }

    /// Age audio through the archive tiers (raw WAV → AAC → deleted) and drop expired transcripts.
    /// Recurses under each root so the monthly subfolders are covered too (transcripts/YYYY-MM/*.md,
    /// audioDir/YYYY-MM/*.{wav,m4a} plus any legacy layout). Runs on processQueue.
    private func cleanupRetention() {
        let fm = FileManager.default
        func ageDays(_ u: URL) -> Double? {
            guard let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            else { return nil }
            return Date().timeIntervalSince(m) / 86400
        }
        if cfg.transcriptRetentionDays > 0,
           let en = fm.enumerator(at: cfg.transcriptsDir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            var n = 0
            for case let u as URL in en where u.pathExtension.lowercased() == "md" {
                if let a = ageDays(u), a >= Double(cfg.transcriptRetentionDays) { try? fm.removeItem(at: u); n += 1 }
            }
            if n > 0 { elog("engine: retention — deleted \(n) md file(s) (>\(cfg.transcriptRetentionDays)d)") }
        }
        let policy = AudioArchivePolicy(rawDays: cfg.audioRawDays, totalDays: cfg.audioRetentionDays)
        guard let en = fm.enumerator(at: cfg.audioDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        var deleted = 0, archived = 0, tidied = 0
        var budget = 12   // bound conversions per sweep (~1 s each) — transcription shares this queue
        for case let u as URL in en {
            let ext = u.pathExtension.lowercased()
            if u.lastPathComponent.contains(".partial-"), let a = ageDays(u), a > 1 {
                try? fm.removeItem(at: u); continue   // temp left by a killed sweep
            }
            guard ext == "wav" || ext == "m4a", let a = ageDays(u) else { continue }
            switch policy.tier(ageDays: a) {
            case .deleted:
                try? fm.removeItem(at: u); deleted += 1
            case .compressed where ext == "wav":
                let out = u.deletingPathExtension().appendingPathExtension("m4a")
                func bytes(_ url: URL) -> Int {
                    (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
                }
                switch wavArchiveAction(due: true, wavBytes: bytes(u), archiveBytes: bytes(out)) {
                case .dropEmpty:
                    try? fm.removeItem(at: u); tidied += 1
                case .dropRedundant:
                    // 트랜스크립트가 아직 .wav를 가리키고 있으면 먼저 옮겨 붙인다 — 압축이
                    // 성공했을 때 하는 일과 같다.
                    relinkTranscriptAudio(from: u)
                    try? fm.removeItem(at: u); tidied += 1
                case .compress where budget > 0:
                    budget -= 1   // count ATTEMPTS — a batch of corrupt WAVs must not afconvert forever
                    if AudioArchiver.compress(u, to: out) {
                        relinkTranscriptAudio(from: u)
                        try? fm.removeItem(at: u)
                        archived += 1
                    }
                case .compress, .leave: break
                }
            default: break
            }
        }
        if deleted > 0 || archived > 0 || tidied > 0 {
            // tidied: 압축할 것이 없어서 치운 WAV(빈 파일, 또는 이미 .m4a가 있는 잔여물). 이것이
            // 안 보이면 "매번 실패하는 재시도"가 조용히 영원히 돈다.
            elog("engine: retention — deleted \(deleted) audio file(s), AAC-compressed \(archived), "
                + "tidied \(tidied) leftover WAV(s) (raw>\(cfg.audioRawDays)d)")
        }
    }

    /// After archiving audio/YYYY-MM/<slug>.wav → .m4a, point the matching transcript's audio link
    /// at the new file. The transcript shares the slug: transcripts/YYYY-MM/<slug>.md.
    private func relinkTranscriptAudio(from wav: URL) {
        let slug = wav.deletingPathExtension().lastPathComponent
        let month = wav.deletingLastPathComponent().lastPathComponent
        let md = cfg.transcriptsDir.appendingPathComponent(month).appendingPathComponent("\(slug).md")
        guard let text = try? String(contentsOf: md, encoding: .utf8), text.contains("\(slug).wav") else { return }
        let mdate = (try? md.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        try? text.replacingOccurrences(of: "\(slug).wav", with: "\(slug).m4a")
            .write(to: md, atomically: true, encoding: .utf8)
        // The rewrite must not reset the transcript's own retention clock.
        if let mdate { try? FileManager.default.setAttributes([.modificationDate: mdate], ofItemAtPath: md.path) }
    }

    // Internal (not private) so QA scenarios can push a fixture CompletedSegment through the REAL
    // pipeline — VAD stats, transcription, titling, write — without start(), which fires TCC prompts.
    // `manual` = the user explicitly clicked "Transcribe now": the automatic hygiene gates (minimum
    // speech, no-meeting cutoff) step aside — an explicit request is honored, and only a genuinely
    // empty transcription is still discarded. A manual flush once died to the no-meeting rule (user P1).
    func process(_ seg: CompletedSegment, manual: Bool = false) {
        elog("engine: segment \(segFormatter().string(from: seg.start)) — voiced mic=\(String(format: "%.1f", seg.micVoicedSeconds))s sys=\(String(format: "%.1f", seg.sysVoicedSeconds))s speech mic=\(String(format: "%.1f", seg.micSpeechSeconds))s sys=\(String(format: "%.1f", seg.sysSpeechSeconds))s (micPeak=\(String(format: "%.3f", seg.micPeak)) sysPeak=\(String(format: "%.3f", seg.sysPeak))) dur=\(Int(seg.durationSeconds))s")
        // Dead/misrouted input detector: the ENERGY gate says the mic was active, but nothing held
        // above the threshold for speech-length runs — clicks/hum, not a voice. Surface it instead
        // of silently discarding "no speech" segments for hours (the jack-input incident).
        if micLooksDead(voiced: seg.micVoicedSeconds, speech: seg.micSpeechSeconds) {
            elog("engine: MIC WARNING — energy without speech-length runs; input device may be dead/misrouted")
            onSegmentResult?("Mic looks dead — check the input device (Sound → Input)")
            if !warnedDeadMic {
                warnedDeadMic = true
                Notifier.push(title: "macrec can't hear a voice",
                              body: "The mic records energy but nothing speech-like. Check System Settings → Sound → Input.")
            }
        }
        // Captured-silence detector (the dropped-metric class): a LIVE mic delivering pure digital
        // zero across consecutive rotations is muted/dead — every segment gets discarded for "no
        // speech" and nothing is transcribed, invisibly. Distinct from micLooksDead (energy without
        // speech); here there is NO energy. Only eligible live rotations count (a locked, unpermitted,
        // manual, or adopted segment is silent by DESIGN, not by failure).
        if captureSilenceEligible(micGranted: micGrantedProbe(), suspended: suspended,
                                  manual: manual, adopted: seg.adopted) {
            if isCaptureSilent(micPeak: seg.micPeak) {
                silentSegmentStreak += 1
                if !warnedCapturedSilence, capturedSilenceRun(silentStreak: silentSegmentStreak) {
                    warnedCapturedSilence = true
                    CaptureSilence.record()
                    elog("engine: CAPTURE SILENCE — \(silentSegmentStreak) consecutive live segments with a zero mic; input may be muted/dead")
                    onSegmentResult?("Capturing silence — check the input device / mic mute")
                    Notifier.push(title: "macrec is recording silence",
                                  body: "Recent segments captured no mic audio at all — check the input device and mic mute (System Settings → Sound → Input).")
                }
            } else {
                silentSegmentStreak = 0
            }
        } else {
            silentSegmentStreak = 0   // an ineligible segment breaks CONSECUTIVE — else two silent
        }                             // rotations straddling a manual flush would still alarm
        // debugKeepTrackAudio: keep the PER-TRACK mic/sys wavs (normally deleted after the mix) —
        // transcription-quality A/B work (echo-dedup validation against real meetings) needs the
        // separated tracks, and the mixed wav can't be un-mixed. Kept files move into processed/
        // so orphan ADOPTION can never mistake handled segments for a dead run's leftovers.
        // Off by default; workDir lives under /tmp, so leftovers vanish on reboot regardless.
        let keepTracks = Pref.bool("debugKeepTrackAudio", "MR_DEBUG_KEEP_TRACKS", false)
        defer {
            let fm = FileManager.default
            if keepTracks {
                let pen = cfg.workDir.appendingPathComponent("processed", isDirectory: true)
                try? fm.createDirectory(at: pen, withIntermediateDirectories: true)
                for f in [seg.sysURL, seg.micURL] where fm.fileExists(atPath: f.path) {
                    let dst = pen.appendingPathComponent(f.lastPathComponent)
                    try? fm.removeItem(at: dst)
                    try? fm.moveItem(at: f, to: dst)
                }
            } else {
                try? fm.removeItem(at: seg.sysURL)
                try? fm.removeItem(at: seg.micURL)
            }
        }

        // Transcribe if anyone spoke — my mic or the other side (system) — including listen-only meetings.
        // A MANUAL flush skips this gate: the user said "transcribe", so whisper gets the final word
        // (a truly empty transcription is still discarded below).
        guard manual || seg.voicedSeconds >= cfg.voiceMinSeconds else {
            elog("engine:   → no speech (\(String(format: "%.1f", seg.voicedSeconds))s < \(Int(cfg.voiceMinSeconds))s), discarding")
            onSegmentResult?("No speech — skipped")
            return
        }
        // Short-blip filter (user rule): when calendar titling is on, a segment with NO overlapping
        // meeting and only seconds of speech isn't worth a file — meetings are always kept, and an
        // uncalendared CALL clears the 15 s bar easily (a real call was lost to the old 3-minute bar).
        // Gate BEFORE transcription so throwaway blips never reach whisper. (Only when titling is on:
        // without a calendar we can't tell "no meeting" from "a meeting we couldn't see".)
        // ONE calendar query per segment: whisper runs for minutes between the gate and the write, and
        // two queries can return different answers.
        let meeting = cfg.useCalendarTitles
            ? CalendarLookup.match(start: seg.start, end: seg.start.addingTimeInterval(seg.durationSeconds))
            : nil
        if cfg.useCalendarTitles {
            guard shouldKeepTranscript(hasMeeting: meeting != nil, speechSeconds: seg.speechSeconds,
                                       voicedSeconds: seg.voicedSeconds, manual: manual) else {
                elog("engine:   → no meeting & speech \(String(format: "%.0f", seg.speechSeconds))s < 15s"
                    + " (voiced \(String(format: "%.0f", seg.voicedSeconds))s < 45s) — discarding")
                onSegmentResult?("No meeting · short — skipped")
                return
            }
        }
        // Model not downloaded yet (first run) — defer rather than write a "transcription failed" file.
        guard FileManager.default.fileExists(atPath: cfg.whisperModel) else {
            elog("engine:   → model not ready (\(cfg.whisperModel)) — deferring transcription")
            onSegmentResult?("Downloading model — transcription deferred")
            return
        }
        onSegmentResult?("Transcribing…")
        guard let (mixed, text) = Transcriber.transcribe(seg, cfg: cfg) else {
            onSegmentResult?("Transcription failed")   // a waiting "Transcribe now" push must not dangle
            return
        }
        // A segment can pass the energy gate (keyboard noise, a cough) yet transcribe to NOTHING —
        // those "auto transcript" shells with an empty body were piling up hourly (user report).
        // No transcript lines → no file, and the mixed WAV goes too (nothing to reference it).
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let mixed { try? FileManager.default.removeItem(at: mixed) }
            elog("engine: segment transcribed to nothing — discarded (mic \(String(format: "%.1f", seg.micVoicedSeconds))s, sys \(String(format: "%.1f", seg.sysVoicedSeconds))s)")
            onSegmentResult?("No speech — discarded")
            return
        }
        do {
            let url = try writeTranscript(seg: seg, text: text, mixed: mixed, event: meeting)
            onTranscriptURL?(url)
            onTranscriptSaved?("Saved: \(url.lastPathComponent)")
            if let plan = postProcessPlanFromPrefs(transcriptPath: url.path) {
                guard SummaryStatus.shared.tryBeginRun(path: url.path) else {
                    elog("engine: post-process already running for \(url.lastPathComponent) — skipping duplicate")
                    return
                }
                let file = url.lastPathComponent
                SummaryStatus.shared.started(file, path: url.path)
                postProcessRunner(plan.command) { [weak self] status, processOutput in
                    guard status != 0 else {
                        guard let self else {
                            SummaryStatus.shared.finishedRun(path: url.path, file: file, at: Date(), output: plan.output)
                            return
                        }
                        self.extractTitleIfUntitled(transcript: url, summaryOut: plan.output,
                                                    runner: plan.runner) { finalFile, finalOutput in
                            SummaryStatus.shared.finishedRun(path: url.path, file: finalFile,
                                                             at: Date(), output: finalOutput)
                        }
                        return
                    }
                    let why = postProcessFailureReason(outPath: plan.output, processOutput: processOutput,
                                                       status: status)
                    SummaryStatus.shared.failedRun(path: url.path, file: file, at: Date(), reason: why,
                                                   transcript: plan.mode == .summary ? url.path : nil)
                    elog("engine: post-process exited \(status) for \(file) — \(why)")
                    Notifier.push(title: "Summary failed",
                                  body: why)
                }
            }
        } catch { elog("engine: writeTranscript: \(error)") }
    }

    /// Adopt orphaned segment files a previous run left behind (see SegmentAdoption.swift) — a
    /// restart used to discard the in-flight partial, which once ate the head of a real call.
    /// Candidates are MOVED into workDir/adopted/ before processing so nothing adopts twice; the
    /// first run with this feature sweeps the pre-existing backlog into processed/ untouched
    /// (debug track-keeping used to leave handled files in place — re-transcribing a week of
    /// history is not a recovery).
    func adoptOrphanSegments() {
        processQueue.async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let marker = self.cfg.workDir.appendingPathComponent(".adoption-enabled")
            let names = ((try? fm.contentsOfDirectory(atPath: self.cfg.workDir.path)) ?? [])
                .filter { $0.hasSuffix(".mic.wav") || $0.hasSuffix(".sys.wav") }
            guard fm.fileExists(atPath: marker.path) else {
                let pen = self.cfg.workDir.appendingPathComponent("processed", isDirectory: true)
                try? fm.createDirectory(at: pen, withIntermediateDirectories: true)
                for n in names {
                    try? fm.moveItem(at: self.cfg.workDir.appendingPathComponent(n),
                                     to: pen.appendingPathComponent(n))
                }
                fm.createFile(atPath: marker.path, contents: nil)
                if !names.isEmpty { elog("engine: adoption enabled — \(names.count) pre-existing track files swept to processed/") }
                return
            }
            let stems = orphanSegmentStems(names: names, modified: { n in
                (try? fm.attributesOfItem(atPath: self.cfg.workDir.appendingPathComponent(n).path))?[.modificationDate] as? Date
            }, now: Date())
            guard !stems.isEmpty else { return }
            let pen = self.cfg.workDir.appendingPathComponent("adopted", isDirectory: true)
            try? fm.createDirectory(at: pen, withIntermediateDirectories: true)
            for stem in stems {
                guard let start = orphanSegmentStart(stem) else { continue }
                for suffix in [".sys.wav", ".mic.wav"] {
                    let src = self.cfg.workDir.appendingPathComponent(stem + suffix)
                    if fm.fileExists(atPath: src.path) {
                        try? fm.moveItem(at: src, to: pen.appendingPathComponent(stem + suffix))
                    }
                }
                let sysURL = pen.appendingPathComponent(stem + ".sys.wav")
                let micURL = pen.appendingPathComponent(stem + ".mic.wav")
                guard fm.fileExists(atPath: sysURL.path), fm.fileExists(atPath: micURL.path) else {
                    elog("engine: orphan \(stem) is missing a track — skipped")
                    continue
                }
                let mic = scanWavStats(micURL, scratchDir: self.cfg.workDir)
                let sys = scanWavStats(sysURL, scratchDir: self.cfg.workDir)
                let dur = max(mic?.duration ?? 0, sys?.duration ?? 0)
                guard dur >= 10 else { continue }   // sub-10 s scraps can't clear any gate
                let seg = CompletedSegment(start: start, sysURL: sysURL, micURL: micURL,
                                           micVoicedSeconds: mic?.voiced ?? 0, sysVoicedSeconds: sys?.voiced ?? 0,
                                           micSpeechSeconds: mic?.speech ?? 0, sysSpeechSeconds: sys?.speech ?? 0,
                                           sysPeak: sys?.peak ?? 0, micPeak: mic?.peak ?? 0,
                                           durationSeconds: dur, adopted: true)
                elog("engine: adopting orphaned segment \(stem) (dur \(Int(dur))s)")
                self.process(seg)
            }
        }
    }

    /// Selftest hook: block until everything queued on the process queue (adoption included) ran.
    func drainProcessQueueForTest() { processQueue.sync {} }

    /// A recording with no calendar title gets one from its OWN summary: same runner, one short
    /// extra call, then the whole set (transcript + summary + kept audio) renames to the titled
    /// stem. Best-effort — any failure leaves the untitled names in place; the pure layers
    /// (clean/plan/apply) are selftested, only the runner call itself is not.
    private func extractTitleIfUntitled(transcript: URL, summaryOut: String?, runner: SummaryRunner,
                                        completion: @escaping (String, String?) -> Void) {
        let originalFile = transcript.lastPathComponent
        let audioDir = cfg.audioDir.path
        guard let summaryOut, FileManager.default.fileExists(atPath: summaryOut) else {
            completion(originalFile, summaryOut); return
        }
        let stem = transcript.deletingPathExtension().lastPathComponent
        guard isUntitledStem(stem) else { completion(originalFile, summaryOut); return }
        // A near-empty summary has nothing to name (a manual flush of a silent segment produced a
        // garbage English title in production) — the runner also answers NONE, but don't even ask.
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: summaryOut))?[.size] as? Int) ?? 0
        guard bytes >= 200 else {
            elog("title: summary too small (\(bytes) B) — leaving \(stem) untitled")
            completion(originalFile, summaryOut); return
        }
        let cmd = titleExtractionInvocation(runner: runner, summaryPath: summaryOut)
        titleExtractionRunner(cmd) { [weak self] status, raw in
            guard status == 0, let title = cleanExtractedTitle(raw) else {
                elog("title: extraction skipped for \(stem) (exit \(status), reply \(String(raw.prefix(80))))")
                completion(originalFile, summaryOut); return
            }
            guard let renamed = applyExtractedTitle(transcriptPath: transcript.path,
                                                    summaryPath: summaryOut,
                                                    audioDir: audioDir,
                                                    title: title) else {
                completion(originalFile, summaryOut); return
            }
            let newName = (renamed.transcript as NSString).lastPathComponent
            self?.onTranscriptSaved?("Titled: \(newName)")
            completion(newName, renamed.summary)
        }
    }

    @discardableResult
    private func writeTranscript(seg: CompletedSegment, text: String, mixed: URL?,
                                 event: CalendarLookup.Match?) throws -> URL {
        let fm = FileManager.default
        let dayF = DateFormatter(); dayF.locale = Locale(identifier: "en_US_POSIX"); dayF.dateFormat = "yyyy-MM-dd"
        let hmF = DateFormatter(); hmF.locale = Locale(identifier: "en_US_POSIX"); hmF.dateFormat = "HH:mm"
        let monthF = DateFormatter(); monthF.locale = Locale(identifier: "en_US_POSIX"); monthF.dateFormat = "yyyy-MM"

        let end = seg.start.addingTimeInterval(seg.durationSeconds)

        // The overlapping calendar event, resolved ONCE by the caller (see `process`).
        let l10n = TranscriptL10n.current
        let title = event?.title ?? l10n.autoTitle
        // Stamp the file with the MEETING's start when one maps, else the segment's. Name, month
        // folder and the header's range all derive from this one value so they can never disagree.
        // eventTaken: does a transcript already sit at the EVENT-start name (an earlier slice of the
        // same meeting)? Then this slice keeps its own clamped window instead of colliding.
        let eventTaken: Bool = event.map { ev in
            let evStamp = min(ev.start, end)
            let evDir = cfg.transcriptsDir.appendingPathComponent(monthF.string(from: evStamp), isDirectory: true)
            let evName = "\(transcriptBaseName(start: evStamp))-\(slugify(ev.title)).md"
            return fm.fileExists(atPath: evDir.appendingPathComponent(evName).path)
        } ?? false
        let stamp = transcriptStart(segStart: seg.start, segEnd: end, eventStart: event?.start,
                                    eventTaken: eventTaken)
        let mins = max(1, Int((end.timeIntervalSince(stamp) + 30) / 60))
        let base = transcriptBaseName(start: stamp)
        let slug = event.map { "\(base)-\(slugify($0.title))" } ?? base

        // Organize transcripts into monthly subfolders: transcripts/YYYY-MM/…  (audio under YYYY-MM/audio/).
        let monthDir = cfg.transcriptsDir.appendingPathComponent(monthF.string(from: stamp), isDirectory: true)
        try fm.createDirectory(at: monthDir, withIntermediateDirectories: true)
        // ONE stem, free for EVERY output it will write (.md and, when kept, .wav) — a suffixed
        // transcript must never delete another slice's audio, and no fallback may land occupied.
        let audioMonth = cfg.audioDir.appendingPathComponent(monthF.string(from: stamp), isDirectory: true)
        func stemFree(_ c: String) -> Bool {
            // .m4a too: retention archives .wav → .m4a, and an orphaned archive at this stem would
            // be targeted by the NEXT archive pass if the stem were reused.
            !fm.fileExists(atPath: monthDir.appendingPathComponent("\(c).md").path)
                && (!cfg.keepAudio || mixed == nil
                    || (!fm.fileExists(atPath: audioMonth.appendingPathComponent("\(c).wav").path)
                        && !fm.fileExists(atPath: audioMonth.appendingPathComponent("\(c).m4a").path)))
        }
        var finalSlug = slug
        if !stemFree(slug) {
            var picked: String?
            for n in 2 ... 9 where stemFree("\(slug)-\(n)") { picked = "\(slug)-\(n)"; break }
            var fallback = "\(slug)-\(Int(Date().timeIntervalSince1970))"
            while picked == nil, !stemFree(fallback) { fallback += "x" }
            finalSlug = picked ?? fallback
        }

        // keep the mixed WAV per the keepAudio setting (mixed is nil when keepAudio is off)
        var audioLine = "- \(l10n.audio): \(l10n.audioNotKept)"
        if cfg.keepAudio, let mixed = mixed {
            let audioMonthDir = cfg.audioDir.appendingPathComponent(monthF.string(from: stamp), isDirectory: true)
            try fm.createDirectory(at: audioMonthDir, withIntermediateDirectories: true)
            let keptAudio = audioMonthDir.appendingPathComponent("\(finalSlug).wav")
            try? fm.removeItem(at: keptAudio)
            try fm.moveItem(at: mixed, to: keptAudio)
            audioLine = "- \(l10n.audio): [\(finalSlug).wav](\(relativePath(fromDir: monthDir, toFile: keptAudio)))"
        }

        var meta = ""
        if let link = event?.link { meta += "\n- \(l10n.meetingLink): \(link)" }
        if let names = event?.attendees, !names.isEmpty { meta += "\n- \(l10n.attendees): \(names.prefix(12).joined(separator: ", "))" }

        // The body's speaker labels follow the TRANSCRIPTION language (same derivation as Transcriber).
        let bodyLang = cfg.whisperLang == "auto" ? Locale.current.language.languageCode?.identifier : cfg.whisperLang
        let (bodyMine, bodyTheirs) = speakerLabels(forLanguage: bodyLang)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? l10n.failureNote(model: cfg.whisperModel) : text
        let doc = TranscriptDoc(
            title: title,
            day: dayF.string(from: stamp), hmStart: hmF.string(from: stamp), hmEnd: hmF.string(from: end),
            mins: mins,
            micVoiced: seg.micVoicedSeconds, sysVoiced: seg.sysVoicedSeconds,
            modelName: URL(fileURLWithPath: cfg.whisperModel).lastPathComponent,
            audioLine: audioLine, meta: meta, excludes: cfg.excludeBundleIds.joined(separator: ", "),
            bodyMine: bodyMine, bodyTheirs: bodyTheirs,
            body: body,
            eventNotes: calendarNotesForTranscript(event?.notes))
        let mdURL = monthDir.appendingPathComponent("\(finalSlug).md")
        try doc.markdown(l10n).write(to: mdURL, atomically: true, encoding: .utf8)
        elog("engine:   → transcript saved: \(mdURL.path)")
        return mdURL
    }
}
