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
}

/// 이벤트 하나가 상태를 어떻게 바꾸는지. 순수 함수라서 창을 띄우지 않고 통째로 시험할 수 있고,
/// 화면을 다시 그려야 하는지도 여기서 같이 답한다 — 부르는 쪽이 판단하면 갈라진다.
func applyWebEvent(_ e: WebEvent, to s: WebLibraryState) -> (state: WebLibraryState, redraw: Bool) {
    var n = s
    switch e {
    case .open(let key):
        n.selectedKey = key
        n.section = "library"   // 목록의 줄을 누르는 것은 라이브러리로 가겠다는 뜻이다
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
    case .export:
        return (n, false)
    case .set, .seek, .live:
        return (n, false)   // 옵션 저장·탐색·세션 토글은 부르는 쪽이 처리한다
    }
    return (n, n != s)
}
