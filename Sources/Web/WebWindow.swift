import AppKit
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
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            v.topAnchor.constraint(equalTo: content.topAnchor),
            v.bottomAnchor.constraint(equalTo: content.bottomAnchor),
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
