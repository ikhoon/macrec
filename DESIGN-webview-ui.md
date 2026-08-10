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

- The product's core surface is a **document**, and we typeset it by hand: a 383-line markdown → `NSAttributedString`
  engine, inside ~2,400 lines of hand-rolled AppKit.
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
5. **Earned behavior survives the medium swap.** Every guard the old renderer carried exists because of a real incident and
   is a *contract*, not an implementation detail (§4). What survives it lives in `MarkdownRules`.

## 3. The shape

```
markdown file ──▶ WebDetail.renderBody(text, transcriptStart:, baseURL:)   pure String → String (selftestable)
                        │ WebDetail.page() wraps it with the CSP meta + the design tokens
                        ▼
              DetailWebView (WKWebView, loadHTMLString(baseURL: nil))
                 │ navigation policy: app events back into the app · external handoff · else deny
                 │ app events: macrec-seek:<offset> · macrec-check://<source line>
                 ▼
        native stays: header row (caption, Summary–Transcript picker, Copy, overflow), player bar,
        sidebar, list, search, Settings, tray, Live Captions, Status
```

- **`Sources/Library/WebDetail.swift`** — the renderer (`renderBody`/`page`, pure), the navigation decision
  (`webNavigationDecision`, pure), the surface decision (`libraryDocIsWebSurface`, pure), and `DetailWebView`. The design
  tokens and document CSS are a string constant in this file: one file, no bundle resources, so the single-swiftc build and
  the SwiftPM build stay identical (§2.2). Split it out only when a second page needs the same tokens.
- **`Sources/Library/MarkdownRules.swift`** — the contract both the renderer and `TranscriptExport` read: the caps
  (`renderCap`, `inlineLineCap`), the table-separator gate, and the link allowlist/relative resolution. One place, so the
  reading surface and the exporters cannot drift apart.
- **Interaction bridges** — the renderer mints the same `macrec-seek:` links the transcript always used (shared offset math)
  and `macrec-check://<line>` anchors carrying the SOURCE line the toggler edits. `DetailWebView.onAppLink` hands both to the
  window's one document-link handler. Document CONTENT can never mint them: a pasted `[x](macrec-check://12)` stays text.
- **Design tokens in CSS custom properties** — warm paper/ink, an amber accent with a handful of real jobs, a readable
  measure, `word-break: keep-all` so Korean wraps at 어절 boundaries. Light/dark via `prefers-color-scheme`; the seam where
  the pane meets the native chrome is a drawn `NSBox` separator, because the color abut alone measured 1.0008:1 in dark.

## 4. Migration contract — behaviors that must survive

Each was paid for by an incident. They are asserted on `WebDetail.renderBody`'s HTML with the same fixtures the
retired renderer used, and the caps/gate/allowlist themselves live in `MarkdownRules`.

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

## 5. Where this stands

Shipped, each as its own PR through the full gate (`swiftformat` → `install.sh` → `selftest` → snapshots **looked at** →
`qa.sh` → the multi-agent review protocol):

- **W0** — proved the two gating unknowns: an offscreen `WKWebView` snapshots for real (blank-gated), and the navigation
  policy is a pure, selftestable decision. Verdict: go.
- **W1 (#186)** — the Summary reading view renders web; the contract (§4) ported with its fixtures; the harness learned to
  see the surface (16 → 18 shots).
- **W2 (#187)** — transcripts join it, with the seek and checkbox bridges; the in-window integration converged through a
  pixel-measured critique round (fixed-height player row, one 36pt content column, the drawn seam). Its review round also
  closed a §4 gap W1 had shipped: links now resolve against the document, so a summary's `[recording](x.wav)` is a link
  again.
- **W3** — every document renders web (digests and tray-opened standalone files included); the `NSTextView` keeps only plain
  messages; the attributed-string renderer is deleted and what outlived it is `MarkdownRules`. Its selftests moved to the
  surface that ships — every shape they pinned is asserted on the HTML the user reads.

Remaining:

- **W4 — polish.** Token/typography refinement through the designer-critique loop on real documents (not only the fixture),
  and whatever the first weeks of real use surface.

## 6. Explicitly out of scope (for now)

- **Live Captions pane** — streaming append with the gray-level age ramp is proven in `NSTextView` and perf-sensitive; it
  migrates only if the detail surface proves clearly better, as its own decision.
- **Status dashboard, list pane, Settings** — native. Status is the first *candidate* to follow (it wants layout richness),
  but only after W3 lands and holds.
- **Editing** — the webview is a renderer; the checkbox toggle remains the single write-back, through native code.

## 7. Risks, ranked

1. **Offscreen snapshot comes back blank.** WebKit renders out-of-process, so `displayIgnoringOpacity` paints a hole where
   the pane is. Closed: the window snapshot composites WebKit's own capture into the pane's rect, fixture mode parks the
   window offscreen (ordered, autosave detached), and a visible pane whose capture is missing or blank FAILS the shot — the
   native chrome's brightness would otherwise sail past `snapshotIsBlank` and ship a hole as a valid PNG.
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
