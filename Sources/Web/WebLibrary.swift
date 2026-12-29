import Foundation

// MARK: - 창이 보는 상태 하나 (DESIGN-web-window.md §4)

/// 창에 무엇이 떠 있는지. 창은 이 값을 그리기만 하고, 이벤트는 이 값을 바꾸기만 한다.
/// 두 갈래로 나뉘면 "화면은 A인데 눌러보니 B" 같은 어긋남이 생긴다 — 이 앱에서 반복된 결함이다.
struct WebLibraryState: Equatable {
    var section = "library"
    var monthMode = false
    var digestOnly = false
    var selectedKey: String?
    var query = ""
    var month = ""          // 그리드가 보여줄 달 (빈 값 = 가장 최근 데이터의 달)
    var dayFilter: String?  // "+N"으로 좁힌 하루
    /// 삭제 확인을 기다리는 줄. nil이 아닌 동안만 "지웁니다" 버튼이 존재한다 — 확인을 거치지
    /// 않은 삭제 버튼은 화면에 아예 없다.
    var pendingDelete: String?
    /// 지금 보고 있는 문서. nil이면 "회의를 열 때" 옵션이 정한 쪽이다 — 창이 고른 값을 여기에
    /// 미리 채워 넣으면 옵션을 바꿔도 이미 열려 있던 회의가 옛 선택에 붙잡힌다.
    var docTab: String?
}

/// 이벤트 하나가 상태를 어떻게 바꾸는지. 순수 함수라서 창을 띄우지 않고 통째로 시험할 수 있고,
/// 화면을 다시 그려야 하는지도 여기서 같이 답한다 — 부르는 쪽이 판단하면 갈라진다.
func applyWebEvent(_ e: WebEvent, to s: WebLibraryState) -> (state: WebLibraryState, redraw: Bool) {
    var n = s
    switch e {
    case .open(let key):
        n.selectedKey = key
        n.section = "library"   // 목록의 줄을 누르는 것은 라이브러리로 가겠다는 뜻이다
        // 다른 회의를 열면 문서 선택은 기본으로 돌아간다. 앞 회의에서 트랜스크립트를 봤다는
        // 이유로 요약만 있는 다음 회의가 빈 화면으로 열리면 안 된다.
        if key != s.selectedKey { n.docTab = nil }
        // 월 모드에서는 그리드가 문서 자리를 통째로 쓴다. 거기 머물면 고른 문서가 그려질 곳이
        // 없어서, 달력의 칩이 눌러도 아무 일 없는 링크가 된다 — 실제로 그랬다. 달력은 "그날 뭐가
        // 있었나"를 보는 곳이고, 하나를 고른 순간부터는 읽는 일이다.
        n.monthMode = false
    case .go(let section):
        n.section = section
    case .view(let month):
        n.monthMode = month
    case .scope(let only):
        n.digestOnly = only
        // 필터가 걸리면 고른 줄이 목록에서 사라질 수 있다. 사라진 줄을 계속 고른 채로 두면
        // 오른쪽에는 목록에 없는 문서가 남는다.
        if only { n.selectedKey = nil }
    case .find(let q):
        n.query = q
        // 검색이 바뀌면 고른 줄이 결과에서 사라질 수 있다. 사라진 줄을 고른 채로 두면 오른쪽에
        // 목록에 없는 문서가 남는다 — 필터와 같은 이유다.
        if q != s.query { n.selectedKey = nil }
        // 달력은 검색어로 좁히지 않는다(그러면 빈 달처럼 읽힌다). 그래서 월 모드에 머물면 검색창이
        // 눌러도 아무 일 없는 컨트롤이 된다 — 찾는다는 것은 결과를 보겠다는 뜻이고, 결과가 사는
        // 곳은 목록이다. 지우는 것은 모드를 안 건드린다.
        if !q.isEmpty { n.monthMode = false }
    case .month(let m):
        n.month = m
        n.monthMode = true
    case .day(let d):
        // "+N"은 그 날만 남긴 목록으로 내려가는 것이다 — 그리드에 다 못 넣은 것을 보여줄 곳이
        // 목록이므로, 달력에 남겨두면 넘친 항목을 볼 방법이 없다.
        n.dayFilter = d
        n.monthMode = false
    case .confirmDelete(let key):
        n.pendingDelete = key
    case .cancelDelete:
        n.pendingDelete = nil
    case .delete(let key):
        // 확인을 거치지 않은 삭제는 상태를 바꾸지 않는다. 페이지가 낡아 옛 주소를 보내도,
        // 다른 줄을 고른 뒤 옛 확인이 도착해도 지워지지 않는다.
        guard n.pendingDelete == key else { return (n, false) }
        n.pendingDelete = nil
        n.selectedKey = nil
    case .doc(let tab):
        n.docTab = tab
    case .export:
        return (n, false)
    case .set, .seek, .live, .act, .checkbox, .play, .rerun:
        return (n, false)   // 옵션 저장·탐색·재생·상태 행동·체크박스는 부르는 쪽이 처리한다
    }
    // 삭제 확인은 고른 줄의 문서 머리에서만 보인다. 선택이 사라지면 그 화면도 사라지므로, 확인은
    // 물어볼 곳 없이 켜진 채로 남는다 — 들어갈 수는 있는데 나올 수 없는 상태다.
    if n.selectedKey == nil { n.pendingDelete = nil }
    return (n, n != s)
}

// MARK: - 선택을 다시 붙이기

/// 자리로 지목한 줄을 찾는다. 없으면 nil — 필터가 바뀌어 사라진 줄을 계속 그리지 않는다.
func libraryEntry(at key: String?, in days: [LibraryDay]) -> LibraryEntry? {
    guard let key, let sep = key.lastIndex(of: "~"),
          let i = Int(key[key.index(after: sep)...]) else { return nil }
    let day = String(key[key.startIndex ..< sep])
    guard let d = days.first(where: { $0.day == day }), i < d.entries.count else { return nil }
    return d.entries[i]
}

/// 목록이 바뀐 뒤에도 같은 회의를 다시 찾기 위한 신원.
///
/// 파일 경로는 신원이 못 된다. 타이틀러가 회의 제목을 알아내면 파일을 rename 하고(`2026-08-20-1300.md`
/// → `2026-08-20-1300-Book-class.md`), 그러면 URL이 통째로 바뀐다. 항목 전체도 못 쓴다 — 요약이
/// 나중에 도착하면 `summaryURL`이 채워져 항목이 달라지는데, 그때야말로 선택을 지켜야 할 순간이다.
/// 날짜·시각·종류는 그 셋을 다 겪고도 그대로다. 같은 분에 같은 종류가 둘일 때만 자리가 동점을 가른다.
struct LibraryAnchor: Equatable {
    var day: String
    var time: String?
    var kind: LibraryEntry.Kind
    var index: Int
}

func libraryAnchor(key: String?, in days: [LibraryDay]) -> LibraryAnchor? {
    guard let key, let sep = key.lastIndex(of: "~"),
          let i = Int(key[key.index(after: sep)...]),
          let e = libraryEntry(at: key, in: days) else { return nil }
    return LibraryAnchor(day: String(key[key.startIndex ..< sep]), time: e.time, kind: e.kind, index: i)
}

/// 목록이 바뀐 뒤에도 같은 회의에 선택을 다시 붙인다.
///
/// 행의 신원은 자리(`날짜~순번`)다. 그 날 회의가 하나 더 저장되면 순번이 밀리고, 읽고 있던 문서가
/// 소리 없이 다른 회의로 바뀐다 — 녹음이 한 시간마다 떨어지는 앱에서 이건 가만히 있어도 일어난다.
/// 사용자가 방금 다른 줄을 눌렀을 때(`userMoved`)는 자리를 믿는다. 그때 되짚으면 방금 누른 줄을 앞
/// 선택으로 되돌려 버린다. 그 회의가 목록에서 사라졌으면 선택을 놓는다.
func rebindSelection(days: [LibraryDay], key: String?, anchor: LibraryAnchor?, userMoved: Bool)
    -> (key: String?, anchor: LibraryAnchor?)
{
    if userMoved || anchor == nil { return (key, libraryAnchor(key: key, in: days)) }
    guard let anchor else { return (key, nil) }
    guard let d = days.first(where: { $0.day == anchor.day }) else { return (nil, nil) }
    let hits = d.entries.enumerated()
        .filter { $0.element.time == anchor.time && $0.element.kind == anchor.kind }
    // 같은 분에 같은 종류가 둘이면 원래 자리에 가장 가까운 것. 흔치 않지만 스캔이 `-2` 접미사로
    // 두 파일을 만들 수 있고, 그때 아무 쪽이나 고르면 절반의 확률로 다른 회의가 열린다.
    guard let hit = hits.min(by: { abs($0.offset - anchor.index) < abs($1.offset - anchor.index) })
    else { return (nil, nil) }
    return (WebChrome.rowKey(day: d.day, index: hit.offset),
            LibraryAnchor(day: d.day, time: anchor.time, kind: anchor.kind, index: hit.offset))
}

/// 화면에 실제로 열릴 줄. 고른 것이 있으면 그것, 없으면 가장 최근 것.
///
/// 창이 218건을 왼쪽에 쌓아 두고 오른쪽 4분의 3을 "Pick one on the left."로 비운 채 열렸다. 고를
/// 것이 있는데 아무것도 안 보여 주는 화면은 사용자에게 일을 시키는 것이다 — 메일도 노트도 사진도
/// 열자마자 가장 최근 것을 편다. 필터나 검색이 고른 줄을 지운 뒤에도 같다: 결과가 있으면 맨 위가
/// 열린다. 달력 모드만 예외다 — 그리드가 문서 자리를 통째로 쓰므로 고른 것이 그려질 곳이 없고,
/// 누르지도 않은 날이 골라진 것처럼 보인다. 순수 함수 + 셀프테스트.
func libraryShownKey(days: [LibraryDay], selectedKey: String?, monthMode: Bool) -> String? {
    if let selectedKey { return selectedKey }
    guard !monthMode, let newest = days.first, !newest.entries.isEmpty else { return nil }
    return WebChrome.rowKey(day: newest.day, index: 0)
}

// MARK: - 목록이 빈 이유

/// 목록이 빈 이유. 셋은 서로 다른 화면이 필요하다 — "아직 아무것도 없다"와 "검색에 안 걸렸다"에
/// 같은 말을 하면, 처음 쓰는 사람은 앱이 고장 났다고 읽고 찾던 사람은 라이브러리가 비었다고 읽는다.
/// 그리고 걸러서 빈 화면에는 빠져나갈 길이 있어야 한다.
enum LibraryEmpty: Equatable {
    case notEmpty
    case never              // 아직 아무것도 녹음되지 않았다
    case noMatch(String)    // 검색에 걸린 것이 없다
    case noDigests          // "요약만"에 걸린 것이 없다
}

func libraryEmptyReason(hasAny: Bool, shownEmpty: Bool, query: String, digestOnly: Bool) -> LibraryEmpty {
    guard shownEmpty else { return .notEmpty }
    guard hasAny else { return .never }
    let q = query.trimmingCharacters(in: .whitespaces)
    // 검색이 먼저다. 둘 다 걸려 있으면 사람이 방금 친 것은 검색어이고, 빠져나갈 길도 그쪽이다.
    if !q.isEmpty { return .noMatch(q) }
    if digestOnly { return .noDigests }
    return .never
}
