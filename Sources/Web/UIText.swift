import Foundation

// MARK: - 창이 쓰는 말 (DESIGN-web-window.md §8)

/// 창의 언어. 트랜스크립트 파일의 언어(`TranscriptL10n`)와는 다른 축이다 — 회의록은 한국어로
/// 저장하면서 창은 영어로 볼 수 있고, 그 반대도 된다. 섞어 쓰던 것이 문제였다.
///
/// 소스는 영어다. 앱의 나머지(설정 창, 트레이 메뉴, 로그)가 영어이고, 이 창만 한국어여서 한 앱이
/// 두 말을 쓰고 있었다. 번역이 없으면 영어가 그대로 나온다 — 아직 번역 안 된 것이지 깨진 것이
/// 아니고, 빈 화면보다 낫다. 다만 조용히 넘어가지는 않는다(`uiTextMisses`).
enum UILang {
    /// 고를 수 있는 언어. 이름은 그 언어 자신의 이름이다 — 창이 영어일 때 "한국어"가 "Korean"으로
    /// 보이면 한국어를 찾는 사람이 못 찾는다.
    static let choices: [ViewChoice] = [
        ViewChoice(id: "en", label: "English"),
        ViewChoice(id: "ko", label: "한국어"),
        ViewChoice(id: "ja", label: "日本語"),
    ]

    static let key = "webLang"
    static let fallback = "en"

    /// 지금 창이 쓰는 언어. 표에 없는 저장값은 영어로 떨어진다.
    static var current: String {
        let saved = Pref.d.string(forKey: key)
        return choices.contains { $0.id == saved } ? saved! : fallback
    }
}

/// 번역이 없어서 영어를 그대로 낸 키들. 비어 있어야 정상이다 — 셀프테스트가 모든 화면을 한국어와
/// 일본어로 그린 뒤 이 집합이 비었는지 본다. 사람 눈에 안 띄는 누락을 잡는 유일한 방법이다.
nonisolated(unsafe) var uiTextMisses: Set<String> = []

/// 영어 원문 → 지금 언어. 키가 영어 문장 자체라서 호출부는 `t("Search")`처럼 읽히고, 영어일 때는
/// 표를 아예 안 탄다.
func t(_ en: String) -> String {
    let lang = UILang.current
    if let s = uiText[en]?[lang] { return s }
    // 영어는 키 자체가 원문이므로 표에 줄이 없어도 정상이다. 다만 영어만 다르게 써야 하는 자리가
    // 있어서(숫자 옆 단위 — "5 items / Meetings"는 겹쳐 읽힌다) 영어도 표를 먼저 본다.
    if lang == UILang.fallback { return en }
    // 한 번만 남긴다. 화면을 그릴 때마다 같은 줄이 로그를 채우면 진짜 문제가 묻힌다.
    if uiTextMisses.insert(en).inserted { elog("ui: no \(lang) translation for \"\(en)\"") }
    return en
}

/// 표 한 줄 = 화면에 나오는 말 하나. 새 문구를 넣는 일은 여기 한 줄을 넣는 일이다.
let uiText: [String: [String: String]] = [
    // 레일 — 창이 갈 수 있는 곳
    "Live": ["ko": "라이브", "ja": "ライブ"],
    "Library": ["ko": "라이브러리", "ja": "ライブラリ"],
    "View": ["ko": "보기", "ja": "表示"],
    "Status": ["ko": "상태", "ja": "状態"],
    "All good": ["ko": "모두 정상", "ja": "すべて正常"],
    "checks": ["ko": "가지 확인함", "ja": "項目を確認"],
    "more": ["ko": "건 더 있음", "ja": "件あり"],

    // 목록
    "List": ["ko": "목록", "ja": "リスト"],
    "Month": ["ko": "월", "ja": "月"],
    "Digests": ["ko": "요약만", "ja": "要約のみ"],
    "Search titles and text": ["ko": "제목과 본문에서 찾기", "ja": "タイトルと本文を検索"],
    "Clear search": ["ko": "검색 지우기", "ja": "検索をクリア"],
    "Nothing here yet.<br>Recorded meetings will collect here.":
        ["ko": "아직 아무것도 없습니다.<br>회의가 녹음되면 여기에 쌓입니다.",
         "ja": "まだ何もありません。<br>録音された会議がここに集まります。"],
    "Pick one on the left.": ["ko": "왼쪽에서 하나 고르세요.", "ja": "左から選んでください。"],
    "Nothing recorded yet": ["ko": "아직 녹음된 것이 없습니다", "ja": "まだ録音がありません"],
    "Recording runs in the background. A meeting lands here once it ends and is transcribed.":
        ["ko": "녹음은 백그라운드에서 돌고 있습니다. 회의가 끝나고 전사되면 여기에 놓입니다.",
         "ja": "録音はバックグラウンドで動いています。会議が終わり文字起こしされるとここに並びます。"],
    "Something is in the way. Until it is cleared, nothing will be recorded.":
        ["ko": "막고 있는 것이 있습니다. 이것이 풀리기 전에는 아무것도 녹음되지 않습니다.",
         "ja": "妨げているものがあります。これが解けるまで何も録音されません。"],
    "Open status": ["ko": "상태 보기", "ja": "状態を見る"],
    "No match for": ["ko": "찾은 것이 없습니다 —", "ja": "見つかりません —"],
    "Search reads titles and the text inside every recording.":
        ["ko": "검색은 제목과 모든 녹음의 본문을 함께 읽습니다.",
         "ja": "検索はタイトルとすべての録音の本文を読みます。"],
    "No daily digests yet.": ["ko": "아직 일간 다이제스트가 없습니다.", "ja": "まだデイリーダイジェストがありません。"],
    "A digest is written once a day, after the day's meetings are summarized.":
        ["ko": "다이제스트는 하루의 회의가 요약된 뒤 하루에 한 번 쓰입니다.",
         "ja": "ダイジェストは一日の会議が要約されたあと、一日一回書かれます。"],
    "Show everything": ["ko": "전체 보기", "ja": "すべて表示"],
    "Daily digest": ["ko": "일간 다이제스트", "ja": "デイリーダイジェスト"],
    "(untitled)": ["ko": "(제목 없음)", "ja": "(タイトルなし)"],

    // 달력
    "Previous month": ["ko": "이전 달", "ja": "前の月"],
    "Next month": ["ko": "다음 달", "ja": "次の月"],
    "This month": ["ko": "이번 달", "ja": "今月"],

    // 문서 머리
    "Meeting": ["ko": "회의", "ja": "会議"],
    "Open meeting link": ["ko": "회의 링크 열기", "ja": "会議リンクを開く"],
    "Export": ["ko": "내보내기", "ja": "書き出し"],
    "Summarize": ["ko": "요약하기", "ja": "要約する"],
    "Re-run summary": ["ko": "요약 다시", "ja": "要約をやり直す"],
    "Summarizing…": ["ko": "요약 중…", "ja": "要約中…"],
    "Naming…": ["ko": "제목 짓는 중…", "ja": "タイトル作成中…"],
    "Delete…": ["ko": "삭제…", "ja": "削除…"],
    "This sends the recording and its files to the Trash. It cannot be undone.":
        ["ko": "이 녹음과 딸린 파일을 휴지통으로 보냅니다. 되돌릴 수 없습니다.",
         "ja": "この録音と関連ファイルをゴミ箱に移動します。取り消せません。"],
    "Delete": ["ko": "지웁니다", "ja": "削除する"],
    "Cancel": ["ko": "그만두기", "ja": "やめる"],
    "Could not read the file.": ["ko": "파일을 읽지 못했습니다.", "ja": "ファイルを読み込めませんでした。"],
    "Export failed": ["ko": "내보내지 못했습니다", "ja": "書き出せませんでした"],

    // 숫자 칸
    "Length": ["ko": "길이", "ja": "長さ"],
    "My speech": ["ko": "내 발화", "ja": "自分の発話"],
    "Their speech": ["ko": "상대 발화", "ja": "相手の発話"],
    "People": ["ko": "참석", "ja": "参加"],
    "Meetings": ["ko": "회의", "ja": "会議"],
    "Recorded": ["ko": "녹음", "ja": "録音"],
    "Recording": ["ko": "녹음", "ja": "録音"],
    "Audio only — this one was never transcribed.":
        ["ko": "소리만 있습니다 — 이 녹음은 전사되지 않았습니다.",
         "ja": "音声だけです — この録音は文字起こしされていません。"],
    "Decisions": ["ko": "결정", "ja": "決定"],
    "To do": ["ko": "할 일", "ja": "タスク"],
    "Speaking": ["ko": "발화", "ja": "発話"],
    "Me": ["ko": "나", "ja": "自分"],
    "Them": ["ko": "상대", "ja": "相手"],

    // 큰 숫자 옆에 붙는 단위. 영어는 비운다 — 바로 아래 라벨이 이미 "Meetings"라서 "5 items /
    // Meetings"는 같은 말을 두 번 읽는 것이 된다. 한국어·일본어의 수 분류사는 그렇지 않다.
    "": ["ko": "", "ja": ""],
    "people": ["en": "", "ko": "명", "ja": "人"],
    "items": ["en": "", "ko": "건", "ja": "件"],

    // 다이제스트
    "Digest": ["ko": "다이제스트", "ja": "ダイジェスト"],
    "No decisions recorded.": ["ko": "기록된 결정이 없습니다.", "ja": "記録された決定はありません。"],
    "None.": ["ko": "없습니다.", "ja": "ありません。"],
    "No decisions": ["ko": "결정 없음", "ja": "決定なし"],
    "The day's flow": ["ko": "하루의 흐름", "ja": "一日の流れ"],
    "No meetings recorded.": ["ko": "기록된 회의가 없습니다.", "ja": "記録された会議はありません。"],
    "Full transcript": ["ko": "전체 트랜스크립트", "ja": "全文文字起こし"],

    // 라이브
    "Live captions": ["ko": "라이브 자막", "ja": "ライブ字幕"],
    "Turn live captions on": ["ko": "라이브 자막 켜기", "ja": "ライブ字幕をオン"],
    "Turn live captions off": ["ko": "라이브 자막 끄기", "ja": "ライブ字幕をオフ"],
    "Listening — words will collect here.":
        ["ko": "듣고 있습니다 — 말이 들어오면 여기에 쌓입니다.",
         "ja": "聞いています — 話が入るとここに集まります。"],
    "No session running.": ["ko": "진행 중인 세션이 없습니다.", "ja": "進行中のセッションはありません。"],

    // 재생
    "Play": ["ko": "재생", "ja": "再生"],
    "Pause": ["ko": "일시정지", "ja": "一時停止"],
    "Back 15 seconds": ["ko": "15초 뒤로", "ja": "15秒戻る"],
    "Forward 15 seconds": ["ko": "15초 앞으로", "ja": "15秒進む"],

    // 보기 옵션
    "Tune this window to you": ["ko": "이 창을 내 쪽으로 맞춥니다", "ja": "このウィンドウを自分に合わせる"],
    "Choices apply at once and stay for next time.":
        ["ko": "고른 값은 바로 적용되고 다음에 열 때도 그대로입니다.",
         "ja": "選んだ値はすぐ適用され、次に開いたときもそのままです。"],
    "This window": ["ko": "이 창", "ja": "このウィンドウ"],
    "Language": ["ko": "언어", "ja": "言語"],
    "What language this window speaks. Saved transcripts keep their own language.":
        ["ko": "이 창이 쓰는 말. 저장되는 트랜스크립트의 언어는 따로입니다.",
         "ja": "このウィンドウが使う言語。保存される文字起こしの言語は別です。"],
    "How a day's summary opens.": ["ko": "하루 요약을 어떤 모양으로 여는지.",
                                   "ja": "一日の要約をどの形で開くか。"],
    "Space": ["ko": "공간", "ja": "空間"],
    "Timeline": ["ko": "타임라인", "ja": "タイムライン"],
    "Text": ["ko": "텍스트", "ja": "テキスト"],
    "Transcript stamps": ["ko": "트랜스크립트 시간", "ja": "文字起こしの時刻"],
    "Whether the time before a line counts from the meeting's start or reads the wall clock.":
        ["ko": "발화 앞의 시각을 회의 시작부터 잰 시간으로 볼지, 벽시계로 볼지.",
         "ja": "発話の前の時刻を会議の開始からの経過で見るか、時計で見るか。"],
    "Elapsed (+1:12)": ["ko": "경과 (+1:12)", "ja": "経過 (+1:12)"],
    "Clock (14:01)": ["ko": "벽시계 (14:01)", "ja": "時計 (14:01)"],
    "List density": ["ko": "목록 밀도", "ja": "リストの密度"],
    "The row height of the list on the left.": ["ko": "왼쪽 목록의 한 줄 높이.",
                                                "ja": "左のリストの行の高さ。"],
    "Roomy": ["ko": "넉넉", "ja": "ゆったり"],
    "Normal": ["ko": "보통", "ja": "標準"],
    "Tight": ["ko": "촘촘", "ja": "詰めて"],
    "Silences": ["ko": "침묵 구간", "ja": "無音区間"],
    "Whether a gap of 90 seconds or more shows in the transcript.":
        ["ko": "말이 없던 90초 이상 구간을 트랜스크립트에 표시할지.",
         "ja": "90秒以上話がなかった区間を文字起こしに表示するか。"],
    "Show": ["ko": "표시", "ja": "表示"],
    "Hide": ["ko": "숨김", "ja": "非表示"],
    "Opening a meeting": ["ko": "회의를 열 때", "ja": "会議を開くとき"],
    "Which document a summarized meeting opens on. Without a summary it is always the transcript.":
        ["ko": "요약이 있는 회의를 어느 문서로 열지. 요약이 없으면 언제나 트랜스크립트다.",
         "ja": "要約がある会議をどの文書で開くか。要約がなければ常に文字起こし。"],
    "Summary": ["ko": "요약", "ja": "要約"],
    // 언어 이름은 그 언어 자신의 이름이라 어느 언어로 봐도 같다. 표에 그대로 두는 것은 낭비가
    // 아니라 "번역이 빠진 게 아니라 원래 같은 것"이라는 선언이다 — 누락 검사가 그 둘을 구별 못 한다.
    "English": ["ko": "English", "ja": "English"],
    "한국어": ["ko": "한국어", "ja": "한국어"],
    "日本語": ["ko": "日本語", "ja": "日本語"],
    "Today": ["ko": "오늘", "ja": "今日"],
    "Yesterday": ["ko": "어제", "ja": "昨日"],
    "Transcript": ["ko": "트랜스크립트", "ja": "文字起こし"],
]

// MARK: - 말이 문법을 타는 것들

// 표에 못 넣는 것들이다. "3시간 12분"은 단어 셋을 이어 붙인 것이지 문장 하나가 아니고, 언어마다
// 순서와 띄어쓰기가 다르다. 그래서 표가 아니라 함수로 짠다 — 한 곳에 모아 두면 언어를 하나 더
// 늘릴 때 빠뜨릴 자리가 여기뿐이다.

/// 3h 12m / 17m / 40s. 0은 "—" — 잰 적이 없다는 뜻이지 0초가 아니다.
func uiSpan(_ seconds: Int) -> String {
    guard seconds > 0 else { return "—" }
    let h = seconds / 3600, m = (seconds % 3600) / 60
    switch UILang.current {
    case "ko":
        if h > 0 { return m > 0 ? "\(h)시간 \(m)분" : "\(h)시간" }
        return m > 0 ? "\(m)분" : "\(seconds)초"
    case "ja":
        if h > 0 { return m > 0 ? "\(h)時間\(m)分" : "\(h)時間" }
        return m > 0 ? "\(m)分" : "\(seconds)秒"
    default:
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return m > 0 ? "\(m)m" : "\(seconds)s"
    }
}

/// 큰 숫자 옆에 붙는 단위 한 글자.
func uiSpanUnit(_ seconds: Int) -> String {
    let hours = seconds >= 3600
    switch UILang.current {
    case "ko": return hours ? "시간" : "분"
    case "ja": return hours ? "時間" : "分"
    default: return hours ? "h" : "min"
    }
}

/// 하루 띠의 눈금 — 9 / 9시 / 9時.
func uiHourTick(_ hour: Int) -> String {
    switch UILang.current {
    case "ko": return "\(hour)시"
    case "ja": return "\(hour)時"
    default: return "\(hour)"
    }
}

/// 목록의 날짜 머리 — Today · Mar 2 / 오늘 · 3월 2일 / 今日 · 3月2日.
/// `today`/`yesterday`가 비어 있으면 그냥 날짜다(다이제스트 제목처럼 오늘 여부가 뜻 없는 자리).
func uiDayHeadline(_ day: String, today: String = "", yesterday: String = "") -> String {
    let p = day.split(separator: "-")
    guard p.count == 3, let mo = Int(p[1]), let d = Int(p[2]) else { return day }
    let lang = UILang.current
    let md: String
    switch lang {
    case "ko": md = "\(mo)월 \(d)일"
    case "ja": md = "\(mo)月\(d)日"
    default: md = "\(uiMonthNames[mo - 1]) \(d)"
    }
    if !today.isEmpty, day == today { return "\(t("Today")) · \(md)" }
    if !yesterday.isEmpty, day == yesterday { return "\(t("Yesterday")) · \(md)" }
    return md
}

/// 달력 머리 — March 2026 / 2026년 3월 / 2026年3月.
func uiMonthTitle(_ month: String) -> String {
    let p = month.split(separator: "-")
    guard p.count == 2, let y = Int(p[0]), let m = Int(p[1]), (1 ... 12).contains(m) else { return month }
    switch UILang.current {
    case "ko": return "\(y)년 \(m)월"
    case "ja": return "\(y)年\(m)月"
    default: return "\(uiMonthNames[m - 1]) \(y)"
    }
}

/// 달력의 요일 머리. Calendar에 물으면 기계의 로케일을 읽어 창의 언어와 어긋난다.
func uiWeekdayNames(firstWeekday: Int) -> [String] {
    let base: [String]
    switch UILang.current {
    case "ko": base = ["일", "월", "화", "수", "목", "금", "토"]
    case "ja": base = ["日", "月", "火", "水", "木", "金", "土"]
    default: base = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    }
    let shift = max(0, min(6, firstWeekday - 1))
    return Array(base[shift...] + base[..<shift])
}

private let uiMonthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                            "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
