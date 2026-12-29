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
      --tx:#FCFCFD; --tx2:#EBEBEF; --tm:#D2D2D9; --dim:#A8A8B2;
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
      display:grid; grid-template-columns:60px 282px 1fr; grid-template-rows:minmax(0,1fr);
    }
    ::-webkit-scrollbar{width:9px;height:9px}
    ::-webkit-scrollbar-thumb{background:#3A3A41;border-radius:5px;border:2px solid transparent;background-clip:content-box}
    ::-webkit-scrollbar-track{background:transparent}
    a{color:inherit;text-decoration:none}
    :focus-visible{outline:2px solid var(--sig);outline-offset:1px;border-radius:4px}

    /* ---- rail ---- */
    .rail{background:var(--rail);border-right:1px solid var(--line);display:flex;flex-direction:column;
          align-items:center;padding-top:46px;min-height:0}
    .nav{width:40px;height:40px;display:flex;align-items:center;justify-content:center;border-radius:8px;
         color:var(--dim);margin-bottom:8px;cursor:default}
    .nav:hover{background:#1E1E22;color:var(--tm)}
    .nav.on{background:var(--sigbg);color:var(--sig)}
    .railfoot{margin-top:auto;padding-bottom:14px;display:flex;flex-direction:column;
              align-items:center;gap:12px}
    .rdot{width:8px;height:8px;border-radius:50%;background:var(--sig);box-shadow:0 0 0 3px var(--sigbg)}
    .rdot.off{background:var(--dim);box-shadow:0 0 0 3px #232327}
    .rdot.warn{background:var(--warn);box-shadow:0 0 0 3px #2A2318}
    @media (prefers-reduced-motion:no-preference){ .rdot:not(.off):not(.warn){animation:br 2s ease-in-out infinite} }
    @keyframes br{50%{opacity:.35}}

    /* ---- list ---- */
    .list{background:var(--bg);border-right:1px solid var(--line);display:flex;flex-direction:column;
          min-width:0;min-height:0}
    .lhead{display:flex;gap:8px;padding:46px 15px 11px;border-bottom:1px solid var(--line);flex:none}
    .seg{display:inline-flex;flex:none;border-radius:7px;overflow:hidden;font-size:12px;background:var(--seg)}
    .seg a{padding:5px 10px;display:flex;align-items:center;color:var(--dim);cursor:default}
    .seg a.on{background:var(--sigbg);color:var(--sig);font-weight:600}
    /* 칩은 세그먼트와 다르게 생겨야 한다 — 하나짜리 스위치지 배타 선택이 아니다 */
    /* 알약 안에서 줄을 바꾸지 않는다 — "Re-run summary"가 두 줄이 되면 버튼이 아니라 문단으로 보인다 */
    .chip{font-size:12px;padding:5px 11px;border-radius:999px;border:1px solid var(--line);
          color:var(--dim);cursor:default;white-space:nowrap}
    /* 오른쪽 끝으로 미는 것은 그 줄의 첫 칩 하나뿐이다. `.chip` 자체에 margin-left:auto를 두었더니
       한 줄에 칩이 여럿일 때 서로를 화면 양끝으로 밀어냈다 — 내보내기와 삭제가 두 뼘 떨어져 있었다. */
    .lhead .chip{margin-left:auto}
    .chip:hover{border-color:#3E3E46;color:var(--tm)}
    .chip.on{background:var(--sigbg);border-color:var(--sigbg);color:var(--sig);font-weight:600}
    .srow{display:flex;align-items:center;gap:6px;padding:9px 15px 10px;border-bottom:1px solid #222228}
    .sfield{flex:1;min-width:0;background:var(--seg);border:1px solid transparent;border-radius:7px;
            color:var(--tx2);font:12.5px -apple-system,sans-serif;padding:6px 9px;outline:none}
    .sfield::placeholder{color:#8E8E99}
    /* 브라우저가 그리는 지우기 버튼은 감춘다. 누르면 글자만 지우고 submit을 안 해서 목록이 그대로
       남는다 — 지운 것처럼 보이는데 결과는 그대로인, 지우기 둘 중 하나가 거짓말이 된다. */
    .sfield::-webkit-search-cancel-button{display:none}
    .sfield:focus{border-color:#3E3E46;background:#232327}
    .sclear{color:var(--dim);font-size:15px;padding:0 4px;cursor:default}
    .sclear:hover{color:var(--tx)}
    .sn{display:block;font-style:normal;font-size:11.5px;color:var(--dim);margin-top:2px;
        white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .rows{overflow-y:auto;flex:1;min-height:0;padding-bottom:12px}
    .day{font:600 11px/1 -apple-system,sans-serif;letter-spacing:.02em;
         padding:18px 17px 8px;color:var(--dim);position:sticky;top:0;background:var(--bg)}
    .row{display:flex;align-items:flex-start;gap:11px;padding:9px 17px;min-width:0;cursor:default;
         border-left:2px solid transparent}
    .row .n{font-size:13.5px}
    .row:hover{background:#1D1D21}
    .row .t{color:var(--dim);font:11.5px/1.4 ui-monospace,SFMono-Regular,Menlo,monospace;
            font-variant-numeric:tabular-nums;flex:none;width:34px;text-align:right}
    /* 시와 분을 같은 크기·두께로. 시만 키웠더니 한 덩어리가 아니라 두 조각으로 읽혔다. */
    .row .t b{font-weight:inherit;font-size:inherit;color:var(--tm)}
    .row .t i{font-style:normal;color:var(--tm)}
    .row .t.notime{visibility:hidden}
    .row .k{color:var(--dim);flex:none;display:flex;align-items:center;height:19px}
    .row.on .k{color:var(--tm)}
    .row .n{color:var(--tx2);min-width:0;overflow:hidden}
    /* 제목은 목록에서 사람이 실제로 훑는 것이다. 실제 회의 제목은 길어서(팀 이름 + 회의 종류 +
       주기) 한 줄로 자르면 거의 전부가 "..."이 된다. 몇 줄까지 보여줄지는 밀도 옵션이 정한다 —
       촘촘을 고른 사람은 한 줄을, 넉넉을 고른 사람은 세 줄을 원한 것이다. */
    .row .nm{display:-webkit-box;-webkit-box-orient:vertical;overflow:hidden;
             -webkit-line-clamp:var(--rowlines,2)}
    .row.on{background:var(--sel);border-left-color:var(--sig)}
    .row.on .n{color:var(--tx)} .row.on .t{color:var(--sig)}
    .listempty{padding:40px 20px;text-align:center;color:var(--dim);font-size:12.5px}

    /* ---- document ---- */
    .doc{background:var(--doc);overflow-y:auto;min-width:0;min-height:0;padding:46px 34px 60px}
    .doc h1{font-size:25px;font-weight:640;letter-spacing:-.02em;color:var(--tx);margin-bottom:13px;
            word-break:normal;text-wrap:balance}
    .doc h2{font-size:12.5px;font-weight:700;letter-spacing:.08em;color:var(--tx);margin:26px 0 10px}
    .doc h3{font-size:14px;font-weight:640;color:var(--tx);margin:18px 0 6px}
    .doc p{margin-bottom:.75em;line-height:1.65}
    .doc ul,.doc ol{margin:0 0 .85em 1.35em}
    .doc li{margin:.42em 0;line-height:1.65}
    .doc li::marker{color:var(--dim)}
    .doc code{font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace;background:#1E1E23;
              padding:1px 5px;border-radius:4px;color:var(--tm)}
    .doc pre{background:#101013;border:1px solid var(--line);border-radius:7px;padding:11px 13px;
             overflow-x:auto;margin-bottom:.8em}
    .doc pre code{background:none;padding:0}
    .doc blockquote{color:var(--tm);border-left:2px solid var(--line);padding-left:.9em;margin-bottom:.8em}
    .doc a{text-decoration:underline;text-decoration-color:var(--dim);text-underline-offset:2.5px}
    /* 밑줄은 문서 본문의 링크에만. 크롬이 .doc 안에 산다는 이유로 밑줄을 먹으면 버튼이 링크처럼
       보인다 — 클래스 이름이 부딪힌 것과 같은 종류의 누수다. */
    .doc .mchip, .doc .mmore, .doc .mnav, .doc .chip, .doc .sclear, .doc .seg a,
    .doc .row, .doc a.t{text-decoration:none}
    .doc table{border-collapse:collapse;margin-bottom:.9em;font-size:12.5px}
    .doc th,.doc td{text-align:left;padding:5px 14px 5px 0;border-bottom:1px solid var(--line)}
    .doc th{color:var(--tx);font-weight:640}
    .wave{display:flex;align-items:flex-end;gap:2px;height:24px;margin-bottom:17px}
    .wave i{width:3px;border-radius:1px;background:var(--wave)}
    .wave i.hot{background:var(--sig)}
    .meta{display:flex;gap:18px;flex-wrap:wrap;font-size:12px;margin-bottom:18px}
    .meta b{display:block;font-size:10.5px;letter-spacing:.09em;color:var(--dim);font-weight:600;margin-bottom:2px}
    .meta span span{color:var(--tm);font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace}
    /* 말이 앉는 열은 폭을 정한다. 창이 넓다고 한 줄이 화면 끝까지 가면 눈이 다음 줄 첫 글자를
       못 찾는다 — 읽는 폭은 창 폭이 아니라 글의 성질이 정한다. 시각과 화자는 제 폭만 쓴다. */
    .say{display:grid;grid-template-columns:max-content max-content minmax(0,74ch);gap:0 12px;
         padding:4px 8px;margin:0 -8px;border-radius:5px;border-left:2px solid transparent}
    .say .ts{font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--dim);
             font-variant-numeric:tabular-nums}
    .say .who{font-weight:650;font-size:12px;color:var(--tm)}
    .say.now{background:var(--sel);border-left-color:var(--sig)}
    .say.now .ts{color:var(--sig)} .say.now .tx{color:var(--tx)}
    /* 아직 끝나지 않은 줄. 말이 끝나면 같은 자리에서 또렷해진다 — 새 줄이 아래에서 솟지 않는다 */
    .say.wip .tx{color:var(--dim)}
    .say .tr{grid-column:3;color:var(--tm);font-size:12px;margin-top:2px}
    .blank{display:flex;height:100%;align-items:center;justify-content:center;color:var(--dim);font-size:13px}

    /* ---- 재생 막대 ---- */
    /* 문서 아래에 붙어 스크롤을 따라온다. 재생을 시작만 하고 멈추지 못하던 자리다. */
    .player{position:sticky;bottom:-60px;margin:34px -34px -60px;padding:13px 34px 15px;
            display:flex;align-items:center;gap:14px;background:#101013;border-top:1px solid var(--line)}
    .pbtn{width:30px;height:30px;flex:none;display:flex;align-items:center;justify-content:center;
          border-radius:8px;color:var(--tm);cursor:default}
    .pbtn:hover{background:#1E1E22;color:var(--tx)}
    .pbtn.big{color:var(--tx)}
    /* 트랙은 100개의 얇은 링크가 겹쳐 깔린 것 — 스크립트 없이 어디든 짚는다(CSP) */
    .ptrack{position:relative;flex:1;min-width:0;height:22px;display:flex;align-items:center}
    .ptrack::before{content:"";position:absolute;left:0;right:0;top:10px;height:3px;border-radius:2px;background:#2C2C33}
    .pfill{position:absolute;left:0;top:10px;height:3px;border-radius:2px;background:var(--sig)}
    .pt{position:relative;flex:1;height:100%;cursor:default}
    .ptrack:hover::before{background:#3A3A44}
    .ptime{flex:none;font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--dim);
           font-variant-numeric:tabular-nums}
    .ptime b{font-weight:inherit;color:var(--tx)}

    /* ---- 다이제스트: 테두리로 나누지 않고 여백으로 묶는다 ---- */
    /* 좌우로만 흘려보낸다. 위로도 흘리면 밴드의 밝은 색이 창 맨 위 34pt를 문서 열에서만 덮어서,
     레일·목록 열과 색이 갈린 반쪽짜리 띠가 생긴다. */
    .dg{margin:0 -34px 0}
    /* 배경 없이 여백과 크기 차로만 묶는다. 그라디언트를 쓰면 시작하는 자리에 가로선이 생기고,
       창 맨 위 34pt(드래그 띠)와 그 아래가 다른 색으로 갈린다 — 위쪽이 반쪽으로 보이던 원인이다. */
    .dband{padding:20px 34px 30px}
    .eyebrow{font:600 10.5px/1 -apple-system,sans-serif;letter-spacing:.16em;color:#9A9AA4;margin-bottom:13px}
    .ddate{font:600 clamp(30px,3.6vw,48px)/1 -apple-system,sans-serif;letter-spacing:-.035em;color:var(--tx)}
    /* ---- 회의 하나의 머리 ---- */
    .thead{padding-bottom:24px}
    /* 머리와 첫 발화 사이. 다이제스트는 밴드 아래 섹션 라벨이 받아주지만 악보는 바로 말이
       시작되므로, 같은 34px을 쓰면 첫 줄이 화면에서 떨어져 나온다. */
    .thead + .sbody{padding-top:22px}
    .ttitle{font:640 clamp(22px,2.3vw,31px)/1.15 -apple-system,sans-serif;letter-spacing:-.025em;
            color:var(--tx);text-wrap:balance;max-width:24ch}
    .twhen{display:flex;align-items:center;gap:14px;margin-top:9px;font-size:12.5px;color:var(--tm);
           font-variant-numeric:tabular-nums}
    .twhen .mlink{margin-left:0}
    .ttalk{margin-top:24px;max-width:420px}
    /* 창이 낮으면 머리가 본문을 밀어낸다. 발화 비율 막대는 바로 위 숫자가 이미 말하는 것이라
       제일 먼저 접는다 — 잘라내는 순서를 정해 두지 않으면 무엇을 잃는지 모르고 잃는다. */
    @media (max-height:620px){ .ttalk{display:none} .thead{padding-bottom:16px} .figs{margin-top:18px} }
    /* 빈 화면의 버튼 하나. .figs에 넣었더니 flex 아이템이 늘어나 텍스트의 세 배짜리 알약이 됐다 */
    .eact{display:flex;margin-top:24px}
    .eact .chip{flex:none}
    .figs{display:flex;gap:40px;margin-top:26px;flex-wrap:wrap}
    .fig .n{font:600 28px/1 -apple-system,sans-serif;color:var(--tx);font-variant-numeric:tabular-nums;letter-spacing:-.03em}
    .fig .n s{text-decoration:none;font-size:13px;font-weight:500;color:var(--tm);margin-left:3px}
    .fig .k{font:11px -apple-system,sans-serif;color:#9A9AA4;letter-spacing:.09em;margin-top:6px}
    .strip{position:relative;height:34px;margin-top:30px}
    .strip .ln{position:absolute;left:0;right:0;top:16px;height:1px;background:#2A2A30}
    .strip .b{position:absolute;top:8px;height:17px;border-radius:4px;background:#3B3B44}
    .strip .b.long{background:#E2E2E7;top:3px;height:27px}
    .strip .b b{position:absolute;inset:0;display:block;line-height:27px;padding:0 7px;
                font-size:11px;font-family:-apple-system,sans-serif;font-weight:500;color:#17171A;
                overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
    .strip .b:not(.long) b{color:var(--tx2);line-height:17px}
    /* 눈금은 막대 아래 자기 줄에 — 막대와 같은 높이에 두면 글자가 막대 위에 얹혀 뭉갠다 */
    .strip{height:52px}
    .strip .ticks{position:absolute;left:0;right:0;top:34px;height:14px}
    .strip .ticks u{position:absolute;transform:translateX(-50%);text-decoration:none;
                    font:10.5px ui-monospace,Menlo,monospace;color:#8E8E99;font-variant-numeric:tabular-nums}

    /* ---- 문서 머리의 행동 ---- */
    /* 위로 당기지 않는다. 창 위 34pt는 창을 끄는 띠(WindowDragStrip)라 그 안의 것은 눌리지 않는다 —
     내보내기·삭제 버튼의 윗부분이 실제로 죽어 있었다. */
    /* 칩이 다섯 개가 되는 조합이 있다(전환 + 요약 다시 + 실패 이유 + 내보내기 + 삭제). 좁은 창에서
       줄바꿈을 막으면 세그먼트가 눌려 "트랜스크립트" 탭이 통째로 잘려 사라졌다 — 그려졌는데 안
       보이는, 죽은 컨트롤과 구별되지 않는 상태다. 넘치면 다음 줄로 간다. */
    .dact{display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;align-items:center;margin:0 0 18px}
    /* 문서 전환은 왼쪽 끝, 내보내기·삭제는 오른쪽 끝. 무엇을 보는지와 무엇을 하는지는 다른 일이다 */
    .docseg{margin-right:auto}
    /* 도는 중에는 누를 것이 아니라 알리는 것이다 — 링크가 아니라 표시다 */
    .chip.busy{display:inline-flex;align-items:center;gap:6px;color:var(--tx);border-color:var(--line);
               background:var(--selbg);font-variant-numeric:tabular-nums}
    .spin{width:11px;height:11px;border-radius:50%;border:1.6px solid var(--line);
          border-top-color:var(--sig);display:inline-block;flex:none}
    .sprog{flex:1 1 100%;height:2px;background:var(--line);border-radius:999px;overflow:hidden;
           order:8;margin-top:2px}
    .sprog span{display:block;height:100%;width:32%;background:var(--sig);border-radius:999px}
    @keyframes sp{to{transform:rotate(360deg)}}
    @keyframes slide{0%{transform:translateX(-110%)}100%{transform:translateX(340%)}}
    @media (prefers-reduced-motion:no-preference){
      .spin{animation:sp .9s linear infinite}
      .sprog span{animation:slide 1.5s ease-in-out infinite}
    }
    /* 실패 이유는 길다. 알약들 사이에서 세 줄로 늘어나면 줄 전체가 흐트러지므로, 넘치면 제 줄을
       통째로 쓴다. */
    .dstat{font-size:12px;color:var(--warn);align-self:center;flex:1 1 100%;text-align:right;order:9}
    .dact.warn{justify-content:flex-start;background:#241C1C;border:1px solid #3A2A2A;
               border-radius:9px;padding:11px 13px;margin:0 0 20px}
    .dwarn{font-size:12.5px;color:var(--tm);margin-right:auto}
    .chip.danger{background:var(--bad);border-color:var(--bad);color:#17171A;font-weight:600}

    /* ---- 월 그리드: 주 구분선만, 세로선 없음 ---- */
    /* 달력은 남는 높이를 채운다. 고정 높이로 두면 창이 클수록 아래가 통째로 비고, 그 여백이
       "이 달에 아무것도 없다"처럼 읽힌다. 높이는 부모(.doc)를 flex 열로 만들어 나눠 받는다 —
       min-height:100%로 잡으면 자기 패딩만큼 넘쳐서 쓸데없는 스크롤바가 생긴다. */
    .month{padding:34px 30px 40px;display:flex;flex-direction:column;flex:1;min-height:0}
    .mhead{display:flex;align-items:center;gap:10px;margin-bottom:18px}
    .mtitle{font-size:20px;font-weight:640;color:var(--tx);letter-spacing:-.02em;margin-right:auto}
    .mnav{color:var(--dim);font-size:17px;padding:0 6px;cursor:default}
    .mnav:hover{color:var(--tx)}
    .wdays{display:grid;grid-template-columns:repeat(7,1fr);padding-bottom:7px}
    .wdays b{font:600 10.5px/1 -apple-system,sans-serif;letter-spacing:.1em;color:#8E8E99;text-align:center}
    .grid{display:flex;flex-direction:column;flex:1}
        .wk{display:grid;grid-template-columns:repeat(7,1fr);border-top:1px solid #232327;
        min-height:\(monthCellMinHeight)px;flex:1}
    .cell{padding:6px 5px 8px;min-width:0;overflow:hidden}
    .dn{display:block;font:11.5px ui-monospace,Menlo,monospace;color:var(--dim);
        font-variant-numeric:tabular-nums;margin-bottom:4px}
    .cell.today .dn{color:var(--tx);font-weight:700}
    .cell.out .dn{display:none}
    .mchip{display:block;font-size:11.5px;color:var(--tx2);padding:1px 4px;margin:0 -4px 2px;
           border-radius:4px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;cursor:default}
    .mchip:hover{background:#232327;color:var(--tx)}
    .mmore{display:block;font-size:10.5px;color:#8E8E99;padding:0 4px;margin:0 -4px;cursor:default}
    .mmore:hover{color:var(--tm)}

    /* ---- 상태 / 라이브 ---- */
    /* 읽는 폭을 정한다. 1900px짜리 줄은 왼쪽 끝의 제목과 오른쪽 끝의 버튼이 서로 남남이 된다 —
       눈이 그 사이를 건너야 해서 어느 버튼이 어느 줄 것인지 매번 다시 찾게 된다. */
    /* 자유 형식 마크다운(요약)은 읽기 폭으로 묶는다. 트랜스크립트는 74ch, 결정은 44ch로 묶여
       있는데 요약만 창 폭을 다 써서, 넓은 창에서 한 줄이 120자를 넘어 눈이 다음 줄 첫머리를 놓쳤다. */
    .mdoc{max-width:78ch}
    .sbody{padding:34px 34px 60px;max-width:900px}
    /* 그룹 사이는 벌리고, 첫 그룹은 밴드 바로 아래 붙인다 — 앞 줄의 설명과 다음 그룹 이름이
       붙어 있으면 그 설명이 다음 그룹의 것으로 읽힌다. */
    .sbody .dlab{margin-top:32px}
    .sbody .dlab:first-child{margin-top:0}
    /* 트랜스크립트 본문은 읽는 폭이 다르다 — 발화가 세 열(시각·화자·말)이라 900px에서는 말이
       한 뼘 폭으로 눌린다. 대신 말 열 자체에 폭을 준다(.say). */
    .sbody.wide{max-width:none}
    .hero{display:flex;gap:12px;align-items:flex-start;margin-top:6px}
    .hero .hb b{font-size:19px;font-weight:640;color:var(--tx);display:block;letter-spacing:-.01em}
    .hrow{display:flex;gap:12px;align-items:flex-start;padding:9px 0}
    /* 행동 버튼은 그 줄의 오른쪽 끝, 줄 높이 가운데에 */
    .hact{flex:none;align-self:center;margin-left:auto}
    .hb b{font-size:13.5px;font-weight:600;color:var(--tx);display:block}
    .hb span{font-size:12.5px;color:var(--tm);display:block;margin-top:1px;max-width:64ch}
    /* 보기 옵션 한 줄: 왼쪽은 무엇인지, 오른쪽은 고르는 곳 */
    .orow{display:flex;gap:24px;align-items:center;padding:14px 0;border-bottom:1px solid #212127}
    .orow:last-child{border-bottom:0}
    .ob{min-width:0;flex:1}
    .ob b{font-size:13.5px;font-weight:600;color:var(--tx);display:block}
    .ob span{font-size:12.5px;color:var(--dim);display:block;margin-top:2px}
    .orow .seg{flex:none;align-self:center}
    .m{width:16px;height:16px;border-radius:50%;flex:none;margin-top:2px;display:flex;
       align-items:center;justify-content:center;font:600 11px/1 -apple-system,sans-serif}
    .m.big{width:20px;height:20px;font-size:13px;margin-top:3px}
    .m.ok{background:none}
    .m.warn{background:var(--warn);color:#17171A}
    .m.bad{background:var(--bad);color:#17171A}
    .lbar{display:flex;align-items:center;gap:9px;margin-top:8px}
    .lbar b{font-size:12.5px;font-weight:600;color:var(--tx)}
    .ldot{width:8px;height:8px;border-radius:50%;background:var(--sig);box-shadow:0 0 0 3px var(--sigbg)}
    @media (prefers-reduced-motion:no-preference){ .ldot{animation:br 2s ease-in-out infinite} }
    .lbar .chip{margin-left:auto}
    .lempty{padding:80px 34px;text-align:center;color:var(--dim);font-size:13px}
    .lbody{padding:26px 34px 60px}

    /* ---- 하루의 흐름 (접었다 펴는 세로 타임라인) ---- */
    .flow{margin:38px 34px 0;padding-top:26px;border-top:1px solid #232327}
    .flow summary{list-style:none;cursor:default}
    .flow summary::-webkit-details-marker{display:none}
    .flow summary .dlab{border:0;padding:0;margin:0 0 20px}
    .flow summary::before{content:"▸ ";color:#8E8E99;font-size:10px}
    .flow[open] summary::before{content:"▾ "}
    .vt{position:relative;padding-left:26px}
    .vt::before{content:"";position:absolute;left:6px;top:7px;bottom:7px;width:1px;background:#232327}
    .ev{position:relative;margin-bottom:20px}
    .ev::before{content:"";position:absolute;left:-23px;top:6px;width:9px;height:9px;border-radius:50%;
                background:#E2E2E7;box-shadow:0 0 0 3px var(--doc)}
    .ev.q::before{background:#3B3B44}
    .evh{display:flex;align-items:baseline;gap:12px;margin-bottom:6px}
    .evh .t{font:11.5px ui-monospace,Menlo,monospace;color:var(--tm);font-variant-numeric:tabular-nums;flex:none}
    .evh .n{color:var(--tx);font-weight:620;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
    .evh .d{font:11px ui-monospace,Menlo,monospace;color:#8E8E99;margin-left:auto;flex:none}
    .ev ul{margin:0 0 0 1.15em;font-size:13.5px;color:var(--tx2)}
    /* 결정 한 줄도 읽기 폭으로. 공간안의 결정은 44ch로 묶여 있는데 흐름의 같은 문장만 창 폭을
       다 써서, 같은 문장이 화면마다 다른 길이로 읽혔다. */
    .ev li{margin:.18em 0;max-width:64ch}
    .ev li::marker{color:#8E8E99}
    .ev .none{margin:0}
    /* 숫자 타일은 격자에 앉는다 — 폭이 제각각이면 줄이 아니라 흩어진 덩어리로 읽힌다 */
    .figs{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:0}
    .dbody{padding:34px 34px 0;display:grid;grid-template-columns:1.45fr .95fr;gap:48px}
    @media(max-width:900px){.dbody{grid-template-columns:1fr;gap:30px}}
    .dlab{font:600 10.5px/1 -apple-system,sans-serif;letter-spacing:.16em;color:#9A9AA4;
          padding-bottom:11px;margin-bottom:19px;border-bottom:1px solid #232327}
    .dlab.talklab{margin-top:34px}
    .dec{margin-bottom:26px}
    .dec p{font-size:15px;line-height:1.62;color:var(--tx);margin-bottom:7px;max-width:44ch}
    .dec .from{font:11.5px -apple-system,sans-serif;color:#9A9AA4}
    .none{color:#9A9AA4;font-size:12.5px}
    .task{display:flex;align-items:baseline;gap:11px;padding:10px 0;border-bottom:1px solid #232327}
    .task:last-of-type{border-bottom:0}
    .bx{width:13px;height:13px;border-radius:3.5px;border:1.5px solid #9A9AA4;flex:none;position:relative;top:2px}
    .task.done .bx{background:#3B3B44;border-color:#3B3B44}
    .task.done .bx::after{content:"✓";position:absolute;inset:-1px 0 0;display:flex;align-items:center;
      justify-content:center;font-size:9px;color:var(--tx)}
    .task.done .tt{color:#9A9AA4;text-decoration:line-through}
    .tt{flex:1;min-width:0;font-size:13.5px}
    .own{font:11px -apple-system,sans-serif;color:var(--dim);flex:none}
    .tk{display:flex;align-items:baseline;gap:12px;margin-bottom:9px}
    .tk .w{font-size:12.5px;color:var(--tm);width:42px;flex:none}
    .tk .tr{flex:1;height:6px;border-radius:3px;background:#212127;overflow:hidden}
    .tk .tr i{display:block;height:100%;border-radius:3px;background:#C4C4CC}
    .tk .pc{font:11.5px ui-monospace,Menlo,monospace;color:#9A9AA4;font-variant-numeric:tabular-nums;
            width:34px;text-align:right;flex:none}

    /* ---- 트랜스크립트 = 악보 ---- */
    .score{margin-top:8px}
    .ln2{display:grid;grid-template-columns:58px 1fr;gap:0 20px;padding:9px 0;align-items:baseline}
    .ln2 .t{font:11.5px ui-monospace,SFMono-Regular,Menlo,monospace;color:#9A9AA4;
            font-variant-numeric:tabular-nums;text-align:right}
    .ln2 .s{min-width:0;max-width:56ch}
    .ln2 .s .w{font-size:11.5px;color:var(--dim);display:block;margin-bottom:2px}
    .ln2 .s p{font-size:14.5px;line-height:1.68;color:var(--tx2);margin:0}
    a.t{cursor:default}
    a.t:hover{color:var(--tx)}
    .ln2.now{background:var(--sel);border-radius:7px;margin-inline:-14px;padding-inline:14px}
    .ln2.now .t{color:var(--sig)}
    .ln2.now .t,.ln2.now .s p{color:var(--tx)}
    .gap{height:24px;display:grid;grid-template-columns:58px 1fr;gap:0 20px;align-items:center}
    .gap .t{font:10.5px ui-monospace,Menlo,monospace;color:#7A7A85;text-align:right}
    .gap .d{height:1px;background:#232327}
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
        // 위는 가는 곳(라이브·라이브러리), 아래는 이 앱의 형편(상태·녹음 표시). 성격이 달라서
        // 한 줄로 붙여 두면 셋 중 어느 것이 목적지인지 흐려진다.
        let items = [("live", t("Live captions"), Icon.wave), ("library", t("Library"), Icon.stack)]
        let navs = items.map { id, label, svg in
            "<a class=\"nav\(section == id ? " on" : "")\" href=\"macrec-go:\(id)\" title=\"\(esc(label))\" "
                + "aria-label=\"\(esc(label))\">\(svg)</a>"
        }.joined()
        let dot = capture.map {
            "<span class=\"rdot \($0.level)\" title=\"\(esc($0.title))\"></span>"
        } ?? ""
        let foot = """
        <div class="railfoot">\(dot)
          <a class="nav\(section == "view" ? " on" : "")" href="macrec-go:view" title="\(t("View"))"
             aria-label="\(t("View"))">\(Icon.gear)</a>
          <a class="nav\(section == "status" ? " on" : "")" href="macrec-go:status" title="\(t("Status"))"
             aria-label="\(t("Status"))">\(Icon.pulse)</a>
        </div>
        """
        return "<nav class=\"rail\">\(navs)\(foot)</nav>"
    }

    /// 보기 전환과 필터는 성격이 다르므로 생김새도 달라야 한다.
    ///
    /// 전에는 `목록 월 전체 요약` 넷이 나란히 붙어 둘이 켜져 있었다. 성격이 다른 컨트롤 둘인데
    /// 화면에서는 "넷 중 둘 선택"으로 읽혔다. 게다가 "전체"는 애초에 선택지가 아니다 — 필터가
    /// 꺼진 상태를 선택지처럼 그린 것이었다. 그래서:
    ///
    ///  - 목록/월은 세그먼트. 둘 중 하나는 반드시 켜져 있는 진짜 배타 선택이다.
    ///  - 요약만은 토글 칩 하나. 눌려 있거나 아니거나이고, 꺼진 상태에 이름을 주지 않는다.
    static func listHeader(monthMode: Bool, digestOnly: Bool, query: String = "") -> String {
        """
        <div class="lhead">
          <span class="seg">
            <a class="\(monthMode ? "" : "on")" href="macrec-view:list" title="\(t("List"))" aria-label="\(t("List"))">\(Icon.rows)</a>
            <a class="\(monthMode ? "on" : "")" href="macrec-view:month" title="\(t("Month"))" aria-label="\(t("Month"))">\(Icon.cal)</a>
          </span>
          <a class="chip\(digestOnly ? " on" : "")" href="macrec-scope:\(digestOnly ? "all" : "digest")"
             role="switch" aria-checked="\(digestOnly)">\(t("Digests"))</a>
        </div>
        \(searchRow(query))
        """
    }

    /// 검색은 자기 줄을 쓴다. 좁은 컬럼에서 같은 줄에 끼우면 보기 전환과 필터를 밀어내고,
    /// 찾는 중에 그 둘을 못 쓰게 된다.
    static func searchRow(_ query: String) -> String {
        let clear = query.isEmpty ? ""
            : "<a class=\"sclear\" href=\"macrec-find:\" title=\"\(t("Clear search"))\" aria-label=\"\(t("Clear search"))\">×</a>"
        return """
        <form class="srow" action="macrec-find:" method="get">
          <input class="sfield" type="search" name="q" value="\(esc(query))"
                 placeholder="\(esc(t("Search titles and text")))" autocomplete="off" spellcheck="false">
          \(clear)
        </form>
        """
    }

    /// 종류를 글리프로 구분한다. 색이 아니라 모양으로 — 이 창은 색을 상태에만 쓴다.
    static func kindIcon(_ kind: LibraryEntry.Kind) -> String {
        let svg: String
        switch kind {
        case .digest: svg = Icon.digest
        case .audio: svg = Icon.audio
        case .transcript: svg = Icon.meeting
        }
        return "<span class=\"k\">\(svg)</span>"
    }

    enum Icon {
        static let wave = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3 7v4M6.5 4.5v9M10 6v6M13.5 8v2"/></svg>"#
        static let stack = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="2.5" y="4.5" width="13" height="10" rx="2"/><path d="M5 7.5h8M5 10.5h5"/></svg>"#
        static let pulse = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M2.5 9.5h3l2-4 2.5 8 2-4h3.5"/></svg>"#
        static let rows = #"<svg width="15" height="15" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M3 5h12M3 9h12M3 13h8"/></svg>"#
        /// 하루를 접은 것 — 여러 줄이 한 장으로 모인 모양.
        static let digest = #"<svg width="13" height="13" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M4 3.5h10a1 1 0 0 1 1 1V13a1.5 1.5 0 0 1-1.5 1.5H5A1.5 1.5 0 0 1 3.5 13V5a1.5 1.5 0 0 1 1.5-1.5Z"/><path d="M6 6.5h6M6 9h6M6 11.5h3.5"/></svg>"#
        /// 회의 — 말풍선.
        static let meeting = #"<svg width="13" height="13" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 5a1.5 1.5 0 0 1 1.5-1.5h8A1.5 1.5 0 0 1 14.5 5v5A1.5 1.5 0 0 1 13 11.5H7l-3.5 3V5Z"/></svg>"#
        /// 오디오뿐 — 파형.
        static let audio = #"<svg width="13" height="13" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3 7.5v3M6 5v8M9 6.5v5M12 4.5v9M15 7.5v3"/></svg>"#
        /// 보기 — 슬라이더 둘. 톱니는 "설정 전체"를 뜻해서 macOS 설정 창과 헷갈린다.
        static let gear = #"<svg width="18" height="18" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M3 6h6M12.5 6h2.5M3 12h2.5M9 12h6"/><circle cx="10.75" cy="6" r="1.75"/><circle cx="7.25" cy="12" r="1.75"/></svg>"#
        static let play = #"<svg width="17" height="17" viewBox="0 0 18 18" fill="currentColor"><path d="M5.5 3.6a.7.7 0 0 1 1.06-.6l7.2 4.4a.7.7 0 0 1 0 1.2l-7.2 4.4a.7.7 0 0 1-1.06-.6V3.6Z"/></svg>"#
        static let pause = #"<svg width="17" height="17" viewBox="0 0 18 18" fill="currentColor"><rect x="4.6" y="3.4" width="3.2" height="11.2" rx="1"/><rect x="10.2" y="3.4" width="3.2" height="11.2" rx="1"/></svg>"#
        static let back15 = #"<svg width="15" height="15" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M9 4.5a5.2 5.2 0 1 1-4.9 3.5"/><path d="M6.6 2.2 4 4.6l2.6 2.3"/></svg>"#
        static let fwd15 = #"<svg width="15" height="15" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M9 4.5a5.2 5.2 0 1 0 4.9 3.5"/><path d="M11.4 2.2 14 4.6l-2.6 2.3"/></svg>"#
        static let cal = #"<svg width="15" height="15" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.7"><rect x="2.5" y="3.5" width="13" height="11" rx="1.8"/><path d="M2.5 7h13M6.5 2.5v2M11.5 2.5v2"/></svg>"#
    }
}

// MARK: - list + page

extension WebChrome {
    /// One day band and its rows. The time takes tabular figures and drops to the label brightness so
    /// the TITLE is what you scan — looking for a meeting means looking for its name.
    /// 행의 신원은 URL이 아니라 자리(`날짜#순번`)다. 한 파일이 두 행에 걸릴 수 있어서 — 픽스처에서
    /// 실제로 세 행이 한꺼번에 선택돼 보였고, 실제 데이터에서도 요약과 트랜스크립트가 같은 파일을
    /// 가리키면 같은 일이 난다. 자리는 겹치지 않는다.
    /// 구분자는 `~`다. `#`은 URL에서 프래그먼트 구분자라 스킴을 타고 오면서 `%23`으로 바뀌고,
    /// 그러면 자리를 못 찾아 문서가 빈 채로 남는다 — 클릭 프로브가 잡은 실제 결함이다.
    static func rowKey(day: String, index: Int) -> String { "\(day)~\(index)" }

    static func listRows(_ days: [LibraryDay], selectedKey: String?, today: String, yesterday: String,
                         snippets: [URL: String] = [:], empty: LibraryEmpty = .never) -> String
    {
        guard !days.isEmpty else { return listEmptyHTML(empty) }
        var out = "<div class=\"rows\">"
        for day in days {
            out += "<div class=\"day\">" + esc(uiDayHeadline(day.day, today: today, yesterday: yesterday)) + "</div>"
            for (i, e) in day.entries.enumerated() {
                let key = rowKey(day: day.day, index: i)
                let on = selectedKey == key ? " on" : ""
                let name = e.kind == .digest ? t("Daily digest") : (e.title ?? t("(untitled)"))
                out += "<a class=\"row\(on)\" href=\"macrec-open:\(esc(key))\" title=\"\(esc(libraryRowText(e)))\">"
                    + kindIcon(e.kind) + rowTime(e.time)
                    + "<span class=\"n\"><span class=\"nm\">\(esc(name))</span>"
                    + (snippets[e.url].map { "<i class=\"sn\">\(esc($0))</i>" } ?? "")
                    + "</span></a>"
            }
        }
        return out + "</div>"
    }

    /// 시(時)는 크게, 분은 낮춰서. 세로로 쌓였을 때 "몇 시대에 뭐가 있었나"가 먼저 읽힌다.
    /// 시각이 없는 행(다이제스트)은 자리만 지키고 비운다 — "—"를 넣으면 없는 값이 읽을 거리가 된다.
    static func rowTime(_ time: String?) -> String {
        guard let time, time.count >= 4, let colon = time.firstIndex(of: ":") else {
            return "<span class=\"t notime\"><b>00</b><i>:</i>00</span>"
        }
        let h = String(time[time.startIndex..<colon])
        let m = String(time[time.index(after: colon)...])
        return "<span class=\"t\"><b>\(esc(h))</b><i>:</i>\(esc(m))</span>"
    }

    /// A fixed 34pt strip at the top of every column is the window's drag region — the title bar is
    /// hidden, so without it the window cannot be moved by its own chrome. It lives in the CSS padding
    /// of .rail/.lhead/.doc rather than as a spacer element, which HTML has no reason to carry.
    static func page(sheet: String = css, rail railHTML: String, list listHTML: String, doc docHTML: String) -> String {
        "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline';\">"
            + "<meta name=\"color-scheme\" content=\"dark\">"
            + "<style>\(sheet)</style>\n"
            + railHTML
            + "<section class=\"list\">\(listHTML)</section>"
            + "<main class=\"doc\">\(docHTML)</main>"
    }

    /// The whole window for a Library selection. `body` is already-rendered document HTML.
    /// 달력 한 칸이 보여줄 칩 수. 이 수와 칸 높이는 같은 곳에서 나와야 한다 — 78px에 칩 셋을
    /// 넣었더니 "+N" 넘침 표시가 잘렸고, 넘쳤다는 표시가 잘리면 넘쳤다는 사실 자체가 안 보인다.
    /// 가장 나쁜 종류의 잘림이다.
    static let monthCellChipLimit = 3
    /// 날짜 한 줄 + 칩 n줄 + 넘침 한 줄 + 위아래 여백.
    static var monthCellMinHeight: Int { 16 + monthCellChipLimit * 17 + 15 + 14 }

    /// 목록 밀도 = 한 줄의 위아래 여백과, 제목이 쓸 수 있는 줄 수. 값은 표에 있고 코드에는
    /// 해석하는 길 하나뿐이다.
    static let listDensity: [String: (pad: String, lines: Int)] = [
        "roomy": ("14px", 3), "normal": ("9px", 2), "tight": ("5px", 1),
    ]

    static func libraryPage(section: String = "library", days: [LibraryDay], selectedKey: String?, body: String?,
                            today: String, yesterday: String,
                            capture: (title: String, level: String)?,
                            monthMode: Bool = false, digestOnly: Bool = false,
                            query: String = "", snippets: [URL: String] = [:],
                            monthGrid: String? = nil, density: String = "normal",
                            empty: LibraryEmpty = .notEmpty, healthRows: [HealthRow] = []) -> String
    {
        let doc = body ?? docEmptyHTML(empty, rows: healthRows)
        // 목록 밀도는 표에서 온다. 모르는 값이면 보통 — 저장된 문자열을 그대로 CSS에 꽂으면
        // 아무 규칙도 안 걸린 화면이 조용히 나온다.
        let d = listDensity[density] ?? listDensity["normal"]!
        let sheet = css + "\n.row{padding-top:\(d.pad);padding-bottom:\(d.pad);--rowlines:\(d.lines)}"
        // 월 모드에서는 목록 컬럼을 그리드가 대신한다. 좁은 컬럼에 달력을 우겨넣으면 칩이 전부
        // 잘려서 아무것도 못 읽는다.
        if section == "library", let grid = monthGrid {
            return "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline';\">"
                + "<meta name=\"color-scheme\" content=\"dark\">"
                + "<style>\(sheet)\nbody{grid-template-columns:60px 1fr}"
                + "\n.doc{display:flex;flex-direction:column}</style>\n"
                + rail(section: "library", capture: capture)
                + "<main class=\"doc\">\(listHeader(monthMode: true, digestOnly: digestOnly, query: query))\(grid)</main>"
        }
        // 목록 컬럼은 라이브러리의 것이다. Status/Live/보기에서는 내려가고 본문이 그 폭까지 쓴다.
        guard section == "library" else {
            return "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline';\">"
                + "<meta name=\"color-scheme\" content=\"dark\">"
                + "<style>\(sheet)\nbody{grid-template-columns:60px 1fr}</style>\n"
                + rail(section: section, capture: capture)
                + "<main class=\"doc\">\(doc)</main>"
        }
        return page(sheet: sheet, rail: rail(section: "library", capture: capture),
                    list: listHeader(monthMode: monthMode, digestOnly: digestOnly, query: query)
                        + listRows(days, selectedKey: selectedKey, today: today, yesterday: yesterday,
                                   snippets: snippets, empty: empty),
                    doc: doc)
    }
}
