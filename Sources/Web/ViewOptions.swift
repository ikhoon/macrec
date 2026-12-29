import Foundation

// MARK: - 보기 옵션 (모양은 데이터, 코드는 해석하는 한 길)

// 취향이 갈리는 것은 사용자가 고르게 둔다. 다만 옵션은 공짜가 아니다 — 갈래마다 검증할 조합이 늘고,
// 이 앱에서 반복해서 나온 "죽은 컨트롤"이 그 부작용이었다. 그래서 두 가지를 강제한다.
//
//  1. 새 보기를 더하는 일은 아래 표에 한 줄을 넣는 일이다. 코드에 분기를 더하는 일이 아니다.
//  2. 화면에 뜨는 선택지와 눌렀을 때 저장되는 값이 같은 배열에서 나온다. 표에 없는 것은 그릴 수도
//     고를 수도 없으므로, 눌러도 아무 일 없는 버튼이 구조적으로 생기지 않는다.
//
// 색 팔레트와 3존 레이아웃은 여기 없다. 정답이 하나로 정해졌고(DESIGN-web-window.md), 갈래를 치면
// 모든 화면을 두 번씩 검증해야 하기 때문이다.

struct ViewChoice: Equatable {
    let id: String
    let label: String
}

struct ViewOption: Equatable {
    let key: String          // Pref 키 = 이 옵션의 신원
    let label: String        // 설정에서 사람이 읽는 이름
    /// 한 줄 설명. 선택지 이름만으로는 무엇이 달라지는지 모르는 것들이 있다 — "공간"이 무슨 뜻인지
    /// 는 눌러 보기 전에 알 수 없다. 설명도 표의 한 칸이므로 새 옵션이 설명을 빠뜨릴 수 없다.
    let hint: String
    let choices: [ViewChoice]
    /// 저장된 값이 없거나 알아볼 수 없을 때. 첫 항목이 아니라 명시한다 — 표의 순서를 바꿨을 때
    /// 사용자의 기본값이 조용히 따라 움직이면 안 된다.
    let fallback: String
}

/// 새 보기 하나 = 여기 한 줄.
let viewOptions: [ViewOption] = [
    // 언어가 첫 줄이다. 창을 못 읽는 사람이 제일 먼저 찾아야 하는 것이므로 아래에 묻으면 안 된다.
    ViewOption(key: UILang.key, label: "Language",
               hint: "What language this window speaks. Saved transcripts keep their own language.",
               choices: UILang.choices, fallback: UILang.fallback),
    ViewOption(key: "webDigestView", label: "Digest",
               hint: "How a day's summary opens.",
               choices: [ViewChoice(id: "space", label: "Space"),
                         ViewChoice(id: "timeline", label: "Timeline"),
                         ViewChoice(id: "text", label: "Text")],
               fallback: "space"),
    ViewOption(key: "webStampStyle", label: "Transcript stamps",
               hint: "Whether the time before a line counts from the meeting's start or reads the wall clock.",
               choices: [ViewChoice(id: "elapsed", label: "Elapsed (+1:12)"),
                         ViewChoice(id: "clock", label: "Clock (14:01)")],
               fallback: "elapsed"),
    ViewOption(key: "webListDensity", label: "List density",
               hint: "The row height of the list on the left.",
               choices: [ViewChoice(id: "roomy", label: "Roomy"),
                         ViewChoice(id: "normal", label: "Normal"),
                         ViewChoice(id: "tight", label: "Tight")],
               fallback: "normal"),
    ViewOption(key: "webShowSilence", label: "Silences",
               hint: "Whether a gap of 90 seconds or more shows in the transcript.",
               choices: [ViewChoice(id: "on", label: "Show"),
                         ViewChoice(id: "off", label: "Hide")],
               fallback: "on"),
    ViewOption(key: "webDocOpen", label: "Opening a meeting",
               hint: "Which document a summarized meeting opens on. Without a summary it is always the transcript.",
               choices: [ViewChoice(id: "summary", label: "Summary"),
                         ViewChoice(id: "transcript", label: "Transcript")],
               fallback: "summary"),
]

/// 저장값 → 실제로 존재하는 선택. 표에 없는 값(오래된 빌드가 남긴 것, 손으로 고친 defaults)은
/// fallback으로 떨어진다. 저장된 문자열을 그대로 믿고 CSS 클래스에 꽂으면 조용히 아무 스타일도
/// 안 걸린 화면이 나온다 — 그 경로를 아예 막는다.
func viewChoice(_ option: ViewOption, saved: String?) -> String {
    guard let saved, option.choices.contains(where: { $0.id == saved }) else { return option.fallback }
    return saved
}

func viewOption(key: String) -> ViewOption? { viewOptions.first { $0.key == key } }

/// 문서 전환이 쓰는 이름은 "회의를 열 때" 옵션의 선택지 그대로다. 두 곳에 따로 적으면 옵션에서
/// 고를 수 있는데 화면에서는 못 여는 문서가 생긴다.
let docTabs: [ViewChoice] = viewOption(key: "webDocOpen")?.choices ?? []
let docTabIds: Set<String> = Set(docTabs.map(\.id))

/// 이 회의가 실제로 가진 문서와, 그중 지금 열 문서.
///
/// 요약이 없는 회의는 고를 것이 없으므로 세그먼트도 없고 언제나 트랜스크립트다 — 옵션이 요약을
/// 가리켜도 그렇다. 없는 문서를 가리킨 채로 빈 본문을 그리는 것이 이 창에서 반복된 결함이다.
func docTabState(hasSummary: Bool, chosen: String?, preferred: String) -> (tabs: [ViewChoice], current: String) {
    guard hasSummary else { return ([], "transcript") }
    return (docTabs, chosen ?? preferred)
}

/// 하나의 옵션을 세그먼트로 그릴 때 필요한 전부. 그리는 쪽과 누르는 쪽이 이 배열 하나를 공유하므로,
/// 화면에 있는데 눌리지 않는 항목이나 눌리는데 화면에 없는 항목이 생길 수 없다.
func viewSegments(_ option: ViewOption, saved: String?) -> [(choice: ViewChoice, on: Bool, href: String)] {
    let current = viewChoice(option, saved: saved)
    return option.choices.map {
        ($0, $0.id == current, "macrec-set:\(option.key)/\($0.id)")
    }
}

/// 클릭으로 돌아온 `macrec-set:<key>/<id>`를 저장할 값으로 되돌린다. 모르는 키나 모르는 선택은
/// nil — 페이지가 보낼 수 있는 것만 받는다.
func viewSetEvent(_ url: URL) -> (key: String, id: String)? {
    guard url.scheme == "macrec-set" else { return nil }
    let parts = (url.absoluteString.dropFirst("macrec-set:".count)).split(separator: "/")
    guard parts.count == 2, let option = viewOption(key: String(parts[0])),
          option.choices.contains(where: { $0.id == String(parts[1]) }) else { return nil }
    return (String(parts[0]), String(parts[1]))
}

/// 레일이 갈 수 있는 곳. 그리는 쪽(WebChrome.rail)과 받는 쪽(webEvent)이 이 하나를 본다 —
/// 따로 적었더니 `macrec-live`가 그려지기만 하고 받는 쪽에 없어서 죽은 버튼이 됐던 적이 있다.
let railSections: Set<String> = ["live", "library", "status", "view"]

/// 창을 열 때 갈 화면. 표에 없는 목적지는 라이브러리다 — 여는 쪽이 언제나 목적지를 말해야
/// 메뉴 항목의 이름이 거짓말이 되지 않는다.
func openSection(_ requested: String) -> String {
    railSections.contains(requested) ? requested : "library"
}

// MARK: - 페이지가 돌려보내는 이벤트

/// 페이지의 클릭 하나가 앱에서 뜻하는 것. 창은 이걸 만들기만 하고 해석하지 않는다.
enum WebEvent: Equatable {
    case open(rowKey: String)          // 목록의 한 줄
    case go(section: String)           // 레일의 목적지
    case view(month: Bool)             // 목록/월
    case scope(digestOnly: Bool)       // 요약만 토글
    case set(key: String, id: String)  // 보기 옵션
    case seek(seconds: Double)         // 트랜스크립트 스탬프
    case live(start: Bool)             // 라이브 자막 켜기/끄기
    case find(query: String)           // 검색어 (빈 문자열 = 지우기)
    case export(rowKey: String)        // 트랜스크립트를 파일로
    case confirmDelete(rowKey: String) // 삭제 확인을 띄운다 (아직 지우지 않는다)
    case delete(rowKey: String)        // 확인을 거친 삭제
    case cancelDelete                  // 확인을 물린다
    case month(String)                 // 그리드가 보여줄 달 "yyyy-MM"
    case day(String)                   // 그 날의 목록으로 ("+N" 넘침)
    case doc(tab: String)              // 이 회의의 어느 문서를 볼지 (요약/트랜스크립트)
    case act(id: String)               // 상태 줄이 내놓은 행동 (권한 허용, 캡처 시험, 로그 열기…)
    case checkbox(line: Int)           // 문서의 할 일 체크박스 (원본 파일의 줄 번호)
    case play(String)                  // 재생 막대의 버튼 (toggle / back / fwd)
    case rerun(rowKey: String)         // 이 회의를 (다시) 요약한다
}

/// URL → 이벤트. 표에 없는 것은 nil이므로, 페이지가 보낼 수 있는 것만 앱에 도달한다.
/// 문자열을 그대로 믿고 분기하면 오래된 페이지가 남긴 주소가 조용히 아무 일도 안 하는 링크가 된다.
func webEvent(_ url: URL) -> WebEvent? {
    let body = url.absoluteString.dropFirst((url.scheme?.count ?? 0) + 1)
    switch url.scheme {
    case "macrec-open": return body.isEmpty ? nil : .open(rowKey: String(body))
    case "macrec-go":
        return railSections.contains(String(body)) ? .go(section: String(body)) : nil
    case "macrec-view":
        guard body == "list" || body == "month" else { return nil }
        return .view(month: body == "month")
    case "macrec-scope":
        guard body == "all" || body == "digest" else { return nil }
        return .scope(digestOnly: body == "digest")
    case "macrec-set":
        return viewSetEvent(url).map { .set(key: $0.key, id: $0.id) }
    case "macrec-find":
        // form GET이 `macrec-find:?q=...`로 오므로 쿼리에서 꺼낸다. 값이 없으면 지우기다.
        let q = URLComponents(string: url.absoluteString)?
            .queryItems?.first { $0.name == "q" }?.value ?? ""
        return .find(query: q)
    case "macrec-export": return body.isEmpty ? nil : .export(rowKey: String(body))
    // 한 회의가 가진 문서는 요약과 트랜스크립트 둘이다. 표에 있는 둘만 받는다 — 옛 페이지가
    // 남긴 주소가 아무 일도 안 하는 링크로 남지 않게.
    case "macrec-doc":
        return docTabIds.contains(String(body)) ? .doc(tab: String(body)) : nil
    // 상태 줄의 행동. 어떤 id가 유효한지는 지금 화면에 있는 줄이 정하므로(같은 행동이라도 어느
    // 설정 창을 열지는 줄마다 다르다) 여기서는 모양만 거른다.
    case "macrec-act": return body.isEmpty ? nil : .act(id: String(body))
    // 체크박스는 렌더러가 직접 만든 주소다(WebDetail). 창이 이걸 안 받으면 요약의 할 일 목록이
    // 눌러도 아무 일 없는 장식이 된다 — 실제로 그런 상태로 있었다.
    case "macrec-check": return macrecCheckLine(url).map { .checkbox(line: $0) }
    // 재생 막대. 자리 이동은 macrec-seek이 이미 하므로 여기 없다 — 같은 일을 두 주소로
    // 나누면 둘 중 하나만 고쳐지는 날이 온다.
    case "macrec-play":
        return ["toggle", "back", "fwd"].contains(String(body)) ? .play(String(body)) : nil
    case "macrec-rerun": return body.isEmpty ? nil : .rerun(rowKey: String(body))
    // 삭제는 두 주소로 나뉜다. 하나는 확인을 띄우고, 하나는 확인을 거친 뒤에만 나온다.
    // 한 주소로 합치면 "정말?"을 건너뛴 삭제가 언제든 가능해진다.
    case "macrec-delete-ask": return body.isEmpty ? nil : .confirmDelete(rowKey: String(body))
    case "macrec-delete-do": return body.isEmpty ? nil : .delete(rowKey: String(body))
    case "macrec-delete-no": return .cancelDelete
    case "macrec-month":
        // "yyyy-MM"만 받는다. 모양이 아닌 것을 그대로 그리드에 넘기면 빈 달이 조용히 뜬다.
        let m = String(body)
        guard m.count == 7, m.dropFirst(4).first == "-", Int(m.prefix(4)) != nil,
              let mm = Int(m.suffix(2)), (1...12).contains(mm) else { return nil }
        return .month(m)
    case "macrec-day":
        let d = String(body)
        return d.count == 10 && Int(d.prefix(4)) != nil ? .day(d) : nil
    case "macrec-live":
        guard body == "start" || body == "stop" else { return nil }
        return .live(start: body == "start")
    case macrecSeekScheme:
        // 이미 있는 검사기를 쓴다. 여기서 Double(body)로 다시 파싱했더니 음수와 무한대가 그냥
        // 통과했다 — 같은 규칙이 두 벌이면 한쪽만 엄격해진다.
        return macrecSeekSeconds(url).map { .seek(seconds: $0) }
    default: return nil
    }
}
