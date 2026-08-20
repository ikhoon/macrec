import Foundation

// MARK: - 라이브러리가 읽는 곳 (순수 결정 + 한 번의 스캔)

/// Where the library reads from — the same resolution the pipeline writes with: an empty summary
/// dir means "next to the transcripts", an empty digest dir means "alongside the summaries"
/// (dailyDigestOutputPath's rule). Pure so the fallback chain is testable.
func libraryRoots(transcripts: String, summaryOut: String, dailyOut: String, audioDir: String)
    -> (transcripts: String, summaries: String, daily: String, audio: String)
{
    // Expand "~" symmetrically with the WRITE side (summaryOutputPath / dailyDigestOutputPath both
    // expandingTildeInPath): a typed "~/sums" dir would otherwise scan a literal "~" folder, find no
    // summaries, and the tray "summary:" click would dead-end on a file it wrote to the real path.
    func expand(_ p: String) -> String { p.isEmpty ? p : (p as NSString).expandingTildeInPath }
    let s = summaryOut.isEmpty ? transcripts : summaryOut
    let d = dailyOut.isEmpty ? s : dailyOut
    return (expand(transcripts), expand(s), expand(d), expand(audioDir))
}

/// 한 줄의 툴팁 문구. 아이콘은 화면이 자기 방식으로 그리므로(WebChrome.kindIcon) 여기서 정하지
/// 않는다 — 예전에는 SF Symbol 이름과 색까지 이 함수가 돌려줬고, 그 셋 중 둘은 AppKit 창이
/// 사라지면서 아무도 안 읽는 값이 됐다.
func libraryRowText(_ e: LibraryEntry) -> String {
    e.kind == .digest ? "Daily digest" : "\(e.time ?? "--:--")  \(e.title ?? "(untitled)")"
}

/// mm:ss (or h:mm:ss) for the player clock. Pure + selftested.
func libraryClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let s = Int(seconds.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}

/// 설정을 실제 경로로 풀어 라이브러리를 한 번 훑는다. 창이 이 결정을 갖고 있으면 창마다 다른
/// 라이브러리를 보게 되므로, 스캔의 신원은 창이 아니라 이 함수다.
func scanRealLibrary() -> [LibraryDay] {
    let roots = libraryRoots(
        transcripts: Pref.str(Pref.txtDir, "MR_TRANSCRIPTS_DIR",
                              NSHomeDirectory() + "/Documents/macrec/transcripts"),
        summaryOut: Pref.explicit(Pref.summaryOut, "MR_SUMMARY_OUT"),
        dailyOut: Pref.explicit(Pref.dailyDigestOut, "MR_DAILY_DIGEST_OUT"),
        audioDir: Pref.str(Pref.audioDir, "MR_AUDIO_DIR", ""))
    // limitDays 3650, not the scan's 90 default: the calendar can page YEARS back, and a month
    // that has recordings must never render as empty just because it fell off a silent cap.
    return scanLibrary(transcriptsDir: URL(fileURLWithPath: roots.transcripts),
                       summaryDir: URL(fileURLWithPath: roots.summaries),
                       dailyDir: URL(fileURLWithPath: roots.daily),
                       audioDir: roots.audio.isEmpty ? nil : URL(fileURLWithPath: roots.audio),
                       limitDays: 3650)
}
