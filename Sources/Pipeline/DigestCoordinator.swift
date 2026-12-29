import Foundation

/// The daily-digest tick — L3 of the pipeline (PIPELINE.md). Once the configured time passes, digest
/// the day's meeting summaries into Daily/YYYY-MM/YYYY-MM-DD.md. Driven by the tray's 30 s timer; the
/// last-run marker (not a timer) makes a slept-through deadline catch up on wake.
///
/// Extracted from the tray controller so the WIRING is scenario-testable: the retry-storm incident
/// (453 claude spawns + 453 notifications in one afternoon) lived in exactly this loop while every
/// pure function it calls was already correct and already tested. `now` and `run` are injectable, so
/// a QA scenario replays a whole evening of 30 s ticks in milliseconds and counts spawns.
final class DigestCoordinator {
    /// Virtual clock — scenarios advance this; production leaves the default.
    var now: () -> Date = { Date() }
    /// The runner — production spawns the real login-shell command; scenarios substitute an
    /// instant fake. The completion must be called exactly once with the exit status.
    var run: (String, @escaping (Int32, String?) -> Void) -> Void = { cmd, done in
        runPostProcessCommandWithFailure(cmd) { status, output in
            DispatchQueue.main.async { done(status, output) }
        }
    }

    private(set) var inFlight = false
    private(set) var failures = 0                    // consecutive failures → backoff + one notification
    private(set) var nextAttempt = Date.distantPast  // a failed run retries after digestRetryDelay, not 30 s
    private(set) var spawnCount = 0                  // QA observation: how many runner processes launched

    /// One 30 s tick. Decides due-ness, backoff, and in-flight; launches at most one runner.
    func tick() {
        guard Pref.bool(Pref.dailyDigest, "MR_DAILY_DIGEST", false) else { return }
        let now = now()
        let time = Pref.str(Pref.dailyDigestTime, "MR_DAILY_DIGEST_TIME", "20:00")
        guard dailyDigestDue(now: now, time: time, lastRun: Pref.explicit(Pref.dailyDigestLastRun, "")) else { return }
        guard now >= nextAttempt else { return }   // backing off after a failure — not every 30 s tick
        let dayF = DateFormatter(); dayF.locale = Locale(identifier: "en_US_POSIX"); dayF.dateFormat = "yyyy-MM-dd"
        let day = dayF.string(from: now)
        // The 30 s tick must not launch a second digest, but a FAILED one has to retry — so the in-flight
        // guard is in memory and the persistent "done" marker is written only once the runner succeeds.
        // Writing the marker up front meant a login error at 20:00 silently cost the whole day.
        guard !inFlight else { return }
        inFlight = true
        // Every early return below must clear the flag, or the digest never runs again this process.
        var launched = false
        defer { if !launched { inFlight = false } }
        let cfg = EngineConfig.load()
        let fm = FileManager.default
        let month = String(day.prefix(7))
        let tDir = cfg.transcriptsDir.appendingPathComponent(month)
        let transcripts = ((try? fm.contentsOfDirectory(atPath: tDir.path)) ?? [])
            .filter { $0.hasSuffix(".md") }.map { tDir.appendingPathComponent($0).path }
        let sumPref = Pref.explicit(Pref.summaryOut, "MR_SUMMARY_OUT")
        let sDir = sumPref.isEmpty ? tDir.path
                                   : ((sumPref as NSString).expandingTildeInPath + "/" + month)
        let summaries = ((try? fm.contentsOfDirectory(atPath: sDir)) ?? [])
            .filter { $0.hasSuffix(".md") }.map { sDir + "/" + $0 }
        // The digest is promoted with `mv`, which overwrites whatever sits at the destination. A name
        // template that resolves onto an existing transcript/summary would silently destroy it.
        let existingNotes = Set(transcripts.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let out = dailyDigestOutputPath(day: day,
                                        outDir: Pref.explicit(Pref.dailyDigestOut, "MR_DAILY_DIGEST_OUT"),
                                        summaryOutDir: sumPref, transcriptsDir: cfg.transcriptsDir.path,
                                        nameTemplate: Pref.explicit(Pref.dailyDigestName, "MR_DAILY_DIGEST_NAME"))
        func retire(_ outcome: DigestOutcome) {
            if digestMarksDayDone(outcome) { Pref.d.set(day, forKey: Pref.dailyDigestLastRun) }
        }
        guard !existingNotes.contains(URL(fileURLWithPath: out).standardizedFileURL.path) else {
            elog("digest: \(out) is an existing transcript — refusing to overwrite it")
            retire(.wouldOverwrite)   // retrying changes nothing until the user edits the name
            Notifier.push(title: "Daily digest skipped",
                          body: "The file name resolves onto an existing note (\(URL(fileURLWithPath: out).lastPathComponent)). "
                              + "Change it in Settings › Summaries › File name.")
            return
        }
        // Exclude the digest itself: it lands in a folder we just scanned and shares the day prefix.
        let inputs = dailyDigestInputs(day: day, transcripts: transcripts, summaries: summaries, excluding: out)
        guard !inputs.isEmpty else { elog("digest: no meetings on \(day) — skipping"); retire(.nothingToDo); return }
        let runner = SummaryRunner(rawValue: Pref.explicit(Pref.summaryRunner, "MR_SUMMARY_RUNNER")) ?? .claude
        let inline = effectiveSummaryPrompt(inline: Pref.explicit(Pref.dailyPrompt, "MR_DAILY_DIGEST_PROMPT"),
                                            filePath: Pref.explicit(Pref.dailyPromptFile, "MR_DAILY_DIGEST_PROMPT_FILE"))
        let prompt = inline.isEmpty ? defaultDailyDigestPrompt : inline
        guard let cmd = dailyDigestInvocation(runner: runner, prompt: prompt,
                                              inputs: inputs, outPath: out) else { retire(.nothingToDo); return }
        elog("digest: \(day) — \(inputs.count) inputs → \(out)")
        let statusPath = "digest:\(day)"
        SummaryStatus.shared.started("daily digest \(day)", path: statusPath)
        launched = true
        spawnCount += 1
        run(cmd) { [weak self] status, processOutput in
            guard let self else { return }
            defer { self.inFlight = false }
            if status == 0 {
                // Only a SUCCESSFUL run retires the day; a failure retries with backoff.
                elog("digest: \(day) finished (exit 0)")
                if digestMarksDayDone(.wrote) { Pref.d.set(day, forKey: Pref.dailyDigestLastRun) }
                self.failures = 0; self.nextAttempt = .distantPast
                SummaryStatus.shared.finishedRun(path: statusPath, file: "daily digest \(day)",
                                                 at: self.now(), output: out)
                Notifier.push(title: "Daily digest ready", body: "\(day) — \(inputs.count) meetings", filePath: out)
                self.writeStructuredSidecar(day: day, digestPath: out, runner: runner)
            } else {
                let why = postProcessFailureReason(outPath: out, processOutput: processOutput, status: status)
                self.failures += 1
                let delay = digestRetryDelay(afterFailures: self.failures)
                self.nextAttempt = self.now().addingTimeInterval(delay)
                // The reason belongs in the LOG too, not only in a notification the user may miss.
                elog("digest: \(day) failed (exit \(status)) — \(why)"
                    + " — retry #\(self.failures) in \(Int(delay / 60)) min")
                SummaryStatus.shared.failedRun(path: statusPath, file: "daily digest \(day)",
                                               at: self.now(), reason: why, transcript: nil)
                if digestShouldNotifyFailure(consecutiveFailures: self.failures) {
                    Notifier.push(title: "Daily digest failed", body: why)
                }
            }
        }
    }

    /// After a successful digest, distill it into a machine-readable JSON sidecar (VISION Pillar 1)
    /// — best-effort: a failed/invalid extraction leaves the .md digest untouched and logs why. The
    /// runner writes to `<out>.json.partial`; only a reply that VALIDATES is promoted, so a
    /// hallucinated or truncated answer never becomes the structured record.
    private func writeStructuredSidecar(day: String, digestPath: String, runner: SummaryRunner) {
        guard Pref.bool(Pref.dailyDigestStructured, "MR_DAILY_DIGEST_STRUCTURED", true) else { return }
        let out = structuredSidecarPath(digestPath: digestPath)
        // The .md was just (re)written; a prior .json is now derived from stale content. Drop it up
        // front — no sidecar beats one that disagrees with its digest (review finding). A successful
        // run rewrites it below.
        try? FileManager.default.removeItem(atPath: out)
        let cmd = structuredDigestInvocation(runner: runner, day: day, digestPath: digestPath, outPath: out)
        run(cmd) { status, _ in
            let partial = out + ".partial"
            defer { try? FileManager.default.removeItem(atPath: partial) }
            // Bounded read — a wedged runner can stream megabytes before dying (as reapFailedPostProcess
            // guards); read the reply once, cap it, and reuse it for both the decision and the log.
            let reply = boundedReadUTF8(partial, cap: 64 * 1024)
            guard let json = structuredSidecarOutcome(exitStatus: status, partial: reply, day: day) else {
                elog("digest: structured sidecar for \(day) skipped (exit \(status), reply "
                    + "\((reply ?? "").prefix(80)))")
                return
            }
            // Attach the numbers the app measured. The runner was never asked for them — it cannot
            // know a meeting's length or who talked more, and asked anyway it answers plausibly and
            // wrongly. A transcript that cannot be measured contributes nothing rather than a zero.
            let facts = digestFactsObject(meetings: dayTranscriptFacts(day: day))
            let final = attachDigestFacts(json, facts: facts) ?? json
            do {
                try final.write(toFile: out, atomically: true, encoding: .utf8)
                elog("digest: structured sidecar → \(URL(fileURLWithPath: out).lastPathComponent)")
            } catch { elog("digest: structured sidecar write failed — \(error)") }
        }
    }
}

/// Every transcript of `day`, measured. The stems carry the day, so this reads only that day's files;
/// an unmeasurable one (no stamps, a single line) is dropped rather than counted as zero.
func dayTranscriptFacts(day: String) -> [(title: String, facts: TranscriptFacts)] {
    let dir = EngineConfig.load().transcriptsDir.appendingPathComponent(String(day.prefix(7)))
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
        .filter { $0.hasSuffix(".md") && $0.hasPrefix(day) }.sorted()
    return names.compactMap { name in
        let stem = (name as NSString).deletingPathExtension
        guard let text = try? String(contentsOfFile: dir.appendingPathComponent(name).path, encoding: .utf8),
              let f = transcriptFacts(text) else { return nil }
        return (digestMeetingTitle(stem), f)
    }
}

/// Read at most `cap` bytes of a file as UTF-8 (nil if unreadable) — a runner's `.partial` can be
/// arbitrarily large before it fails, and this runs on the completion queue.
func boundedReadUTF8(_ path: String, cap: Int) -> String? {
    guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? fh.close() }
    let data = (try? fh.read(upToCount: cap)) ?? Data()
    return String(decoding: data, as: UTF8.self)
}
