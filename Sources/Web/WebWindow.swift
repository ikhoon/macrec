import AppKit
import AVFoundation
import WebKit

// MARK: - 창 하나, 웹뷰 한 장 (DESIGN-web-window.md §4)

/// AppKit에 남는 것은 껍데기뿐이다 — 윈도우, 트래픽 라이트, 메뉴. 화면은 전부 이 웹뷰가 그린다.
///
/// 클릭은 페이지가 앱으로 돌려보낸다. `macrec-open/go/view/scope/set` 스킴을 네비게이션에서
/// 가로채 앱 이벤트로 바꾸는데, 이건 트랜스크립트 스탬프가 이미 쓰던 길과 같다.
final class WebWindow: NSObject, NSWindowDelegate, WKNavigationDelegate {
    static let shared = WebWindow()
    private var window: NSWindow?
    private var web: WKWebView?

    /// 화면에 뿌릴 것을 만드는 쪽. 창은 언제 다시 그릴지만 알고, 무엇을 그릴지는 모른다.
    var pageSource: (() -> String)?
    /// 페이지가 돌려보낸 이벤트. 창이 스스로 해석하지 않는다 — 무엇을 할지는 앱이 정한다.
    var onEvent: ((WebEvent) -> Void)?
    /// 창이 보는 상태 하나. 그리는 쪽과 바꾸는 쪽이 이 값을 공유한다.
    var state = WebLibraryState()
    /// 라이브러리 스캔과 상태 표시는 앱이 넣어준다 — 창이 파일 시스템을 직접 알 이유가 없다.
    var scanForWindow: () -> [LibraryDay] = { [] }
    var healthSample: (() -> HealthInputs)?
    /// 상태 줄의 버튼이 실제로 하는 일. 앱이 넣어준다 — 권한 창을 띄우고 설정을 여는 것은 창이
    /// 아니라 앱의 일이다.
    var onHealthAction: ((HealthAction) -> Void)?
    /// 라이브 세션은 macOS 26 전용이라 창이 그 타입을 알지 않는다 — 앱이 넣어준다.
    var liveIsActive: (() -> Bool)?
    var onToggleLive: ((Bool) -> Void)?
    /// 오버레이가 마지막으로 그린 줄들. 세션이 끝나면 비운다 — 다음에 라이브를 열었을 때 죽은
    /// 세션의 자막이 되살아나면 안 된다.
    private var liveLines: [(speaker: String, text: String, translated: String?,
                             time: Date, mine: Bool, inProgress: Bool)] = []
    /// 마지막으로 그린 선택. 사용자가 줄을 눌러 자리가 바뀐 것인지, 목록이 밑에서 바뀐 것인지를
    /// 이 둘의 차이로 안다.
    private var builtKey: String?
    private var builtAnchor: LibraryAnchor?
    /// 마지막으로 그린 줄 자체. 재생·내보내기·삭제가 이 값을 본다 — 라이브러리를 다시 훑지 않는다.
    private var builtEntry: LibraryEntry?
    /// 본문 검색용 소문자 캐시. 파일이 바뀌면(수정 시각) 그 파일만 다시 읽는다.
    private var bodyCache: [URL: (stamp: Date, text: String)] = [:]
    /// 요약을 다시 돌린 회의가 어디까지 왔는지. 성공하면 지운다 — 상태는 결과 파일이 말한다.
    private var rerunPhase: [URL: LibraryRerunPhase] = [:]
    private var rerunStage: [URL: String] = [:]
    /// Summary command runner injected by the app so the window never spawns processes directly.
    var runSummaryCommand: ((String, @escaping (Int32, String?) -> Void) -> Void)?
    /// Title-extraction command runner (defaults to login-shell capture; injectable for selftest).
    var runTitleCommand: (String, @escaping (Int32, String) -> Void) -> Void = {
        runCommandCapturingOutput($0, completion: $1)
    }
    private var player: AVAudioPlayer?
    private var playTimer: Timer?
    private var summaryTimer: Timer?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil { build() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        reload()
    }

    /// 창을 특정 화면으로 연다 — 트레이의 "Status…"가 오는 길.
    func show(section: String) {
        state.section = openSection(section)
        show()
    }

    /// 상태 화면이 지금 떠 있는가. 백그라운드 알림은 이때 조용해야 한다 — 사용자가 이미 그 줄을
    /// 보고 있는데 같은 것을 알림으로 한 번 더 미는 것은 두 번 말하는 것이다.
    var statusIsShowing: Bool { isVisible && state.section == "status" }

    func closeWindow() { window?.performClose(nil) }

    /// 파일 하나를 지목해 연다 — 트레이의 "요약 준비됨" 줄이 앱 안으로 들어오는 길.
    /// 못 찾으면 보던 자리를 그대로 두고 창만 앞으로 낸다. 알림 하나가 사용자가 읽던 문서를
    /// 밀어내는 일은 없어야 한다.
    func show(selecting target: URL) {
        if let hit = libraryEntryToSelect(days: scanForWindow(), target: target) {
            state.section = "library"
            state.selectedKey = WebChrome.rowKey(day: hit.day, index: hit.index)
            // 요약을 지목했으면 요약을 연다 — 알림이 가리킨 문서와 열리는 문서가 다르면 그
            // 알림은 거짓말이 된다.
            state.docTab = hit.isSummary ? "summary" : "transcript"
        }
        show()
    }

    /// 문서의 할 일 하나를 뒤집어 원본 파일에 쓴다.
    ///
    /// 줄이 더 이상 할 일이 아니면(파일이 밖에서 바뀜) 아무것도 쓰지 않고 다시 그린다 —
    /// 어긋난 파일은 고치는 것보다 손대지 않는 편이 낫고, 다시 그리면 사용자가 지금 상태를 본다.
    private func toggleCheckbox(line: Int) {
        guard let e = selectedEntry() else { return }
        let doc = shownDocURL(for: e, tab: currentDoc(for: e).current)
        guard let text = try? String(contentsOf: doc, encoding: .utf8),
              let flipped = toggledCheckboxText(text, line: line) else { return reload() }
        try? flipped.write(to: doc, atomically: true, encoding: .utf8)
        reload()
    }

    /// 오버레이가 그린 줄을 창에도 흘려보낸다.
    ///
    /// 자막은 초당 몇 번씩 들어온다. 그때마다 페이지를 통째로 다시 실으면 스크롤이 계속 맨 위로
    /// 튀고 입력 포커스가 날아가므로, 살아 있는 영역만 갈아 끼운다. 비어 있다가 첫 줄이 들어올
    /// 때는 안내문이 있던 자리를 목록으로 바꿔야 하니 그때만 통째로 다시 싣는다.
    func liveMirror(_ lines: [(speaker: String, text: String, translated: String?,
                               time: Date, mine: Bool, inProgress: Bool)])
    {
        let wasEmpty = liveLines.isEmpty
        liveLines = lines
        guard isVisible, state.section == "live" else { return }
        guard !wasEmpty, !lines.isEmpty else { return reload() }
        web?.evaluateJavaScript("""
        (function(h){ var b=document.querySelector('.lbody');
          if(b){ b.innerHTML=h; b.scrollTop=b.scrollHeight; } })(\(Self.jsString(WebChrome.liveLinesHTML(lines))))
        """, completionHandler: nil)
    }

    /// 세션이 끝났다. 다음에 라이브를 열었을 때 죽은 세션의 자막이 남아 있으면, 지금 듣고 있는
    /// 것처럼 읽힌다.
    func liveMirrorClear() {
        guard !liveLines.isEmpty else { return }
        liveLines = []
        if isVisible, state.section == "live" { reload() }
    }

    /// 문자열을 JS 리터럴로. 자막에는 따옴표도 줄바꿈도 들어오므로 그대로 끼우면 스크립트가 깨진다.
    private static func jsString(_ s: String) -> String {
        (try? JSONEncoder().encode(s)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    /// 새 파일이 떨어졌다. 떠 있을 때만 다시 그린다 — 닫힌 창을 그리는 것은 낭비고, 다시 열 때
    /// 어차피 새로 스캔한다.
    func noteLibraryChanged() {
        guard isVisible else { return }
        reload()
    }

    /// 페이지를 다시 그린다. 스크롤 위치는 잃는다 — 통째로 다시 싣기 때문이고, 부분 갱신은
    /// 필요해지는 자리가 생기면 그때 만든다.
    func reload() {
        guard let web, let html = pageSource?() else { return }
        web.loadHTMLString(html, baseURL: nil)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 860),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "macrec"
        // 타이틀바는 감추고 내용이 위 끝까지 간다. 각 열이 위에 34pt를 비워 두는 것이 드래그 영역이다
        // (CSS의 padding-top). 트래픽 라이트는 손대지 않는다 — 직접 옮기는 건 OS 버전마다 깨진다.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.minSize = NSSize(width: 780, height: 460)
        w.setFrameAutosaveName("macrecWebWindow")
        w.center()
        // 창 배경도 페이지와 같은 색으로. 리사이즈 중 웹뷰가 따라오기 전 한 프레임이라도 흰 바탕이
        // 번쩍이면 어두운 창에서 눈에 확 띈다.
        w.backgroundColor = NSColor(srgbRed: 0x17 / 255, green: 0x17 / 255, blue: 0x1A / 255, alpha: 1)

        let cfg = WKWebViewConfiguration()
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.navigationDelegate = self
        v.setValue(false, forKey: "drawsBackground")   // 페이지가 배경을 그린다
        v.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(v)
        // 창을 끌 수 있게 하는 것은 CSS 여백이 아니라 이 띠다. 웹뷰는 자기 영역의 마우스
        // 이벤트를 전부 먹으므로, 페이지가 위쪽을 비워둬도 AppKit에는 드래그가 도달하지 않는다.
        //
        // 34pt로 시작했는데 사용자가 다시 "창이 안 움직인다"고 했다. 띠는 멀쩡했고 너무 얕았다 —
        // 눈에 보이는 헤더(목록/월 세그먼트, 내보내기 칩)는 42pt부터라, 사람은 그 줄을 잡는다.
        // 46pt는 그 줄 바로 위까지다. 더 키우면 컨트롤이 띠 밑으로 들어가 안 눌린다.
        let drag = WindowDragStrip()
        drag.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(drag, positioned: .above, relativeTo: v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            v.topAnchor.constraint(equalTo: content.topAnchor),
            v.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            drag.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            drag.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            drag.topAnchor.constraint(equalTo: content.topAnchor),
            drag.heightAnchor.constraint(equalToConstant: 46),
        ])
        w.contentView = content
        window = w
        web = v
    }

    /// 창 맨 위에서 아래로 내려가며, 어디까지 눌러야 창이 끌리는지(pt).
    ///
    /// 웹뷰는 자기 영역의 마우스 이벤트를 전부 먹으므로, 페이지가 위쪽을 비워 둬도 AppKit에는
    /// 드래그가 도달하지 않는다. 실제로 두 번 창이 안 움직였고 두 번 다 사용자가 먼저 찾았다 —
    /// 눈으로 확인할 수 없는 성질이라 뷰 계층에 직접 묻는다. 창은 띄우지 않는다.
    func windowDragDepthForTest() -> CGFloat {
        if window == nil { build() }
        guard let content = window?.contentView, let frame = content.superview else { return 0 }
        content.layoutSubtreeIfNeeded()   // 제약만 걸린 상태에서 물으면 모든 프레임이 0이다
        var depth: CGFloat = 0
        var y: CGFloat = 1
        while y < 90 {
            let p = NSPoint(x: content.bounds.midX, y: content.bounds.maxY - y)
            guard content.hitTest(content.convert(p, to: frame)) is WindowDragStrip else { break }
            depth = y
            y += 1
        }
        return depth
    }

    // MARK: 클릭 왕복

    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void)
    {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.scheme == "about" { return decisionHandler(.allow) }   // loadHTMLString 자신
        if let e = webEvent(url) {
            decisionHandler(.cancel)
            onEvent?(e)
            return
        }
        // 페이지가 만들지 않은 주소는 브라우저로. 앱 안에서 조용히 아무 일도 안 일어나는 링크가
        // 남지 않게 — 클릭에 반응이 없는 것이 이 앱에서 반복된 결함이다.
        if url.scheme == "http" || url.scheme == "https" {
            decisionHandler(.cancel)
            NSWorkspace.shared.open(url)
            return
        }
        decisionHandler(.cancel)
    }

    /// 페이지를 다 실은 뒤. 고른 줄이 화면 밖에 있으면 사용자는 자기가 뭘 고른지 못 본다 —
    /// 달력에서 고르거나 알림으로 열면 그 줄이 목록 한참 아래일 수 있다.
    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        web?.evaluateJavaScript("""
        (function(){ var r=document.querySelector('.row.on');
          if(r) r.scrollIntoView({block:'nearest'}); })()
        """, completionHandler: nil)
    }

    func windowWillClose(_: Notification) {
        stopSummaryTimer()
    }
}

// MARK: - 실제 데이터에 물리기

extension WebWindow {
    /// 창을 라이브러리에 물린다. 상태는 한 곳(WebLibraryState)에 있고, 이벤트는 그 상태를 바꾸거나
    /// Pref에 저장한 뒤 다시 그린다. 무엇을 그릴지 아는 쪽과 언제 그릴지 아는 쪽이 갈리지 않는다.
    func wireLibrary() {
        pageSource = { [weak self] in self?.buildPage() ?? "" }
        onEvent = { [weak self] e in
            guard let self else { return }
            if case .set(let key, let id) = e {
                Pref.d.set(id, forKey: key)   // 표에 있는 값만 여기 도달한다(webEvent가 거른다)
                reload()
                return
            }
            if case .seek(let at) = e {
                seek(to: at)
                return
            }
            if case .export(let key) = e {
                exportTranscript(rowKey: key)
                return
            }
            // 삭제는 상태가 먼저 허락해야 파일을 건드린다. applyWebEvent가 확인을 안 거친 삭제를
            // 걸러내므로, 여기서 다시 판단하지 않고 그 결과만 따른다 — 두 곳에서 판단하면 갈라진다.
            if case .delete(let key) = e, state.pendingDelete == key {
                trashEntry(rowKey: key)
            }
            // 상태 줄의 버튼. id를 지금 화면의 줄에 맞춰 되짚는다 — `.openSettings(pane:)`처럼
            // 같은 행동이라도 어느 창을 열지는 줄마다 다르므로, 주소가 pane을 실어 오면 페이지가
            // 낡았을 때 엉뚱한 창이 열린다.
            if case .act(let id) = e {
                let rows = healthSample.map { todayHealth($0()) } ?? []
                if let hit = rows.first(where: { healthActionChip($0.action)?.id == id }) {
                    onHealthAction?(hit.action)
                }
                return
            }
            if case .rerun(let key) = e {
                rerunSummary(rowKey: key)
                return
            }
            if case .play(let what) = e {
                playControl(what)
                return
            }
            if case .checkbox(let line) = e {
                toggleCheckbox(line: line)
                return
            }
            if case .live(let start) = e {    // 세션 토글은 앱이 갖고 있다
                onToggleLive?(start)
                reload()
                return
            }
            let next = applyWebEvent(e, to: state)
            if next.state.selectedKey != state.selectedKey { stopPlayback() }
            state = next.state
            if next.redraw { reload() }
        }
    }

    private func buildPage() -> String {
        let all = scanForWindow()
        // 검색은 제목과 본문 둘 다. 본문은 검색어가 있을 때만 읽는다 — 빈 검색에 라이브러리 전체를
        // 읽으면 창을 열 때마다 디스크를 훑는다.
        var bodies: [URL: String] = [:]
        var snippets: [URL: String] = [:]
        let q = state.query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            // 트랜스크립트와 요약을 함께 읽는다. 결정 사항을 찾는 사람은 요약에서 찾는데, 전에는
            // 트랜스크립트 본문만 봐서 요약에만 있는 말이 안 걸렸다 — 검색창은 "제목과 본문에서
            // 찾기"라고 적혀 있다.
            let entries = all.flatMap(\.entries)
            let read = searchBodies(entries.map(\.url) + entries.compactMap(\.summaryURL), cache: bodyCache)
            bodyCache = read.cache
            for e in entries {
                let own = read.bodies[e.url] ?? ""
                let sum = e.summaryURL.flatMap { read.bodies[$0] } ?? ""
                bodies[e.url] = sum.isEmpty ? own : own + "\n" + sum
            }
        }
        // 필터는 이미 있는 순수 함수를 쓴다 — 목록을 고르는 규칙을 두 번 선언하면 두 창이 서로
        // 다른 결과를 보여주게 된다.
        let days = libraryFiltered(all, filter: q,
                                   onlyKind: state.digestOnly ? .digest : nil,
                                   day: state.dayFilter, content: bodies)
        // 목록이 밑에서 바뀌어도 같은 회의를 계속 본다. 자리로 지목한 선택은 그 날 회의가 하나 더
        // 저장되면 다른 줄을 가리키는데, 이 앱은 한 시간마다 회의가 하나씩 떨어진다.
        let bound = rebindSelection(days: days, key: state.selectedKey, anchor: builtAnchor,
                                    userMoved: state.selectedKey != builtKey)
        // 고를 것이 있는데 오른쪽을 비워 두지 않는다. 앵커도 새 줄에서 다시 뜬다 — 안 그러면 다음
        // 그리기가 "사용자가 방금 옮겼다"로 읽고 되짚기를 건너뛴다.
        let shown = libraryShownKey(days: days, selectedKey: bound.key, monthMode: state.monthMode)
        state.selectedKey = shown
        builtKey = shown
        builtAnchor = shown == bound.key ? bound.anchor : libraryAnchor(key: shown, in: days)
        if !q.isEmpty {
            // 스니펫은 본문에만 걸린 행에 붙인다 — 제목이 맞은 행은 이유가 이미 보인다.
            // 요약에서 걸렸으면 요약에서 뽑는다. 트랜스크립트만 뒤지면 "왜 걸렸는지"를 못 보여준다.
            for e in days.flatMap(\.entries) where !libraryMetadataMatches(e, filter: q) {
                let sources = [e.url] + (e.summaryURL.map { [$0] } ?? [])
                for u in sources {
                    if let text = try? String(contentsOf: u, encoding: .utf8),
                       let sn = searchSnippet(text, term: q)
                    {
                        snippets[e.url] = sn
                        break
                    }
                }
            }
        }
        let today = Self.dayString(Date())
        let yesterday = Self.dayString(Date().addingTimeInterval(-86400))
        // 상태 줄은 빈 화면도 쓴다 — 아직 아무것도 녹음되지 않았을 때 그 이유를 아는 것은 이 줄들이다.
        let health = healthSample.map { todayHealth($0()) } ?? []
        var body: String?
        if state.section == "status" {
            body = WebChrome.statusHTML(health, hero: healthHero(health))
        } else if state.section == "live" {
            body = WebChrome.liveHTML(active: liveIsActive?() ?? false,
                                      lines: WebChrome.liveLinesHTML(liveLines))
        } else if state.section == "view" {
            body = WebChrome.viewOptionsHTML { Pref.d.string(forKey: $0) }
        }
        builtEntry = libraryEntry(at: state.selectedKey, in: days)
        if state.section == "library", let e = builtEntry, let key = state.selectedKey {
            // 문서가 둘이면 세그먼트로 오간다. 어느 쪽을 그릴지와 어느 쪽에 불이 들어올지가 같은
            // 한 값에서 나온다 — 갈라지면 "요약이 켜져 있는데 트랜스크립트가 보이는" 창이 된다.
            let doc = currentDoc(for: e)
            let slot = summarySlot(for: e)
            if slot.spinning { startSummaryTimer() } else { stopSummaryTimer() }
            body = WebChrome.docActions(rowKey: key, canExport: libraryExportEnabled(e.kind),
                                        pendingDelete: state.pendingDelete == key,
                                        tabs: doc.tabs, currentTab: doc.current,
                                        summary: slot)
                + documentHTML(for: e, tab: doc.current,
                               stampElapsed: opt("webStampStyle") == "elapsed",
                               showSilence: opt("webShowSilence") == "on",
                               digestView: opt("webDigestView"))
                // 오디오가 있는 회의만 재생 막대를 갖는다. 없는 회의에 막대를 그리면 눌러도 아무
                // 일 없는 버튼 셋이 생긴다.
                + playerBarHTML(for: e)
        }
        // 월 모드면 그리드를 만들어 넘긴다. 그리드는 필터 이전의 전체를 본다 — 달력이 그날의
        // 존재 자체를 보여주는 화면이라, 검색어에 걸린 것만 남기면 빈 달처럼 읽힌다.
        var grid: String?
        if state.monthMode {
            let m = state.month.isEmpty ? String((all.first?.day ?? today).prefix(7)) : state.month
            // 요약만은 달력에도 걸린다. 검색은 안 건다 — 달력은 "그날 뭐가 있었나"를 보는
            // 화면이라 검색어로 좁히면 빈 달처럼 읽힌다. 필터와 검색은 성격이 다르다.
            let forGrid = state.digestOnly
                ? libraryFiltered(all, filter: "", onlyKind: .digest) : all
            grid = WebChrome.monthHTML(month: m, entriesByDay: entriesByDayMap(forGrid),
                                       today: today, selectedKey: state.selectedKey)
        }
        return WebChrome.libraryPage(section: state.section, days: days,
                                     selectedKey: state.selectedKey, body: body,
                                     today: today, yesterday: yesterday,
                                     capture: captureLine(), monthMode: state.monthMode,
                                     digestOnly: state.digestOnly, query: state.query,
                                     snippets: snippets, monthGrid: grid,
                                     density: opt("webListDensity"),
                                     empty: libraryEmptyReason(hasAny: !all.isEmpty, shownEmpty: days.isEmpty,
                                                               query: state.query, digestOnly: state.digestOnly),
                                     healthRows: health)
    }

    /// 저장된 보기 옵션 하나. 표에 없는 값은 fallback으로 떨어진다(viewChoice).
    private func opt(_ key: String) -> String {
        viewChoice(viewOption(key: key)!, saved: Pref.d.string(forKey: key))
    }

    /// 이 회의가 가진 문서와 지금 열려 있는 문서. 그리는 쪽과 누르는 쪽이 같은 답을 본다.
    private func currentDoc(for e: LibraryEntry) -> (tabs: [ViewChoice], current: String) {
        docTabState(hasSummary: e.summaryURL != nil, chosen: state.docTab, preferred: opt("webDocOpen"))
    }

    private func summarySlot(for e: LibraryEntry) -> LibrarySummarySlot {
        let plan = postProcessPlanFromPrefs(transcriptPath: e.url.path)
        let engineBusy = SummaryStatus.shared.isRunning(path: e.url.path)
        let phase: LibraryRerunPhase = engineBusy ? .running : (rerunPhase[e.url] ?? .idle)
        let slot = librarySummarySlot(kind: e.kind,
                                      hasInvocation: plan != nil,
                                      writesSummaryFile: plan.map { postProcessWritesSummaryFile($0.mode) } ?? false,
                                      hasSummary: e.summaryURL != nil, phase: phase)
        guard slot.spinning else { return slot }
        let stage = rerunStage[e.url] ?? "Summarizing…"
        let elapsed = SummaryStatus.shared.startedAt(path: e.url.path)
            .map { max(0, Int(Date().timeIntervalSince($0))) }
        let label = WebChrome.summaryProgressLabel(stage: stage, elapsedSeconds: elapsed)
        return LibrarySummarySlot(buttonTitle: nil, spinning: true, status: label)
    }

    private func startSummaryTimer() {
        guard summaryTimer == nil, isVisible else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshSummaryProgress()
        }
        RunLoop.main.add(t, forMode: .common)
        summaryTimer = t
    }

    private func stopSummaryTimer() {
        summaryTimer?.invalidate()
        summaryTimer = nil
    }

    private func refreshSummaryProgress() {
        guard isVisible, state.section == "library", let e = builtEntry else {
            stopSummaryTimer(); return
        }
        let slot = summarySlot(for: e)
        guard slot.spinning, let label = slot.status else {
            stopSummaryTimer(); return
        }
        web?.evaluateJavaScript("""
        (function(s){ var b=document.querySelector('.chip.busy .blbl'); if(b) b.textContent=s;
          var p=document.querySelector('.sprog'); if(p) p.setAttribute('aria-label', s); })(\(Self.jsString(label)))
        """, completionHandler: nil)
    }

    func rerunSummary(transcript: URL) {
        let days = scanForWindow()
        guard let hit = libraryEntryToSelect(days: days, target: transcript),
              let day = days.first(where: { $0.day == hit.day }),
              day.entries.indices.contains(hit.index) else { return }
        state.section = "library"
        state.query = ""
        state.digestOnly = false
        state.monthMode = false
        state.dayFilter = nil
        state.selectedKey = WebChrome.rowKey(day: hit.day, index: hit.index)
        startSummary(for: day.entries[hit.index])
    }

    private func rerunSummary(rowKey: String) {
        guard let e = entryByKey(rowKey) else { return }
        startSummary(for: e)
    }

    private func startSummary(for e: LibraryEntry) {
        guard summarySlot(for: e).buttonTitle != nil,
              let plan = postProcessPlanFromPrefs(transcriptPath: e.url.path),
              let out = plan.output,
              let run = runSummaryCommand else { return }
        let target = e.url, file = target.lastPathComponent
        guard SummaryStatus.shared.tryBeginRun(path: target.path) else {
            reload(); return
        }
        rerunPhase[target] = .running
        rerunStage[target] = "Summarizing…"
        SummaryStatus.shared.started(file, path: target.path)
        reload()
        startSummaryTimer()
        run(plan.command) { [weak self] status, processOutput in
            DispatchQueue.main.async {
                self?.rerunFinished(target: target, file: file, out: out, runner: plan.runner,
                                    status: status, processOutput: processOutput)
            }
        }
    }

    private func rerunFinished(target: URL, file: String, out: String, runner: SummaryRunner,
                               status: Int32, processOutput: String?)
    {
        if status == 0 {
            if isUntitledStem(target.deletingPathExtension().lastPathComponent) {
                rerunStage[target] = "Naming…"
                refreshSummaryProgress()
            }
            let audioDir = Pref.str(Pref.audioDir, "MR_AUDIO_DIR",
                                    NSHomeDirectory() + "/Documents/macrec/audio")
            let resolvedAudio = audioDir.isEmpty ? nil : (audioDir as NSString).expandingTildeInPath
            runTitleExtractionIfUntitled(transcript: target, summaryOut: out, audioDir: resolvedAudio,
                                         runner: runner, runCommand: runTitleCommand) { [weak self] finalURL, finalFile, finalOut in
                DispatchQueue.main.async {
                    guard let self else {
                        SummaryStatus.shared.finishedRun(path: target.path, file: finalFile,
                                                         at: Date(), output: finalOut)
                        return
                    }
                    let wasViewing = self.builtEntry?.url.standardizedFileURL == target.standardizedFileURL
                    self.rerunPhase[target] = nil
                    self.rerunStage[target] = nil
                    SummaryStatus.shared.finishedRun(path: target.path, file: finalFile,
                                                     at: Date(), output: finalOut)
                    if wasViewing, finalURL.standardizedFileURL != target.standardizedFileURL,
                       let hit = libraryEntryToSelect(days: self.scanForWindow(), target: finalURL) {
                        self.state.selectedKey = WebChrome.rowKey(day: hit.day, index: hit.index)
                    }
                    self.stopSummaryTimer()
                    self.reload()
                }
            }
            return
        }
        let why = postProcessFailureReason(outPath: out, processOutput: processOutput, status: status)
        rerunPhase[target] = .failed(why)
        rerunStage[target] = nil
        SummaryStatus.shared.failedRun(path: target.path, file: file, at: Date(), reason: why,
                                       transcript: target.path)
        elog("web: re-run summary exited \(status) for \(file) — \(why)")
        stopSummaryTimer()
        reload()
    }

    /// 오디오 길이. 시작점을 조이는 데 쓴다(transcriptAudioStartSeconds) — 재생 막대가 어차피
    /// 여는 그 플레이어다.
    private func audioDuration(of e: LibraryEntry) -> Double? {
        e.audioURL.flatMap { loadPlayer($0) }?.duration
    }

    /// 이 트랜스크립트의 시각 기준점. 화면(스탬프·seek)과 내보내기(자막 타임코드)가 이 하나를 본다.
    private func transcriptAnchor(for e: LibraryEntry, text: String) -> Int? {
        let clocks = scoreLines(text, startSeconds: 0).map(\.clock)
        guard let first = clocks.first, let last = clocks.last else { return nil }
        return transcriptAudioStartSeconds(firstStamp: first, lastStamp: last,
                                           audioDuration: audioDuration(of: e))
    }

    /// 지금 본문으로 그려지는 파일. 체크박스를 뒤집을 때와 그릴 때가 이 하나를 본다 — 갈라지면
    /// 요약을 보면서 누른 체크박스가 트랜스크립트를 고친다.
    private func shownDocURL(for e: LibraryEntry, tab: String) -> URL {
        tab == "summary" ? (e.summaryURL ?? e.url) : e.url
    }

    /// 다이제스트는 사이드카가 있으면 공간안으로, 없으면 원래 마크다운으로. 사이드카는 러너가
    /// 나중에 붙이므로 "아직 없음"이 정상 상태다 — 그때 빈 화면을 보이면 안 된다.
    private func documentHTML(for e: LibraryEntry, tab: String, stampElapsed: Bool, showSilence: Bool,
                              digestView: String) -> String
    {
        // 오디오만 있는 줄에는 읽을 문서가 없다. WAV를 UTF-8로 읽으려다 실패해서 "파일을 읽지
        // 못했습니다"가 떴는데, 파일은 멀쩡하고 글이 아닐 뿐이다 — 못 읽었다고 말하는 것은 거짓말이다.
        // 그 줄이 가진 것은 소리이고, 재생 막대가 이미 아래 붙는다.
        if e.kind == .audio { return WebChrome.audioOnlyHTML(title: e.title, day: e.day, time: e.time) }
        let url = shownDocURL(for: e, tab: tab)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "<div class=\"blank\">\(t("Could not read the file."))</div>"
        }
        if e.kind == .digest, digestView != "text",
           let side = try? String(contentsOfFile: structuredSidecarPath(digestPath: e.url.path), encoding: .utf8),
           let model = parseDigestSidecar(side)
        {
            return digestView == "timeline" ? WebChrome.digestTimelineHTML(model)
                : WebChrome.digestSpaceHTML(model)
        }
        // 요약은 마크다운 그대로. 스탬프 채점(scoreHTML)은 트랜스크립트의 모양이지 요약의 모양이
        // 아니다. 파일 이름을 옮겨 적은 첫 H1은 걷어낸다 — 제목이 아니라 파일 이름이고, 러너가
        // 쓴 진짜 제목이 바로 아래 있다.
        if url != e.url { return WebChrome.summaryDocHTML(text, url: url) }
        let doc = WebChrome.transcriptDocHTML(title: e.title ?? t("(untitled)"), day: e.day, text: text,
                                              audioDuration: audioDuration(of: e),
                                              elapsed: stampElapsed, showSilence: showSilence,
                                              seekable: e.audioURL != nil)
        // 스탬프가 없으면 악보가 아니라 그냥 문서다 — 원래 마크다운 그대로 그린다. 다이제스트의
        // "텍스트" 보기가 여기로 온다.
        guard doc.isEmpty else { return doc }
        let stem = e.url.deletingPathExtension().lastPathComponent
        return WebDetail.renderBody(strippedSlugHeading(text, stem: stem), baseURL: e.url)
    }

    private func captureLine() -> (title: String, level: String)? {
        guard let rows = healthSample.map({ todayHealth($0()) }),
              let c = rows.first(where: { $0.group == "Capture" }) else { return nil }
        return ("\(c.title) · \(c.detail)", c.level == .ok ? "ok" : (c.level == .warn ? "warn" : "bad"))
    }

    static func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}

/// 창 위쪽의 투명한 띠. 여기서 누르면 창이 끌린다.
///
/// 페이지의 어느 열도 위 34pt에 컨트롤을 두지 않으므로(각 열의 padding-top) 이 띠가 무엇을
/// 가리지 않는다. 트래픽 라이트는 타이틀바 뷰에 있어 이 띠보다 위이므로 그대로 눌린다.
final class WindowDragStrip: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    /// 스크롤은 아래로 흘려보낸다. hitTest로 통째로 먹었더니 이 띠 위에서 휠이 죽었다 —
    /// 목록 맨 위에 커서를 두고 굴리면 아무 일도 안 일어났다. 드래그만 가져가고 나머지는 넘긴다.
    override func scrollWheel(with event: NSEvent) {
        superview?.subviews.first { $0 is WKWebView }?.scrollWheel(with: event)
    }
}

// MARK: - 재생

extension WebWindow {
    /// 스탬프를 누르면 그 지점부터 재생하고, 재생 중인 줄이 켜진다.
    ///
    /// 페이지를 다시 싣지 않는다 — 0.5초마다 통째로 다시 실으면 스크롤이 튀고 재생이 끊긴다.
    /// 켜진 줄만 JS로 옮기는데, 그 스크립트는 페이지가 아니라 호스트가 넣는다(CSP는 그대로 둔다).
    func seek(to seconds: Double) {
        guard let url = playableURL(), let p = loadPlayer(url) else { return }
        p.currentTime = min(seconds, max(p.duration - 0.05, 0))
        p.play()
        startPlayhead()
        markPlayhead(p.currentTime)
        refreshPlayerBar()
    }

    /// 지금 고른 회의의 재생 막대. 오디오가 없으면 빈 문자열이다.
    ///
    /// 길이를 알려면 플레이어를 열어야 한다 — 로컬 파일의 헤더만 읽으므로 목록을 그릴 때마다
    /// 여는 비용은 없고, 어차피 재생하려면 열어야 하는 그 객체다.
    private func playerBarHTML(for e: LibraryEntry) -> String {
        guard let url = e.audioURL, loadPlayer(url) != nil, let p = player else { return "" }
        return WebChrome.playerHTML(duration: p.duration, at: p.currentTime, playing: p.isPlaying)
    }

    /// 이 파일의 플레이어. 이미 이 파일이면 그대로 — 다시 열면 재생 위치가 0으로 돌아간다.
    @discardableResult
    private func loadPlayer(_ url: URL) -> AVAudioPlayer? {
        if player?.url != url {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
        }
        return player
    }

    /// 재생 막대의 버튼. 자리 이동(±15초)은 스탬프와 같은 길로 흘려보낸다.
    private func playControl(_ what: String) {
        guard let url = playableURL(), let p = loadPlayer(url) else { return }
        switch what {
        case "toggle":
            if p.isPlaying { p.pause(); playTimer?.invalidate(); playTimer = nil }
            else { p.play(); startPlayhead() }
            // 버튼 모양은 상태를 따라야 한다. 통째로 다시 그리면 스크롤이 맨 위로 튀므로 막대만
            // 갈아 끼운다.
            refreshPlayerBar()
        case "back": seek(to: max(0, p.currentTime - 15))
        case "fwd": seek(to: min(p.duration - 0.05, p.currentTime + 15))
        default: break
        }
    }

    /// 막대만 다시 그린다. 페이지를 다시 실으면 읽던 자리를 잃는다.
    private func refreshPlayerBar() {
        guard let p = player else { return }
        let html = WebChrome.playerHTML(duration: p.duration, at: p.currentTime, playing: p.isPlaying)
        web?.evaluateJavaScript("""
        (function(h){ var b=document.querySelector('.player');
          if(b){ var d=document.createElement('div'); d.innerHTML=h;
                 if(d.firstElementChild) b.replaceWith(d.firstElementChild); } })(\(Self.jsString(html)))
        """, completionHandler: nil)
    }

    /// 흐르는 동안의 위치. 0.5초마다 채움 폭과 숫자만 바꾼다 — 막대를 통째로 갈면 누르고 있던
    /// 링크가 매번 사라진다.
    private func markPosition(_ seconds: Double) {
        guard let p = player, p.duration > 0 else { return }
        let pct = max(0, min(100, seconds / p.duration * 100))
        web?.evaluateJavaScript("""
        (function(w,t){ var f=document.querySelector('.pfill'), n=document.querySelector('.pnow');
          if(f) f.style.width=w+'%'; if(n) n.textContent=t; })(\(String(format: "%.2f", pct)),
          \(Self.jsString(libraryClock(seconds))))
        """, completionHandler: nil)
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        playTimer?.invalidate()
        playTimer = nil
    }

    private func playableURL() -> URL? {
        guard let e = selectedEntry() else { return nil }
        return e.audioURL
    }

    private func startPlayhead() {
        playTimer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, let p = player else { return }
            guard p.isPlaying else { playTimer?.invalidate(); playTimer = nil; refreshPlayerBar(); return }
            markPlayhead(p.currentTime)
            markPosition(p.currentTime)
        }
        RunLoop.main.add(t, forMode: .common)
        playTimer = t
    }

    /// 지금 재생 위치의 줄에 표시를 옮기고 화면 안으로 끌어온다. 이미 보이는 줄은 움직이지
    /// 않는다(block:'nearest') — 읽는 사람 눈앞에서 글이 튀면 안 된다.
    private func markPlayhead(_ seconds: Double) {
        web?.evaluateJavaScript("""
        (function(t){
          var els=document.querySelectorAll('.ln2[data-at]'),pick=null;
          for(var i=0;i<els.length;i++){ if(parseFloat(els[i].getAttribute('data-at'))<=t) pick=els[i]; }
          var prev=document.querySelector('.ln2.now');
          if(prev!==pick){ if(prev)prev.classList.remove('now');
            if(pick){pick.classList.add('now');pick.scrollIntoView({block:'nearest'});} }
        })(\(seconds))
        """, completionHandler: nil)
    }

    /// 지금 고른 줄. 재생은 이 줄의 오디오를 쓴다.
    /// 지금 그려져 있는 줄. 마지막으로 화면을 만들 때 이미 푼 값을 그대로 쓴다.
    ///
    /// 전에는 여기서 라이브러리를 다시 훑고, 검색어가 있으면 모든 본문을 다시 읽었다. 실제
    /// 라이브러리는 195개 6MB이므로, 검색 중에 재생 막대의 ±15초를 한 번 누를 때마다 6MB를
    /// 디스크에서 다시 읽고 소문자로 바꾸고 있었다. 화면을 만든 그 순간의 답이 이미 정답이고,
    /// 그 답이 낡는 사건은 "다음에 화면을 만드는 것" 하나뿐이다 — 그때 다시 푼다.
    private func selectedEntry() -> LibraryEntry? { builtEntry }
}

// MARK: - 내보내기 / 삭제

extension WebWindow {
    /// 트랜스크립트를 파일로. 형식 변환은 이미 있는 순수 함수를 쓴다 — 같은 규칙을 두 번
    /// 선언하면 두 창이 다른 파일을 뱉는다.
    func exportTranscript(rowKey: String) {
        guard let e = entryByKey(rowKey), let text = try? String(contentsOf: e.url, encoding: .utf8) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = e.url.deletingPathExtension().lastPathComponent + ".md"
        panel.allowedContentTypes = []
        panel.begin { r in
            guard r == .OK, let url = panel.url else { return }
            // 확장자가 곧 형식이다 — 파일 이름을 .srt로 바꾸면 자막이 나온다. 형식 목록은
            // TranscriptExportFormat 하나뿐이므로 새 형식이 생기면 여기 자동으로 따라온다.
            let fmt = TranscriptExportFormat.allCases.first { $0.ext == url.pathExtension.lowercased() }
                ?? .markdown
            // 화면과 같은 기준점을 쓴다. 자막 파일의 타임코드가 화면의 스탬프와 다르면 둘 중
            // 하나는 거짓말이고, 어느 쪽인지 사용자는 알 길이 없다.
            let start = self.transcriptAnchor(for: e, text: text)
            // 자막은 시작 시각이 있어야 만들 수 있다. 못 만들 형식이면 그 이유를 말하고 멈춘다 —
            // 조용히 빈 파일을 쓰는 것이 제일 나쁘다.
            if let issue = transcriptExportIssue(text, format: fmt) {
                let a = NSAlert()
                a.messageText = t("Export failed")
                a.informativeText = issue
                a.runModal()
                return
            }
            let out = transcriptExportContent(text, format: fmt, startSeconds: start)
            try? out.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// 녹음과 딸린 파일을 휴지통으로. 지우지 않고 옮긴다 — 되돌릴 방법을 OS가 이미 갖고 있다.
    func trashEntry(rowKey: String) {
        guard let e = entryByKey(rowKey) else { return }
        stopPlayback()
        // 무엇을 지울지는 이미 순수 함수가 답한다 — 다이제스트의 `.json` 사이드카와, 보관 정책이
        // 하나를 다른 하나로 바꿔 놓은 `.wav`/`.m4a` 둘 다. 여기서 목록을 다시 적었더니 오디오
        // 아카이브와 사이드카가 남았다. 확인 문구는 "딸린 파일을 휴지통으로"라고 약속한다.
        for url in libraryDeletionSet(e) where FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        reload()
    }

    /// 자리로 지목한 줄. 마지막으로 그린 그 줄이어야 한다.
    ///
    /// 예전에는 여기서 라이브러리를 필터 없이 다시 훑었다. 자리 번호는 화면에 보이는(필터가 걸린)
    /// 목록 기준이므로, 검색 중에 지우면 다른 회의가 휴지통으로 갔다. 삭제와 내보내기 버튼은 고른
    /// 줄의 문서 머리에만 있으므로, 그 줄은 화면을 만들 때 이미 푼 값이다.
    private func entryByKey(_ key: String) -> LibraryEntry? {
        guard key == builtKey else { return nil }
        return builtEntry
    }
}
