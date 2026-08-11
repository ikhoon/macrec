import Foundation

// MARK: - the whole window, as one page (see DESIGN-web-window.md)

/// The window is a single WKWebView. This builds the page it shows: rail, list, document.
///
/// The values here are NOT open for re-invention — they were chosen by rendering candidates side by
/// side and picking one, and DESIGN-web-window.md records both the choice and what was rejected.
/// Colour is deliberately absent: emphasis is brightness. The ground is lifted off pure black because
/// white strokes on #000 halate, so the same text reads sharper on a slightly raised ground.
enum WebChrome {
    static let tokens = """
    :root{
      --bg:#17171A; --rail:#111114; --doc:#141417; --line:#2E2E34; --seg:#1F1F23;
      --tx:#FBFBFC; --tx2:#E2E2E7; --tm:#C4C4CC; --dim:#95959E;
      --sig:#FFFFFF; --sigbg:#33333A; --sel:#26262B; --wave:#3A3A41;
      --warn:#E8B45C; --bad:#E8705C;
    }
    """

    /// One stylesheet for the whole window. Inlined — the page loads no resource, ever (CSP
    /// `default-src 'none'`), so there is nothing to fetch and nothing that can be blocked silently.
    static let css = tokens + """
    *{margin:0;padding:0;box-sizing:border-box}
    html,body{height:100%;overflow:hidden}
    body{
      background:var(--bg); color:var(--tx2);
      font:13px/1.55 -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo",sans-serif;
      -webkit-font-smoothing:antialiased; word-break:keep-all;
      display:grid; grid-template-columns:60px 282px 1fr;
    }
    ::-webkit-scrollbar{width:9px;height:9px}
    ::-webkit-scrollbar-thumb{background:#3A3A41;border-radius:5px;border:2px solid transparent;background-clip:content-box}
    ::-webkit-scrollbar-track{background:transparent}
    a{color:inherit;text-decoration:none}
    :focus-visible{outline:2px solid var(--sig);outline-offset:1px;border-radius:4px}

    /* ---- rail ---- */
    .rail{background:var(--rail);border-right:1px solid var(--line);display:flex;flex-direction:column;
          align-items:center;padding-top:34px}
    .nav{width:40px;height:40px;display:flex;align-items:center;justify-content:center;border-radius:8px;
         color:var(--dim);margin-bottom:8px;cursor:default}
    .nav:hover{background:#1E1E22;color:var(--tm)}
    .nav.on{background:var(--sigbg);color:var(--sig)}
    .railfoot{margin-top:auto;padding-bottom:18px;display:flex;flex-direction:column;align-items:center;gap:6px}
    .rdot{width:8px;height:8px;border-radius:50%;background:var(--sig);box-shadow:0 0 0 3px var(--sigbg)}
    .rdot.off{background:var(--dim);box-shadow:0 0 0 3px #232327}
    .rdot.warn{background:var(--warn);box-shadow:0 0 0 3px #2A2318}
    @media (prefers-reduced-motion:no-preference){ .rdot:not(.off):not(.warn){animation:br 2s ease-in-out infinite} }
    @keyframes br{50%{opacity:.35}}

    /* ---- list ---- */
    .list{background:var(--bg);border-right:1px solid var(--line);display:flex;flex-direction:column;min-width:0}
    .lhead{display:flex;gap:8px;padding:34px 15px 11px;border-bottom:1px solid var(--line);flex:none}
    .seg{display:inline-flex;border-radius:7px;overflow:hidden;font-size:12px;background:var(--seg)}
    .seg a{padding:5px 10px;display:flex;align-items:center;color:var(--dim);cursor:default}
    .seg a.on{background:var(--sigbg);color:var(--sig);font-weight:600}
    .rows{overflow-y:auto;flex:1;min-height:0;padding-bottom:12px}
    .day{font:600 10.5px/1 ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.1em;
         padding:15px 17px 7px;color:var(--dim);position:sticky;top:0;background:var(--bg)}
    .row{display:flex;align-items:baseline;gap:10px;padding:7px 17px;min-width:0;cursor:default;
         border-left:2px solid transparent}
    .row:hover{background:#1D1D21}
    .row .t{color:var(--tm);font:11.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;
            font-variant-numeric:tabular-nums;flex:none}
    .row .n{color:var(--tx2);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .row.on{background:var(--sel);border-left-color:var(--sig)}
    .row.on .n{color:var(--tx)} .row.on .t{color:var(--sig)}
    .empty{padding:40px 20px;text-align:center;color:var(--dim);font-size:12.5px}

    /* ---- document ---- */
    .doc{background:var(--doc);overflow-y:auto;min-width:0;padding:34px 34px 60px}
    .doc h1{font-size:25px;font-weight:640;letter-spacing:-.02em;color:var(--tx);margin-bottom:13px;
            word-break:normal;text-wrap:balance}
    .doc h2{font-size:12.5px;font-weight:700;letter-spacing:.08em;color:var(--tx);margin:22px 0 8px}
    .doc h3{font-size:14px;font-weight:640;color:var(--tx);margin:16px 0 6px}
    .doc p{margin-bottom:.65em}
    .doc ul,.doc ol{margin:0 0 .7em 1.35em}
    .doc li{margin:.2em 0}
    .doc li::marker{color:var(--dim)}
    .doc code{font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace;background:#1E1E23;
              padding:1px 5px;border-radius:4px;color:var(--tm)}
    .doc pre{background:#101013;border:1px solid var(--line);border-radius:7px;padding:11px 13px;
             overflow-x:auto;margin-bottom:.8em}
    .doc pre code{background:none;padding:0}
    .doc blockquote{color:var(--tm);border-left:2px solid var(--line);padding-left:.9em;margin-bottom:.8em}
    .doc a{text-decoration:underline;text-decoration-color:var(--dim);text-underline-offset:2.5px}
    .doc table{border-collapse:collapse;margin-bottom:.9em;font-size:12.5px}
    .doc th,.doc td{text-align:left;padding:5px 14px 5px 0;border-bottom:1px solid var(--line)}
    .doc th{color:var(--tx);font-weight:640}
    .wave{display:flex;align-items:flex-end;gap:2px;height:24px;margin-bottom:17px}
    .wave i{width:3px;border-radius:1px;background:var(--wave)}
    .wave i.hot{background:var(--sig)}
    .meta{display:flex;gap:18px;flex-wrap:wrap;font-size:12px;margin-bottom:18px}
    .meta b{display:block;font-size:10.5px;letter-spacing:.09em;color:var(--dim);font-weight:600;margin-bottom:2px}
    .meta span span{color:var(--tm);font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace}
    .say{display:grid;grid-template-columns:max-content max-content 1fr;gap:0 12px;padding:4px 8px;
         margin:0 -8px;border-radius:5px;border-left:2px solid transparent}
    .say .ts{font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--dim);
             font-variant-numeric:tabular-nums}
    .say .who{font-weight:650;font-size:12px;color:var(--tm)}
    .say.now{background:var(--sel);border-left-color:var(--sig)}
    .say.now .ts{color:var(--sig)} .say.now .tx{color:var(--tx)}
    .blank{display:flex;height:100%;align-items:center;justify-content:center;color:var(--dim);font-size:13px}
    """

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    // MARK: pieces

    /// The three destinations. Icon-only at 60pt — the labels live in the tooltip, because the rail's
    /// job is to be permanent and quiet, not to be read.
    static func rail(section: String, capture: (title: String, level: String)?) -> String {
        let items = [("live", "라이브 자막", icon.wave), ("library", "라이브러리", icon.stack),
                     ("status", "상태", icon.pulse)]
        let navs = items.map { id, label, svg in
            "<a class=\"nav\(section == id ? " on" : "")\" href=\"macrec-go:\(id)\" title=\"\(esc(label))\" "
                + "aria-label=\"\(esc(label))\">\(svg)</a>"
        }.joined()
        var foot = ""
        if let capture {
            foot = "<div class=\"railfoot\"><span class=\"rdot \(capture.level)\" title=\"\(esc(capture.title))\"></span></div>"
        }
        return "<nav class=\"rail\">\(navs)\(foot)</nav>"
    }

    /// List/Month are icons (the calendar convention); All/Digest stays text — "All" has no picture,
    /// and a funnel-and-star pair is a button you have to click to understand. Decided with the user.
    static func listHeader(monthMode: Bool, digestOnly: Bool) -> String {
        """
        <div class="lhead">
          <span class="seg">
            <a class="\(monthMode ? "" : "on")" href="macrec-view:list" title="목록" aria-label="목록">\(icon.rows)</a>
            <a class="\(monthMode ? "on" : "")" href="macrec-view:month" title="월" aria-label="월">\(icon.cal)</a>
          </span>
          <span class="seg">
            <a class="\(digestOnly ? "" : "on")" href="macrec-scope:all">전체</a>
            <a class="\(digestOnly ? "on" : "")" href="macrec-scope:digest">요약</a>
          </span>
        </div>
        """
    }

    enum icon {
        static let wave = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3 7v4M6.5 4.5v9M10 6v6M13.5 8v2"/></svg>"#
        static let stack = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="2.5" y="4.5" width="13" height="10" rx="2"/><path d="M5 7.5h8M5 10.5h5"/></svg>"#
        static let pulse = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 9.5h3l2-4 2.5 8 2-4h3.5"/></svg>"#
        static let rows = #"<svg width="15" height="15" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M3 5h12M3 9h12M3 13h8"/></svg>"#
        static let cal = #"<svg width="15" height="15" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.7"><rect x="2.5" y="3.5" width="13" height="11" rx="1.8"/><path d="M2.5 7h13M6.5 2.5v2M11.5 2.5v2"/></svg>"#
    }
}

// MARK: - list + page

extension WebChrome {
    /// One day band and its rows. The time takes tabular figures and drops to the label brightness so
    /// the TITLE is what you scan — looking for a meeting means looking for its name.
    static func listRows(_ days: [LibraryDay], selected: URL?, today: String, yesterday: String) -> String {
        guard !days.isEmpty else { return "<div class=\"empty\">아직 아무것도 없습니다.<br>회의가 녹음되면 여기에 쌓입니다.</div>" }
        var out = "<div class=\"rows\">"
        for day in days {
            out += "<div class=\"day\">" + esc(libraryDayLabel(day: day.day, today: today, yesterday: yesterday)) + "</div>"
            for e in day.entries {
                let spec = libraryRowSpec(e)
                let on = selected == e.url ? " on" : ""
                let time = e.time ?? "—"
                // The row's own title, not the spec text: the spec prefixes the time, which now has
                // its own column.
                let name = e.kind == .digest ? "일간 다이제스트" : (e.title ?? "(제목 없음)")
                out += "<a class=\"row\(on)\" href=\"macrec-open:\(esc(e.url.absoluteString))\" title=\"\(esc(spec.text))\">"
                    + "<span class=\"t\">\(esc(time))</span><span class=\"n\">\(esc(name))</span></a>"
            }
        }
        return out + "</div>"
    }

    /// A fixed 34pt strip at the top of every column is the window's drag region — the title bar is
    /// hidden, so without it the window cannot be moved by its own chrome. It lives in the CSS padding
    /// of .rail/.lhead/.doc rather than as a spacer element, which HTML has no reason to carry.
    static func page(rail railHTML: String, list listHTML: String, doc docHTML: String) -> String {
        "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline';\">"
            + "<meta name=\"color-scheme\" content=\"dark\">"
            + "<style>\(css)</style>\n"
            + railHTML
            + "<section class=\"list\">\(listHTML)</section>"
            + "<main class=\"doc\">\(docHTML)</main>"
    }

    /// The whole window for a Library selection. `body` is already-rendered document HTML.
    static func libraryPage(days: [LibraryDay], selected: LibraryEntry?, body: String?,
                            today: String, yesterday: String,
                            capture: (title: String, level: String)?,
                            monthMode: Bool = false, digestOnly: Bool = false) -> String
    {
        let doc = body ?? "<div class=\"blank\">왼쪽에서 하나 고르세요.</div>"
        return page(rail: rail(section: "library", capture: capture),
                    list: listHeader(monthMode: monthMode, digestOnly: digestOnly)
                        + listRows(days, selected: selected?.url, today: today, yesterday: yesterday),
                    doc: doc)
    }
}
