import AppKit
import WebKit

// MARK: - the detail document as local HTML (DESIGN-webview-ui.md)

/// Where a navigation may go. Pure — the delegate just executes the verdict. The webview must
/// never touch the network (DESIGN-webview-ui.md §2).
enum WebNavDecision: Equatable {
    case allowLocal      // file: inside the bundle or the user's data folders
    case openExternally  // hand to NSWorkspace (default browser / mail / obsidian)
    case appEvent        // macrec-seek:/macrec-check:// — routed back into the app
    case deny
}

func webNavigationDecision(scheme: String?, fileInAllowedRoot: Bool) -> WebNavDecision {
    switch scheme?.lowercased() {
    // In an allowed root the webview may load it in place; a DOCUMENT's own file link (no base to
    // navigate to) hands off to the system — the text view's behavior, and never a dead anchor.
    case "file": return fileInAllowedRoot ? .allowLocal : .openExternally
    case "about": return .allowLocal            // loadHTMLString's initial about:blank
    case "http", "https", "mailto", "obsidian": return .openExternally
    case "macrec-seek", "macrec-check": return .appEvent   // the renderer minted it; the app consumes it
    default: return .deny
    }
}

enum WebDetail {
    /// Design tokens + document styles, inlined into the page: one file, no bundle resources, so
    /// both builds stay identical. Warm paper + ink, amber accent, readable measure, both appearances.
    static let css = """
    :root {
      color-scheme: light dark;
      --paper: #F7F3EA; --ink: #201C16; --muted: #6E675C; --faint: #96897A;
      --accent: #85601F; --rule: rgba(60, 50, 30, 0.24); --card: rgba(60, 50, 30, 0.10);
    }
    @media (prefers-color-scheme: dark) {
      :root { --paper: #24221D; --ink: #E9E4DB; --muted: #A79E90; --faint: #7D7568;
              --accent: #D2A055; --rule: rgba(233, 228, 219, 0.20); --card: rgba(233, 228, 219, 0.09); }
    }
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html { background: var(--paper); }
    body {
      font: 15px/1.6 -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", sans-serif;
      color: var(--ink); max-width: 42.5em; margin-inline: auto;
      padding: 40px 36px 64px;
      -webkit-font-smoothing: antialiased; overflow-wrap: break-word;
      word-break: keep-all;   /* Korean wraps at 어절 boundaries, never mid-word */
    }
    h1 { font-size: 2.1em; font-weight: 700; letter-spacing: -0.015em; margin: 0 0 0.65em; }
    h2 { font-size: 1.25em; font-weight: 650; letter-spacing: -0.01em; margin: 1.7em 0 0.6em;
         display: inline-block; border-bottom: 2px solid var(--accent); padding-bottom: 0.15em; }
    h3 { font-size: 1.05em; font-weight: 600; margin: 1.4em 0 0.4em; }
    p, ul, ol { margin-bottom: 0.7em; }
    ul, ol { padding-left: 1.4em; }
    ul, ul ul { list-style-type: disc; }
    li::marker { color: var(--muted); }
    li { margin: 0.22em 0; }
    li > ul, li > ol { margin: 0.22em 0 0; }
    a { color: var(--ink); text-decoration: underline; text-decoration-color: var(--accent);
        text-underline-offset: 2.5px; text-decoration-thickness: 1px; }
    blockquote { color: var(--muted); border-left: 2.5px solid var(--rule);
                 padding-left: 0.9em; margin-bottom: 0.9em; }
    blockquote.note { display: block; border-left: none; font-size: 0.92em;
                      background: var(--card); border-radius: 8px;
                      padding: 0.6em 0.85em 0.6em calc(0.85em + 1.15em); text-indent: -1.15em;
                      margin-bottom: 1.1em; }
    blockquote.note::before { content: "✦ "; color: var(--accent); }
    dl.meta { display: flex; flex-wrap: wrap; column-gap: 1.4em; row-gap: 0.55em; margin: 0 0 1.5em; }
    dl.meta > div { flex: 1 1 12em; min-width: 0; }
    dl.meta + h2 { margin-top: 1.1em; }
    dl.meta dt { color: var(--muted); font-size: 0.74em; font-weight: 650;
                 text-transform: uppercase; letter-spacing: 0.06em; padding-top: 0.28em; }
    dl.meta dd { margin: 0; }
    code { font: 0.9em ui-monospace, "SF Mono", Menlo, monospace;
           background: var(--card); border-radius: 4px; padding: 0.12em 0.36em;
           -webkit-box-decoration-break: clone; box-decoration-break: clone; }
    pre { background: var(--card); border-radius: 8px; padding: 0.8em 1em; margin: 0.9em 0;
          white-space: pre-wrap; overflow-wrap: anywhere; overflow-x: hidden; }
    pre code { background: none; padding: 0; }
    hr { border: 0; border-top: 1px solid var(--rule); margin: 1.4em 0; }
    table { border-collapse: separate; border-spacing: 0; margin: 0.4em 0 1em; }
    th { text-align: left; font-weight: 650; font-size: 0.92em;
         border-bottom: 1.5px solid var(--accent); padding: 0.35em 1.4em 0.35em 0; }
    td { border-bottom: 1px solid var(--rule); padding: 0.42em 1.4em 0.42em 0; font-size: 0.92em; }
    ul.tasks { list-style: none; padding-left: 0.2em; }
    ul.tasks li { padding-left: 1.55em; position: relative; }
    ul.tasks a.box {
      position: absolute; left: 0; top: 0.28em; width: 1em; height: 1em;
      border: 1.5px solid var(--faint); border-radius: 4px; text-decoration: none;
    }
    ul.tasks li.done { color: var(--muted); text-decoration: line-through;
                       text-decoration-color: var(--faint); text-decoration-thickness: 1px; }
    ul.tasks li.done a.box {
      background: var(--accent); border-color: var(--accent);
    }
    ul.tasks li.done a.box::after {
      content: "✓"; color: var(--paper); font-size: 0.72em; line-height: 1.5;
      display: block; text-align: center;
    }
    .say { display: grid; grid-template-columns: max-content max-content 1fr; column-gap: 0.7em;
           align-items: baseline; margin-bottom: 0.35em; }
    .stamp { font: 0.84em ui-monospace, "SF Mono", Menlo, monospace; color: var(--muted);
             font-variant-numeric: tabular-nums; white-space: nowrap; }
    a.stamp { text-decoration: none; cursor: pointer; }
    .who { font-weight: 600; min-width: 3.2em; }
    .say .text { min-width: 0; }
    em { font-style: normal; text-decoration: underline dotted var(--accent);
         text-underline-offset: 3px; }  /* CJK has no italic face — a shear reads as a font bug */
    """

    /// The spike's markdown → HTML body. Escapes source HTML first (pasted content can never
    /// inject markup or reference a remote resource — the §2 contract), then renders the subset
    /// the snapshot fixture exercises.
    static func renderBody(_ md: String, transcriptStart: Int? = nil, baseURL: URL? = nil) -> String {
        // The shared cap: a megabyte file renders as escaped plain text, never styled.
        guard md.count <= MarkdownRules.renderCap else { return "<pre>" + esc(md) + "</pre>" }
        var out: [String] = []
        var listStack: [String] = []   // open list tags: "ul" | "ol" | "tasks"
        var inFence = false
        var sawSection = false         // head-of-document treatments end at the first ## section
        var fenceBuf: [String] = []
        // CRLF and bare CR both normalize: "\r\n" is ONE Swift grapheme, so probing for "\r" alone
        // misses a pure-CRLF file — do the pair first, then any survivors.
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var i = 0

        func closeLists(to depth: Int = 0) {
            while listStack.count > depth {
                let t = listStack.removeLast()
                out.append(t == "ol" ? "</ol>" : "</ul>")
            }
        }
        func openList(_ tag: String, cls: String? = nil) {
            out.append(tag == "ol" ? "<ol>" : (cls.map { "<ul class=\"\($0)\">" } ?? "<ul>"))
            listStack.append(cls ?? tag)
        }

        while i < lines.count {
            let raw = lines[i]
            i += 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inFence {
                    out.append("<pre><code>" + fenceBuf.joined(separator: "\n") + "</code></pre>")
                    fenceBuf = []
                }
                inFence.toggle()
                continue
            }
            if inFence { fenceBuf.append(esc(raw)); continue }
            if line.isEmpty { closeLists(); continue }
            if line.count >= 3, ["-", "*", "_"].contains(where: { Set(line) == Set([Character($0)]) }) {
                closeLists()
                out.append("<hr>")
                continue
            }
            if let h = headingLevel(line) {
                closeLists()
                if h >= 2 { sawSection = true }
                out.append("<h\(h)>" + inline(String(line.dropFirst(h + 1)), baseURL: baseURL) + "</h\(h)>")
                continue
            }
            if line.hasPrefix("> ") || line == ">" {
                closeLists()
                // Before the first section, a quote is the summarizer's own preamble — a callout
                // chip, not "someone being quoted" (design round 1: semantic false cognate).
                let cls = sawSection ? "" : " class=\"note\""
                out.append("<blockquote\(cls)>" + inline(String(line.dropFirst(line == ">" ? 1 : 2)), baseURL: baseURL) + "</blockquote>")
                continue
            }
            // Transcript stamp line: "[HH:MM:SS] Speaker: text" — stamp/speaker/text columns.
            // The SAME parser the seek path uses judges validity: [99:99:99] is prose.
            if let parsed = transcriptLineStamp(line) {
                closeLists()
                let stampText = String(line.prefix(parsed.length))
                // Same mint as the NSTextView path: offset from the SHARED pure functions, so a
                // clicked stamp seeks identically on either surface. No audio start → plain text.
                let stamp: String
                if let start = transcriptStart,
                   let link = macrecSeekLink(offsetSeconds: transcriptSeekOffset(
                       lineSeconds: parsed.clockSeconds, startSeconds: start)) {
                    stamp = "<a class=\"stamp\" href=\"\(link.absoluteString)\" title=\"Play from here\">"
                        + esc(stampText) + "</a>"
                } else {
                    stamp = "<span class=\"stamp\">" + esc(stampText) + "</span>"
                }
                var rest = String(line.dropFirst(parsed.length)).trimmingCharacters(in: .whitespaces)
                var who = ""
                if let w = rest.range(of: #"^\S{1,12}:"#, options: .regularExpression) {
                    who = String(rest[w].dropLast())
                    rest = String(rest[w.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
                out.append("<div class=\"say\">" + stamp
                    + "<span class=\"who\">" + inline(who, baseURL: baseURL) + "</span>"
                    + "<span class=\"text\">" + inline(rest, baseURL: baseURL) + "</span></div>")
                continue
            }
            // Pipe table: a |-row becomes one only when the NEXT line is a separator with a MATCHING
            // cell count (MarkdownRules' gate, shared with the exporters — prose with a stray
            // "|" never turns into a grid).
            // Ragged body rows pad/truncate to the header's width.
            if line.contains("|"), i < lines.count,
               MarkdownRules.isTableSeparator(lines[i].trimmingCharacters(in: .whitespaces)),
               MarkdownRules.parseTableRow(lines[i].trimmingCharacters(in: .whitespaces)).count == MarkdownRules.parseTableRow(line).count {
                closeLists()
                let width = MarkdownRules.parseTableRow(line).count
                var html = "<table><tr>" + MarkdownRules.parseTableRow(line).map { "<th>\(inline($0, baseURL: baseURL))</th>" }.joined() + "</tr>"
                i += 1   // skip separator
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.contains("|"), !t.isEmpty else { break }
                    var row = MarkdownRules.parseTableRow(t)
                    row = row.count < width ? row + Array(repeating: "", count: width - row.count)
                        : Array(row.prefix(width))
                    html += "<tr>" + row.map { "<td>\(inline($0, baseURL: baseURL))</td>" }.joined() + "</tr>"
                    i += 1
                }
                out.append(html + "</table>")
                continue
            }
            if let item = listItem(raw) {
                // The summarizer's head block — consecutive "Label: value" bullets before any
                // section — is metadata, not content: render a key-value cluster (design round 1).
                if !sawSection, listStack.isEmpty, !item.ordered, item.level == 0,
                   taskBox(item.text) == nil, let pairs = metaRun(startingAt: i - 1, lines: lines) {
                    out.append("<dl class=\"meta\">" + pairs.map {
                        "<div><dt>\(inline($0.0, baseURL: baseURL))</dt><dd>\(metaValue($0.1, baseURL: baseURL))</dd></div>"
                    }.joined() + "</dl>")
                    i = i - 1 + pairs.count
                    continue
                }
                if let box = taskBox(item.text) {
                    if listStack.last != "tasks" { closeLists(); openList("ul", cls: "tasks") }
                    let srcLine = i - 1   // the toggler edits THIS source line (checkboxLineIndex)
                    out.append("<li class=\"\(box.checked ? "done" : "open")\">"
                        + "<a class=\"box\" href=\"macrec-check://\(srcLine)\" aria-label=\"toggle\"></a>"
                        + inline(box.text, baseURL: baseURL) + "</li>")
                    continue
                }
                let want = item.level + 1
                let desired = item.ordered ? "ol" : "ul"
                if listStack.count > want { closeLists(to: want) }
                // A type change at the same depth (bullets → numbered) closes and reopens the level —
                // without this, "1. numbered" lands as a <li> inside the previous <ul>.
                if listStack.count == want, listStack.last != desired { closeLists(to: want - 1) }
                while listStack.count < want { openList(desired) }
                out.append("<li>" + inline(item.text, baseURL: baseURL) + "</li>")
                continue
            }
            // 목록 항목의 이어지는 줄. 요약은 한 줄에 다 안 들어가면 들여쓴 다음 줄로 넘어가는데,
            // 그 줄을 문단으로 떼어내면 불릿 밖으로 튀어나와 왼쪽 끝에 홀로 앉는다 — 실제 요약을
            // 렌더해서 눈으로 잡은 결함이다. 들여쓴 줄만 이어붙인다: 들여쓰지 않은 줄은 목록이
            // 끝나고 시작된 새 문단이다.
            if !listStack.isEmpty, raw.hasPrefix(" "), let last = out.last, last.hasSuffix("</li>") {
                out[out.count - 1] = String(last.dropLast(5)) + " " + inline(line, baseURL: baseURL) + "</li>"
                continue
            }
            closeLists()
            out.append("<p>" + inline(line, baseURL: baseURL) + "</p>")
        }
        closeLists()
        return out.joined(separator: "\n")
    }

    static func page(_ md: String, transcriptStart: Int? = nil, baseURL: URL? = nil) -> String {
        // CSP: no network, ever (§2). Inline style is the spike's own; everything else is denied.
        "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline';\">"
            + "<style>\(css)</style>\n" + renderBody(md, transcriptStart: transcriptStart, baseURL: baseURL)
    }

    // MARK: parsing helpers

    /// Reverses esc() — the inline regexes run over ESCAPED text, so a captured URL must come back
    /// to its real characters before URL parsing (or "&amp;" lands in the link and a crafted quote
    /// sneaks past as a legal URL character). "&amp;" last, or the others un-escape twice.
    private static func unesc(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func esc(_ s: String) -> String {
        // Quotes included: link/image destinations land inside href="…" attributes, and an
        // unescaped quote in a crafted URL breaks out of the attribute (review P0 — CSP blocks
        // scripts, but a style-spoofed reading surface is still a lie on screen).
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func headingLevel(_ s: String) -> Int? {
        let h = s.prefix(while: { $0 == "#" }).count
        return (h >= 1 && h <= 6 && s.dropFirst(h).first == " ") ? h : nil
    }

    private static func listItem(_ raw: String) -> (level: Int, ordered: Bool, text: String)? {
        let spaces = raw.prefix(while: { $0 == " " }).count
        let rest = String(raw.dropFirst(spaces))
        if rest.count >= 2, "-*+".contains(rest.first!), rest.dropFirst().first == " " {
            return (spaces / 2, false, String(rest.dropFirst(2)))
        }
        let digits = rest.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 3 {
            let after = rest.dropFirst(digits.count)
            if after.first == "." || after.first == ")", after.dropFirst().first == " " {
                return (spaces / 2, true, String(after.dropFirst(2)))
            }
        }
        return nil
    }

    /// Meta values are art-directed like their labels: a bare URL keeps its link but shows
    /// "example.com/page", not the scheme (design round 2 — the last untouched string).
    static func metaValue(_ s: String, baseURL: URL? = nil) -> String {
        let html = inline(s, baseURL: baseURL)
        guard let rx = try? NSRegularExpression(pattern: "(<a href=\"[^\"]+\">)https?://") else { return html }
        let ns = html as NSString
        return rx.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: ns.length),
                                           withTemplate: "$1")
    }

    /// The document-head metadata run: EVERY consecutive plain bullet must split as a short
    /// "Label: value" or the whole run stays a real list. Two pairs minimum — one lone pair is
    /// more likely a sentence with a colon. Pure.
    static func metaRun(startingAt idx: Int, lines: [String]) -> [(String, String)]? {
        var pairs: [(String, String)] = []
        var j = idx
        while j < lines.count, let it = listItem(lines[j]), it.level == 0, !it.ordered,
              taskBox(it.text) == nil {
            guard let c = it.text.range(of: ": "),
                  it.text.distance(from: it.text.startIndex, to: c.lowerBound) <= 14
            else { return nil }
            pairs.append((String(it.text[..<c.lowerBound]), String(it.text[c.upperBound...])))
            j += 1
        }
        return pairs.count >= 2 ? pairs : nil
    }

    private static func taskBox(_ s: String) -> (checked: Bool, text: String)? {
        if s.hasPrefix("[ ] ") { return (false, String(s.dropFirst(4))) }
        if s.hasPrefix("[x] ") || s.hasPrefix("[X] ") { return (true, String(s.dropFirst(4))) }
        return nil
    }

    /// Inline styling on an ESCAPED line: code span, [text](url), **bold**, *italic*, bare URL.
    static func inline(_ s: String, baseURL: URL? = nil) -> String {
        // The shared guard, same constant: pathological bracket floods backtrack
        // quadratically, and no real document has a 4k-char LINE that needs styling.
        guard (s as NSString).length <= MarkdownRules.inlineLineCap else { return esc(s) }
        var t = esc(s)
        t = regex(t, #"`([^`]+)`"#) { "<code>\($0[0])</code>" }
        t = regex(t, #"\[([^\]]+)\]\(((?:[^()\s]|\([^()\s]*\))+)\)"#) { m in
            // The SAME resolver the text view uses: scheme allowlist plus relative-to-the-document
            // resolution (§4) — without it a summary's [recording](x.wav) died as plain text here
            // while the text view opened it. Document CONTENT may still only mint OUTWARD links:
            // app events are the renderer's own to mint, or a pasted [x](macrec-check://12) could
            // flip the document's own lines on a click.
            guard let url = MarkdownRules.resolveLink(unesc(m[1]), baseURL: baseURL) else { return m[0] }
            switch webNavigationDecision(scheme: url.scheme, fileInAllowedRoot: false) {
            case .openExternally: return "<a href=\"\(esc(url.absoluteString))\">\(m[0])</a>"
            case .allowLocal, .appEvent, .deny: return m[0]
            }
        }
        t = regex(t, #"\*\*([^*]+)\*\*"#) { "<strong>\($0[0])</strong>" }
        t = regex(t, #"(?<![\w*])\*([^*]+)\*(?![\w*])"#) { "<em>\($0[0])</em>" }
        t = regex(t, #"(?<!["=\w])(https?://[A-Za-z0-9\-._~:/?#@!$&'+,;=%]+)"#) { m in
            // Sentence punctuation glued to a bare URL stays prose (Korean particles never ride along).
            var url = m[0]
            var trailing = ""
            while let last = url.last, ".,;:!?".contains(last) {
                trailing = String(last) + trailing
                url.removeLast()
            }
            return "<a href=\"\(url)\">\(url)</a>" + trailing
        }
        return t
    }

    private static func regex(_ s: String, _ pattern: String, _ replace: ([String]) -> String) -> String {
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var pos = 0
        for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
            var groups: [String] = []
            for g in 1..<m.numberOfRanges where m.range(at: g).location != NSNotFound {
                groups.append(ns.substring(with: m.range(at: g)))
            }
            out += replace(groups)
            pos = m.range.location + m.range.length
        }
        out += ns.substring(from: pos)
        return out
    }
}

// MARK: - offscreen WKWebView snapshot harness (the W0 risk under test)

final class WebSpikeRenderer: NSObject, WKNavigationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!
    private var completion: ((NSImage?) -> Void)?

    /// Renders `html` at `size` in an offscreen borderless window and snapshots it.
    /// Async — pump the run loop until the callback fires.
    func render(html: String, size: NSSize, appearance: NSAppearance.Name, done: @escaping (NSImage?) -> Void) {
        completion = done
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        // Far offscreen (borderless windows are not constrained onto a screen), never activated.
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        let conf = WKWebViewConfiguration()
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: conf)
        web.navigationDelegate = self
        window.contentView = web
        window.orderFrontRegardless()
        web.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        // One extra beat lets layout/paint settle before the snapshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            let cfg = WKSnapshotConfiguration()
            webView.takeSnapshot(with: cfg) { image, _ in
                self?.window.orderOut(nil)
                self?.completion?(image)
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        switch webNavigationDecision(scheme: action.request.url?.scheme, fileInAllowedRoot: true) {
        case .allowLocal: decisionHandler(.allow)
        case .openExternally, .appEvent, .deny: decisionHandler(.cancel)   // the spike routes nowhere
        }
    }
}

/// Does this row have a document to read? Everything that does renders web; an audio-only row
/// has none and gets the plain message pane instead.
func libraryRowHasDocument(kind: LibraryEntry.Kind) -> Bool {
    kind != .audio
}

/// The Library detail's web surface (W1: Summary only).
final class DetailWebView: WKWebView, WKNavigationDelegate {
    /// seek/checkbox events minted by the renderer, handed back to the hosting window.
    var onAppLink: ((URL) -> Void)?
    /// A link no installed app would open — silence at the click is the bug this reports.
    var onOpenFailed: ((URL) -> Void)?
    /// True once the CURRENT navigation finished — the snapshot composite waits on this.
    private(set) var isLoaded = false
    private var current: WKNavigation?
    /// What the window last handed this view — the DOM itself is out of process.
    private(set) var lastHTML = ""

    init() {
        super.init(frame: .zero, configuration: WKWebViewConfiguration())
        navigationDelegate = self
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("nib-less") }

    func show(markdown: String, transcriptStart: Int? = nil, baseURL: URL? = nil) {
        isLoaded = false
        lastHTML = WebDetail.page(markdown, transcriptStart: transcriptStart, baseURL: baseURL)
        // baseURL stays nil: the page must never resolve or fetch anything itself (§2). Document
        // links are resolved to absolute URLs at RENDER time instead.
        current = loadHTMLString(WebDetail.page(markdown, transcriptStart: transcriptStart,
                                                baseURL: baseURL), baseURL: nil)
    }

    /// A fast Summary→Transcript flip must not let the old page's finish green-light a snapshot.
    func webView(_: WKWebView, didFinish nav: WKNavigation!) {
        guard nav === current else { return }
        isLoaded = true
    }

    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // W1 loads documents via loadHTMLString (no file base): local files are not reachable yet,
        // so fileInAllowedRoot is false until W2 wires baseURL + the data-folder allowlist.
        switch webNavigationDecision(scheme: action.request.url?.scheme, fileInAllowedRoot: false) {
        case .allowLocal:
            decisionHandler(.allow)
        case .openExternally:
            if let u = action.request.url, !NSWorkspace.shared.open(u) { onOpenFailed?(u) }
            decisionHandler(.cancel)
        case .appEvent:
            if let u = action.request.url { onAppLink?(u) }
            decisionHandler(.cancel)
        case .deny:
            decisionHandler(.cancel)
        }
    }
}
