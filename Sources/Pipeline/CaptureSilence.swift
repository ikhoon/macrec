import Foundation

// MARK: - captured-silence detection (the "dropped-metric" silent-failure class)

/// A MIC segment of pure digital silence: a live, authorized microphone floors above `epsilon`
/// (its noise floor), so a peak below it means the capture path produced no signal at all — a
/// muted/dead mic or a wrong input device. Mic ONLY, deliberately: the system-audio tap is a
/// digital source whose peak is exactly 0 whenever no app renders audio, so it can never separate
/// "dead" from "idle" and would cry wolf on every quiet stretch. Pure.
func isCaptureSilent(micPeak: Float, epsilon: Float = 0.001) -> Bool {
    micPeak < epsilon
}

/// The run verdict: fire only after `threshold` CONSECUTIVE pure-silence mic segments — one can be
/// a fluke; a sustained run of digital zero from a live mic is a capture failure. Pure.
func capturedSilenceRun(silentStreak: Int, threshold: Int = 2) -> Bool {
    silentStreak >= threshold
}

/// Should this segment feed the silence streak at all? Only a LIVE rotation with the mic granted:
/// a suspended (locked/asleep) rotation records nothing by design, a missing mic grant records
/// nothing by permission, a manual flush is user-driven, and an adopted orphan belongs to a PAST
/// run — counting any of them would alarm on a healthy recorder. Pure.
func captureSilenceEligible(micGranted: Bool, suspended: Bool, manual: Bool, adopted: Bool) -> Bool {
    micGranted && !suspended && !manual && !adopted
}

// MARK: - tap-only delivery canary (#181, the #136 guard)

/// Has tap delivery frozen? A dead aggregate stops calling back entirely (measured, tap-probe
/// 2026-07-15), so an unchanged buffer count between samples means no delivery — this catches a
/// tap that dies MID-segment after healthy audio, which the monotonic segment peak cannot.
/// A DROP in the count is the rotation's fresh writer, not a stall. Pure.
func tapDeliveryStalled(buffersIn: Int, lastBuffersIn: Int?) -> Bool {
    guard let last = lastBuffersIn else { return false }
    return buffersIn == last
}

/// One canary sample: some process OUTSIDE the tap's own exclusions is actively rendering output
/// while our tap shows no life — digital zero since rotation, or frozen delivery. Any capture,
/// or a genuinely quiet machine, resets the streak — this is the rendering-elsewhere cross-signal
/// the comment above says the level alone can't provide. Pure.
func tapOnlyCanaryStreak(prior: Double, sampleSeconds: Double, othersRendering: Bool,
                         sysPeakSinceRotation: Float, deliveryStalled: Bool,
                         epsilon: Float = 1e-6) -> Double {
    (othersRendering && (sysPeakSinceRotation < epsilon || deliveryStalled)) ? prior + sampleSeconds : 0
}

/// Condemn tap-only after two continuous minutes of rendering-with-zero: #136 lost a whole real
/// call to that shape; the canary caps the loss at this threshold. Pure.
func tapOnlyCanaryCondemns(streakSeconds: Double, threshold: Double = 120) -> Bool {
    streakSeconds >= threshold
}

/// Day-keyed stamp for the canary's fallback (same pattern as CaptureSilence below).
enum TapFallback {
    static func record(now: Date = Date(), d: UserDefaults = Pref.d) {
        d.set(now.timeIntervalSince1970, forKey: Pref.tapFallbackAt)
    }

    static func detectedToday(now: Date = Date(), d: UserDefaults = Pref.d, calendar: Calendar = .current) -> Bool {
        let at = d.double(forKey: Pref.tapFallbackAt)
        guard at > 0 else { return false }
        return todayString(Date(timeIntervalSince1970: at), calendar: calendar) == todayString(now, calendar: calendar)
    }
}

/// Persist + read back the day-keyed verdict (the #27 outage pattern): stamped once per run when
/// the streak trips, surfaced by Today, self-clears the next local day.
enum CaptureSilence {
    static func record(now: Date = Date(), d: UserDefaults = Pref.d) {
        d.set(now.timeIntervalSince1970, forKey: Pref.capturedSilenceAt)
    }

    static func detectedToday(now: Date = Date(), d: UserDefaults = Pref.d, calendar: Calendar = .current) -> Bool {
        let at = d.double(forKey: Pref.capturedSilenceAt)
        guard at > 0 else { return false }
        return todayString(Date(timeIntervalSince1970: at), calendar: calendar) == todayString(now, calendar: calendar)
    }
}
