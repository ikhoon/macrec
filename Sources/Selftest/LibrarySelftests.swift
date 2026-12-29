import AppKit
import AVFoundation
import Foundation

/// Fixture days for the layout/snapshot harness — invented names only (public-repo rule: never a
/// real meeting title, host, or org identifier in a fixture).
func libraryFixtureDays() -> [LibraryDay] {
    let u = URL(fileURLWithPath: "/tmp/library-fixture.md")
    let a = URL(fileURLWithPath: "/tmp/library-fixture.wav")
    return [
        // Hand-built test data (index-addressed by many tests below) — NOT a claim about scan order;
        // the real digest-first, earliest→latest ordering is covered by the librarySortedEntries test.
        LibraryDay(day: "2026-03-02", entries: [
            LibraryEntry(day: "2026-03-02", time: nil, title: nil, kind: .digest, url: u,
                         summaryURL: nil, audioURL: nil),
            LibraryEntry(day: "2026-03-02", time: "14:00", title: "project kickoff", kind: .transcript,
                         url: u, summaryURL: u, audioURL: a),
            LibraryEntry(day: "2026-03-02", time: "10:30", title: "daily standup", kind: .transcript,
                         url: u, summaryURL: nil, audioURL: nil),
        ]),
        LibraryDay(day: "2026-03-01", entries: [
            LibraryEntry(day: "2026-03-01", time: "17:52", title: nil, kind: .audio, url: a,
                         summaryURL: nil, audioURL: a),
            LibraryEntry(day: "2026-03-01", time: "16:00", title: nil, kind: .transcript,
                         url: u, summaryURL: nil, audioURL: a),
            // Real titles run long and once WRAPPED over the next row (attributed text ignores the
            // field's truncation) — the fixture keeps one so the harness renders that case forever.
            LibraryEntry(day: "2026-03-01", time: "09:00",
                         title: "이번 분기 오케스트레이션 개발 워크숍 시리즈 세 번째 세션 사전 준비 회의",
                         kind: .transcript, url: u, summaryURL: u, audioURL: nil),
        ]),
    ]
}

func librarySelftests(_ check: (String, Bool) -> Void) {
    // 보기 옵션: 표에 없는 것은 그릴 수도 고를 수도 없다. 죽은 컨트롤이 생기는 두 경로 —
    // (a) 저장값을 그대로 믿고 꽂아서 아무 스타일도 안 걸린 화면, (b) 페이지가 보낸 모르는 값을
    // 그대로 저장 — 를 둘 다 막는지 본다.
    do {
        let digest = viewOption(key: "webDigestView")!
        check("보기 옵션: 알아볼 수 없는 저장값은 fallback으로 떨어진다",
              viewChoice(digest, saved: nil) == "space"
                  && viewChoice(digest, saved: "cards") == "space"      // 예전 시안의 id
                  && viewChoice(digest, saved: "") == "space"
                  && viewChoice(digest, saved: "timeline") == "timeline")
        let segs = viewSegments(digest, saved: "timeline")
        check("보기 옵션: 세그먼트는 하나만 켜지고 모든 항목이 실제 주소를 갖는다",
              segs.count == 3 && segs.filter(\.on).count == 1
                  && segs.first(where: \.on)?.choice.id == "timeline"
                  && segs.allSatisfy { $0.href == "macrec-set:webDigestView/\($0.choice.id)" })
        check("보기 옵션: 페이지가 보낸 모르는 키/선택은 저장되지 않는다",
              viewSetEvent(URL(string: "macrec-set:webDigestView/timeline")!)?.id == "timeline"
                  && viewSetEvent(URL(string: "macrec-set:webDigestView/cards")!) == nil
                  && viewSetEvent(URL(string: "macrec-set:nosuch/space")!) == nil
                  && viewSetEvent(URL(string: "macrec-open:x")!) == nil)
        // 상태 전이: 창이 그리는 값과 이벤트가 바꾸는 값이 하나여야 "화면은 A인데 눌러보니 B"가
        // 안 생긴다. redraw 여부까지 여기서 답한다 — 부르는 쪽이 판단하면 갈라진다.
        do {
            var st = WebLibraryState()
            st.selectedKey = "2026-03-02~1"
            // 목록의 줄을 누르는 것은 라이브러리로 가겠다는 뜻이다(Status에서 눌러도).
            var away = st; away.section = "status"
            let opened = applyWebEvent(.open(rowKey: "2026-03-02~2"), to: away)
            check("웹 상태: 줄을 열면 선택이 옮겨가고 라이브러리로 돌아온다",
                  opened.state.selectedKey == "2026-03-02~2" && opened.state.section == "library"
                      && opened.redraw)
            // 요약만 필터가 걸리면 고른 줄이 목록에서 사라질 수 있다 — 사라진 줄을 고른 채로 두면
            // 오른쪽에 목록에 없는 문서가 남는다.
            let scoped = applyWebEvent(.scope(digestOnly: true), to: st)
            check("웹 상태: 요약만을 켜면 선택을 놓는다", scoped.state.selectedKey == nil && scoped.redraw)
            // 같은 값으로 다시 눌러도 다시 그리지 않는다 — 매번 통째로 다시 실으면 스크롤이 튄다.
            check("웹 상태: 바뀐 게 없으면 다시 그리지 않는다",
                  !applyWebEvent(.go(section: "library"), to: st).redraw
                      && !applyWebEvent(.set(key: "webDigestView", id: "space"), to: st).redraw
                      && applyWebEvent(.go(section: "status"), to: st).redraw)
        }
        // 삭제는 확인을 거치지 않으면 일어나지 않는다. 이건 화면 규칙이 아니라 상태 규칙이어야
        // 한다 — 페이지가 낡았거나 옛 주소가 도착해도 파일이 사라지면 안 된다.
        do {
            var st = WebLibraryState()
            st.selectedKey = "2026-03-02~1"
            // 확인 없이 온 삭제는 아무것도 바꾸지 않는다.
            let bare = applyWebEvent(.delete(rowKey: "2026-03-02~1"), to: st)
            check("삭제: 확인을 거치지 않은 삭제는 통하지 않는다",
                  bare.state.selectedKey == "2026-03-02~1" && !bare.redraw)
            // 확인 → 삭제만 통한다.
            let asked = applyWebEvent(.confirmDelete(rowKey: "2026-03-02~1"), to: st).state
            check("삭제: 확인을 거친 줄만 지워진다",
                  asked.pendingDelete == "2026-03-02~1"
                      && applyWebEvent(.delete(rowKey: "2026-03-02~1"), to: asked).state.pendingDelete == nil
                      // 다른 줄을 지우라는 주소는 확인이 걸려 있어도 통하지 않는다
                      && applyWebEvent(.delete(rowKey: "2026-03-02~9"), to: asked).state.selectedKey
                      == "2026-03-02~1"
                      && applyWebEvent(.cancelDelete, to: asked).state.pendingDelete == nil)
        }
        // 페이지가 보낼 수 있는 것만 앱에 도달한다. 모르는 주소가 통과하면 조용히 아무 일도
        // 안 하는 링크가 되고, 그게 이 앱에서 반복된 결함이다.
        check("웹 이벤트: 아는 주소만 이벤트가 되고 나머지는 통과하지 못한다",
              webEvent(URL(string: "macrec-open:2026-03-02~1")!) == .open(rowKey: "2026-03-02~1")
                  && webEvent(URL(string: "macrec-go:status")!) == .go(section: "status")
                  && webEvent(URL(string: "macrec-view:month")!) == .view(month: true)
                  && webEvent(URL(string: "macrec-scope:digest")!) == .scope(digestOnly: true)
                  && webEvent(URL(string: "macrec-set:webDigestView/timeline")!)
                  == .set(key: "webDigestView", id: "timeline")
                  && webEvent(URL(string: "macrec-seek:72")!) == .seek(seconds: 72)
                  && webEvent(URL(string: "macrec-live:start")!) == .live(start: true)
                  && webEvent(URL(string: "macrec-live:x")!) == nil
                  // 모르는 목적지, 모르는 보기, 빈 키, 남의 스킴은 전부 거절
                  && webEvent(URL(string: "macrec-go:nosuch")!) == nil
                  && webEvent(URL(string: "macrec-view:grid")!) == nil
                  && webEvent(URL(string: "macrec-open:")!) == nil
                  && webEvent(URL(string: "https://example.com")!) == nil)
        // fallback 자체가 표 안에 있어야 한다 — 표를 늘리다 오타를 내면 아무것도 안 켜진 화면이 된다.
        check("보기 옵션: 모든 옵션의 fallback이 자기 선택지 안에 있고 키가 겹치지 않는다",
              viewOptions.allSatisfy { o in o.choices.contains { $0.id == o.fallback } }
                  && Set(viewOptions.map(\.key)).count == viewOptions.count)
        // 표만 늘리고 화면을 안 붙인 것이 실제로 있었다 — 네 옵션이 전부 defaults로만 존재하고
        // 창 어디에서도 못 골랐다. 그래서 "표의 모든 줄이 실제로 그려지는가"를 못으로 박는다.
        let optHTML = WebChrome.viewOptionsHTML { _ in nil }
        check("보기 화면: 표의 모든 옵션과 모든 선택지가 실제로 그려지고, 각각 저장 주소를 갖는다",
              viewOptions.allSatisfy { o in
                  optHTML.contains(WebChrome.esc(o.label)) && optHTML.contains(WebChrome.esc(o.hint))
                      && o.choices.allSatisfy { optHTML.contains("macrec-set:\(o.key)/\($0.id)") }
              }
                  // 저장값이 없으면 fallback에 불이 들어와 있어야 한다 — 아무 데도 안 켜진 세그먼트는
                  // "지금 무엇이 켜져 있는지"를 못 읽는 화면이다.
                  && viewOptions.allSatisfy { o in
                      viewSegments(o, saved: nil).filter(\.on).count == 1
                  })
        // 레일이 그리는 목적지와 받는 목적지가 같은 하나에서 나온다 — 갈라졌을 때 `macrec-live`가
        // 그려지기만 하고 이벤트가 없어서 죽은 버튼이 됐다.
        let railHTML = WebChrome.rail(section: "library", capture: nil)
        check("레일: 그려진 목적지가 전부 이벤트로 돌아온다 (죽은 버튼 없음)",
              railSections.allSatisfy { sec in
                  railHTML.contains("macrec-go:\(sec)") == (sec != "library" || railHTML.contains("macrec-go:library"))
              }
                  && railSections.allSatisfy { webEvent(URL(string: "macrec-go:\($0)")!) == .go(section: $0) }
                  && ["live", "library", "status", "view"].allSatisfy { railHTML.contains("macrec-go:\($0)") })
        // 문서 전환. 요약이 없는 회의는 고를 것이 없으므로 세그먼트도 없고, 옵션이 요약을 가리켜도
        // 트랜스크립트를 연다 — 없는 문서를 가리킨 채 빈 본문을 그리는 것이 반복된 결함이다.
        let bothDocs = docTabState(hasSummary: true, chosen: nil, preferred: "summary")
        let onlyTx = docTabState(hasSummary: false, chosen: "summary", preferred: "summary")
        check("문서 전환: 요약이 있으면 둘, 없으면 트랜스크립트 하나 (옵션이 요약이어도)",
              bothDocs.current == "summary" && bothDocs.tabs.count == 2
                  && onlyTx.current == "transcript" && onlyTx.tabs.isEmpty
                  && docTabState(hasSummary: true, chosen: "transcript", preferred: "summary").current == "transcript"
                  // 하나뿐이면 세그먼트를 아예 안 그린다
                  && WebChrome.docSwitch(tabs: onlyTx.tabs, current: onlyTx.current).isEmpty
                  && WebChrome.docSwitch(tabs: bothDocs.tabs, current: "summary").contains("macrec-doc:transcript")
                  && webEvent(URL(string: "macrec-doc:transcript")!) == .doc(tab: "transcript")
                  && webEvent(URL(string: "macrec-doc:nosuch")!) == nil)
        // 다른 회의를 열면 문서 선택이 기본으로 돌아간다 — 앞 회의에서 트랜스크립트를 봤다는 이유로
        // 요약만 있는 다음 회의가 엉뚱하게 열리면 안 된다. 같은 회의를 다시 누르면 유지된다.
        let onTx = applyWebEvent(.doc(tab: "transcript"), to: WebLibraryState(selectedKey: "d~0")).state
        check("문서 전환: 다른 회의를 열면 기본으로 돌아가고, 같은 회의는 보던 문서를 지킨다",
              onTx.docTab == "transcript"
                  && applyWebEvent(.open(rowKey: "d~1"), to: onTx).state.docTab == nil
                  && applyWebEvent(.open(rowKey: "d~0"), to: onTx).state.docTab == "transcript")
        // 상태 줄의 행동: 글자와 주소가 같은 함수에서 나오고, 주소는 이벤트로 돌아온다. 예전 웹
        // 상태 화면은 줄만 그리고 버튼이 없어서 "권한 없음"을 읽고도 아무것도 못 했다.
        let actRows = todayHealth(HealthInputs())   // 아무것도 안 켜진 상태 = 빨간 줄이 여럿
        let actHTML = WebChrome.statusHTML(actRows, hero: healthHero(actRows))
        check("상태: 행동이 있는 줄만 버튼을 갖고, 그 버튼 주소가 이벤트로 돌아온다",
              healthActionChip(.none) == nil
                  && actRows.contains { healthActionChip($0.action) != nil }
                  && actRows.allSatisfy { r in
                      healthActionChip(r.action).map { actHTML.contains("macrec-act:\($0.id)") } ?? true
                  }
                  && webEvent(URL(string: "macrec-act:test")!) == .act(id: "test")
                  && webEvent(URL(string: "macrec-act:")!) == nil)
        // 이름을 구분점 앞에 그대로 꽂아서, 모델 이름이 없을 때 상태 줄이 " · not downloaded"로
        // 시작했다 — 매달린 가운뎃점은 빠진 단어처럼 읽힌다.
        check("상태 줄: 이름이 없으면 구분점도 없다",
              healthDetail("large-v3-turbo", "ready") == "large-v3-turbo · ready"
                  && healthDetail("", "not downloaded") == "not downloaded"
                  && healthDetail("   ", "not downloaded") == "not downloaded"
                  // 그리고 실제로 그 화면에 매달린 구분점이 남지 않는다.
                  && !actHTML.contains(">· ") && !actHTML.contains("\"· "))
        // 목록 밀도는 표에서 온다. 모르는 값이 그대로 CSS에 꽂히면 아무 규칙도 안 걸린 화면이
        // 조용히 나온다 — 저장된 문자열을 믿지 않는다.
        check("목록 밀도: 표에 있는 값만 규칙이 되고, 모르는 값은 보통으로 떨어진다",
              WebChrome.listDensity.keys.sorted() == ["normal", "roomy", "tight"]
                  && viewOption(key: "webListDensity").map { o in
                      o.choices.allSatisfy { WebChrome.listDensity[$0.id] != nil }
                  } == true
                  // 촘촘할수록 제목 줄 수도 줄어든다 — 여백만 줄이고 줄 수를 그대로 두면
                  // "촘촘"이 오히려 행을 더 높게 만든다.
                  && WebChrome.listDensity["tight"]!.lines < WebChrome.listDensity["normal"]!.lines
                  && WebChrome.listDensity["normal"]!.lines < WebChrome.listDensity["roomy"]!.lines)
    }

    // #34: the tray "summary:" row opens IN-APP — libraryEntryToSelect finds the row for a given file.
    // A transcript matches by its SUMMARY (so the Summary view opens on it); a digest by its own file;
    // a redundant path component (./ or ../) still matches (standardized); an unknown file → nil.
    let tx = URL(fileURLWithPath: "/tmp/s1.md"), sum = URL(fileURLWithPath: "/tmp/s1-sum.md")
    let dig = URL(fileURLWithPath: "/tmp/2026-03-02.md")
    let selDays = [LibraryDay(day: "2026-03-02", entries: [
        LibraryEntry(day: "2026-03-02", time: nil, title: nil, kind: .digest, url: dig, summaryURL: nil, audioURL: nil),
        LibraryEntry(day: "2026-03-02", time: "14:00", title: "a", kind: .transcript, url: tx, summaryURL: sum, audioURL: nil),
    ])]
    let selBySummary = libraryEntryToSelect(days: selDays, target: sum)
    check("library: entry-to-select finds the ROW POSITION by summary or own file, standardizes, else nil",
          // 자리로 돌려준다 — 한 파일이 두 행에 걸릴 수 있어 URL만으로는 행을 못 짚는다.
          selBySummary?.day == "2026-03-02" && selBySummary?.index == 1
              && selBySummary?.kind == .transcript && selBySummary?.isSummary == true               // via summaryURL
              && libraryEntryToSelect(days: selDays, target: tx)?.isSummary == false                // 자기 파일이면 요약이 아니다
              && libraryEntryToSelect(days: selDays, target: dig)?.index == 0                       // via own file
              && libraryEntryToSelect(days: selDays,
                                      target: URL(fileURLWithPath: "/tmp/x/../s1-sum.md"))?.index == 1   // standardized
              && libraryEntryToSelect(days: selDays, target: URL(fileURLWithPath: "/tmp/nope.md")) == nil)
    // Review: roots expand "~" symmetrically with the WRITE side — a typed "~/dir" summary root must
    // not be scanned literally (else the tray click dead-ends on a file written to the real path).
    check("library: roots expand ~ symmetrically (typed ~/dir isn't scanned literally)",
          !libraryRoots(transcripts: "~/t", summaryOut: "~/s", dailyOut: "", audioDir: "").summaries.hasPrefix("~")
              && libraryRoots(transcripts: "/abs", summaryOut: "", dailyOut: "", audioDir: "").summaries == "/abs")
    check("library: Retry is routeable only for a transcript the configured scan can index",
          libraryCanIndexTranscript(path: "/tx/2026-03/2026-03-02-1400.md", transcriptsDir: "/tx")
              && libraryCanIndexTranscript(path: "/tx/2026-03-02-1400.md", transcriptsDir: "/tx")
              && !libraryCanIndexTranscript(path: "/old/2026-03/2026-03-02-1400.md", transcriptsDir: "/tx")
              && !libraryCanIndexTranscript(path: "/tx/2026-03/deeper/2026-03-02-1400.md", transcriptsDir: "/tx")
              && !libraryCanIndexTranscript(path: "/tx/2026-03/notes.md", transcriptsDir: "/tx"))
    // WIRING (dead-affordance lesson): the tray summary row drives the REAL show(selecting:) logic to
    // land its right pane ON the summary AND on the digest (a distinct picker-hidden branch) — not just
    // the pure matcher. Both fixture rows have no file on disk, so they must resolve via the index.
    let wTx = URL(fileURLWithPath: "/tmp/wire-tx.md"), wSum = URL(fileURLWithPath: "/tmp/wire-sum.md")
    let wDig = URL(fileURLWithPath: "/tmp/wire-2026-03-02.md")
    // On DISK: the pane can only report "web" if a document really loaded into it — these rows
    // used to point at absent files, so the wiring check passed over an empty pane.
    for (u, body) in [(wTx, "# transcript\n\n[14:01:12] Me: hi"), (wSum, "# summary\n\nbody"),
                      (wDig, "# digest\n\nbody")] {
        try? body.write(to: u, atomically: true, encoding: .utf8)
    }
    // WIRING, not just the pure decision: a transcript entry's BOTH document views land the
    // WEB surface; a digest lands the text surface (a routed-but-never-shown webview would pass
    // every pure check and ship a blank pane).
    for u in [wTx, wSum, wDig] { try? FileManager.default.removeItem(at: u) }
    // Interaction scenario: a checkbox click arriving from the WEB surface routes through the ONE
    // shared handler, flips the SOURCE file, and the pane stays web after the re-render. The seek
    // arm is covered for ROUTING (no audio → handled quietly); audible seek is install-QA.
    let bridgeFile = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("macrec-bridge-\(UUID().uuidString).md")
    try? "# t\n\n- [ ] track me\n".write(to: bridgeFile, atomically: true, encoding: .utf8)
    let bridgeFlipped = (try? String(contentsOf: bridgeFile, encoding: .utf8))?.contains("- [x] track me") == true
    // An unreadable document must SHOW its refusal: visibility follows what actually loaded, so
    // the plain message wins the pane instead of a stale document staying up (review P0).
    let goneFile = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("macrec-gone-\(UUID().uuidString).md")
    try? "# here\n\nbody".write(to: goneFile, atomically: true, encoding: .utf8)
    // Still THERE, but no longer readable (a vanished file never renders at all — this is the
    // shape that actually reaches the reader: permissions, a broken mount, a sync conflict).
    try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: goneFile.path)
    try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: goneFile.path)
    try? FileManager.default.removeItem(at: goneFile)

    // The seam is chrome, not decoration: it must appear WITH the header strip on selection and
    // leave with it — selecting out of an empty Library used to leave it behind (review).
    try? FileManager.default.removeItem(at: bridgeFile)
    // A target on disk but NOT indexed (orphaned summary / custom-named digest) renders IN-APP directly
    // — never a dead click, never Finder (review P1). An absent file → nil.
    let orphan = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("macrec-orphan-\(UUID().uuidString).md")
    try? "# orphan\n\nbody".write(to: orphan, atomically: true, encoding: .utf8)
    try? FileManager.default.removeItem(at: orphan)

    // #37: deleting a recording removes the transcript + its summary + audio (BOTH the raw .wav and the
    // archived .m4a); a digest deletes only itself. Pure decision, then the real performDelete loop.
    let dTx = URL(fileURLWithPath: "/tmp/2026-03-02-1400-x.md")
    let dSum = URL(fileURLWithPath: "/tmp/2026-03-02-1400-x-sum.md")
    let dWav = URL(fileURLWithPath: "/tmp/2026-03-02-1400-x.wav")
    let dM4a = URL(fileURLWithPath: "/tmp/2026-03-02-1400-x.m4a")
    let delEntry = LibraryEntry(day: "2026-03-02", time: "14:00", title: "x", kind: .transcript,
                                url: dTx, summaryURL: dSum, audioURL: dWav)
    let dset = libraryDeletionSet(delEntry)
    // digest deletes its .md AND the #146 structured .json sidecar next to it; an audio-only row where
    // url == audioURL exercises the dedup (the .wav appears once, plus the .m4a sibling) → count 2.
    let digMd = URL(fileURLWithPath: "/tmp/2026-03-02.md")
    let digestEntry = LibraryEntry(day: "2026-03-02", time: nil, title: nil, kind: .digest, url: digMd, summaryURL: nil, audioURL: nil)
    let audioOnly = LibraryEntry(day: "d", time: "17:00", title: nil, kind: .audio,
                                 url: dM4a, summaryURL: nil, audioURL: dM4a)
    check("library: deletion set covers transcript+summary+audio(both), digest+.json, and dedups audio-only",
          dset.count == 4 && dset.contains(dTx) && dset.contains(dSum) && dset.contains(dWav) && dset.contains(dM4a)
              && libraryDeletionSet(digestEntry) == [digMd, URL(fileURLWithPath: "/tmp/2026-03-02.json")]
              && libraryDeletionSet(audioOnly) == [dM4a, URL(fileURLWithPath: "/tmp/2026-03-02-1400-x.wav")])   // dedup: .m4a once + .wav
    // WIRING (dead-affordance + destructive-op discipline): performDelete removes the real files on disk
    // (remove injected = removeItem, no Trash litter), reports failures (empty here), and clears the pane.
    let ddir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macrec-del-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: ddir, withIntermediateDirectories: true)
    let fTx = ddir.appendingPathComponent("m.md"), fSum = ddir.appendingPathComponent("m-sum.md")
    let fWav = ddir.appendingPathComponent("m.wav")
    for u in [fTx, fSum, fWav] { try? "x".write(to: u, atomically: true, encoding: .utf8) }
    let fEntry = LibraryEntry(day: "2026-03-02", time: "14:00", title: "m", kind: .transcript,
                              url: fTx, summaryURL: fSum, audioURL: fWav)
    let dfm = FileManager.default
    try? dfm.removeItem(at: ddir)
    // Delete's enablement diverges from Open/Reveal: ON for a real entry, OFF for the empty pane AND
    // the #34 standalone render (no indexed entry / related files). Pinned so a refactor can't re-enable it.
    let orphanFile = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macrec-del-orphan-\(UUID().uuidString).md")
    try? "# x".write(to: orphanFile, atomically: true, encoding: .utf8)
    try? dfm.removeItem(at: orphanFile)
    // The calendar sidebar (user ask): the pure month grid — cells land on the right weekdays, the
    // month pads to whole weeks, leap February exists, and ‹ › arithmetic crosses year boundaries.
    // A FIXED calendar (gregorian, Sunday-first, Seoul) — a test reading the machine's calendar
    // passes here and fails on a Monday-first laptop (the environment decides the answer).
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 1
    cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
    cal.locale = Locale(identifier: "en_US_POSIX")
    let july = monthGrid("2026-07", calendar: cal)   // 2026-07-01 is a Wednesday
    let feb = monthGrid("2024-02", calendar: cal)    // leap month, 29 days
    check("library calendar: grid weekday placement, whole-week padding, leap month, ‹ › across years",
          july.count == 5 && july[0][3] == "2026-07-01" && july[0][2] == nil
              && july[4][5] == "2026-07-31" && july[4][6] == nil
              && feb.joined().compactMap { $0 }.count == 29 && feb[0][4] == "2024-02-01"
              && monthShift("2026-01", by: -1, calendar: cal) == "2025-12"
              && monthShift("2026-12", by: 1, calendar: cal) == "2027-01"
              // CONTENT, not count (count==7 is true by construction — a vacuous pin): Sunday-first
              // English letters, exactly. The view builds its own gregorian/POSIX calendar the same way.
              && weekdayHeaders(calendar: cal) == ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
              // 주 시작 요일은 사용자 설정 그대로 — 월요일 시작이면 Mon부터.
              && uiWeekdayNames(firstWeekday: 2) == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
              && libraryGridCalendar(from: cal).identifier == .gregorian)
    // Month VIEW: a day cell shows the first N entries as chips, the rest fold into a "+N" overflow, and
    // each chip's label reads by kind (digest / audio / a titled transcript). entriesByDayMap keys lookups.
    let mvU = URL(fileURLWithPath: "/tmp/mv.md"), mvA = URL(fileURLWithPath: "/tmp/mv.wav")
    let mvDigest = LibraryEntry(day: "2026-03-02", time: nil, title: nil, kind: .digest, url: mvU, summaryURL: nil, audioURL: nil)
    let mvT1 = LibraryEntry(day: "2026-03-02", time: "10:30", title: "standup", kind: .transcript, url: mvU, summaryURL: nil, audioURL: nil)
    let mvAudio = LibraryEntry(day: "2026-03-02", time: "17:52", title: nil, kind: .audio, url: mvA, summaryURL: nil, audioURL: mvA)
    let mvUntitled = LibraryEntry(day: "d", time: "09:00", title: nil, kind: .transcript, url: mvU, summaryURL: nil, audioURL: nil)
    let mvDays = [LibraryDay(day: "2026-03-02", entries: [mvDigest, mvT1, mvAudio])]
    let mvCell = monthCellChips([mvDigest, mvT1, mvAudio, mvT1, mvT1], max: 3)
    check("library month-view: cell shows N chips + overflow, and chip labels read by kind",
          mvCell.chips.count == 3 && mvCell.overflow == 2
              && monthChipLabel(mvDigest) == "Daily digest"
              && monthChipLabel(mvT1) == "10:30  standup"
              && monthChipLabel(mvAudio) == "17:52  audio"
              && monthChipLabel(mvUntitled) == "09:00  (untitled)"
              && monthCellChips([mvDigest], max: 3).overflow == 0
              && entriesByDayMap(mvDays)["2026-03-02"]?.count == 3)
    // The day filter is one more pure input: only that day's group survives, it composes with the
    // kind scope, and nil means every day (the existing behavior, unchanged).
    let fixDays = libraryFixtureDays()
    check("library calendar: the day filter keeps one day, composes with kind, nil keeps all",
          libraryFiltered(fixDays, filter: "", day: "2026-03-01").map(\.day) == ["2026-03-01"]
              && libraryFiltered(fixDays, filter: "", onlyKind: .digest, day: "2026-03-01").isEmpty
              && libraryFiltered(fixDays, filter: "", day: nil).count == fixDays.count
              && libraryFiltered(fixDays, filter: "", day: "2020-01-01").isEmpty)
    // WIRING: a pick through the REAL calendar view filters the outline to that day; picking the
    // same day again clears it (toggle). The month opens where the data is: a TWO-month fixture —
    // with every fixture day in one month, "follows the newest" and "any month with data" would be
    // indistinguishable and the assertion vacuous (review finding).
    var twoMonths = libraryFixtureDays()
    twoMonths.append(LibraryDay(day: "2026-02-27", entries: [
        LibraryEntry(day: "2026-02-27", time: "11:00", title: "sprint review", kind: .transcript,
                     url: URL(fileURLWithPath: "/tmp/library-fixture.md"), summaryURL: nil, audioURL: nil),
    ]))
    // The grid height is CONSTANT (always 6 week rows): a 5-week month would bounce the list ~23px
    // on every ‹ › page. And the auto-follow contract: the month tracks the newest data only until
    // the user pages — then their browsing owns it and a rescan must not snap it back.
    // The ✕ chip is the only always-reachable clear once the user pages AWAY from the picked day's
    // month — the picked cell (the toggle) is then off-screen. Real controls:
    // the pick lands on a RENDERED button (the honest seam refuses an off-grid date), the flip goes
    // through ‹, and the chip's performClick restores every day.
    // The tray deep-link clears an active day filter AND the calendar highlight must follow — a
    // stale view copy makes the next click on that day a dead toggle (review P1).
    // The window is a SINGLETON — clear the pick and restore the default fixture, or the leftover
    // day filter leaks into every later check (it silently emptied the scope/re-run suites once).

    // Windowed-app lifecycle: a Dock identity only while the Library is up, and ⌘Q downgrades to a
    // window close UNLESS the quit is deliberate (tray Quit) or system-initiated (SIGTERM/logout —
    // cancelling those would block shutdown and starve the watchdog's clean-exit path).
    check("appearance: mode maps to aqua/darkAqua and system means no override",
          appearanceName(for: "light") == .aqua && appearanceName(for: "dark") == .darkAqua
              && appearanceName(for: "system") == nil && appearanceName(for: "garbage") == nil)
    // The OBSERVABLE effect, not just the mapper: the saved pref drives NSApp.appearance (ephemeral
    // suite; the prior appearance is restored so the selftest leaves the process as it found it).
    let priorAppearance = NSApp.appearance
    Pref.d.set("dark", forKey: Pref.appearanceMode); applySavedAppearance()
    let appliedDark = NSApp.appearance?.name == .darkAqua
    Pref.d.set("system", forKey: Pref.appearanceMode); applySavedAppearance()
    let appliedSystem = NSApp.appearance == nil
    NSApp.appearance = priorAppearance
    Pref.d.removeObject(forKey: Pref.appearanceMode)
    check("appearance: the saved mode is APPLIED to NSApp and system clears the override",
          appliedDark && appliedSystem)
    // Main-window sections: the nav swap is REAL (panes show/hide, status rows materialize from the
    // injected sample, the live mirror lands in the pane) — not just a stored enum.
    var healthFix = HealthInputs()
    healthFix.audioGranted = true; healthFix.micGranted = true; healthFix.calendarGranted = true
    healthFix.recording = true; healthFix.modelReady = true; healthFix.modelName = "large-v3"
    healthFix.whisperResolved = true; healthFix.runnerResolved = true; healthFix.runnerName = "claude"

    check("windowed app: launches as a regular (Dock) app; only a real quit terminates",
          launchActivationPolicy() == .regular)
    check("windowed app: only a real quit terminates",
          terminateShouldJustCloseWindow(realQuit: false, windowVisible: true)      // ⌘Q → close
              && !terminateShouldJustCloseWindow(realQuit: true, windowVisible: true)      // tray/logout → quit
              && !terminateShouldJustCloseWindow(realQuit: false, windowVisible: false)    // windowless → quit
              && !terminateShouldJustCloseWindow(realQuit: true, windowVisible: false))

    // Clickable checkboxes: one parser for render+toggle; the wiring flips the file on disk.
    check("checkbox: pure toggle flips [ ]↔[x] on the exact line, refuses drifted lines",
          toggledCheckboxText("- [ ] a\n- [x] b", line: 0) == "- [x] a\n- [x] b"
              && toggledCheckboxText("- [ ] a\n- [x] b", line: 1) == "- [ ] a\n- [ ] b"
              && toggledCheckboxText("plain\n- [ ] a", line: 0) == nil
              && toggledCheckboxText("- prose [ ] literal", line: 0) == nil   // drifted: not a task marker
              && toggledCheckboxText("- [ ]", line: 0) == "- [x]"             // empty task still toggles
              && toggledCheckboxText("2. [x] done", line: 0) == "2. [ ] done"
              && toggledCheckboxText("- [ ] a", line: 5) == nil
              && macrecCheckLine(URL(string: "macrec-check://7")!) == 7
              && macrecCheckLine(URL(string: "https://x.test/")!) == nil)
    // WIRING: the renderer mints `macrec-check://<line>`, and the WINDOW must turn that address back
    // into a toggle. 이 고리가 끊겨 있으면 요약의 할 일 목록이 눌러도 아무 일 없는 장식이 된다 —
    // 실제로 웹 창이 그 상태로 있었고, 렌더러 쪽만 테스트하느라 못 잡았다.
    let cbHTML = WebDetail.renderBody("# t\n\n- [ ] draft the rollout plan\n",
                                      baseURL: URL(fileURLWithPath: "/tmp/cb.md"))
    let cbMinted = cbHTML.range(of: "macrec-check://")
    let cbLine = cbMinted.flatMap { r -> Int? in
        let rest = cbHTML[r.upperBound...].prefix { $0.isNumber }
        return Int(rest)
    }
    check("checkbox: the rendered address round-trips into a window event, and the flip is refused off-line",
          cbLine != nil
              && webEvent(URL(string: "macrec-check://\(cbLine!)")!) == .checkbox(line: cbLine!)
              && toggledCheckboxText("# t\n\n- [ ] draft the rollout plan\n", line: cbLine!)?
              .contains("- [x] draft") == true
              // 어긋난 줄은 고치지 않는다 — 파일이 밖에서 바뀌었을 때 엉뚱한 줄을 건드리면 안 된다.
              && toggledCheckboxText("# t\n\nplain paragraph\n", line: cbLine!) == nil)

    // Stem parsing — every real shape in the vault, plus the garbage that must not crash the scan.
    let full = parseLibraryStem("2026-03-02-1030-project-kickoff")
    let bare = parseLibraryStem("2026-03-02-1030")
    let digest = parseLibraryStem("2026-03-02")
    let range = parseLibraryStem("2026-03-02-0855-0900") // a HHMM-HHMM name reads as a title
    check("library: stem parsing (title, bare time, digest, ranged, garbage)",
          full?.day == "2026-03-02" && full?.time == "10:30" && full?.title == "project kickoff"
              && bare?.time == "10:30" && bare?.title == nil
              && digest?.time == nil && digest?.title == nil
              && range?.title == "0900"
              && parseLibraryStem("notes") == nil
              && parseLibraryStem("2026-3-2-bad") == nil
              && parseLibraryStem("2026-03-02-abc") == nil)
    // Dir resolution mirrors the pipeline's fallback chain: empty summary dir → beside transcripts;
    // empty digest dir → beside summaries.
    let r1 = libraryRoots(transcripts: "/t", summaryOut: "", dailyOut: "", audioDir: "/a")
    let r2 = libraryRoots(transcripts: "/t", summaryOut: "/s", dailyOut: "", audioDir: "/a")
    let r3 = libraryRoots(transcripts: "/t", summaryOut: "/s", dailyOut: "/d", audioDir: "/a")
    check("library: output-dir fallback chain matches the pipeline",
          r1.summaries == "/t" && r1.daily == "/t"
              && r2.summaries == "/s" && r2.daily == "/s"
              && r3.daily == "/d")
    // Scan over a real (temp) tree: month subdirs, root-level files, same-stem and "-sum" summaries,
    // audio pairing, digest joining its day, foreign files ignored.
    do {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mr-lib-\(UUID().uuidString)")
        let t = root.appendingPathComponent("t/2026-03"), s = root.appendingPathComponent("s/2026-03")
        let d = root.appendingPathComponent("d/2026-03"), a = root.appendingPathComponent("a/2026-03")
        for dir in [t, s, d, a] { try? fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        func touch(_ dir: URL, _ name: String) { fm.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data("x".utf8)) }
        touch(t, "2026-03-02-1030-daily-standup.md")
        touch(t, "2026-03-02-1400-project-kickoff.md")
        touch(t, "2026-03-02-1500-side-by-side.md")
        touch(t, "2026-03-02-1500-side-by-side-sum.md") // summaryOut="" style — a summary, not a transcript
        touch(t, "stray-notes.md") // no date — ignored
        touch(t.deletingLastPathComponent(), "2026-03-01-0900.md") // root-level file, older day
        touch(s, "2026-03-02-1400-project-kickoff.md") // dedicated-dir summary
        touch(d, "2026-03-02.md") // the digest
        touch(a, "2026-03-02-1400-project-kickoff.wav")
        touch(a, "2026-03-02-1400.wav") // different stem, SAME minute as the kickoff — orphan row
        touch(a, "2026-03-02-1030-daily-standup.m4a")
        touch(a, "2026-03-01-1752.m4a") // no transcript — must surface as its own audio row
        let days = scanLibrary(transcriptsDir: root.appendingPathComponent("t"),
                               summaryDir: root.appendingPathComponent("s"),
                               dailyDir: root.appendingPathComponent("d"),
                               audioDir: root.appendingPathComponent("a"))
        let day2 = days.first
        let kickoff = day2?.entries.first { $0.title == "project kickoff" }
        let standup = day2?.entries.first { $0.title == "daily standup" }
        let orphan = days.last?.entries.first { $0.kind == .audio }
        let kickoffIdx = day2?.entries.firstIndex { $0.title == "project kickoff" } ?? -1
        let sameMinuteIdx = day2?.entries.firstIndex { $0.kind == .audio && $0.time == "14:00" } ?? -1
        check("library: scan pairs transcripts with summaries/audio, digests join their day, strays skipped",
              days.count == 2
                  && days.first?.day == "2026-03-02" && days.last?.day == "2026-03-01"
                  && day2?.entries.first?.kind == .digest // digest sorts first
                  && day2?.entries.count == 5 // digest + 3 transcripts + same-minute orphan audio
                  && kickoff?.summaryURL != nil && kickoff?.audioURL != nil
                  && standup?.summaryURL == nil && standup?.audioURL != nil
                  && kickoffIdx >= 0 && sameMinuteIdx > kickoffIdx // same minute: transcript first
                  && days.last?.entries.count == 2 // 09:00 transcript + the orphan audio row
                  && orphan?.time == "17:52" && orphan?.audioURL == orphan?.url)
        // A side-by-side "-sum" file attaches to its transcript when summaries live beside transcripts.
        let side = scanLibrary(transcriptsDir: root.appendingPathComponent("t"),
                               summaryDir: root.appendingPathComponent("t"),
                               dailyDir: nil, audioDir: nil)
        let sideEntry = side.first?.entries.first { $0.title == "side by side" }
        check("library: a '-sum' sibling is the transcript's summary, never its own row",
              sideEntry?.summaryURL?.lastPathComponent == "2026-03-02-1500-side-by-side-sum.md")
        try? fm.removeItem(at: root)
    }
    // Markdown rendering — the exact shapes macrec's own documents emit, plus the garbage that
    // must degrade to plain text instead of crashing (calendar-notes art, unterminated markers).
    // Markdown rendering — the exact shapes macrec's own documents emit, plus the garbage that
    // must degrade to plain text instead of crashing (calendar-notes art, unterminated markers).
    do {
        let md = """
        # Title
        ## Section
        > a note
        - bullet **bold** and `code`
          - nested
        1. numbered
        [audio](../a/x.wav) and https://example.com/page.
        -::~:~:: calendar art ::~:~::-
        plain *italic* tail
        """
        let base = URL(fileURLWithPath: "/t/2026-03/doc.md")
        // The link ALLOWLIST is a rule, not a renderer detail — it outlived the attributed-string
        // renderer that W3 retired, and both the web surface and the exporters read it here.
        check("markdown rules: web/mail/file/relative resolve, junk and app schemes never do",
              MarkdownRules.resolveLink("https://ok.example", baseURL: nil) != nil
                  && MarkdownRules.resolveLink("mailto:a@b.example", baseURL: nil) != nil
                  && MarkdownRules.resolveLink("obsidian://open?vault=x", baseURL: nil) != nil
                  && MarkdownRules.resolveLink("../a/x.wav", baseURL: base)?.path == "/t/a/x.wav"
                  && MarkdownRules.resolveLink("javascript:alert(1)", baseURL: base) == nil
                  && MarkdownRules.resolveLink("macrec-seek:12", baseURL: nil) == nil
                  && MarkdownRules.resolveLink("../a/x.wav", baseURL: nil) == nil)
        // W1 (DESIGN-webview-ui.md §4): the HTML renderer honors the SAME earned contract, asserted
        // on its HTML output — structure, gates, escapes — with the incident shapes.
        let wh = WebDetail.renderBody(md)
        check("webdetail: headings/lists/bold/code render, markers consumed, hostile HTML stays inert",
              wh.contains("<h1>Title</h1>") && wh.contains("<h2>Section</h2>")
                  && wh.contains("<strong>bold</strong>") && wh.contains("<code>code</code>")
                  && wh.contains("<ol>") && !wh.contains("**")
                  && !WebDetail.renderBody("<img src=http://evil/x onerror=hack>").contains("<img")
                  && WebDetail.renderBody("<img src=http://evil/x onerror=hack>").contains("&lt;img")
                  // Garbage degrades to text instead of crashing (calendar art, unterminated
                  // markers, empty input) and a fence shows verbatim without its markers.
                  && wh.contains("-::~:~:: calendar art ::~:~::-")
                  && !WebDetail.renderBody("**unterminated\n`lone tick\n*stars **everywhere").isEmpty
                  && WebDetail.renderBody("").isEmpty
                  && WebDetail.renderBody("```\nraw -::~ art\n```\nafter").contains("<pre><code>raw -::~ art")
                  && !WebDetail.renderBody("```\nraw -::~ art\n```\nafter").contains("```")
                  // Bullets are a list, all three rule spellings draw one, a bare-CR file (classic
                  // Mac endings) normalizes, and a relative link works in PROSE, not just in a list
                  // — each one a shape the retired renderer had and the migration nearly dropped.
                  && wh.contains("<ul>")
                  && WebDetail.renderBody("a\n---\nb").contains("<hr>")
                  && WebDetail.renderBody("a\n***\nb").contains("<hr>")
                  && WebDetail.renderBody("a\n___\nb").contains("<hr>")
                  && WebDetail.renderBody("## N\rHello\r").contains("<h2>N</h2>")
                  && !WebDetail.renderBody("## N\rHello\r").contains("\r")
                  && WebDetail.renderBody("see [rec](../a/x.wav) inline",
                                          baseURL: URL(fileURLWithPath: "/t/2026-03/doc.md"))
                  .contains("href=\"file:///t/a/x.wav\""))
        check("webdetail: CRLF normalizes, seek stamp beats the table branch, cell-count gates tables",
              WebDetail.renderBody("# A\r\n> q\r\n").contains("<h1>A</h1>")
                  && WebDetail.renderBody("[14:01:12] Me: a | b\n|---|---|").contains("class=\"stamp\"")
                  && !WebDetail.renderBody("[14:01:12] Me: a | b\n|---|---|").contains("<table>")
                  && !WebDetail.renderBody("a | b\n|---|\nx").contains("<table>")   // 2 cells vs 1 — no grid
                  && WebDetail.renderBody("a | b\n|---|---|\nc | d | e").contains("<td>d</td>")
                  && !WebDetail.renderBody("a | b\n|---|---|\nc | d | e").contains(">e<")   // ragged truncates
                  && WebDetail.renderBody("[w](https://e/Rust_(lang))").contains("href=\"https://e/Rust_(lang)\"")
                  && !WebDetail.renderBody("[99:99:99] Me: x").contains("class=\"stamp\""))  // shared stamp parser bounds
        // W2: the web transcript mints the SAME seek links as the text view (shared offset math),
        // checkbox anchors carry the SOURCE line the toggler edits, and the app schemes route
        // back into the app — never to the system. No audio start → a stamp stays plain.
        check("webdetail: seek mints via shared math, checkbox anchors carry source lines",
              WebDetail.renderBody("[14:01:12] Me: hi", transcriptStart: 50400).contains("href=\"macrec-seek:72\"")
                  && !WebDetail.renderBody("[14:01:12] Me: hi").contains("macrec-seek")
                  && WebDetail.renderBody("- [ ] a\n- [x] b").contains("macrec-check://0")
                  && WebDetail.renderBody("- [ ] a\n- [x] b").contains("macrec-check://1")
                  && webNavigationDecision(scheme: "macrec-seek", fileInAllowedRoot: false) == .appEvent
                  && webNavigationDecision(scheme: "macrec-check", fileInAllowedRoot: false) == .appEvent
                  // Document CONTENT can never mint app events — a pasted link stays plain text.
                  && !WebDetail.renderBody("[x](macrec-check://12)").contains("<a href=\"macrec-check")
                  && !WebDetail.renderBody("[s](macrec-seek:9)").contains("<a href=\"macrec-seek")
                  && !WebDetail.renderBody("[s](macrec-check://1)").contains("<a href=\"macrec-check"))
    // §4 link contract, on the SHARED resolver: a relative link resolves against the document (a
    // summary's [recording](x.wav) was dying as plain text here while the text view opened it), a
    // file link hands off to the system rather than rendering a dead anchor, junk stays text.
    let docBase = URL(fileURLWithPath: "/t/2026-03/doc.md")
    check("webdetail: links resolve against the document, file hands off, junk stays plain",
          WebDetail.renderBody("- [recording](../a/x.wav)\n- b: c", baseURL: docBase)
              .contains("href=\"file:///t/a/x.wav\"")
              && !WebDetail.renderBody("[a](../a/x.wav)").contains("<a ")          // no base → text
              && !WebDetail.renderBody("[j](javascript:alert(1))", baseURL: docBase).contains("<a ")
              && webNavigationDecision(scheme: "file", fileInAllowedRoot: false) == .openExternally
              && webNavigationDecision(scheme: "file", fileInAllowedRoot: true) == .allowLocal)
        // W1 §2 pins: the CSP ships in every page, and a crafted link URL cannot break out of its
        // href attribute (quotes escape — the P0 the security pass caught).
        check("webdetail: CSP meta ships and hostile link URLs never reach an href",
              WebDetail.page("x").contains("default-src 'none'")
                  // A crafted quote can't break out of the href: URL parsing percent-encodes it
                  // (observed: https://e/%22style=%22position:fixed%22).
                  && !WebDetail.renderBody("[x](https://e/\"style=\"position:fixed\")").contains("\"style=\"")
                  && WebDetail.renderBody("[x](https://e/\"style=\"position:fixed\")").contains("%22")
                  // ...and a legitimate "&" is escaped EXACTLY once (the regex reads escaped text,
                  // so the captured URL is un-escaped before parsing and escaped once on the way in).
                  && WebDetail.renderBody("[q](https://e/?a=1&b=2)").contains("href=\"https://e/?a=1&amp;b=2\""))
        check("webdetail: head metadata clusters, preamble chips, speakers get their column",
              WebDetail.renderBody("# T\n\n> auto note\n\n- Time: 10:00\n- Docs: x\n\n## S").contains("<dl class=\"meta\">")
                  && WebDetail.renderBody("# T\n\n> auto note\n\n- Time: 10:00\n- Docs: x\n\n## S").contains("class=\"note\"")
                  && WebDetail.renderBody("## S\n> quoted").contains("<blockquote>")   // real quotes stay quotes
                  && !WebDetail.renderBody("## S\n> quoted").contains("note")
                  && WebDetail.renderBody("[14:01:12] Me: hello").contains("<span class=\"who\">Me</span>")
                  && !WebDetail.renderBody("- just a sentence\n- another plain one").contains("<dl"))
        check("library: every kind but audio has a document to render",
              libraryExportEnabled(.transcript) && !libraryExportEnabled(.audio))
        check("webdetail: caps hold — megabyte docs go plain <pre>, bracket-flood lines skip styling",
              WebDetail.renderBody(String(repeating: "x", count: MarkdownRules.renderCap + 1)).hasPrefix("<pre>")
                  && !WebDetail.inline(String(repeating: "[", count: MarkdownRules.inlineLineCap + 1)).contains("<")
                  && WebDetail.inline("see https://ok.example/p. next").contains("href=\"https://ok.example/p\"")
                  && WebDetail.inline("see https://ok.example/p. next").contains("</a>. next"))
        // Review-round regressions, pinned on the HTML the user reads now: a language-tagged
        // fence keeps its body and loses its markers, a |-line with NO separator stays prose,
        // and task markers are consumed into real checkboxes.
        check("webdetail: language fence, separator-less pipes, and task markers",
              WebDetail.renderBody("```swift\nlet x = 1\n```").contains("<pre><code>let x = 1")
                  && !WebDetail.renderBody("```swift\nlet x = 1\n```").contains("swift")
                  && !WebDetail.renderBody("| x | y |\nno separator").contains("<table>")
                  && WebDetail.renderBody("| x | y |\nno separator").contains("| x | y |")
                  && WebDetail.renderBody("- [ ] call the vendor\n- [x] send minutes")
                  .contains("class=\"done\"")
                  && !WebDetail.renderBody("- [ ] call the vendor\n- [x] send minutes").contains("[ ]"))
    }
    // 선택 다시 붙이기 — 녹음이 한 시간마다 떨어지는 앱에서 목록은 사용자가 가만히 있어도 바뀐다.
    // 자리(`날짜~순번`)로 지목한 선택은 그때 다른 줄을 가리키므로, 읽던 문서가 소리 없이 다른
    // 회의로 바뀐다. 옛 AppKit 창은 다시 붙였고 새 창은 안 붙이고 있었다.
    let rbOld = libraryFixtureDays()
    let rbDay = rbOld[0].day
    let rbFresh = LibraryEntry(day: rbDay, time: "15:00", title: "새 회의", kind: .transcript,
                               url: URL(fileURLWithPath: "/tmp/rb-fresh.md"), summaryURL: nil, audioURL: nil)
    // 새 회의가 다이제스트 바로 뒤에 꽂혀 킥오프(자리 1)를 자리 2로 민다.
    let rbNew = [LibraryDay(day: rbDay, entries: [rbOld[0].entries[0], rbFresh] + rbOld[0].entries.dropFirst())]
        + Array(rbOld.dropFirst())
    let rbKey = WebChrome.rowKey(day: rbDay, index: 1)
    let rbAnchor = libraryAnchor(key: rbKey, in: rbOld)          // 14:00 트랜스크립트 = 킥오프
    // 요약이 나중에 도착해 항목이 달라져도 같은 회의다 — 그때야말로 선택을 지켜야 할 순간이다.
    var rbSummarized = rbNew
    let rbKick = rbNew[0].entries[2]
    rbSummarized[0].entries[2] = LibraryEntry(day: rbKick.day, time: rbKick.time, title: rbKick.title,
                                              kind: rbKick.kind, url: rbKick.url,
                                              summaryURL: URL(fileURLWithPath: "/tmp/late-sum.md"),
                                              audioURL: rbKick.audioURL)
    check("library: 새 회의가 저장돼 순번이 밀려도 보던 회의를 계속 본다 (사용자 클릭은 안 건드린다)",
          rbAnchor?.time == "14:00" && rbAnchor?.kind == .transcript
              && libraryEntry(at: rbKey, in: rbNew)?.title == "새 회의"                 // 자리만 믿으면 새 회의가 열린다
              && rebindSelection(days: rbNew, key: rbKey, anchor: rbAnchor, userMoved: false).key
              == WebChrome.rowKey(day: rbDay, index: 2)                                  // 되짚어 따라간다
              // 요약이 늦게 도착해 항목이 바뀌어도 놓지 않는다 (항목 전체를 신원으로 쓰면 여기서 놓친다).
              && rebindSelection(days: rbSummarized, key: rbKey, anchor: rbAnchor, userMoved: false).key
              == WebChrome.rowKey(day: rbDay, index: 2)
              // 방금 다른 줄을 눌렀으면 자리를 믿는다 — 아니면 클릭이 앞 선택으로 되돌아간다.
              && rebindSelection(days: rbNew, key: rbKey, anchor: rbAnchor, userMoved: true).key == rbKey
              // 그 회의가 사라지면 선택을 놓는다 — 목록에 없는 문서가 오른쪽에 남으면 안 된다.
              && rebindSelection(days: [LibraryDay(day: rbDay, entries: [rbOld[0].entries[0]])],
                                 key: rbKey, anchor: rbAnchor, userMoved: false).key == nil)
    // 회의 머리 — 파이프라인이 쓴 줄을 그대로 읽는다. 라벨은 저장할 때 쓴 표(TranscriptL10n)에서
    // 오므로, 파일 언어가 바뀌어도 머리말이 조용히 비지 않는다. 실제 볼트 파일의 모양 그대로다.
    let headEN = parseTranscriptHead("""
    # 2026-08-20 10:30–11:00 — team sync

    - Time: 2026-08-20 10:30–11:00 (30 min)
    - Speech: mic 182.7s · sys 99.5s · Model: `ggml-large-v3-turbo.bin`
    - Meeting link: https://example.com/meet/abc
    - Attendees: a@example.com, b@example.com, c@example.com
    - Tags: #transcript #auto

    ## Transcript
    """)
    let headKO = parseTranscriptHead("- 시각: 2026-08-20 09:00–09:45 (45 min)\n- 발화: mic 10.0s · sys 5.0s")
    check("트랜스크립트 머리: 세 언어의 라벨을 읽고, 없는 줄은 0으로 남는다",
          headEN.range == "10:30–11:00" && headEN.minutes == 30
              && headEN.micSeconds == 182.7 && headEN.sysSeconds == 99.5
              && headEN.attendees == 3 && headEN.link == "https://example.com/meet/abc"
              && headKO.range == "09:00–09:45" && headKO.minutes == 45 && headKO.micSeconds == 10
              // 머리가 없는 파일은 빈 값이지 0이라는 측정이 아니다 — 화면이 그 칸을 안 그린다.
              && parseTranscriptHead("# 제목\n\n[10:00:00] Me: 안녕") == TranscriptHead())
    // 문서 한 장을 만드는 것은 창과 스냅샷이 같은 함수다. 스탬프가 없으면 빈 문자열을 돌려주고,
    // 그때 부르는 쪽이 원래 마크다운으로 떨어진다 — 회의 아닌 파일에 "길이 30분"을 그리지 않는다.
    let docWithStamps = WebChrome.transcriptDocHTML(title: "킥오프", day: "2026-03-02",
                                                    text: SnapshotFixture.md, audioDuration: 3600,
                                                    elapsed: true, showSilence: true, seekable: true)
    check("트랜스크립트 문서: 머리+악보가 한 함수에서 나오고, 스탬프가 없으면 빈 문자열",
          docWithStamps.contains("킥오프") && docWithStamps.contains("dband thead")
              && docWithStamps.contains("class=\"score\"")
              && docWithStamps.contains("Length")
              && WebChrome.transcriptDocHTML(title: "x", day: "2026-03-02", text: "# 스탬프 없음",
                                             audioDuration: nil, elapsed: true, showSilence: true,
                                             seekable: false).isEmpty)
    // 본문 검색 캐시 — 검색어가 살아 있는 동안 화면을 다시 그릴 때마다 라이브러리를 통째로 다시
    // 읽고 있었다(195개 6MB). 안 바뀐 파일은 캐시에서 나오고, 바뀐 파일만 다시 읽는다.
    do {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macrec-body-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let a = root.appendingPathComponent("a.md"), b = root.appendingPathComponent("b.md")
        try? "ALPHA one".write(to: a, atomically: true, encoding: .utf8)
        try? "BETA two".write(to: b, atomically: true, encoding: .utf8)
        let first = searchBodies([a, b], cache: [:])
        // 캐시를 실제로 쓰는지는 "수정 시각은 그대로인데 캐시 텍스트만 다른 것"을 넣어 본다.
        // 그 텍스트가 나오면 파일을 안 읽었다는 뜻이다 — 디스크에는 그 문자열이 없다.
        let marker = [a: (stamp: first.cache[a]?.stamp ?? .distantPast, text: "cached marker")]
        let served = searchBodies([a], cache: marker)
        // 파일이 바뀌면 다시 읽는다. 수정 시각을 확실히 벌려 초 단위 반올림에 걸리지 않게 한다.
        try? "GAMMA three".write(to: a, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 10_000)],
                                               ofItemAtPath: a.path)
        let changed = searchBodies([a], cache: first.cache)
        check("검색 캐시: 안 바뀐 파일은 안 읽고, 바뀐 파일은 다시 읽고, 목록에서 빠진 파일은 캐시에서 사라진다",
              first.bodies[a] == "alpha one" && first.bodies[b] == "beta two"   // 소문자로 접어 둔다
                  && served.bodies[a] == "cached marker"                        // 디스크를 안 읽었다
                  && changed.bodies[a] == "gamma three"                         // 수정 시각이 달라 다시 읽었다
                  && changed.cache[b] == nil && changed.cache.count == 1        // 목록에 없는 것은 안 들고 있는다
                  // 읽을 수 없는 파일은 조용히 빠진다 — 스캔이 잡은 파일이 그 사이 지워질 수 있다.
                  && searchBodies([root.appendingPathComponent("gone.md")], cache: [:]).bodies.isEmpty)
        try? FileManager.default.removeItem(at: root)
    }
    // 창을 끄는 띠. 웹뷰가 그 자리를 먹으면 창이 안 움직인다 — 눈으로는 확인이 안 되는 성질이라
    // 뷰 계층에 직접 묻는다. 사용자가 두 번 "창이 안 움직인다"고 알려줬고, 두 번 다 이 검사가
    // 없어서 못 잡았다.
    let dragDepth = WebWindow.shared.windowDragDepthForTest()
    // 창을 열 때는 언제나 목적지를 말한다. 안 그러면 상태 화면을 보다 닫은 뒤 "Library…"를 눌러도
    // 상태가 떠서, 메뉴 항목의 이름이 거짓말이 된다.
    check("창 열기: 목적지를 지정해서 열고, 모르는 목적지는 라이브러리로 떨어진다",
          openSection("status") == "status" && openSection("view") == "view"
              && openSection("library") == "library" && openSection("nosuch") == "library"
              && openSection("") == "library")
    // 삭제는 "딸린 파일을 휴지통으로 보냅니다"라고 약속한다. 창이 그 목록을 다시 적고 있었고,
    // 다이제스트의 사이드카와 보관 정책이 바꿔 놓은 오디오(.wav↔.m4a)가 남았다 — 순수 함수가
    // 이미 답하는 것을 두 번 적으면 한쪽만 고쳐진다.
    do {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macrec-del-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let md = root.appendingPathComponent("2026-03-02-1400-x.md")
        let sum = root.appendingPathComponent("2026-03-02-1400-x-sum.md")
        let m4a = root.appendingPathComponent("2026-03-02-1400-x.m4a")
        let wav = root.appendingPathComponent("2026-03-02-1400-x.wav")
        for u in [md, sum, m4a, wav] { try? "x".write(to: u, atomically: true, encoding: .utf8) }
        let e = LibraryEntry(day: "2026-03-02", time: "14:00", title: "x", kind: .transcript,
                             url: md, summaryURL: sum, audioURL: m4a)
        // 보관 정책이 wav를 m4a로 바꿔 두면 항목은 m4a만 안다. 그래도 둘 다 가야 한다.
        let set = libraryDeletionSet(e)
        check("삭제: 트랜스크립트·요약·오디오 둘 다 목록에 들어간다 (약속한 대로)",
              Set(set.map(\.lastPathComponent))
                  == ["2026-03-02-1400-x.md", "2026-03-02-1400-x-sum.md",
                      "2026-03-02-1400-x.m4a", "2026-03-02-1400-x.wav"]
                  // 다이제스트는 구조화 사이드카가 함께 간다.
                  && libraryDeletionSet(LibraryEntry(day: "2026-03-02", time: nil, title: nil, kind: .digest,
                                                     url: root.appendingPathComponent("2026-03-02.md"),
                                                     summaryURL: nil, audioURL: nil))
                  .map(\.lastPathComponent) == ["2026-03-02.md", "2026-03-02.json"])
        try? FileManager.default.removeItem(at: root)
    }
    // 요약 다시 — 요약이 실패한 회의를 되살리는 유일한 길이다. 상태 화면의 Retry는 파이프라인
    // 전체를 다시 미는 것이라 옛 파일 하나를 다시 요약하지 못한다. 새 창에 이 길이 없었다.
    check("요약 슬롯: 눌러서 요약이 나올 때만 버튼이 있고, 도는 중에는 버튼이 아니라 표시다",
          // 실패했으면 다시 시도할 버튼 + 이유
          WebChrome.docActions(rowKey: "k", canExport: true, pendingDelete: false,
                               summary: librarySummarySlot(kind: .transcript, hasInvocation: true,
                                                           writesSummaryFile: true, hasSummary: false,
                                                           phase: .failed("exit 1")))
              .contains("macrec-rerun:k")
              // 도는 중에는 링크가 아니다 — 두 번 누르면 같은 파일에 두 프로세스가 붙는다.
              && !WebChrome.docActions(rowKey: "k", canExport: true, pendingDelete: false,
                                       summary: librarySummarySlot(kind: .transcript, hasInvocation: true,
                                                                   writesSummaryFile: true, hasSummary: true,
                                                                   phase: .running))
              .contains("macrec-rerun:")
              // 돌릴 수 없는 설정이면 버튼이 아예 없다 — 눌러도 아무 일 없는 버튼을 그리지 않는다.
              && !WebChrome.docActions(rowKey: "k", canExport: true, pendingDelete: false,
                                       summary: librarySummarySlot(kind: .transcript, hasInvocation: false,
                                                                   writesSummaryFile: true, hasSummary: false,
                                                                   phase: .idle))
              .contains("macrec-rerun:")
              // 다이제스트 행에는 요약할 것이 없다.
              && !WebChrome.docActions(rowKey: "k", canExport: false, pendingDelete: false,
                                       summary: librarySummarySlot(kind: .digest, hasInvocation: true,
                                                                   writesSummaryFile: true, hasSummary: false,
                                                                   phase: .idle))
              .contains("macrec-rerun:")
              && webEvent(URL(string: "macrec-rerun:2026-03-02~1")!) == .rerun(rowKey: "2026-03-02~1")
              && webEvent(URL(string: "macrec-rerun:")!) == nil)
    // 오디오만 있는 줄. WAV를 UTF-8로 읽으려다 실패해서 "파일을 읽지 못했습니다"가 떴다 —
    // 파일은 멀쩡하고 글이 아닐 뿐이라, 못 읽었다고 말하는 것은 거짓말이었다.
    let audioDoc = WebChrome.audioOnlyHTML(title: nil, day: "2026-03-01", time: "17:52")
    check("오디오만 있는 줄: 못 읽었다고 하지 않고 소리만 있다고 말한다",
          audioDoc.contains(t("Audio only — this one was never transcribed."))
              && !audioDoc.contains(t("Could not read the file."))
              && audioDoc.contains("17:52") && audioDoc.contains(t("(untitled)"))
              // 그 줄에는 내보낼 문서가 없다 — 버튼도 없다.
              && !libraryExportEnabled(.audio))
    // 검색은 요약 본문도 읽는다. 결정 사항을 찾는 사람은 요약에서 찾는데, 트랜스크립트 본문만
    // 보고 있었다 — 검색창에는 "제목과 본문에서 찾기"라고 적혀 있다.
    do {
        let tx = URL(fileURLWithPath: "/tmp/s-tx.md"), sum = URL(fileURLWithPath: "/tmp/s-sum.md")
        let e = LibraryEntry(day: "2026-03-02", time: "14:00", title: "회의", kind: .transcript,
                             url: tx, summaryURL: sum, audioURL: nil)
        let days = [LibraryDay(day: "2026-03-02", entries: [e])]
        // 창이 하는 것과 같은 합침: 자기 본문 + 요약 본문이 한 문자열이다.
        let merged = [tx: "발화만 있는 말\n결재선을 다시 잡기로 했다"]
        check("검색: 요약에만 있는 말도 걸린다",
              libraryFiltered(days, filter: "결재선", content: merged).count == 1
                  // 어느 쪽에도 없으면 안 걸린다 — 합쳤다고 아무거나 걸리면 안 된다.
                  && libraryFiltered(days, filter: "없는말", content: merged).isEmpty
                  // 제목으로 걸린 행은 스니펫이 필요 없다(이유가 이미 보인다).
                  && libraryMetadataMatches(e, filter: "회의")
                  && !libraryMetadataMatches(e, filter: "결재선"))
    }
    // 파일 이름을 그대로 옮겨 적은 첫 H1은 제목이 아니라 파일 이름이다. 볼트의 요약 200개가
    // 제목 둘을 얹고 있다(파이프라인은 고쳤지만 이미 저장된 것은 그대로다).
    check("문서: 파일 이름을 옮겨 적은 첫 H1만 걷어내고, 진짜 제목은 남긴다",
          strippedSlugHeading("# 2026-08-20-1030-team-sync\n\n# Team sync summary\n\nbody",
                              stem: "2026-08-20-1030-team-sync") == "# Team sync summary\n\nbody"
              // 하이픈을 편 모양도 같은 것으로 본다.
              && strippedSlugHeading("# 2026 08 20 team sync\n\nbody", stem: "2026-08-20-team-sync")
              == "body"
              // 진짜 제목은 절대 안 지운다 — 슬러그 하나 남는 편이 제목을 잃는 것보다 낫다.
              && strippedSlugHeading("# Team sync summary\n\nbody", stem: "2026-08-20-1030-team-sync")
              == "# Team sync summary\n\nbody"
              // H1이 아니면 손대지 않는다.
              && strippedSlugHeading("## 2026-08-20-x\n\nbody", stem: "2026-08-20-x")
              == "## 2026-08-20-x\n\nbody"
              && strippedSlugHeading("", stem: "x") == "")
    check("웹 창: 위쪽 띠를 누르면 창이 끌린다 (드래그 깊이 \(Int(dragDepth))pt)", dragDepth >= 44)
    // 언어 — 번역 빠진 문구는 영어로 새어 나온다. 사람 눈으로는 못 잡는다: 영어 화면에서는 원래
    // 영어고, 한국어 화면에서는 한 줄만 영어라 눈에 안 띈다. 그래서 모든 화면을 각 언어로 그린 뒤
    // "번역이 없어서 영어를 그대로 냈다"고 기록된 키가 하나라도 있는지 본다.
    do {
        let saved = Pref.d.string(forKey: UILang.key)
        let langDays = libraryFixtureDays()
        let langSide = """
        {"date":"2026-03-02","decisions":[{"text":"d","meeting":"m"}],
         "actionItems":[{"text":"a","owner":"me","done":false}],
         "facts":{"recordedSeconds":3600,
                  "meetings":[{"title":"m","startSeconds":32400,"seconds":600},{"title":"","startSeconds":36000,"seconds":600}],
                  "speech":[{"speaker":"me","seconds":100}]}}
        """
        /// 창이 그릴 수 있는 모든 화면. 새 화면을 만들면 여기에 한 줄 — 안 그리면 그 화면의 번역
        /// 누락은 영원히 안 잡힌다.
        func renderEveryScreen() -> String {
            var out = WebChrome.rail(section: "library", capture: ("x", "ok"))
            out += WebChrome.listHeader(monthMode: false, digestOnly: true, query: "q")
            out += WebChrome.listRows(langDays, selectedKey: nil, today: "2026-03-02", yesterday: "2026-03-01")
            out += WebChrome.listRows([], selectedKey: nil, today: "", yesterday: "")
            out += WebChrome.monthHTML(month: "2026-03", entriesByDay: entriesByDayMap(langDays),
                                       today: "2026-03-02", selectedKey: nil)
            let rows = todayHealth(HealthInputs())
            out += WebChrome.statusHTML(rows, hero: healthHero(rows))
            out += WebChrome.liveHTML(active: true, lines: "")
            out += WebChrome.liveHTML(active: false, lines: "")
            out += WebChrome.viewOptionsHTML { _ in nil }
            out += WebChrome.docActions(rowKey: "k", canExport: true, pendingDelete: false,
                                        tabs: docTabs, currentTab: "summary")
            out += WebChrome.docActions(rowKey: "k", canExport: true, pendingDelete: true)
            out += WebChrome.playerHTML(duration: 3600, at: 60, playing: true)
            out += WebChrome.playerHTML(duration: 3600, at: 60, playing: false)
            out += WebChrome.transcriptDocHTML(title: "t", day: "2026-03-02", text: SnapshotFixture.md,
                                               audioDuration: 3600, elapsed: true,
                                               showSilence: true, seekable: true)
            out += parseDigestSidecar(langSide).map { WebChrome.digestSpaceHTML($0) } ?? ""
            out += WebChrome.libraryPage(days: [], selectedKey: nil, body: nil,
                                         today: "2026-03-02", yesterday: "2026-03-01", capture: nil)
            out += uiSpan(4000) + uiSpan(90) + uiSpan(5) + uiSpan(0) + uiSpanUnit(60) + uiHourTick(9)
            out += uiDayHeadline("2026-03-02", today: "2026-03-02", yesterday: "2026-03-01")
            out += uiDayHeadline("2026-03-01", today: "2026-03-02", yesterday: "2026-03-01")
            out += uiDayHeadline("2026-02-14") + uiMonthTitle("2026-03")
            return out
        }
        var missed: [String: [String]] = [:]
        for lang in UILang.choices.map(\.id) {
            Pref.d.set(lang, forKey: UILang.key)
            uiTextMisses = []
            _ = renderEveryScreen()
            if !uiTextMisses.isEmpty { missed[lang] = uiTextMisses.sorted() }
        }
        Pref.d.set(saved, forKey: UILang.key)
        for (lang, keys) in missed { elog("selftest: \(lang) 번역 없음 — \(keys.joined(separator: " | "))") }
        check("언어: 모든 화면을 각 언어로 그려도 번역이 빠진 문구가 없다", missed.isEmpty)
        // 그리고 실제로 말이 바뀌는지. 표만 채우고 t()를 안 태운 문구는 위 검사를 통과한다.
        Pref.d.set("ko", forKey: UILang.key)
        let ko = renderEveryScreen()
        Pref.d.set("en", forKey: UILang.key)
        let en = renderEveryScreen()
        Pref.d.set(saved, forKey: UILang.key)
        check("언어: 한국어로 고르면 화면이 실제로 한국어가 된다",
              ko.contains("라이브러리") && ko.contains("요약만") && ko.contains("오늘 · 3월 2일")
                  && en.contains("Library") && en.contains("Digests") && en.contains("Today · Mar 2")
                  && !en.contains("라이브러리"))
    }
    // 달력의 칩. 월 모드에서는 그리드가 문서 자리를 통째로 쓰므로, 거기 머문 채 줄을 고르면
    // 고른 문서가 그려질 곳이 없다 — 칩이 눌러도 아무 일 없는 링크가 됐다.
    let inMonth = applyWebEvent(.view(month: true), to: WebLibraryState()).state
    let afterChip = applyWebEvent(.open(rowKey: "2026-03-02~1"), to: inMonth).state
    check("달력: 칩을 누르면 월 모드에서 나와 그 문서가 그려진다",
          inMonth.monthMode && !afterChip.monthMode && afterChip.selectedKey == "2026-03-02~1"
              // "+N"도 같은 이유로 목록으로 내려간다 — 그리드에 다 못 넣은 것을 볼 곳이 목록이다.
              && !applyWebEvent(.day("2026-03-02"), to: inMonth).state.monthMode
              // 검색도 마찬가지. 달력은 검색어로 안 좁히므로 월 모드에 머물면 검색창이 죽는다.
              && !applyWebEvent(.find(query: "kickoff"), to: inMonth).state.monthMode
              // 지우는 것은 모드를 안 건드린다 — 달력을 보다가 ×를 눌렀는데 목록으로 튀면 안 된다.
              && applyWebEvent(.find(query: ""), to: inMonth).state.monthMode)
    // 빈 화면. 셋은 서로 다른 이유이고 서로 다른 화면이 필요하다 — 전에는 어느 경우든 문서 칸에
    // "왼쪽에서 하나 고르세요"였고, 목록이 비어 있을 때 그것은 거짓말이다. 고를 것이 없다.
    // 확인을 켜 놓고 선택을 놓으면, 물어볼 곳 없이 켜진 채로 남는다 — 들어갈 수는 있는데 나올 수
    // 없는 상태다. 배선 전체를 몰아 보다 나왔다.
    let armed = applyWebEvent(.confirmDelete(rowKey: "d~1"),
                              to: WebLibraryState(selectedKey: "d~1")).state
    check("삭제 확인: 선택을 놓으면 확인도 함께 풀린다",
          armed.pendingDelete == "d~1"
              && applyWebEvent(.find(query: "x"), to: armed).state.pendingDelete == nil
              && applyWebEvent(.scope(digestOnly: true), to: armed).state.pendingDelete == nil)
    // 218건을 왼쪽에 쌓아 두고 오른쪽 4분의 3을 "Pick one on the left."로 비운 채 열렸다.
    do {
        let days = [LibraryDay(day: "2026-09-02", entries: [
            LibraryEntry(day: "2026-09-02", time: "11:00", title: "a", kind: .transcript,
                         url: URL(fileURLWithPath: "/a.md"), summaryURL: nil, audioURL: nil),
            LibraryEntry(day: "2026-09-02", time: "17:00", title: "b", kind: .transcript,
                         url: URL(fileURLWithPath: "/b.md"), summaryURL: nil, audioURL: nil),
        ]), LibraryDay(day: "2026-09-01", entries: [
            LibraryEntry(day: "2026-09-01", time: "10:30", title: "c", kind: .transcript,
                         url: URL(fileURLWithPath: "/c.md"), summaryURL: nil, audioURL: nil),
        ])]
        check("목록에 줄이 있으면 문서 자리를 비워 두지 않는다 — 가장 최근 것이 열린다",
              libraryShownKey(days: days, selectedKey: nil, monthMode: false) == "2026-09-02~0"
                  // 이미 고른 것이 있으면 건드리지 않는다.
                  && libraryShownKey(days: days, selectedKey: "2026-09-01~0", monthMode: false) == "2026-09-01~0"
                  // 달력은 그리드가 문서 자리를 쓴다 — 누르지도 않은 날이 골라져 보이면 안 된다.
                  && libraryShownKey(days: days, selectedKey: nil, monthMode: true) == nil
                  // 고를 것이 없으면 아무것도 고르지 않는다.
                  && libraryShownKey(days: [], selectedKey: nil, monthMode: false) == nil
                  && libraryShownKey(days: [LibraryDay(day: "2026-09-02", entries: [])],
                                     selectedKey: nil, monthMode: false) == nil)
    }
    check("빈 화면: 비어 있는 이유를 구분하고, 걸러서 빈 화면에는 빠져나갈 길이 있다",
          libraryEmptyReason(hasAny: true, shownEmpty: false, query: "", digestOnly: false) == .notEmpty
              && libraryEmptyReason(hasAny: false, shownEmpty: true, query: "", digestOnly: false) == .never
              && libraryEmptyReason(hasAny: true, shownEmpty: true, query: " q ", digestOnly: false) == .noMatch("q")
              && libraryEmptyReason(hasAny: true, shownEmpty: true, query: "", digestOnly: true) == .noDigests
              // 둘 다 걸려 있으면 검색이 먼저다 — 사람이 방금 친 것이 그것이고 빠져나갈 길도 그쪽이다.
              && libraryEmptyReason(hasAny: true, shownEmpty: true, query: "q", digestOnly: true) == .noMatch("q")
              // 아직 아무것도 없을 때 "고르세요"는 거짓말이다.
              && !WebChrome.docEmptyHTML(.never).contains(t("Pick one on the left."))
              && WebChrome.docEmptyHTML(.notEmpty).contains(t("Pick one on the left."))
              // 걸러서 빈 화면에는 되돌리는 주소가 있다.
              && WebChrome.docEmptyHTML(.noMatch("q")).contains("macrec-find:")
              && WebChrome.docEmptyHTML(.noDigests).contains("macrec-scope:all")
              // 막고 있는 것이 있으면 그 줄과 버튼을 그대로 보여준다 — 새로 지어내지 않는다.
              && WebChrome.docEmptyHTML(.never, rows: todayHealth(HealthInputs())).contains("macrec-act:grant")
              // 아무 문제 없으면 문제 줄도 없다. 건강한 줄까지 나열하면 빈 화면이 상태 화면이 된다.
              && !WebChrome.docEmptyHTML(.never, rows: [HealthRow(group: "g", title: "ok", detail: "d",
                                                                  level: .ok, action: .none)]).contains("hrow"))
    // 스탬프의 기준점 — 실제 파일이 잡은 결함이다. 스탬프는 "세그먼트 시작 + whisper 오프셋"인
    // 벽시계이고 오디오는 세그먼트 전체인데, 파일 이름의 시각은 캘린더 이벤트의 시작이다. 그 이름을
    // 기준으로 재면 seek이 그 차이만큼 어긋난다. 아래 숫자는 실제 볼트 파일에서 그대로 가져왔다.
    check("스탬프 기준점: 오디오가 시작한 정시를 잡는다 (회의 이름의 시각이 아니라)",
          // 2026-08-03-1230 회의: 첫 12:00:28, 마지막 12:59:34, WAV 3599.99초 → 12:00 시작.
          transcriptAudioStartSeconds(firstStamp: 12 * 3600 + 28, lastStamp: 12 * 3600 + 59 * 60 + 34,
                                      audioDuration: 3599.992) == 12 * 3600
              // 그 파일의 12:31:00 줄은 오디오의 1860초 자리다. 회의 시작(12:30)으로 재면 60초 —
              // 30분 어긋난 곳에서 재생이 시작된다.
              && transcriptSeekOffset(lineSeconds: 12 * 3600 + 1860, startSeconds: 12 * 3600) == 1860
              && transcriptSeekOffset(lineSeconds: 12 * 3600 + 1860, startSeconds: 12 * 3600 + 1800) == 60
              // 한 시간을 넘긴 세그먼트: 01:00:03~01:52:29, WAV 3159초 → 정시(01:00)가 맞는다.
              && transcriptAudioStartSeconds(firstStamp: 3603, lastStamp: 6749,
                                             audioDuration: 3159.06) == 3600
              // 회전 주기가 짧으면 정시는 너무 이르다. "마지막 스탬프는 오디오 안에 있다"가 조인다.
              && transcriptAudioStartSeconds(firstStamp: 12 * 3600 + 1830, lastStamp: 12 * 3600 + 2400,
                                             audioDuration: 900) == 12 * 3600 + 1500
              // 첫 스탬프보다 늦게 시작할 수는 없다 — 부등식이 그쪽으로 넘어가면 첫 스탬프에 멈춘다.
              && transcriptAudioStartSeconds(firstStamp: 100, lastStamp: 200, audioDuration: 10) == 100
              // 오디오가 없으면 조일 것이 없다. 그래도 정시는 이름보다 낫다.
              && transcriptAudioStartSeconds(firstStamp: 12 * 3600 + 28, lastStamp: 12 * 3600 + 3000,
                                             audioDuration: nil) == 12 * 3600)
    // 다이제스트의 세 갈래는 실제로 달라야 한다. "타임라인"은 표에만 있고 화면이 없어서, 고르면
    // 공간안이 그대로 나왔다 — 보기 화면에 떠 있는데 눌러도 아무 일 없는 선택지였다.
    do {
        let side = """
        {"date":"2026-03-02","decisions":[{"text":"ship one","meeting":"kickoff"}],
         "actionItems":[{"text":"draft","owner":"me","done":false}],
         "facts":{"recordedSeconds":3600,
                  "meetings":[{"title":"kickoff","startSeconds":50400,"seconds":3600}],
                  "speech":[{"speaker":"me","seconds":100}]}}
        """
        let m = parseDigestSidecar(side)
        let space = m.map { WebChrome.digestSpaceHTML($0) } ?? ""
        let line = m.map { WebChrome.digestTimelineHTML($0) } ?? ""
        check("다이제스트: 공간안과 타임라인이 실제로 다른 화면이다",
              !space.isEmpty && !line.isEmpty && space != line
                  // 머리(날짜·숫자·띠)는 둘이 나눠 쓴다 — 같은 하루가 무엇인지 말하는 곳은 하나다.
                  && space.contains("Mar 2") && line.contains("Mar 2")
                  && space.contains("dband") && line.contains("dband")
                  // 공간안은 결정/할 일 두 열, 타임라인은 시간 순서만.
                  && space.contains("dbody") && !line.contains("dbody")
                  && line.contains("class=\"vt\"")
                  // 회의가 하나도 없는 날에도 타임라인이 빈 껍데기로 남지 않는다.
                  && WebChrome.digestTimelineHTML(DigestModel()).contains(t("No meetings recorded.")))
    }
    // 다이제스트 띠가 파일 이름으로 하루를 라벨링하고 있었다 — 앱에서 가장 공들인 화면에 파일
    // 이름이 새어 나왔다. 쓸 때도 읽을 때도 같은 함수를 지나므로 이미 디스크에 있는 것도 바로잡힌다.
    check("다이제스트: 회의 이름은 파일 이름이 아니라 사람이 읽는 제목이다",
          digestMeetingTitle("2026-09-02-1700-spec-gap-review") == "spec gap review"
              // 시각까지만 있는 이름은 제목이 없다 — 지어내지 않고 비운다.
              && digestMeetingTitle("2026-09-02-1700") == ""
              && digestMeetingTitle("2026-09-02") == ""
              // 이미 사람이 읽는 이름이면 손대지 않는다.
              && digestMeetingTitle("Weekly platform sync") == "Weekly platform sync"
              && digestMeetingTitle("") == "")
    // 그리고 그 이음이 실제로 화면까지 간다. 순수 함수만 검사하면 parseDigestSidecar가 그것을
    // 안 부르게 바뀌어도 전부 초록이다 — 이 앱에서 반복된 결함이 정확히 그 모양이다(조각은 통과,
    // 가운데 배선이 끊김). 그래서 진짜 사이드카를 넣고 나온 타임라인 HTML을 읽는다.
    do {
        let side = """
        {"date":"2026-09-02",
         "meetings":[{"time":"11:00","title":"내부 리뷰"}],
         "decisions":[{"text":"임계값은 실측으로 정한다","meeting":"내부 리뷰"}],
         "actionItems":[],
         "facts":{"recordedSeconds":2219,
                  "meetings":[{"title":"2026-09-02-1100-internal-review",
                               "startSeconds":39601,"seconds":2219}],
                  "speech":[]}}
        """
        let line = parseDigestSidecar(side).map { WebChrome.digestTimelineHTML($0) } ?? ""
        check("다이제스트 타임라인: 결정이 회의 아래에 실제로 붙는다 (머리는 17, 아래는 \"없음\"이 아니라)",
              line.contains("내부 리뷰") && line.contains("임계값은 실측으로 정한다")
                  && !line.contains(t("No decisions"))
                  // 파일 이름은 화면에 남지 않는다.
                  && !line.contains("2026-09-02-1100-internal-review"))
    }
    // 머리는 "결정 17"이라 쓰고 바로 아래 회의마다 "결정 없음"이 떴다 — 결정은 러너가 부른 이름으로
    // 회의를 가리키는데 화면은 앱이 잰 facts의 파일 이름으로 회의를 그려서, 둘이 절대 안 만났다.
    check("다이제스트: 러너가 부른 회의 이름이 앱이 잰 회의에 시각으로 이어 붙는다",
          joinDigestMeetingTitles(startSeconds: [39601, 61255],
                                  stems: ["2026-09-02-1100-internal-review",
                                          "2026-09-02-1700-spec-gap-review"],
                                  runner: [("11:00", "SLI·SLO 정의 내부 리뷰"),
                                           ("17:00", "사양 갭·일정 논의")])
          == ["SLI·SLO 정의 내부 리뷰", "사양 갭·일정 논의"]
              // 30분을 넘게 어긋나면 남남 — 지어내 붙이지 않고 파일 이름의 제목으로 떨어진다.
              && joinDigestMeetingTitles(startSeconds: [39601], stems: ["2026-09-02-1100-internal-review"],
                                         runner: [("15:00", "다른 회의")]) == ["internal review"]
              // 러너 줄 하나는 회의 하나에만 — 같은 이름이 둘에 붙으면 결정이 두 번 달린다.
              && joinDigestMeetingTitles(startSeconds: [39600, 40200],
                                         stems: ["2026-09-02-1100-a", "2026-09-02-1110-b"],
                                         runner: [("11:00", "하나뿐인 이름")])
              == ["하나뿐인 이름", "b"]
              // 러너가 아무 회의도 안 적었으면 전부 파일 이름에서 뽑는다.
              && joinDigestMeetingTitles(startSeconds: [39601], stems: ["2026-09-02-1100-internal-review"],
                                         runner: []) == ["internal review"]
              && clockHMSeconds("11:00") == 39600 && clockHMSeconds("24:00") == nil
              && clockHMSeconds("11") == nil && clockHMSeconds("") == nil)
    // 하루 띠: 한 시간짜리 회의가 하루 일곱 시간 중 9%라 이름을 잃었고, 가장 밝게 그려지는 막대가
    // 아무것도 안 쓰인 흰 덩어리로 남았다. 숫자는 실제 사이드카에서 그대로 가져왔다.
    do {
        let strip = WebChrome.dayStripHTML([
            .init(title: "morning review", startSeconds: 39601, seconds: 2219),
            .init(title: "afternoon sync", startSeconds: 61255, seconds: 3537),
        ])
        check("하루 띠: 한 시간짜리 회의도 막대 안에 이름을 갖는다 (빈 흰 덩어리가 아니라)",
              strip.contains(">morning review<") && strip.contains(">afternoon sync<")
                  // 정말 좁은 막대는 여전히 툴팁이 받는다 — 우겨넣으면 한 글자만 남는다.
                  && !WebChrome.dayStripHTML([
                      .init(title: "long one", startSeconds: 0, seconds: 36000),
                      .init(title: "blink", startSeconds: 36000, seconds: 60),
                  ]).contains(">blink<"))
    }
    // 달력 칸: 칩 수와 칸 높이가 같은 곳에서 나온다. 78px에 칩 셋을 넣었더니 "+N"이 잘렸고,
    // 넘쳤다는 표시가 잘리면 넘쳤다는 사실 자체가 안 보인다 — 실제 라이브러리를 렌더해서 잡았다.
    check("달력 칸: 높이가 칩 수를 따라간다 (넘침 표시가 잘리지 않는다)",
          WebChrome.monthCellMinHeight >= 16 + WebChrome.monthCellChipLimit * 17 + 15
              && WebChrome.css.contains("min-height:\(WebChrome.monthCellMinHeight)px")
              // 그리는 쪽도 같은 수를 쓴다 — 칩 넷을 그려 놓고 셋만큼 높이를 잡으면 도로 잘린다.
              && monthCellChips(Array(repeating: LibraryEntry(day: "2026-03-02", time: "10:00",
                                                              title: "t", kind: .transcript,
                                                              url: URL(fileURLWithPath: "/tmp/x.md"),
                                                              summaryURL: nil, audioURL: nil),
                                      count: WebChrome.monthCellChipLimit + 2),
                                max: WebChrome.monthCellChipLimit).chips.count == WebChrome.monthCellChipLimit)
    // 창을 통째로 몰아 본다 — 이벤트가 상태를 바꾸고 상태가 화면을 바꾸는 그 고리 전체.
    //
    // 지금까지의 검사는 조각을 본다: 주소가 이벤트가 되는지(webEvent), 이벤트가 상태를 바꾸는지
    // (applyWebEvent), 상태가 HTML이 되는지(WebChrome). 셋 다 통과하면서 가운데 배선이 끊어져
    // 있을 수 있다 — 실제로 liveLinesHTML은 아무 데서도 대입되지 않아 라이브 화면이 늘 비어
    // 있었고, 조각 검사는 전부 초록이었다. 그래서 진짜 창에 이벤트를 넣고 나온 화면을 읽는다.
    do {
        let w = WebWindow.shared
        let savedScan = w.scanForWindow
        let savedState = w.state
        let fix = libraryFixtureDays()
        w.scanForWindow = { fix }
        w.healthSample = { HealthInputs() }
        w.state = WebLibraryState()
        w.wireLibrary()
        func page() -> String { w.pageSource?() ?? "" }
        func send(_ e: WebEvent) { w.onEvent?(e) }

        let opened = page()                                    // 막 열린 화면 — 가장 최근 것이 이미 펴져 있다
        send(.open(rowKey: WebChrome.rowKey(day: fix[0].day, index: 1)))
        let onKickoff = page()                                 // "project kickoff"를 고른 화면
        send(.go(section: "status"))
        let onStatus = page()
        send(.go(section: "view"))
        let onView = page()
        send(.go(section: "library"))
        send(.view(month: true))
        let onMonth = page()
        send(.find(query: "kickoff"))
        let onSearch = page()
        send(.find(query: "존재하지-않는-말"))
        let onNoMatch = page()
        send(.find(query: ""))
        // 검색을 지우면 선택도 놓는다. 삭제 확인은 고른 줄의 머리에만 있으므로 다시 골라야 한다.
        send(.open(rowKey: WebChrome.rowKey(day: fix[0].day, index: 1)))
        send(.confirmDelete(rowKey: WebChrome.rowKey(day: fix[0].day, index: 1)))
        let onConfirm = page()
        send(.cancelDelete)
        let afterCancel = page()

        // 상태 화면의 "다시 시도"가 무엇을 다시 돌릴지 들고 창까지 도착한다. 주소(macrec-act:retry)는
        // 대상을 안 싣는다 — 창이 지금 화면의 줄에서 되짚기 때문이다. 그 되짚기가 끊기면 버튼은
        // 살아 있는데 대상이 없다.
        var failedIn = HealthInputs()
        failedIn.summary = .failed("x.md", Date(), reason: "Not logged in")
        failedIn.summaryFailedTranscript = "/tx/2026-07/x.md"
        failedIn.summaryRetryable = true
        w.healthSample = { failedIn }
        var gotAction: HealthAction?
        w.onHealthAction = { gotAction = $0 }
        send(.act(id: "retry"))
        w.healthSample = { HealthInputs() }
        w.onHealthAction = nil

        // 라이브러리가 진짜로 비면 문서 자리도 비어야 한다 — 자동 선택이 그 화면을 가리면 안 된다.
        w.scanForWindow = { [] }
        w.state = WebLibraryState()
        let onEmptyLibrary = page()

        w.scanForWindow = savedScan
        w.state = savedState
        check("웹 창: 이벤트를 넣으면 화면이 실제로 그만큼 바뀐다 (배선 전체)",
              // 열자마자 가장 최근 것이 펴져 있다. 고를 것이 있는데 비운 화면은 일을 시키는 것이다.
              gotAction == .retrySummary(transcript: "/tx/2026-07/x.md")
                  && !opened.contains(t("Pick one on the left."))
                  && opened.contains("macrec-delete-ask:")                       // 진짜 문서가 그려졌다
                  && opened.contains("class=\"row on\"")                         // 그 줄에 불이 들어와 있다
                  // 아무것도 없으면 자동 선택도 없고, 아직 아무것도 없다는 화면이 나온다.
                  && !onEmptyLibrary.contains(t("Pick one on the left."))
                  && onEmptyLibrary.contains(t("Nothing recorded yet"))
                  && !onKickoff.contains(t("Pick one on the left."))
                  && onKickoff.contains("project kickoff")                       // 고른 회의가 본문에 있다
                  && onKickoff.contains("macrec-delete-ask:")                    // 행동 줄이 붙는다
                  && onStatus.contains("macrec-act:")                            // 상태의 버튼
                  && onView.contains("macrec-set:\(UILang.key)/ko")              // 보기의 언어 줄
                  && onMonth.contains("class=\"month\"")                         // 달력
                  && !onMonth.contains("class=\"rows\"")                         // 목록은 내려간다
                  && onSearch.contains("project kickoff")                        // 검색이 걸린다
                  && !onSearch.contains("class=\"month\"")                       // 검색은 목록으로 내려온다
                  && onNoMatch.contains("macrec-find:")                          // 빠져나갈 길
                  && onConfirm.contains("macrec-delete-do:")                     // 확인 화면
                  && !afterCancel.contains("macrec-delete-do:"))                 // 물리면 사라진다
    }
    check("library: player clock formatting",
          libraryClock(0) == "0:00" && libraryClock(61) == "1:01" && libraryClock(3599) == "59:59"
              && libraryClock(3600) == "1:00:00" && libraryClock(-1) == "--:--"
              && libraryClock(.nan) == "--:--")
    // Row/label decisions.
    let fix = libraryFixtureDays()
    // Ordering: the incident was a picked day coming back NEWEST-first. Digest heads the day, then
    // earliest→latest. Tests the pure sort directly (the disk scan just calls it).
    let ordU = URL(fileURLWithPath: "/tmp/ord.md")
    let unordered = [
        LibraryEntry(day: "d", time: "14:00", title: "pm", kind: .transcript, url: ordU, summaryURL: nil, audioURL: nil),
        LibraryEntry(day: "d", time: nil, title: nil, kind: .digest, url: ordU, summaryURL: nil, audioURL: nil),
        LibraryEntry(day: "d", time: "09:00", title: "am", kind: .transcript, url: ordU, summaryURL: nil, audioURL: nil),
    ]
    check("library: a day lists the digest first, then earliest→latest (not reverse)",
          librarySortedEntries(unordered).map { $0.time ?? "digest" } == ["digest", "09:00", "14:00"])
    // Row-icon color: non-blue by rule, and the common transcript is NOT a pale secondary gray.
    check("library: filter keeps matching rows and drops empty days",
          libraryFiltered(fix, filter: "kickoff").count == 1
              && libraryFiltered(fix, filter: "kickoff").first?.entries.count == 1
              && libraryFiltered(fix, filter: "").count == 2
              && libraryFiltered(fix, filter: "digest").first?.entries.first?.kind == .digest
              && libraryFiltered(fix, filter: "zzz").isEmpty)
    // Content (full-text) search: a term that appears ONLY in the body still surfaces the row, via the
    // injected content map — so "저 검색으로 뭘 할 수 있지?" now finds words inside transcripts/summaries.
    // Distinct URLs per entry (the real library has one file each; the shared-URL fixture cannot key content).
    let ctA = URL(fileURLWithPath: "/tmp/ct-standup.md"), ctB = URL(fileURLWithPath: "/tmp/ct-kickoff.md")
    let ctDays = [LibraryDay(day: "2026-03-02", entries: [
        LibraryEntry(day: "2026-03-02", time: "10:00", title: "standup", kind: .transcript, url: ctA, summaryURL: nil, audioURL: nil),
        LibraryEntry(day: "2026-03-02", time: "14:00", title: "kickoff", kind: .transcript, url: ctB, summaryURL: nil, audioURL: nil),
    ])]
    let contentMap = [ctB: "the migration plan and the budget were both approved"]   // "migration" only in kickoff's body
    let ctHit = libraryFiltered(ctDays, filter: "migration", content: contentMap)
    check("library: full-text search finds a term that appears only in the body, not the title",
          libraryFiltered(ctDays, filter: "migration").isEmpty                       // title-only search misses it
              && ctHit.count == 1 && ctHit.first?.entries.count == 1                  // exactly the kickoff row
              && ctHit.first?.entries.first?.title == "kickoff"
              && !libraryMetadataMatches(ctDays[0].entries[1], filter: "migration")   // it's a body-only hit
              && libraryMetadataMatches(ctDays[0].entries[1], filter: "kickoff"))     // title hit is metadata
    // No FALSE phrase match across the transcript↔summary boundary: the window joins the two bodies with a
    // newline (not a space), so a query spanning the seam must not match (review finding).
    check("library: a phrase does not match across the body-join newline",
          libraryFiltered(ctDays, filter: "plan budget", content: [ctB: "the plan\nbudget notes"]).isEmpty
              && libraryFiltered(ctDays, filter: "plan", content: [ctB: "the plan\nbudget notes"]).count == 1)
    // Snippet: the matching line, whitespace-collapsed and clipped with … around the hit — and index math
    // stays sound under a case-fold that changes byte length (was computed on a separate lowercased copy).
    check("library: a content snippet clips around the matched term (case-fold safe)",
          searchSnippet("intro line\nwe discussed the migration plan today\noutro", term: "migration")
              == "we discussed the migration plan today"
              && searchSnippet(String(repeating: "x ", count: 60) + "MIGRATION " + String(repeating: "y ", count: 60),
                               term: "migration")?.hasPrefix("… ") == true
              && searchSnippet("visit the CAFÉ downtown today", term: "café") == "visit the CAFÉ downtown today"
              && searchSnippet("Die STRASSE war voll", term: "strasse") == "Die STRASSE war voll"
              && searchSnippet("nothing here", term: "absent") == nil
              && searchSnippet("body", term: "  ") == nil)
    // Daily-only scope: keeps ONLY digest rows, drops days without one, and still composes with text.
    let txScoped = libraryFiltered(fix, filter: "", onlyKind: .transcript)
    check("library: onlyKind scope keeps digests, composes with the text filter",
          libraryFiltered(fix, filter: "", onlyKind: .digest).count == 1                     // only 2026-03-02 has a digest
              && libraryFiltered(fix, filter: "", onlyKind: .digest).first?.entries.allSatisfy { $0.kind == .digest } == true
              && libraryFiltered(fix, filter: "", onlyKind: .digest).first?.entries.count == 1  // the meetings are dropped
              && libraryFiltered(fix, filter: "kickoff", onlyKind: .digest).isEmpty            // kickoff is a meeting, not a digest
              && txScoped.count == 2                                                            // both days keep transcripts (not vacuous)
              && txScoped.flatMap(\.entries).count >= 3
              && txScoped.allSatisfy { $0.entries.allSatisfy { $0.kind == .transcript } })     // and audio-only rows are dropped
    // The WINDOW wiring: "요약만" 칩이 실제로 다이제스트만 남기고, 다시 누르면 전체로 돌아온다.
    let scopeOn = applyWebEvent(.scope(digestOnly: true), to: WebLibraryState()).state
    let scopeOff = applyWebEvent(.scope(digestOnly: false), to: scopeOn).state
    check("library: 요약만 → digest-only, 해제 → 전체 (window wiring)",
          libraryFiltered(fix, filter: "", onlyKind: scopeOn.digestOnly ? .digest : nil).count == 1
              && libraryFiltered(fix, filter: "", onlyKind: scopeOff.digestOnly ? .digest : nil).count == 2
              // 필터를 켜면 고른 줄을 놓는다 — 목록에 없는 문서가 오른쪽에 남으면 안 된다.
              && applyWebEvent(.scope(digestOnly: true),
                               to: WebLibraryState(selectedKey: "2026-03-02~1")).state.selectedKey == nil)
    // Player lifecycle WITHOUT audible playback (review P1: the whole subsystem was untested):
    // lazy load on prime, real duration on the clock, reset on row switch, a deleted file named
    // as missing, and the cleared/audio-only states laying out cleanly.
    // Transcript stamps: parsing, the clock→offset decision, and the seek-link scheme.
    check("transcript: stamp parsing accepts the saved shape, rejects whisper ranges/garbage",
          transcriptLineStamp("[14:01:12] Me: hi")?.clockSeconds == 50472
              && transcriptLineStamp("[00:00:00]")?.length == 10
              && transcriptLineStamp("[23:59:59] x")?.clockSeconds == 86399   // upper boundary
              && transcriptLineStamp("[14:01:12.500 --> 14:01:14.000] raw whisper") == nil
              && transcriptLineStamp("[24:00:00] x") == nil
              && transcriptLineStamp("[25:00:00] x") == nil
              && transcriptLineStamp("[14:61:00] x") == nil
              && transcriptLineStamp("14:01:12 no bracket") == nil
              && transcriptLineStamp("한[14:01:12] shifted") == nil   // multi-byte prefix, not a stamp
              && transcriptLineStamp("[hh:mm:ss] x") == nil
              && transcriptLineStamp("") == nil)
    check("transcript: clock→offset — normal, before start → 0, across midnight, long same-day kept",
          transcriptSeekOffset(lineSeconds: 50472, startSeconds: 50400) == 72     // 14:01:12 in a 14:00 file
              && transcriptSeekOffset(lineSeconds: 50398, startSeconds: 50400) == 0 // 13:59:58 stamped early
              && transcriptSeekOffset(lineSeconds: 300, startSeconds: 85800) == 900 // 23:50 file, 00:05 line
              // 08:00 file, 21:00 line: 13 h SAME-DAY is a real offset — the clamp is wrap-only
              // (review counterexample: the old unconditional ≥12 h clamp zeroed this).
              && transcriptSeekOffset(lineSeconds: 75600, startSeconds: 28800) == 46800)
    check("transcript: macrec-seek links round-trip; foreign/negative/garbage parse nil",
          macrecSeekLink(offsetSeconds: 72.4)?.absoluteString == "macrec-seek:72"
              && macrecSeekSeconds(URL(string: "macrec-seek:72")!) == 72
              && macrecSeekSeconds("macrec-seek:0") == 0
              && macrecSeekSeconds(URL(string: "https://example.com")!) == nil
              && macrecSeekSeconds("macrec-seek:-5") == nil
              && macrecSeekSeconds("macrec-seek:abc") == nil
              && macrecSeekSeconds("macrec-seek:inf") == nil
              && MarkdownRules.resolveLink("macrec-seek:12", baseURL: nil) == nil   // never a normal link
              // 창도 이 검사기를 쓴다. 여기서 Double()로 다시 파싱했더니 음수와 무한대가 그냥
              // 통과했다 — 같은 규칙이 두 벌이면 한쪽만 엄격해진다.
              && webEvent(URL(string: "macrec-seek:72")!) == .seek(seconds: 72)
              && webEvent(URL(string: "macrec-seek:-5")!) == nil
              && webEvent(URL(string: "macrec-seek:inf")!) == nil)
    // Stamp → seek rendering, on the surface that ships it: minted only with a start clock, and a
    // stamped line whose text contains "|" above a separator-looking line must STAY a seek line
    // (the table branch once ran first and swallowed it — review counterexample).
    do {
        let tmd = "## Transcript\n\n[14:01:12] Me: kickoff begins\n[13:59:58] Me: stamped early"
        let linked = WebDetail.renderBody(tmd, transcriptStart: 50400)
        let piped = WebDetail.renderBody("[14:01:12] Me: status | update\n|---|---|", transcriptStart: 50400)
        check("webdetail: transcript stamps become macrec-seek links only with a start clock",
              linked.contains("href=\"macrec-seek:72\"")
                  && linked.contains("href=\"macrec-seek:0\"")     // a pre-start stamp clamps to 0
                  && linked.contains("kickoff begins")
                  && !WebDetail.renderBody(tmd).contains("macrec-seek")
                  && piped.contains("href=\"macrec-seek:72\"") && piped.contains("status | update")
                  && !piped.contains("<table>"))
    }
    // Export conversions — realistic-shaped fixture lines, invented content only.
    do {
        let srtIn = """
        # 2026-03-02 10:00–11:00 — project kickoff

        - Time: 2026-03-02 10:00–11:00 (60 min)

        ## Transcript

        [10:00:05] Me: kickoff starts
        [10:00:12] Them: agenda first?
        [10:01:00] Me: closing note
        """
        let wantSRT = """
        1
        00:00:05,000 --> 00:00:12,000
        Me: kickoff starts

        2
        00:00:12,000 --> 00:01:00,000
        Them: agenda first?

        3
        00:01:00,000 --> 00:01:05,000
        Me: closing note
        """ + "\n"
        check("export: SRT cues chain to the next line, last runs +5 s, speaker prefix kept",
              transcriptToSRT(srtIn, start: 36000) == wantSRT)
        let vtt = transcriptToVTT(srtIn, start: 36000)
        check("export: VTT carries the header and dot-millis clocks",
              vtt.hasPrefix("WEBVTT\n\n00:00:05.000 --> 00:00:12.000\nMe: kickoff starts\n")
                  && vtt.contains("00:01:00.000 --> 00:01:05.000") && !vtt.contains(","))
        let edge = transcriptCues("[10:00:05] Me: a\n[10:00:05] Them: b\nprose\n[10:00:07]   \n[10:00:20] Me: c",
                                  startSeconds: 36000)
        let anchored = transcriptCues("[10:00:05] Me: a\n[10:00:09] Them: b", startSeconds: nil)
        let wrapped = transcriptCues("[23:59:58] Me: a\n[00:00:06] Them: b", startSeconds: 85800)
        check("export: cue edges — same-second keeps 1 s, prose/empty lines carry no cue, nil start anchors at 0, midnight wraps",
              edge == [TranscriptCue(start: 5, end: 6, text: "Me: a"),
                       TranscriptCue(start: 5, end: 20, text: "Them: b"),
                       TranscriptCue(start: 20, end: 25, text: "Me: c")]
                  && anchored.first?.start == 0 && anchored.last?.start == 4
                  && wrapped == [TranscriptCue(start: 598, end: 606, text: "Me: a"),
                                 TranscriptCue(start: 606, end: 611, text: "Them: b")])
        // The SRT/VTT of a stamp-less file would be empty — the panel must refuse, not write it.
        check("export: subtitle formats refuse a stamp-less document; markdown/plain never do",
              transcriptExportIssue("just prose, no stamps", format: .srt) != nil
                  && transcriptExportIssue("just prose, no stamps", format: .vtt) != nil
                  && transcriptExportIssue("just prose, no stamps", format: .markdown) == nil
                  && transcriptExportIssue("just prose, no stamps", format: .plainText) == nil
                  && transcriptExportIssue("[10:00:05] Me: a", format: .srt) == nil
                  && subtitleClock(.nan, millisSeparator: ",") == "00:00:00,000")   // garbage must not trap
        let plainIn = """
        # 2026-03-02 14:00 — project kickoff
        > a note
        - bullet **bold** and `code`
        [audio](../a/x.wav) plus https://example.com/page
        | Owner | Item |
        |---|---|
        | alex | plan |
        ```
        raw fence art
        ```
        [14:01:12] Me: *emphasis* stays readable
        """
        let plain = transcriptToPlainText(plainIn)
        check("export: plain text strips markdown, keeps text, lists and stamps",
              plain.contains("2026-03-02 14:00 — project kickoff") && !plain.contains("# ")
                  && plain.contains("a note") && !plain.contains("> ")
                  && plain.contains("- bullet bold and code")
                  && plain.contains("audio plus https://example.com/page")
                  && plain.contains("| Owner | Item |") && !plain.contains("|---|")
                  && plain.contains("raw fence art") && !plain.contains("```")
                  && plain.contains("[14:01:12] Me: emphasis stays readable")
                  && transcriptExportContent(plainIn, format: .markdown, startSeconds: nil) == plainIn)
        // Fenced content is DATA — its markers survive verbatim (review: they were being stripped);
        // a pathological long line skips the quadratic link regex instead of beachballing (13.8 s
        // at 40k chars when this guard was missing).
        let fenced = transcriptToPlainText("```\n# code heading\n> code quote\n**still code**\n```")
        let flood = String(repeating: "[", count: 8000)
        let floodStart = Date()
        let floodOut = transcriptToPlainText(flood)
        check("export: plain text keeps fenced content verbatim and caps the regex line length",
              fenced.contains("# code heading") && fenced.contains("> code quote")
                  && fenced.contains("**still code**")
                  && floodOut.contains(flood)   // returned untouched…
                  && Date().timeIntervalSince(floodStart) < 1.0)   // …and fast
    }
    // The preview-header decisions: one pure function per control (enablement IS the action).
    check("library: summary slot — hidden unless a transcript + built-in summary + an invocation",
          librarySummarySlot(kind: .transcript, hasInvocation: true, writesSummaryFile: true,
                             hasSummary: true, phase: .idle)
              == LibrarySummarySlot(buttonTitle: "Re-run summary", spinning: false, status: nil)
              && librarySummarySlot(kind: .transcript, hasInvocation: true, writesSummaryFile: true,
                                    hasSummary: false, phase: .idle).buttonTitle == "Summarize"
              && librarySummarySlot(kind: .transcript, hasInvocation: true, writesSummaryFile: true,
                                    hasSummary: true, phase: .running)
              == LibrarySummarySlot(buttonTitle: nil, spinning: true, status: "Summarizing…")
              && librarySummarySlot(kind: .transcript, hasInvocation: true, writesSummaryFile: true,
                                    hasSummary: true, phase: .failed("not logged in")).status
              == "Summary failed — not logged in"
              && librarySummarySlot(kind: .digest, hasInvocation: true, writesSummaryFile: true,
                                    hasSummary: false, phase: .idle).buttonTitle == nil
              && librarySummarySlot(kind: .audio, hasInvocation: true, writesSummaryFile: true,
                                    hasSummary: false, phase: .idle)
              == LibrarySummarySlot(buttonTitle: nil, spinning: false, status: nil)
              && librarySummarySlot(kind: .transcript, hasInvocation: false, writesSummaryFile: true,
                                    hasSummary: true, phase: .idle).buttonTitle == nil
              && librarySummarySlot(kind: .transcript, hasInvocation: true, writesSummaryFile: false,
                                    hasSummary: true, phase: .idle).buttonTitle == nil
              && librarySummarySlot(kind: nil, hasInvocation: false, writesSummaryFile: false,
                                    hasSummary: false, phase: .idle).buttonTitle == nil
              && libraryExportEnabled(.transcript) && !libraryExportEnabled(.digest)
              && !libraryExportEnabled(.audio) && !libraryExportEnabled(nil))
    // Feedback for a run already in flight (or its failure) outranks the prefs gate — flipping the
    // mode mid-run must not vanish the spinner or the failure reason (review finding).
    check("library: summary slot — running/failed feedback survives a prefs flip",
          librarySummarySlot(kind: .transcript, hasInvocation: false, writesSummaryFile: false,
                             hasSummary: false, phase: .running)
              == LibrarySummarySlot(buttonTitle: nil, spinning: true, status: "Summarizing…")
              && librarySummarySlot(kind: .transcript, hasInvocation: false, writesSummaryFile: false,
                                    hasSummary: true, phase: .failed("not logged in"))
              == LibrarySummarySlot(buttonTitle: nil, spinning: false,
                                    status: "Summary failed — not logged in")
              && librarySummarySlot(kind: .digest, hasInvocation: false, writesSummaryFile: false,
                                    hasSummary: false, phase: .running).spinning == false)
    // Manual Summarize in WebWindow: stderr failure propagation + untitled auto-titling with atomic ownership.
    do {
        let w = WebWindow.shared
        let savedScan = w.scanForWindow
        let savedState = w.state
        let savedRun = w.runSummaryCommand
        let savedTitle = w.runTitleCommand
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("macrec-web-rerun-\(UUID().uuidString)", isDirectory: true)
        let monthDir = tmp.appendingPathComponent("2026-03", isDirectory: true)
        try? FileManager.default.createDirectory(at: monthDir, withIntermediateDirectories: true)
        let rawTx = monthDir.appendingPathComponent("2026-03-05-1400.md")
        try? "# transcript\n\n[14:00:00] Me: project kickoff".write(to: rawTx, atomically: true, encoding: .utf8)
        Pref.d.set("summary", forKey: Pref.postProcessMode)
        Pref.d.set("", forKey: Pref.summaryOut)
        SummaryStatus.shared.resetForTest()
        w.scanForWindow = {
            scanLibrary(transcriptsDir: tmp, summaryDir: tmp, dailyDir: tmp, audioDir: nil, limitDays: 3650)
        }
        let tx = w.scanForWindow().first?.entries.first?.url ?? rawTx
        let sumOut = URL(fileURLWithPath: summaryOutputPath(transcriptPath: tx.path, outDir: ""))
        w.state = WebLibraryState()
        w.wireLibrary()
        func page() -> String { w.pageSource?() ?? "" }
        func pump(_ cond: () -> Bool) {
            let deadline = Date().addingTimeInterval(2)
            while !cond(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        }
        // 1) Start on Status (builtKey != target) to reproduce the Status→Retry silent no-op bug,
        //    and verify failure before `.partial` exists surfaces captured child stderr in the web view.
        w.state.section = "status"
        w.state.query = "unrelated"
        w.runSummaryCommand = { _, done in done(1, "codex: not logged in") }
        _ = page()
        w.rerunSummary(transcript: tx)
        pump { !SummaryStatus.shared.isRunning(path: tx.path) }
        let errHTML = page()
        let stderrSurfaced = w.state.section == "library" && w.state.query.isEmpty
            && errHTML.contains("codex: not logged in")
            && SummaryStatus.shared.lastFailedTranscript == tx.path
        // 2) Success on an untitled transcript holds ownership until title extraction finishes,
        //    renames transcript+summary, and keeps selection on the renamed file.
        var titleDone: ((Int32, String) -> Void)?
        w.runSummaryCommand = { _, done in
            let body = "# 2026-03-05-1400-sum\n\n" + String(repeating: "Project kickoff roadmap decision. ", count: 10)
            try? body.write(to: sumOut, atomically: true, encoding: .utf8)
            done(0, nil)
        }
        w.runTitleCommand = { _, done in titleDone = done }
        w.rerunSummary(transcript: tx)
        pump { titleDone != nil }
        let heldDuringTitle = SummaryStatus.shared.isRunning(path: tx.path)
            && SummaryStatus.shared.startedAt(path: tx.path) != nil
        let namingHTML = page()
        let showsProgress = namingHTML.contains("class=\"spin\"")
            && namingHTML.contains("class=\"sprog\"")
            && namingHTML.contains(t("Naming…"))
            && WebChrome.summaryProgressLabel(stage: "Summarizing…", elapsedSeconds: 14) == "\(t("Summarizing…")) · 0:14"
            && WebChrome.summaryProgressLabel(stage: "Naming…", elapsedSeconds: nil) == t("Naming…")
        titleDone?(0, "Project kickoff")
        pump { !SummaryStatus.shared.isRunning(path: tx.path) }
        let renamedTx = monthDir.appendingPathComponent("2026-03-05-1400-Project-kickoff.md")
        let renamedSum = monthDir.appendingPathComponent("2026-03-05-1400-Project-kickoff-sum.md")
        let renamedHTML = page()
        check("web window: manual Summarize surfaces stderr on failure, shows progress, and retitles untitled transcripts",
              stderrSurfaced && heldDuringTitle && showsProgress
                  && SummaryStatus.shared.startedAt(path: tx.path) == nil
                  && FileManager.default.fileExists(atPath: renamedTx.path)
                  && FileManager.default.fileExists(atPath: renamedSum.path)
                  && renamedHTML.contains("Project kickoff"))
        w.scanForWindow = savedScan
        w.state = savedState
        w.runSummaryCommand = savedRun
        w.runTitleCommand = savedTitle
        SummaryStatus.shared.resetForTest()
        Pref.d.removeObject(forKey: Pref.postProcessMode)
        Pref.d.removeObject(forKey: Pref.summaryOut)
        try? FileManager.default.removeItem(at: tmp)
    }

    // Seek links drive the player (wiring): click → lazy-load, seek (clamped), play — muted here.
    check("web chrome: grid row and .doc constrain height so long summaries scroll",
          WebChrome.css.contains("grid-template-rows:minmax(0,1fr)")
              && WebChrome.css.contains(".doc{background:var(--doc);overflow-y:auto;min-width:0;min-height:0"))
}
