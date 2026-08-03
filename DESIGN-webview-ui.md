# macrec — content surfaces move to local HTML (WKWebView)

**Decision.** The Library detail documents — summary, transcript, digest — render as **local HTML in a `WKWebView`**, styled by a
bundled CSS design system. The native AppKit shell stays: window chrome, sidebar, list, header row, player bar, Settings, tray,
and the whole audio/pipeline engine. This is **not** an Electron move and not a webapp; it is swapping the typesetting medium of
the document pane, nothing else. Migration is staged in small PRs, detail pane first.

Companion docs: `DESIGN-main-window.md` owns window structure and color; `VISION.md` owns the local-first product wedge. This doc
supersedes only the *detail-pane rendering* half of `DESIGN-main-window.md` (§6 "Detail = card stack", PR 7): the constrained
measure, card spacing, and hidden-syntax rendering land as CSS instead of `NSTextView` attributes.

---

## 1. Why — the problem, measured against today's code

- The product's core surface is a **document**, and we typeset it by hand. `MarkdownRender.swift` is a 383-line
  markdown → `NSAttributedString` engine; `LibraryWindow.swift` is ~2,400 lines of hand-rolled AppKit around it.
- Real renders (`library-snapshot`, 2026-07) show where that ceiling sits: the detail text runs at an **unbounded measure** on
  wide windows, typography reads as a generic markdown preview, and every spacing decision is a bespoke point value in Swift
  (recent commits literally tune a nav pill by 2pt and measure the window "in numbers, not eyeballs").
- **Iteration cost is the real bottleneck.** A visual tweak costs swiftc build + install + snapshot + look; the repo needed a
  3→3→2 designer-review cadence (CLAUDE.md) because single passes kept missing visual failure. In CSS the same loop is
  edit + reload, and the strongest available design tooling (design-token systems, typography defaults, review skills) all
  target HTML/CSS. AppKit gives controls, not opinions; for *documents*, the web engine embeds thirty years of opinions.
- Document features we keep hand-building — tables, task checkboxes, code fences, readable measure, print/export styling —
  are native primitives of HTML/CSS.

What stays native, deliberately: everything that is not a document. Lists, sidebar, search, toolbar controls, the player, and
Settings are *forms and chrome* — AppKit is the platform idiom there and the current Settings pane is already the app's
strongest surface. Live Captions keeps its proven `NSTextView` streaming path (append-incremental) for now; see §6.

## 2. Hard constraints (non-negotiable)

1. **The webview never touches the network.** Local-first is the product wedge (`VISION.md`): content loads via
   `loadFileURL`/`loadHTMLString(baseURL: bundled)` only. The `WKNavigationDelegate` policy *allows* file-URL navigation inside
   the bundle and the user's data folders, *hands off* http(s)/mailto/obsidian links to `NSWorkspace` (default browser), and
   *denies* everything else. The template ships a CSP `<meta>` (`default-src 'none'` plus explicit bundled style/script
   allowances). No web fonts, no CDN — system font stack only. A change that loads remote content into this view is a P0
   regression of the privacy guarantee, not a feature.
2. **No new runtime, no toolchain.** WebKit is a system framework. Assets are hand-written vanilla HTML/CSS/JS — no node, no
   bundler, no framework — so the single-swiftc hybrid build (`CLAUDE.md`) is untouched and `brew` distribution stays small.
3. **Signing/TCC untouched.** No new entitlements; the designated requirement and the stable self-signed cert flow stay as-is.
4. **Test subcommands stay side-effect-free** (existing rule): snapshot/selftest paths run against fixtures and a throwaway
   defaults suite, and must not persist UI state.
5. **Earned behavior survives the medium swap.** Every guard in `MarkdownRender` exists because of a real incident and is a
   *migration contract*, not an implementation detail (§4).

## 3. The shape

```
markdown file ──▶ HTMLRender.render(text, baseURL, transcriptStart)   pure String → String (selftestable)
                        │ inserts into web/detail.html template
                        ▼
              DetailWebView (WKWebView)
                 │ navigation policy: file-in-bundle/data allow · external handoff · else deny
                 │ script messages:  seek(line offset) · toggleCheckbox(line)
                 ▼
        native stays: header row (caption, Summary–Transcript picker, Copy, overflow), player bar,
        sidebar, list, search, Settings, tray
```

- **`Sources/Library/HTMLRender.swift`** — a pure function `(text, baseURL, transcriptStart) → String` (HTML), covering exactly
  today's subset: heading ladder, lists with wrapped continuation, task checkboxes, blockquotes, code spans/fences, rules,
  pipe tables (gated by a matching separator row), transcript seek stamps, bold/italic, links and bare URLs.
- **`Sources/Library/Web/`** — `detail.html` (template with CSP meta), `tokens.css` (design tokens), `detail.css` (document
  styles), `detail.js` (small: checkbox click → message, seek click → message, ready flag for the snapshot harness).
  Declared as SwiftPM `resources:` for the package build; `install.sh`/`package.sh` copy the same directory into
  `Contents/Resources/web` for the hybrid build. One resolver helper picks `Bundle.module` vs `Bundle.main` under
  `#if SWIFT_PACKAGE` (same pattern as the existing conditional imports).
- **`DetailWebView`** replaces the detail `NSTextView` (`LibraryWindow.swift:264`) behind the same header row. Interactions map
  one-to-one to today's intercepts: `macrec-seek:` links (`LibraryWindow.swift:1580`) and `macrec-check://line` checkbox links
  become `WKScriptMessageHandler` messages driving the *same* native player/toggler code paths.
- **Design tokens in CSS custom properties** — the warm-amber accent from the current design pass, paper/ink neutrals, spacing
  scale, and a **readable measure (~68–72ch)**. Light/dark via `color-scheme` + `prefers-color-scheme`, and the webview follows
  the window's `effectiveAppearance`. The color rules of `DESIGN-main-window.md` §3 carry over verbatim: links never blue
  (underline + ink), selection via `::selection` in the unemphasized neutral, semantic color reserved for status.

## 4. Migration contract — behaviors that must survive

Each of these was paid for by an incident and already has a selftest against `MarkdownRender`; the tests port to `HTMLRender`
with the same fixtures before the old path is deleted.

- CRLF/CR normalization, probed at the UTF-16 level (`"\r\n"` is one grapheme — `contains("\r")` lies).
- `renderCap` (400k chars → plain monospace) and `inlineLineCap` (4k chars/line — the link regex backtracks quadratically on
  bracket floods; measured 33s at 40k).
- Seek stamps checked **before** the table branch (a stamped line containing "|" must stay a seek line).
- A |-row becomes a table only when the next line is a separator with a **matching cell count** — prose with a stray pipe never
  turns into a grid; ragged body rows pad/truncate to the header width.
- Tables render as horizontal rules only — no vertical lines, no outer box, no header shade.
- Task checkboxes share one parser with the toggler, and the toggle targets the **source line number**.
- Italic emphasis must be visible in Korean/Japanese (CJK fallback fonts have no italic face — CSS `font-style: oblique`
  or a transform; verify with the CJK fixture).
- Link schemes are allowlisted (`http/https/mailto/obsidian/file`); anything else renders as plain text. Relative links resolve
  against the document and standardize `../` hops.
- Bare URLs shed glued sentence punctuation; Korean particles never ride into the href.
- Everything outside the subset degrades to styled plain text — never an error (transcripts carry arbitrary pasted calendar
  text). **New, web-specific:** raw HTML in the source is escaped by default, so pasted content can never inject markup or
  reference a remote resource.

## 5. Migration — small PRs, each verifiable

- **W0 — spike (branch, not merged).** Prove the two gating unknowns: (a) `library-snapshot` can capture a `WKWebView`
  offscreen (async `takeSnapshot` after a JS ready flag; `snapshotIsBlank` refuses a blank), and (b) the navigation policy as a
  pure decision function. Deliverable: side-by-side PNGs of one fixture summary — old `NSTextView` vs new HTML — plus go/no-go
  notes folded back into this doc.

  **W0 result (2026-08-03, branch `webview-w0`): GO.** (a) proven — an offscreen borderless window + `takeSnapshot`
  after `didFinish` + 0.3 s renders real pixels in both appearances; `snapshotIsBlank` gated all four shots, none blank.
  (b) landed — `webNavigationDecision` (pure, selftested) wired into the spike's `WKNavigationDelegate`. Visual verdict
  from `webview-spike <dir>`: the HTML side wins outright — constrained measure, real task checkboxes, rules-only table,
  warm tokens coherent across appearances. W1 starts from the spike's `WebDetail.swift`. One honest caveat: the spike's
  old-side render used a bare `NSTextView` without `LibraryWindow`'s mono `linkTextAttributes`, so its blue links
  overstate the gap — the shipping pane draws links ink-colored.
- **W1 — Summary renders in the webview.** `HTMLRender` + assets + `DetailWebView`; Transcript stays on the old path this PR.
  Ports the pure-function selftests; snapshot harness gains the async webview path; the PNG set goes through the standard
  3→3→2 critique rounds at several widths and both appearances.
- **W2 — Transcript + interaction bridges.** Seek and checkbox messages wired to the existing native handlers; scenario
  selftest replays click → seek and toggle → file edit. Copy/Export re-verified against the raw document (they must not depend
  on the retired text view). Find (⌘F) wired to WebKit's find API.
- **W3 — Digest + delete the old path.** The `NSAttributedString` renderer is removed (removal pass per `AGENTS.md` — the
  migration must not leave two renderers to drift); shared parsing helpers stay only where `HTMLRender` uses them.
- **W4 — polish round.** Token/typography refinement through the designer-critique loop; converge before showing the
  maintainer.

Every PR runs the full gate: `swiftformat` → `./install.sh` → `selftest` (unit + scenario) → snapshots **looked at** →
`qa.sh` (with a Tier-2 scenario asserting the installed bundle ships `Resources/web` and produces a non-blank render) →
the 5-lens + Codex review protocol.

## 6. Explicitly out of scope (for now)

- **Live Captions pane** — streaming append with the gray-level age ramp is proven in `NSTextView` and perf-sensitive; it
  migrates only if the detail surface proves clearly better, as its own decision.
- **Status dashboard, list pane, Settings** — native. Status is the first *candidate* to follow (it wants layout richness),
  but only after W3 lands and holds.
- **Editing** — the webview is a renderer; the checkbox toggle remains the single write-back, through native code.

## 7. Risks, ranked

1. **Offscreen snapshot comes back blank.** WebKit renders out-of-process; a window that was never ordered in may not paint.
   Mitigation: W0 proves it first (ready-flag + async snapshot, window positioned outside the visible frame if needed), and
   `snapshotIsBlank` stays a hard gate — a harness that cannot see the thing must fail, not pass (CLAUDE.md).
2. **A remote fetch sneaks in via document content.** Summaries carry arbitrary pasted text. Mitigation: escape-by-default,
   the scheme allowlist, the CSP meta, the navigation policy — and a hostile fixture (`<img src="http://…">`, raw script,
   javascript: link) asserted inert in selftest.
3. **Parity drift while two renderers coexist.** Mitigation: the migration window is three small PRs, the contract fixtures
   run against both until W3 deletes the old path.
4. **Interaction seams feel non-native.** Selection color, first responder, scroll momentum, ⌘F, copy semantics. Mitigation:
   `::selection` token, explicit find wiring in W2, and the completeness reviewer walks the user journey before each merge.
5. **Footprint.** One WebContent helper process (~tens of MB) exists **only while the window is open**; the webview is torn
   down with the window and the tray-only footprint is unchanged. The WebKit APIs used are years older than the app's existing
   macOS floor (the system-audio tap), so no availability change.

## 8. What this is NOT

- Not Electron: no bundled browser runtime, no node, and the always-resident tray path gains zero overhead.
- Not a webapp: no server, no JS framework, no build step; assets are static files in the bundle.
- Not a SwiftUI migration, and not a rework of window structure or information architecture — `DESIGN-main-window.md` still
  owns those.
- Not a step toward remote content. The constraint in §2.1 is permanent.
