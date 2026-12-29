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
    // 네 뿌리는 사용자가 실제로 저장한 값에서 읽는다 — 스냅샷 하위 명령이 쓰는 일회용 저장소가
    // 아니라. 거기서 읽으면 summaryOut/dailyDigestOut이 빈 값이라 요약과 다이제스트가 전사 폴더로
    // 접히고, 실제 라이브러리를 그린다는 화면에 208개의 요약과 50개의 다이제스트가 통째로
    // 사라진다 — 이 창에서 가장 공들인 다이제스트 화면이 실제 파일로는 한 번도 안 그려진 이유다.
    // 쓰기는 그대로 일회용 저장소가 받는다: 하네스는 여전히 앱을 바꿀 수 없다.
    let real = UserDefaults(suiteName: Pref.suiteName)
    func saved(_ key: String) -> String { real?.string(forKey: key) ?? "" }
    func str(_ key: String, _ env: String, _ fallback: String) -> String {
        let v = saved(key)
        if !v.isEmpty { return v }
        let e = ProcessInfo.processInfo.environment[env] ?? ""
        return e.isEmpty ? fallback : e
    }
    let roots = libraryRoots(
        transcripts: str(Pref.txtDir, "MR_TRANSCRIPTS_DIR",
                         NSHomeDirectory() + "/Documents/macrec/transcripts"),
        summaryOut: str(Pref.summaryOut, "MR_SUMMARY_OUT", ""),
        dailyOut: str(Pref.dailyDigestOut, "MR_DAILY_DIGEST_OUT", ""),
        audioDir: str(Pref.audioDir, "MR_AUDIO_DIR", ""))
    // limitDays 3650, not the scan's 90 default: the calendar can page YEARS back, and a month
    // that has recordings must never render as empty just because it fell off a silent cap.
    return scanLibrary(transcriptsDir: URL(fileURLWithPath: roots.transcripts),
                       summaryDir: URL(fileURLWithPath: roots.summaries),
                       dailyDir: URL(fileURLWithPath: roots.daily),
                       audioDir: roots.audio.isEmpty ? nil : URL(fileURLWithPath: roots.audio),
                       limitDays: 3650)
}

// MARK: - 본문 검색이 읽는 것

/// 검색이 볼 소문자 본문과, 다음에 쓸 캐시.
///
/// 검색어가 살아 있는 동안에는 화면을 다시 그릴 때마다(줄 클릭, 문서 전환, 옵션 변경) 이 함수가
/// 불린다. 실제 라이브러리는 195개 6MB라, 매번 통째로 읽으면 검색 중의 모든 클릭이 6MB 읽기 +
/// 소문자 변환을 끌고 다닌다.
///
/// 캐시가 낡는 사건은 "그 파일이 바뀌었다" 하나이고, 그건 수정 시각이 말해 준다 — 지어낸 무효화
/// 규칙이 아니라 파일 시스템이 이미 갖고 있는 사실이다. 목록에서 사라진 파일은 캐시에서도 사라진다.
func searchBodies(_ urls: [URL], cache: [URL: (stamp: Date, text: String)])
    -> (bodies: [URL: String], cache: [URL: (stamp: Date, text: String)])
{
    var bodies: [URL: String] = [:]
    var fresh: [URL: (stamp: Date, text: String)] = [:]
    for url in urls {
        // FileManager로 묻는다. `URL.resourceValues`는 값을 URL 객체에 캐시해 두므로, 같은 URL을
        // 들고 있는 동안 파일이 바뀌면 옛 시각이 돌아온다 — 캐시를 지키려고 쓴 값이 캐시 때문에
        // 낡는다. 셀프테스트가 실제로 이걸 잡았다.
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate]
            as? Date ?? .distantPast
        if let hit = cache[url], hit.stamp == stamp {
            bodies[url] = hit.text
            fresh[url] = hit
            continue
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        let lower = text.lowercased()
        bodies[url] = lower
        fresh[url] = (stamp, lower)
    }
    return (bodies, fresh)
}
