import Foundation

// MARK: - 다이제스트와 트랜스크립트를 공간으로 그린다 (DESIGN-web-window.md §6)

/// 사이드카에서 읽은 하루. `facts`는 앱이 잰 숫자, 나머지는 러너가 읽은 의미다.
struct DigestModel: Equatable {
    struct Meeting: Equatable { var title: String; var startSeconds: Int; var seconds: Int }
    struct Decision: Equatable { var text: String; var meeting: String }
    struct Task: Equatable { var text: String; var owner: String; var done: Bool }
    var date = ""
    var meetings: [Meeting] = []
    var decisions: [Decision] = []
    var tasks: [Task] = []
    var speech: [(who: String, seconds: Int)] = []
    var recordedSeconds = 0

    static func == (a: DigestModel, b: DigestModel) -> Bool {
        a.date == b.date && a.meetings == b.meetings && a.decisions == b.decisions
            && a.tasks == b.tasks && a.recordedSeconds == b.recordedSeconds
            && a.speech.map(\.who) == b.speech.map(\.who) && a.speech.map(\.seconds) == b.speech.map(\.seconds)
    }
}

/// 사이드카 JSON → 모델. 없는 키는 빈 값이지 실패가 아니다 — 러너가 아무 결정도 못 찾은 날은
/// 정상이고, 그런 날 화면이 통째로 비면 안 된다. 파싱 자체가 안 되면 nil.
func parseDigestSidecar(_ json: String) -> DigestModel? {
    guard let data = json.data(using: .utf8),
          let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    var m = DigestModel()
    m.date = o["date"] as? String ?? ""
    m.decisions = ((o["decisions"] as? [[String: Any]]) ?? []).compactMap {
        guard let t = $0["text"] as? String, !t.isEmpty else { return nil }
        return .init(text: t, meeting: $0["meeting"] as? String ?? "")
    }
    m.tasks = ((o["actionItems"] as? [[String: Any]]) ?? []).compactMap {
        guard let t = $0["text"] as? String, !t.isEmpty else { return nil }
        return .init(text: t, owner: $0["owner"] as? String ?? "", done: $0["done"] as? Bool ?? false)
    }
    let f = o["facts"] as? [String: Any] ?? [:]
    m.recordedSeconds = f["recordedSeconds"] as? Int ?? 0
    let measured = ((f["meetings"] as? [[String: Any]]) ?? [])
        .compactMap { e -> (stem: String, start: Int, seconds: Int)? in
            guard let start = e["startSeconds"] as? Int, let d = e["seconds"] as? Int else { return nil }
            return (e["title"] as? String ?? "", start, d)
        }
    // 러너가 부른 이름을 앱이 잰 회의에 잇는다. 결정이 가리키는 이름과 화면이 그리는 이름이
    // 갈라져 있으면 "결정 17"과 회의마다의 "결정 없음"이 같은 화면에 뜬다.
    let runner = ((o["meetings"] as? [[String: Any]]) ?? []).map {
        (time: $0["time"] as? String ?? "", title: $0["title"] as? String ?? "")
    }
    let names = joinDigestMeetingTitles(startSeconds: measured.map(\.start), stems: measured.map(\.stem),
                                        runner: runner)
    m.meetings = measured.enumerated().map {
        .init(title: names[$0.offset], startSeconds: $0.element.start, seconds: $0.element.seconds)
    }
    m.speech = ((f["speech"] as? [[String: Any]]) ?? []).compactMap {
        guard let w = $0["speaker"] as? String, let s = $0["seconds"] as? Int else { return nil }
        return (w, s)
    }
    return m
}

// MARK: 값 → 사람이 읽는 것

/// 회의 시작 기준 경과: +1:12, 1시간을 넘으면 +1:02:30.
func elapsedStamp(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    return h > 0 ? String(format: "+%d:%02d:%02d", h, m, sec) : String(format: "+%d:%02d", m, sec)
}

/// 하루 띠에서 한 회의가 놓일 자리. 그날 첫 회의 시작 ~ 마지막 회의 끝을 0~100%로 편다 — 24시간을
/// 통째로 펴면 실제 일과가 화면의 3분의 1에 뭉친다. 회의가 하나뿐이면 전체를 채운다.
func dayStripPlacement(_ meetings: [DigestModel.Meeting]) -> [(left: Double, width: Double, long: Bool)] {
    guard let lo = meetings.map(\.startSeconds).min(),
          let hi = meetings.map({ $0.startSeconds + $0.seconds }).max(), hi > lo
    else { return meetings.map { _ in (0, 100, true) } }
    let span = Double(hi - lo)
    let longest = meetings.map(\.seconds).max() ?? 0
    return meetings.map {
        (Double($0.startSeconds - lo) / span * 100,
         max(Double($0.seconds) / span * 100, 1.2),   // 짧은 회의도 보이게 최소 폭
         longest > 0 && Double($0.seconds) >= Double(longest) * 0.6)
    }
}

// MARK: 트랜스크립트 = 악보

struct ScoreLine: Equatable {
    var at: Int          // 회의 시작 기준 초
    var clock: Int       // 벽시계 초
    var who: String
    var text: String
}

/// 이만큼 말이 끊기면 빈 줄로 표시한다. 회의에서 30초 침묵은 흔하지만 2분은 무슨 일이 있었던 것이고,
/// 지금은 그게 흔적 없이 사라져서 회의가 쉼 없이 흘러간 것처럼 보인다.
let scoreSilenceSeconds = 90

/// 스탬프 줄만 골라 악보 줄로. 스탬프 없는 줄(제목, 빈 줄)은 버린다.
func scoreLines(_ text: String, startSeconds: Int) -> [ScoreLine] {
    text.components(separatedBy: .newlines).compactMap { line in
        guard let p = transcriptLineStamp(line) else { return nil }
        var rest = String(line.dropFirst(p.length)).trimmingCharacters(in: .whitespaces)
        var who = ""
        if let r = rest.range(of: #"^\S{1,12}:"#, options: .regularExpression) {
            who = String(rest[r].dropLast())
            rest = String(rest[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return ScoreLine(at: Int(transcriptSeekOffset(lineSeconds: p.clockSeconds, startSeconds: startSeconds)),
                         clock: p.clockSeconds, who: who, text: rest)
    }
}

/// 오디오 파일이 시작한 벽시계 시각(초).
///
/// 스탬프는 "세그먼트 시작 + whisper 오프셋"인 벽시계이고, 저장되는 오디오는 세그먼트 전체다.
/// 그런데 파일 이름의 시각은 캘린더 이벤트의 시작이라 둘이 다르다 — 12:00에 시작한 세그먼트를
/// 12:30 회의 이름으로 저장하면, 그 이름을 기준으로 잰 seek이 30분씩 어긋난다. 실제 파일로
/// 확인했다: `2026-08-03-1230-…`, 첫 스탬프 12:00:28, 마지막 12:59:34, WAV 3599.99초.
///
/// 세그먼트 회전은 시계에 맞춰 돈다(정시). 그래서 첫 스탬프가 속한 정시가 시작점이다. 회전 주기를
/// 줄여 놓았거나 세그먼트가 한 시간을 넘겼을 때를 위해, "마지막 스탬프는 오디오 길이 안에 있다"는
/// 부등식으로 한 번 더 조인다 — 지어낸 규칙이 아니라 파일이 스스로 만족해야 하는 사실이다.
func transcriptAudioStartSeconds(firstStamp: Int, lastStamp: Int, audioDuration: Double?) -> Int {
    let hourFloor = firstStamp - firstStamp % 3600
    guard let d = audioDuration, d > 0 else { return hourFloor }
    // 오디오 안에 마지막 스탬프가 들어오려면 시작은 이보다 이를 수 없다.
    let latestPossible = lastStamp - Int(d)
    return max(hourFloor, min(latestPossible, firstStamp))
}

/// 줄 사이의 침묵. i번째 줄 앞에 놓을 간격(초)을 돌려준다 — 없으면 nil.
func scoreSilences(_ lines: [ScoreLine], threshold: Int = scoreSilenceSeconds) -> [Int: Int] {
    var out: [Int: Int] = [:]
    for i in 1..<max(lines.count, 1) {
        let gap = lines[i].at - lines[i - 1].at
        if gap >= threshold { out[i] = gap }
    }
    return out
}

// MARK: HTML

extension WebChrome {
    /// 공간안. 테두리로 나누지 않고 여백으로 묶는다 — 날짜 48px과 라벨 10.5px의 차이가 시선 순서를
    /// 만들고, 결정은 넓은 열 / 할 일은 좁은 열로 갈라 위아래로만 읽히지 않게 한다.
    static func digestSpaceHTML(_ m: DigestModel) -> String {
        let done = m.tasks.filter(\.done).count
        let total = max(m.speech.reduce(0) { $0 + $1.seconds }, 1)
        let talk = m.speech.map { s -> String in
            let pct = Int((Double(s.seconds) / Double(total) * 100).rounded())
            return "<div class=\"tk\"><span class=\"w\">\(esc(s.who))</span>"
                + "<span class=\"tr\"><i style=\"width:\(pct)%\"></i></span>"
                + "<span class=\"pc\">\(pct)%</span></div>"
        }.joined()
        return """
        <div class="dg">
          \(digestBandHTML(m))
          <div class="dbody">
            <section>
              <div class="dlab">\(t("Decisions")) \(m.decisions.count)</div>
              \(m.decisions.isEmpty ? "<p class=\"none\">\(t("No decisions recorded."))</p>" : m.decisions.map {
                  "<div class=\"dec\"><p>" + esc($0.text) + "</p>"
                      + ($0.meeting.isEmpty ? "" : "<div class=\"from\">" + esc($0.meeting) + "</div>")
                      + "</div>"
              }.joined())
            </section>
            <section>
              <div class="dlab">\(t("To do")) \(done)/\(m.tasks.count)</div>
              \(m.tasks.isEmpty ? "<p class=\"none\">\(t("None."))</p>" : m.tasks.map {
                  "<div class=\"task\(($0.done) ? " done" : "")\"><span class=\"bx\"></span>"
                      + "<span class=\"tt\">" + esc($0.text) + "</span>"
                      + ($0.owner.isEmpty ? "" : "<span class=\"own\">" + esc($0.owner) + "</span>")
                      + "</div>"
              }.joined())
              \(m.speech.isEmpty ? "" : "<div class=\"dlab talklab\">\(t("Speaking"))</div>\(talk)")
            </section>
          </div>
          \(dayFlowHTML(m))
        </div>
        """
    }

    /// 하루 띠 — 막대만 있으면 장식이다. 시간 눈금과 회의 이름을 함께 둬야 정보가 된다.
    /// 축은 24시간이 아니라 그날 첫 회의~마지막 회의를 편다(정시 눈금은 그 안의 것만 찍는다).
    /// 하루의 머리 — 날짜와 숫자 넷과 띠. 공간안과 타임라인이 같은 하루를 다르게 읽을 뿐이므로,
    /// 그 하루가 무엇인지 말하는 머리는 하나여야 한다.
    static func digestBandHTML(_ m: DigestModel) -> String {
        let done = m.tasks.filter(\.done).count
        return """
        <div class="dband">
          <div class="eyebrow">\(t("Digest"))</div>
          <div class="ddate">\(esc(uiDayHeadline(m.date)))</div>
          <div class="figs">
            \(fig("\(m.meetings.count)", t("items"), t("Meetings")))
            \(fig(spanNumber(m.recordedSeconds), uiSpanUnit(m.recordedSeconds), t("Recorded")))
            \(fig("\(m.decisions.count)", "", t("Decisions")))
            \(fig("\(done)", "/\(m.tasks.count)", t("To do")))
          </div>
          \(dayStripHTML(m.meetings))
        </div>
        """
    }

    /// 타임라인. 같은 하루를 결정/할 일로 접지 않고 시간 순서로 편다 — "무엇이 정해졌나"가 아니라
    /// "무슨 일이 있었나"를 묻는 사람의 화면이다.
    ///
    /// 이 갈래는 표에만 있고 화면이 없었다. 보기 옵션에 "타임라인"이 떠 있는데 고르면 공간안이
    /// 그대로 나왔다 — 눌러도 아무 일 없는 선택지였다.
    static func digestTimelineHTML(_ m: DigestModel) -> String {
        let flow = dayFlowHTML(m)
        return "<div class=\"dg\">\(digestBandHTML(m))"
            + (flow.isEmpty ? "<div class=\"sbody\"><p class=\"none\">\(t("No meetings recorded."))</p></div>" : flow)
            + "</div>"
    }

    static func dayStripHTML(_ meetings: [DigestModel.Meeting]) -> String {
        guard !meetings.isEmpty,
              let lo = meetings.map(\.startSeconds).min(),
              let hi = meetings.map({ $0.startSeconds + $0.seconds }).max(), hi > lo else { return "" }
        let span = Double(hi - lo)
        func x(_ sec: Int) -> Double { Double(sec - lo) / span * 100 }
        let place = dayStripPlacement(meetings)
        let bars = zip(meetings, place).map { mt, p -> String in
            // 이름은 막대가 몇 글자라도 담을 때만 안에 넣는다. 좁은 막대에 우겨넣으면 글자가 잘려서
            // 아무것도 안 쓴 것만 못하다 — 그 경우 툴팁이 받는다. 다만 문턱이 12%면 한 시간짜리
            // 회의도(하루 일곱 시간 중 9%) 이름을 잃어서, 가장 밝게 그려지는 막대가 아무것도 안
            // 쓰인 흰 덩어리로 남았다.
            let label = p.width >= 6 ? "<b>\(esc(mt.title))</b>" : ""
            return "<i class=\"b\(p.long ? " long" : "")\" style=\"left:\(fmt(p.left))%;width:\(fmt(p.width))%\" "
                + "title=\"\(esc(mt.title)) · \(uiSpan(mt.seconds))\">\(label)</i>"
        }.joined()
        var ticks = ""
        var h = (lo / 3600) * 3600
        while h <= hi {
            if h >= lo { ticks += "<u style=\"left:\(fmt(x(h)))%\">\(esc(uiHourTick(h / 3600)))</u>" }
            h += 3600
        }
        return "<div class=\"strip\"><span class=\"ln\"></span>\(bars)<div class=\"ticks\">\(ticks)</div></div>"
    }

    /// 아래를 채우는 것은 여백이 아니라 하루의 흐름이다. 회의마다 그 자리에서 결정과 할 일이 달리는
    /// 세로 타임라인 — 공간안이 "하루가 어땠나"에 답하고, 이것이 "언제 무슨 얘기가 나왔나"에 답한다.
    /// `<details>`라 접었다 펼 수 있고, 스크립트가 필요 없다.
    static func dayFlowHTML(_ m: DigestModel) -> String {
        guard !m.meetings.isEmpty else { return "" }
        let rows = m.meetings.map { mt -> String in
            let mine = m.decisions.filter { $0.meeting == mt.title }
            let items = mine.isEmpty
                ? "<p class=\"none\">\(t("No decisions"))</p>"
                : "<ul>" + mine.map { "<li>" + esc($0.text) + "</li>" }.joined() + "</ul>"
            return "<div class=\"ev\(mine.isEmpty ? " q" : "")\"><div class=\"evh\">"
                + "<span class=\"t\">\(esc(clockHM(mt.startSeconds)))</span>"
                + "<span class=\"n\">\(esc(mt.title.isEmpty ? t("(untitled)") : mt.title))</span>"
                + "<span class=\"d\">\(esc(uiSpan(mt.seconds)))</span></div>\(items)</div>"
        }.joined()
        return """
        <details class="flow" open>
          <summary><span class="dlab">\(t("The day's flow"))</span></summary>
          <div class="vt">\(rows)</div>
        </details>
        """
    }

    /// 09:00. 초는 버린다 — 회의가 시작한 시각에 초는 정보가 아니다.
    static func clockHM(_ seconds: Int) -> String {
        String(format: "%02d:%02d", (seconds / 3600) % 24, (seconds % 3600) / 60)
    }

    /// 큰 숫자와 작은 단위를 나눈다. 타일 넷이 같은 구조여야 격자에 앉는다 — "3시간 12분"만
    /// 통째로 크면 그 칸만 폭이 튀어 줄이 흩어진다.
    static func spanNumber(_ seconds: Int) -> String {
        guard seconds > 0 else { return "—" }
        let h = seconds / 3600, mm = (seconds % 3600) / 60
        if h > 0 { return mm > 0 ? "\(h):\(String(format: "%02d", mm))" : "\(h)" }
        return "\(max(mm, 1))"
    }

    private static func fig(_ v: String, _ unit: String, _ k: String) -> String {
        "<div class=\"fig\"><div class=\"n\">\(esc(v))\(unit.isEmpty ? "" : "<s>\(esc(unit))</s>")</div>"
            + "<div class=\"k\">\(esc(k))</div></div>"
    }

    private static func fmt(_ d: Double) -> String { String(format: "%.2f", d) }

    /// "2026-03-02" → "3월 2일". 오늘/어제는 부르는 이름이 있으므로 이름으로.

    /// 악보. 왼쪽 고정폭 열은 시간만의 자리, 말은 읽기 폭에서 멈춘다. 침묵은 빈 줄과 그 길이로.
    static func scoreHTML(_ text: String, startSeconds: Int, elapsed: Bool, showSilence: Bool,
                          seekable: Bool = false) -> String
    {
        let lines = scoreLines(text, startSeconds: startSeconds)
        guard !lines.isEmpty else { return "" }
        let gaps = showSilence ? scoreSilences(lines) : [:]
        var out = "<div class=\"score\">"
        for (i, l) in lines.enumerated() {
            if let g = gaps[i] {
                out += "<div class=\"gap\"><span class=\"t\">\(esc(uiSpan(g)))</span><span class=\"d\"></span></div>"
            }
            let stamp = elapsed ? elapsedStamp(l.at) : libraryClock(Double(l.clock))
            // 스탬프는 링크다. 오디오가 없으면 링크가 아니라 글자로 — 눌러도 아무 일 없는 것을
            // 남기지 않는다. 벽시계는 툴팁에 남아, 경과 표기를 골라도 "몇 시였지"를 잃지 않는다.
            let tip = esc(libraryClock(Double(l.clock)))
            let t = seekable
                ? "<a class=\"t\" href=\"\(macrecSeekScheme):\(l.at)\" title=\"\(tip)\">\(esc(stamp))</a>"
                : "<span class=\"t\" title=\"\(tip)\">\(esc(stamp))</span>"
            out += "<div class=\"ln2\" data-at=\"\(l.at)\">" + t + "<span class=\"s\">"
                + (l.who.isEmpty ? "" : "<span class=\"w\">" + esc(l.who) + "</span>")
                + "<p>" + esc(l.text) + "</p></span></div>"
        }
        return out + "</div>"
    }
}

// MARK: - 빈 라이브러리

extension WebChrome {
    /// 목록 칸의 빈 자리. 짧게 — 자세한 것은 문서 칸이 맡는다.
    static func listEmptyHTML(_ reason: LibraryEmpty) -> String {
        let text: String
        switch reason {
        case .notEmpty: return ""
        case .never: text = t("Nothing here yet.<br>Recorded meetings will collect here.")
        case .noMatch(let q): text = "\(t("No match for")) “\(esc(q))”"
        case .noDigests: text = t("No daily digests yet.")
        }
        return "<div class=\"listempty\">\(text)</div>"
    }

    /// 문서 칸의 빈 자리.
    ///
    /// 전에는 어느 경우든 "왼쪽에서 하나 고르세요"였다. 목록이 비어 있을 때 그것은 거짓말이다 —
    /// 고를 것이 없다. 처음 쓰는 사람이 제일 먼저 보는 화면이 그 거짓말이었다.
    ///
    /// 아직 아무것도 없을 때는 지금 앱이 무엇을 하고 있는지를 말한다. 그 답은 상태 줄이 이미
    /// 갖고 있으므로(`todayHealth`) 새로 지어내지 않는다 — 문제가 있으면 그 줄과 버튼을 그대로
    /// 보여주고, 없으면 기다리면 된다고 말한다. 걸러서 비었을 때는 빠져나갈 길을 준다.
    /// 요약 문서 한 장.
    ///
    /// 마크다운 그대로 그리되 읽기 폭으로 묶는다. 파일 이름을 옮겨 적은 첫 H1은 걷어낸다 — 제목이
    /// 아니라 파일 이름이고, 러너가 쓴 진짜 제목이 바로 아래 있다. 창과 `--real` 스냅샷이 같은
    /// 함수를 지난다: 스냅샷이 다른 조립을 하면 그 PNG는 실제로 뜨는 화면을 검증하지 않는다.
    static func summaryDocHTML(_ text: String, url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        return "<div class=\"mdoc\">"
            + WebDetail.renderBody(strippedSlugHeading(text, stem: stem), baseURL: url) + "</div>"
    }

    static func docEmptyHTML(_ reason: LibraryEmpty, rows: [HealthRow] = []) -> String {
        switch reason {
        case .notEmpty:
            return "<div class=\"blank\">\(t("Pick one on the left."))</div>"
        case .noMatch(let q):
            return emptySpace(head: "\(t("No match for")) “\(esc(q))”",
                              sub: t("Search reads titles and the text inside every recording."),
                              action: "<a class=\"chip\" href=\"macrec-find:\">\(t("Clear search"))</a>")
        case .noDigests:
            return emptySpace(head: t("No daily digests yet."),
                              sub: t("A digest is written once a day, after the day's meetings are summarized."),
                              action: "<a class=\"chip\" href=\"macrec-scope:all\">\(t("Show everything"))</a>")
        case .never:
            // 막는 것이 있으면 그것부터. 없으면 기다리는 것이 맞다고 말해 준다.
            let blocking = rows.filter { $0.level != .ok }
            let sub = blocking.isEmpty
                ? t("Recording runs in the background. A meeting lands here once it ends and is transcribed.")
                : t("Something is in the way. Until it is cleared, nothing will be recorded.")
            return emptySpace(head: t("Nothing recorded yet"), sub: sub,
                              action: "<a class=\"chip\" href=\"macrec-go:status\">\(t("Open status"))</a>",
                              rows: blocking)
        }
    }

    /// 빈 화면도 화면이다 — 가운데 한 줄이 아니라 다른 화면들과 같은 밴드 + 본문이다.
    private static func emptySpace(head: String, sub: String, action: String,
                                   rows: [HealthRow] = []) -> String
    {
        """
        <div class="dg"><div class="dband thead">
          <div class="eyebrow">\(t("Library"))</div>
          <div class="ttitle">\(head)</div>
          <div class="twhen">\(sub)</div>
          <div class="eact">\(action)</div>
        </div>\(rows.isEmpty ? "" : "<div class=\"sbody\">\(rows.map(healthRow).joined())</div>")</div>
        """
    }
}

// MARK: - 오디오만 있는 줄

extension WebChrome {
    /// 소리만 남은 녹음. 전사되지 않았거나(말이 짧아 걸러졌거나) 트랜스크립트가 지워진 것이다.
    ///
    /// 예전에는 이 줄을 열면 "파일을 읽지 못했습니다"가 떴다. WAV를 UTF-8로 읽으려다 실패한
    /// 것인데, 파일은 멀쩡하고 글이 아닐 뿐이다 — 못 읽었다고 말하는 것은 거짓말이었다.
    static func audioOnlyHTML(title: String?, day: String, time: String?) -> String {
        let when = [uiDayHeadline(day), time].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return """
        <div class="dg"><div class="dband thead">
          <div class="eyebrow">\(t("Recording"))</div>
          <div class="ttitle">\(esc(title ?? t("(untitled)")))</div>
          <div class="twhen">\(esc(when))</div>
        </div><div class="sbody"><p class="none">\(t("Audio only — this one was never transcribed."))</p></div></div>
        """
    }
}

// MARK: - 재생 막대

extension WebChrome {
    /// 오디오가 있는 회의의 재생 막대. 문서 아래에 붙어 스크롤해도 따라온다.
    ///
    /// 전에는 스탬프를 눌러 재생을 *시작*할 수만 있었다. 멈출 방법이 없어서, 한 시간짜리 녹음이
    /// 다른 줄을 고를 때까지 계속 흘렀다 — 시작만 있고 끝이 없는 컨트롤이었다.
    ///
    /// 트랙은 100개의 얇은 링크다. 페이지에 스크립트를 못 넣으므로(CSP `default-src 'none'`)
    /// 클릭 좌표를 계산할 수 없다. 대신 자리마다 자기 초를 아는 링크를 깔면, 스크립트 없이도
    /// 1% 정밀도로 어디든 짚을 수 있다. 위치 표시는 창이 `evaluateJavaScript`로 갱신한다.
    static func playerHTML(duration: Double, at seconds: Double, playing: Bool) -> String {
        guard duration > 0 else { return "" }
        let steps = 100
        let track = (0 ..< steps).map { i in
            "<a class=\"pt\" href=\"\(macrecSeekScheme):\(Int(duration * Double(i) / Double(steps)))\"></a>"
        }.joined()
        let pct = max(0, min(100, seconds / duration * 100))
        return """
        <div class="player">
          <a class="pbtn" href="macrec-play:back" title="\(t("Back 15 seconds"))" aria-label="\(t("Back 15 seconds"))">\(Icon.back15)</a>
          <a class="pbtn big" href="macrec-play:toggle" aria-label="\(t(playing ? "Pause" : "Play"))"
             title="\(t(playing ? "Pause" : "Play"))">\(playing ? Icon.pause : Icon.play)</a>
          <a class="pbtn" href="macrec-play:fwd" title="\(t("Forward 15 seconds"))" aria-label="\(t("Forward 15 seconds"))">\(Icon.fwd15)</a>
          <div class="ptrack"><span class="pfill" style="width:\(String(format: "%.2f", pct))%"></span>\(track)</div>
          <span class="ptime"><b class="pnow">\(esc(libraryClock(seconds)))</b> / \(esc(libraryClock(duration)))</span>
        </div>
        """
    }
}

// MARK: - 트랜스크립트의 머리

/// 트랜스크립트 머리에 파이프라인이 써 둔 사실들.
///
/// 라벨은 저장할 때 쓴 그 표(`TranscriptL10n`)에서 가져온다 — 화면이 문구를 따로 적으면 파일의
/// 언어를 바꾸는 순간 머리말이 조용히 빈다. 옛 파일은 지금 설정과 다른 언어일 수 있으므로 세 언어를
/// 다 본다. 아무것도 못 읽으면 빈 값이고, 그때 화면은 그 칸을 그리지 않는다 — 없는 값에 "0분"을
/// 적으면 잰 적이 없다는 사실이 0이라는 측정으로 바뀐다.
struct TranscriptHead: Equatable {
    var range = ""       // "10:30–11:00"
    var minutes = 0
    var micSeconds = 0.0
    var sysSeconds = 0.0
    var attendees = 0
    var link = ""
}

func parseTranscriptHead(_ text: String) -> TranscriptHead {
    let l10ns = ["ko", "ja", "en"].map { TranscriptL10n.forLanguage($0) }
    var h = TranscriptHead()
    for raw in text.components(separatedBy: .newlines).prefix(20) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("- "), let colon = line.firstIndex(of: ":") else { continue }
        let label = String(line[line.index(line.startIndex, offsetBy: 2) ..< colon])
        let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        if l10ns.contains(where: { $0.time == label }) {
            // "2026-08-20 10:30–11:00 (30 min)" — 범위와 분. 어느 쪽이 없어도 나머지는 살린다.
            if let r = value.range(of: #"\d{1,2}:\d{2}[–-]\d{1,2}:\d{2}"#, options: .regularExpression) {
                h.range = String(value[r])
            }
            if let r = value.range(of: #"\((\d+)"#, options: .regularExpression) {
                h.minutes = Int(value[r].dropFirst()) ?? 0
            }
        } else if l10ns.contains(where: { $0.speech == label }) {
            // "mic 182.7s · sys 99.5s · Model: `…`" — 두 숫자만 쓴다. 모델 이름은 화면이 아니라
            // 파일 본문이 답할 질문이다.
            let nums = value.matches(of: #/([a-z]+)\s+([0-9.]+)s/#)
            for m in nums {
                let v = Double(m.2) ?? 0
                if m.1 == "mic" { h.micSeconds = v } else if m.1 == "sys" { h.sysSeconds = v }
            }
        } else if l10ns.contains(where: { $0.attendees == label }) {
            h.attendees = value.split(separator: ",").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        } else if l10ns.contains(where: { $0.meetingLink == label }) {
            h.link = value
        }
    }
    return h
}

extension WebChrome {
    /// 트랜스크립트 문서 한 장 = 회의 머리 + 악보. 창과 스냅샷이 이 하나를 부르므로, 눈으로 본
    /// 화면과 실제로 뜨는 화면이 갈라질 수 없다 — 스냅샷이 창과 다른 조립을 하면 그 스냅샷은
    /// 아무것도 검증하지 않는다.
    ///
    /// 스탬프가 하나도 없으면 빈 문자열. 트랜스크립트 모양이 아닌 파일에 "길이 30분"을 그리면
    /// 없는 사실을 그리는 것이므로, 부르는 쪽이 원래 마크다운으로 떨어진다.
    static func transcriptDocHTML(title: String, day: String, text: String, audioDuration: Double?,
                                  elapsed: Bool, showSilence: Bool, seekable: Bool) -> String
    {
        // 시작점은 파일이 정한다. 부르는 쪽이 각자 정하면 seek이 가리키는 곳과 화면이 적는 경과가
        // 갈린다 — 그 둘은 같은 숫자여야 한다.
        let clocks = scoreLines(text, startSeconds: 0).map(\.clock)
        let start = clocks.isEmpty ? 0
            : transcriptAudioStartSeconds(firstStamp: clocks.first!, lastStamp: clocks.last!,
                                          audioDuration: audioDuration)
        let score = scoreHTML(text, startSeconds: start, elapsed: elapsed,
                              showSilence: showSilence, seekable: seekable)
        guard !score.isEmpty else { return "" }
        let head = parseTranscriptHead(text)
        let speakers = [(t("Me"), Int(head.micSeconds)), (t("Them"), Int(head.sysSeconds))].filter { $0.1 > 0 }
        return "<div class=\"dg\">"
            + transcriptHeadHTML(title: title, day: day, head: head, speakers: speakers)
            + "<div class=\"sbody wide\">\(score)</div></div>"
    }

    /// 회의 하나의 머리. 다이제스트가 하루를 여는 방식 그대로 — 눈에 먼저 들어오는 것은 제목이고,
    /// 그 아래 숫자 몇 개가 "얼마나, 누가" 를 답한다.
    ///
    /// 전에는 트랜스크립트를 열면 발화 줄이 허공에 떠 있었다. 어느 회의인지는 왼쪽 목록에만 있어서,
    /// 문서를 스크롤하면 자기 신원을 잃었다.
    static func transcriptHeadHTML(title: String, day: String, head: TranscriptHead,
                                   speakers: [(who: String, seconds: Int)]) -> String
    {
        var figs = ""
        if head.minutes > 0 {
            figs += fig(spanNumber(head.minutes * 60), uiSpanUnit(head.minutes * 60), t("Length"))
        }
        if head.micSeconds > 0 || head.sysSeconds > 0 {
            figs += fig(spanNumber(Int(head.micSeconds)), uiSpanUnit(Int(head.micSeconds)), t("My speech"))
            figs += fig(spanNumber(Int(head.sysSeconds)), uiSpanUnit(Int(head.sysSeconds)), t("Their speech"))
        }
        if head.attendees > 0 { figs += fig("\(head.attendees)", t("people"), t("People")) }
        let total = max(speakers.reduce(0) { $0 + $1.seconds }, 1)
        let talk = speakers.map { s -> String in
            let pct = Int((Double(s.seconds) / Double(total) * 100).rounded())
            return "<div class=\"tk\"><span class=\"w\">\(esc(s.who))</span>"
                + "<span class=\"tr\"><i style=\"width:\(pct)%\"></i></span>"
                + "<span class=\"pc\">\(pct)%</span></div>"
        }.joined()
        let when = [uiDayHeadline(day), head.range].filter { !$0.isEmpty }.joined(separator: " · ")
        let link = head.link.isEmpty ? ""
            : "<a class=\"chip mlink\" href=\"\(esc(head.link))\">\(t("Open meeting link"))</a>"
        return """
        <div class="dband thead">
          <div class="eyebrow">\(t("Meeting"))</div>
          <div class="ttitle">\(esc(title))</div>
          <div class="twhen">\(esc(when))\(link)</div>
          \(figs.isEmpty ? "" : "<div class=\"figs\">\(figs)</div>")
          \(talk.isEmpty ? "" : "<div class=\"ttalk\">\(talk)</div>")
        </div>
        """
    }
}

// MARK: - 문서 머리 (Export / 삭제)

extension WebChrome {
    /// 문서 위의 행동 줄. 삭제는 확인을 기다리는 동안에만 "지웁니다"가 존재한다 — 확인을 거치지
    /// 않은 삭제 버튼은 화면에 아예 없으므로, 실수로 누를 버튼 자체가 없다.
    static func docActions(rowKey: String, canExport: Bool, pendingDelete: Bool,
                           tabs: [ViewChoice] = [], currentTab: String = "",
                           summary: LibrarySummarySlot? = nil) -> String
    {
        if pendingDelete {
            return """
            <div class="dact warn">
              <span class="dwarn">\(t("This sends the recording and its files to the Trash. It cannot be undone."))</span>
              <a class="chip danger" href="macrec-delete-do:\(esc(rowKey))">\(t("Delete"))</a>
              <a class="chip" href="macrec-delete-no:">\(t("Cancel"))</a>
            </div>
            """
        }
        let export = canExport
            ? "<a class=\"chip\" href=\"macrec-export:\(esc(rowKey))\">\(t("Export"))</a>" : ""
        return """
        <div class="dact">\(docSwitch(tabs: tabs, current: currentTab))\(summarySlot(summary, rowKey: rowKey))\(export)
          <a class="chip" href="macrec-delete-ask:\(esc(rowKey))">\(t("Delete…"))</a>
        </div>
        """
    }

    /// 요약을 (다시) 만드는 자리. 무엇이 보일지는 순수 함수가 정한다(librarySummarySlot) — 눌러도
    /// 요약이 안 나올 상황에서는 버튼 자체가 없다.
    ///
    /// 요약이 실패한 회의를 되살릴 길이 새 창에 없었다. 상태 화면의 Retry는 파이프라인 전체를
    /// 다시 미는 것이라 옛 파일 하나를 다시 요약하지 못한다.
    /// Format the live progress label ("Summarizing… · 0:12" / "Naming… · 0:02"). Pure + selftested.
    static func summaryProgressLabel(stage: String, elapsedSeconds: Int?) -> String {
        let base = t(stage)
        guard let s = elapsedSeconds, s >= 0 else { return base }
        return "\(base) · \(libraryClock(Double(s)))"
    }

    private static func summarySlot(_ slot: LibrarySummarySlot?, rowKey: String) -> String {
        guard let slot else { return "" }
        var out = ""
        if slot.spinning {
            let label = slot.status ?? t("Summarizing…")
            out += "<span class=\"chip busy\"><span class=\"spin\" aria-hidden=\"true\"></span>"
                + "<span class=\"blbl\">\(esc(label))</span></span>"
                + "<div class=\"sprog\" role=\"progressbar\" aria-label=\"\(esc(label))\"><span></span></div>"
        }
        if let title = slot.buttonTitle {
            out += "<a class=\"chip\" href=\"macrec-rerun:\(esc(rowKey))\">\(t(title))</a>"
        }
        if let status = slot.status, !slot.spinning {
            out += "<span class=\"dstat\">\(esc(status))</span>"
        }
        return out
    }

    /// 요약과 트랜스크립트를 오가는 세그먼트. 하나뿐이면 그리지 않는다 — 고를 것이 없는데
    /// 세그먼트를 그리면 "다른 문서가 있는데 왜 안 열리지"로 읽힌다.
    ///
    /// 전에는 요약을 본문으로 쓰고 트랜스크립트를 문서 맨 아래 `<details>`로 접어 두었다. 요약이
    /// 긴 회의에서는 그 접힌 줄이 화면 밖에 있어서, 실제로는 "요약만 보이는" 창이었다.
    static func docSwitch(tabs: [ViewChoice], current: String) -> String {
        guard tabs.count > 1 else { return "" }
        let items = tabs.map { tab in
            "<a class=\"\(tab.id == current ? "on" : "")\" href=\"macrec-doc:\(esc(tab.id))\">\(esc(t(tab.label)))</a>"
        }.joined()
        return "<span class=\"seg docseg\">\(items)</span>"
    }
}

// MARK: - Status / Live

extension WebChrome {
    /// 상태. 색은 문제가 있을 때만 쓴다 — 건강한 줄에 초록 점을 다 찍으면 정작 봐야 할 한 줄이
    /// 나머지 열 줄과 똑같이 생긴다. 없음이 곧 괜찮음이다.
    static func statusHTML(_ rows: [HealthRow], hero: HealthHero) -> String {
        var groups: [(String, [HealthRow])] = []
        for (i, r) in rows.enumerated() where i != hero.promotedIndex {
            if groups.last?.0 == r.group { groups[groups.count - 1].1.append(r) } else { groups.append((r.group, [r])) }
        }
        let cards = groups.map { name, rs in
            "<div class=\"dlab\">\(esc(name.uppercased()))</div>" + rs.map(healthRow).joined()
        }.joined()
        return """
        <div class="dg"><div class="dband">
          <div class="eyebrow">\(t("Status"))</div>
          <div class="hero">\(mark(hero.level, big: true))<div class="hb">
            <b>\(esc(hero.headline))</b><span>\(esc(hero.detail))</span></div>\(actionChip(hero.action))</div>
        </div><div class="sbody">\(cards)</div></div>
        """
    }

    /// 한 줄 = 표시 + 제목/설명 + (행동이 있으면) 버튼 하나.
    ///
    /// 빨강·노랑 줄은 사용자가 손쓸 수 있어야 한다. 예전 웹 상태 화면은 줄만 그리고 버튼이
    /// 없어서, "권한 없음"을 읽고도 이 창에서는 아무것도 못 했다.
    static func healthRow(_ r: HealthRow) -> String {
        "<div class=\"hrow\">\(mark(r.level))<div class=\"hb\"><b>\(esc(r.title))</b>"
            + "<span>\(esc(r.detail))</span></div>\(actionChip(r.action))</div>"
    }

    /// 행동이 없는 줄은 버튼도 없다 — 눌러도 아무 일 없는 버튼을 그리지 않는 유일한 방법은
    /// 그리지 않는 것이다. 글자와 주소가 같은 함수에서 나온다(healthActionChip).
    private static func actionChip(_ action: HealthAction) -> String {
        guard let c = healthActionChip(action) else { return "" }
        return "<a class=\"chip hact\" href=\"macrec-act:\(esc(c.id))\">\(esc(c.title))</a>"
    }

    private static func mark(_ level: HealthLevel, big: Bool = false) -> String {
        // 건강한 줄은 자리만 지키고 비운다 — 칸을 없애면 제목들이 들쭉날쭉해진다.
        let cls = level == .ok ? "m ok" : (level == .warn ? "m warn" : "m bad")
        let glyph = level == .ok ? "" : (level == .warn ? "!" : "×")
        return "<span class=\"\(cls)\(big ? " big" : "")\">\(glyph)</span>"
    }

    /// 보기. 옵션 표 한 줄이 화면 한 줄이 된다 — 표에 없는 것은 그릴 수 없고, 그린 것은 반드시
    /// 눌린다. 이 앱에서 반복된 "눌러도 아무 일 없는 컨트롤"을 구조로 막는 자리다.
    ///
    /// `saved`는 저장된 값을 키로 돌려주는 함수다. UserDefaults를 여기서 직접 읽으면 이 함수가
    /// 순수하지 않게 되고, 스냅샷과 셀프테스트가 사용자의 실제 설정에 따라 다른 그림을 낸다.
    static func viewOptionsHTML(saved: (String) -> String?) -> String {
        let rows = viewOptions.map { o in
            let segs = viewSegments(o, saved: saved(o.key)).map { seg in
                "<a class=\"\(seg.on ? "on" : "")\" href=\"\(seg.href)\">\(esc(t(seg.choice.label)))</a>"
            }.joined()
            return """
            <div class="orow"><div class="ob"><b>\(esc(t(o.label)))</b><span>\(esc(t(o.hint)))</span></div>
              <span class="seg">\(segs)</span></div>
            """
        }.joined()
        return """
        <div class="dg"><div class="dband">
          <div class="eyebrow">\(t("View"))</div>
          <div class="hero"><div class="hb"><b>\(t("Tune this window to you"))</b>
            <span>\(t("Choices apply at once and stay for next time."))</span></div></div>
        </div><div class="sbody"><div class="dlab">\(t("This window"))</div>\(rows)</div></div>
        """
    }

    /// 오버레이가 그리는 줄을 그대로 받아 창의 라이브 화면으로. 오버레이가 이미 만든 문자열이
    /// 아니라 줄 데이터를 받는다 — 렌더된 글자를 되받아 다시 쪼개면 오버레이의 글꼴·자막 설정이
    /// 이 창의 줄 나눔을 바꾸는 이상한 결합이 생긴다.
    ///
    /// 아직 끝나지 않은 줄(`inProgress`)은 흐리게. 말이 끝나면 같은 자리에서 또렷해진다.
    static func liveLinesHTML(_ lines: [(speaker: String, text: String, translated: String?,
                                         time: Date, mine: Bool, inProgress: Bool)]) -> String
    {
        lines.map { l in
            let body = l.translated.map {
                "<span class=\"tx\">\(esc(l.text))</span><span class=\"tr\">\(esc($0))</span>"
            } ?? "<span class=\"tx\">\(esc(l.text))</span>"
            return "<div class=\"say\(l.inProgress ? " wip" : "")\">"
                + "<span class=\"ts\">\(esc(liveStamp.string(from: l.time)))</span>"
                + "<span class=\"who\">\(esc(l.speaker))</span>\(body)</div>"
        }.joined()
    }

    private static let liveStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// 라이브. 세션이 없을 때가 기본 상태이므로, 그 화면이 안내문 한 덩어리가 아니라 한 줄과
    /// 버튼 하나여야 한다.
    static func liveHTML(active: Bool, lines: String) -> String {
        let bar = """
        <div class="lbar">\(active ? "<span class=\"ldot\"></span><b>Live</b>" : "")
          <a class="chip\(active ? " on" : "")" href="macrec-live:\(active ? "stop" : "start")">
            \(t(active ? "Turn live captions off" : "Turn live captions on"))</a></div>
        """
        if lines.isEmpty {
            return "<div class=\"dg\"><div class=\"dband\"><div class=\"eyebrow\">\(t("Live captions"))</div>"
                + bar + "</div><div class=\"lempty\">"
                + t(active ? "Listening — words will collect here." : "No session running.")
                + "</div></div>"
        }
        return "<div class=\"dg\"><div class=\"dband\"><div class=\"eyebrow\">\(t("Live captions"))</div>"
            + bar + "</div><div class=\"lbody\">\(lines)</div></div>"
    }
}

// MARK: - 월 그리드

extension WebChrome {
    /// 달력. 주 구분선만 긋고 세로선은 없다 — 요일 머리글이 열을 이름 짓고 날짜가 각 칸의 왼쪽
    /// 위에 앉으므로, 7×6 격자를 다 그리면 눈이 이미 가진 격자를 한 번 더 그리는 것이고 그때
    /// 달력이 아니라 표로 읽힌다.
    static func monthHTML(month: String, entriesByDay: [String: [LibraryEntry]], today: String,
                          selectedKey: String?) -> String
    {
        let cal = libraryGridCalendar()
        var weeks = monthGrid(month, calendar: cal)
        while weeks.count < 6 { weeks.append([String?](repeating: nil, count: 7)) }
        let head = weekdayHeaders(calendar: cal)
            .map { "<b>\(esc($0.uppercased()))</b>" }.joined()
        let body = weeks.map { week in
            "<div class=\"wk\">" + week.map { day -> String in
                guard let day else { return "<div class=\"cell out\"></div>" }
                let entries = entriesByDay[day] ?? []
                let (chips, overflow) = monthCellChips(entries, max: monthCellChipLimit)
                // 칩은 라벨만. 종류를 색으로 나누면 이 창이 다른 곳에서 쓰지 않는 신호를 하나 더
                // 들이게 되고, 색점이 좁은 칸에서 라벨을 9pt씩 잘라먹는다.
                let items = chips.enumerated().map { i, e in
                    "<a class=\"mchip\" href=\"macrec-open:\(esc(rowKey(day: day, index: i)))\" "
                        + "title=\"\(esc(monthChipLabel(e)))\">\(esc(monthChipLabel(e)))</a>"
                }.joined()
                let more = overflow > 0
                    ? "<a class=\"mmore\" href=\"macrec-day:\(esc(day))\">+\(overflow)</a>" : ""
                let n = Int(day.suffix(2)) ?? 0
                return "<div class=\"cell\(day == today ? " today" : "")\">"
                    + "<span class=\"dn\">\(n)</span>\(items)\(more)</div>"
            }.joined() + "</div>"
        }.joined()
        return """
        <div class="month">
          <div class="mhead"><b class="mtitle">\(esc(uiMonthTitle(month)))</b>
            <a class="mnav" href="macrec-month:\(esc(monthShift(month, by: -1, calendar: cal)))"
               title="\(t("Previous month"))" aria-label="\(t("Previous month"))">‹</a>
            <a class="mnav" href="macrec-month:\(esc(monthShift(month, by: 1, calendar: cal)))"
               title="\(t("Next month"))" aria-label="\(t("Next month"))">›</a>
            <a class="chip" href="macrec-month:\(esc(String(today.prefix(7))))">\(t("This month"))</a></div>
          <div class="wdays">\(head)</div>
          <div class="grid">\(body)</div>
        </div>
        """
    }

    /// "2026-03" → "2026년 3월".
}
