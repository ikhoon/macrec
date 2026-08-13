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
    /// 라이브 세션은 macOS 26 전용이라 창이 그 타입을 알지 않는다 — 앱이 넣어준다.
    var liveIsActive: (() -> Bool)?
    var onToggleLive: ((Bool) -> Void)?
    var liveLinesHTML: (() -> String)?
    private var player: AVAudioPlayer?
    private var playTimer: Timer?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil { build() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        reload()
    }

    func closeWindow() { window?.performClose(nil) }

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
        // 이벤트를 전부 먹으므로, 페이지가 위쪽 34pt를 비워둬도 AppKit에는 드래그가 도달하지
        // 않는다 — 실제로 창이 안 움직였고, 설계 노트에 적어둔 가정이 틀렸다.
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
            drag.heightAnchor.constraint(equalToConstant: 34),
        ])
        w.contentView = content
        window = w
        web = v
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

    func windowWillClose(_: Notification) {}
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
            for e in all.flatMap(\.entries) {
                guard let text = try? String(contentsOf: e.url, encoding: .utf8) else { continue }
                bodies[e.url] = text.lowercased()
            }
        }
        // 필터는 이미 있는 순수 함수를 쓴다 — 목록을 고르는 규칙을 두 번 선언하면 두 창이 서로
        // 다른 결과를 보여주게 된다.
        let days = libraryFiltered(all, filter: q,
                                   onlyKind: state.digestOnly ? .digest : nil,
                                   day: state.dayFilter, content: bodies)
        if !q.isEmpty {
            // 스니펫은 본문에만 걸린 행에 붙인다 — 제목이 맞은 행은 이유가 이미 보인다.
            for e in days.flatMap(\.entries) where !libraryMetadataMatches(e, filter: q) {
                if let text = try? String(contentsOf: e.url, encoding: .utf8),
                   let sn = searchSnippet(text, term: q) { snippets[e.url] = sn }
            }
        }
        let opt = { (k: String) in viewChoice(viewOption(key: k)!, saved: Pref.d.string(forKey: k)) }
        let today = Self.dayString(Date())
        let yesterday = Self.dayString(Date().addingTimeInterval(-86400))
        var body: String?
        if state.section == "status" {
            let rows = healthSample.map { todayHealth($0()) } ?? []
            body = WebChrome.statusHTML(rows, hero: healthHero(rows))
        } else if state.section == "live" {
            body = WebChrome.liveHTML(active: liveIsActive?() ?? false, lines: liveLinesHTML?() ?? "")
        } else if let e = entry(for: state.selectedKey, in: days), let key = state.selectedKey {
            body = WebChrome.docActions(rowKey: key, canExport: libraryExportEnabled(e.kind),
                                        pendingDelete: state.pendingDelete == key)
                + documentHTML(for: e, stampElapsed: opt("webStampStyle") == "elapsed",
                               showSilence: opt("webShowSilence") == "on",
                               digestView: opt("webDigestView"))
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
                                     snippets: snippets, monthGrid: grid)
    }

    /// 자리로 지목한 줄을 찾는다. 없으면 nil — 필터가 바뀌어 사라진 줄을 계속 그리지 않는다.
    private func entry(for key: String?, in days: [LibraryDay]) -> LibraryEntry? {
        guard let key, let hash = key.lastIndex(of: "~"),
              let i = Int(key[key.index(after: hash)...]) else { return nil }
        let day = String(key[key.startIndex..<hash])
        guard let d = days.first(where: { $0.day == day }), i < d.entries.count else { return nil }
        return d.entries[i]
    }

    /// 다이제스트는 사이드카가 있으면 공간안으로, 없으면 원래 마크다운으로. 사이드카는 러너가
    /// 나중에 붙이므로 "아직 없음"이 정상 상태다 — 그때 빈 화면을 보이면 안 된다.
    private func documentHTML(for e: LibraryEntry, stampElapsed: Bool, showSilence: Bool,
                              digestView: String) -> String
    {
        guard let text = try? String(contentsOf: e.url, encoding: .utf8) else {
            return "<div class=\"blank\">파일을 읽지 못했습니다.</div>"
        }
        if e.kind == .digest, digestView != "text",
           let side = try? String(contentsOfFile: structuredSidecarPath(digestPath: e.url.path), encoding: .utf8),
           let model = parseDigestSidecar(side)
        {
            return WebChrome.digestSpaceHTML(model)
        }
        // 요약이 있으면 요약을 먼저 보여준다. 사람이 회의를 열 때 찾는 것은 "무슨 얘기였나"지
        // 발화 그대로가 아니다 — raw 트랜스크립트는 요약 아래에 접어 둔다.
        let start = e.time.flatMap(transcriptStartSeconds) ?? 0
        let score = WebChrome.scoreHTML(text, startSeconds: start,
                                        elapsed: stampElapsed, showSilence: showSilence,
                                        seekable: e.audioURL != nil)
        if let sum = e.summaryURL, let summary = try? String(contentsOf: sum, encoding: .utf8) {
            let body = WebDetail.renderBody(summary, baseURL: sum)
            guard !score.isEmpty else { return body }
            return body + """
            <details class="raw">
              <summary><span class="dlab">전체 트랜스크립트</span></summary>
              \(score)
            </details>
            """
        }
        return score.isEmpty ? WebDetail.renderBody(text, baseURL: e.url) : score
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

/// "14:00" → 초. 트랜스크립트 스탬프의 기준점이다.
func transcriptStartSeconds(_ hhmm: String) -> Int? {
    let p = hhmm.split(separator: ":")
    guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
    return h * 3600 + m * 60
}

// MARK: - 재생

extension WebWindow {
    /// 스탬프를 누르면 그 지점부터 재생하고, 재생 중인 줄이 켜진다.
    ///
    /// 페이지를 다시 싣지 않는다 — 0.5초마다 통째로 다시 실으면 스크롤이 튀고 재생이 끊긴다.
    /// 켜진 줄만 JS로 옮기는데, 그 스크립트는 페이지가 아니라 호스트가 넣는다(CSP는 그대로 둔다).
    func seek(to seconds: Double) {
        guard let url = playableURL() else { return }
        if player?.url != url {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
        }
        guard let p = player else { return }
        p.currentTime = min(seconds, max(p.duration - 0.05, 0))
        p.play()
        startPlayhead()
        markPlayhead(p.currentTime)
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
            guard p.isPlaying else { playTimer?.invalidate(); playTimer = nil; return }
            markPlayhead(p.currentTime)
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
    private func selectedEntry() -> LibraryEntry? {
        guard let key = state.selectedKey, let sep = key.lastIndex(of: "~"),
              let i = Int(key[key.index(after: sep)...]) else { return nil }
        let day = String(key[key.startIndex..<sep])
        let q = state.query.trimmingCharacters(in: .whitespaces)
        var bodies: [URL: String] = [:]
        if !q.isEmpty {
            for e in scanForWindow().flatMap(\.entries) {
                if let t = try? String(contentsOf: e.url, encoding: .utf8) { bodies[e.url] = t.lowercased() }
            }
        }
        // 자리 번호는 화면에 보이는 목록 기준이다. 필터를 무시하고 세면 다른 줄의 오디오를 튼다.
        let days = libraryFiltered(scanForWindow(), filter: q,
                                   onlyKind: state.digestOnly ? .digest : nil, content: bodies)
        guard let d = days.first(where: { $0.day == day }), i < d.entries.count else { return nil }
        return d.entries[i]
    }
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
            let start = e.time.flatMap(transcriptStartSeconds)
            // 자막은 시작 시각이 있어야 만들 수 있다. 못 만들 형식이면 그 이유를 말하고 멈춘다 —
            // 조용히 빈 파일을 쓰는 것이 제일 나쁘다.
            if let issue = transcriptExportIssue(text, format: fmt) {
                let a = NSAlert()
                a.messageText = "내보내지 못했습니다"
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
        for url in [e.url, e.summaryURL, e.audioURL].compactMap({ $0 }) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        reload()
    }

    private func entryByKey(_ key: String) -> LibraryEntry? {
        guard let sep = key.lastIndex(of: "~"), let i = Int(key[key.index(after: sep)...]) else { return nil }
        let day = String(key[key.startIndex..<sep])
        guard let d = scanForWindow().first(where: { $0.day == day }), i < d.entries.count else { return nil }
        return d.entries[i]
    }
}
