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
    let choices: [ViewChoice]
    /// 저장된 값이 없거나 알아볼 수 없을 때. 첫 항목이 아니라 명시한다 — 표의 순서를 바꿨을 때
    /// 사용자의 기본값이 조용히 따라 움직이면 안 된다.
    let fallback: String
}

/// 새 보기 하나 = 여기 한 줄.
let viewOptions: [ViewOption] = [
    ViewOption(key: "webDigestView", label: "다이제스트",
               choices: [ViewChoice(id: "space", label: "공간"),
                         ViewChoice(id: "timeline", label: "타임라인"),
                         ViewChoice(id: "text", label: "텍스트")],
               fallback: "space"),
    ViewOption(key: "webStampStyle", label: "트랜스크립트 시간",
               choices: [ViewChoice(id: "elapsed", label: "경과 (+1:12)"),
                         ViewChoice(id: "clock", label: "벽시계 (14:01)")],
               fallback: "elapsed"),
    ViewOption(key: "webListDensity", label: "목록 밀도",
               choices: [ViewChoice(id: "roomy", label: "넉넉"),
                         ViewChoice(id: "normal", label: "보통"),
                         ViewChoice(id: "tight", label: "촘촘")],
               fallback: "normal"),
    ViewOption(key: "webShowSilence", label: "침묵 구간",
               choices: [ViewChoice(id: "on", label: "표시"),
                         ViewChoice(id: "off", label: "숨김")],
               fallback: "on"),
]

/// 저장값 → 실제로 존재하는 선택. 표에 없는 값(오래된 빌드가 남긴 것, 손으로 고친 defaults)은
/// fallback으로 떨어진다. 저장된 문자열을 그대로 믿고 CSS 클래스에 꽂으면 조용히 아무 스타일도
/// 안 걸린 화면이 나온다 — 그 경로를 아예 막는다.
func viewChoice(_ option: ViewOption, saved: String?) -> String {
    guard let saved, option.choices.contains(where: { $0.id == saved }) else { return option.fallback }
    return saved
}

func viewOption(key: String) -> ViewOption? { viewOptions.first { $0.key == key } }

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
