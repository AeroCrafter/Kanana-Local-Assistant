import Foundation

/// General Korean command normalizer for on-device Kanana Pet routing.
/// - Pure Foundation (no UIKit/SwiftUI/external dependencies).
/// - Normalizes Korean numerals (Sino-Korean, Native Korean, hour/minute/half-hour, percents),
///   whitespace, Korean particles, and canonical action terms in original clause order.
/// - Returns `nil` for negation, conditional, or ambiguous/underspecified requests.
public struct PetLanguage {
    public static func normalize(_ text: String) -> String? {
        guard text.count <= 480, text.utf8.count <= 4096 else {return nil}
        var s = preclean(text)
        guard !s.isEmpty else { return nil }

        // 1. Reject negation, conditional, or explicitly vague/deictic phrasing before rewriting.
        if containsNegation(s) || containsConditional(s) || containsExplicitAmbiguity(s) {
            return nil
        }

        // 2. Normalize Korean durations (half-hour, hours+minutes, minutes) -> "<N>분".
        s = normalizeDurations(s)

        // 3. Normalize Korean percentage expressions -> "<N>%".
        s = normalizePercentages(s)

        // 4. Normalize action names & compound nouns into canonical tokens while preserving order.
        s = normalizeActionTerms(s)

        // 5. Normalize exact brightness proportion words ("절반" -> 50%, "최대" -> 100%) only when brightness is present.
        s = normalizeBrightnessProportions(s)

        // 6. Strip attached Korean particles on canonical nouns and normalized numeric units.
        s = stripAttachedParticles(s)

        // 7. Final spacing cleanup.
        s = collapseWhitespace(s)
        guard !s.isEmpty else { return nil }

        // 8. Post-normalization completeness guard: timer needs positive minutes, brightness needs 0..100%.
        if hasUnderspecifiedParameter(s) {
            return nil
        }

        return s
    }

    // MARK: - Stage 0: Pre-clean

    private static func preclean(_ raw: String) -> String {
        var s = raw.precomposedStringWithCanonicalMapping
        s = s.replacingOccurrences(of: "％", with: "%")
        s = s.replacingOccurrences(of: "：", with: ":")
        s = s.replacingOccurrences(of: "，", with: ",")
        s = s.replacingOccurrences(of: "。", with: ".")
        return collapseWhitespace(s)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        let collapsed = replaceRegex(in: text, pattern: #"\s+"#, with: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Stage 1: Negation / Conditional / Explicit Ambiguity Guards

    private static func containsNegation(_ text: String) -> Bool {
        let patterns = [
            #"지\s*말(?:고|아|아요|아줘|아라|자|지)?"#,
            #"(?<![가-힣])말고(?=$|[\s,.])"#,
            #"지\s*마(?:요|라|세요|십)?"#,
            #"지\s*않"#,
            #"지\s*못"#,
            #"필요\s*없"#,
            #"안\s*(?:해도|봐도|켜도|맞춰도|올려도|내려도)"#,
            #"(?:^|[\s,])안\s*(?:해|하|봐|보|켜|꺼|맞|틀|올|내|줄|알|열|읽|바|건|써|잡|등록|실행|확인|조절|설정)"#,
            #"(?:^|[\s,])(?:하지\s*마|보지\s*마|켜지\s*마|맞추지\s*마|건드리지\s*마|실행하지\s*마)"#,
            #"금지(?=$|[\s,.])"#
        ]
        return patterns.contains { matchesRegex($0, in: text) }
    }

    private static func containsConditional(_ text: String) -> Bool {
        let patterns = [
            #"(?:^|[\s,])(?:만약|만일|혹시)(?=$|[\s,.])"#,
            #"(?:이하|이상|미만|초과)\s*(?:면|이면|라면|이라면|일\s*때)"#,
            #"(?:있으면|없으면|비어\s*있으면|남으면|남아\s*있으면|오면|되면|아니면|하면|넘으면|떨어지면|부족하면|많으면|적으면|높으면|낮으면|누르면|열면|켜면|끄면|끝나면|도착하면)(?=$|[\s,.])"#,
            #"(?:다면|라면|이라면|거든)(?=$|[\s,.])"#,
            #"(?:경우에|경우라면|일\s*때만)(?=$|[\s,.])"#
        ]
        return patterns.contains { matchesRegex($0, in: text) }
    }

    private static func containsExplicitAmbiguity(_ text: String) -> Bool {
        let patterns = [
            #"(?:^|[\s,])(?:적당히|적당하게|적절히|적절하게|알아서|대충|대강|잠깐만?|이따가|나중에|얼마\s*간|어느\s*정도)(?=$|[\s,.])"#,
            #"(?:^|[\s,])(?:그날|저날|그때|저때|아까\s*말한|저번에\s*말한|그거|저거|이거|그것|저것|아무거나|뭐든)(?=$|[\s,.은는이가을를에의로도랑과와])"#
        ]
        return patterns.contains { matchesRegex($0, in: text) }
    }

    // MARK: - Stage 2: Korean Numerals (General Parser)

    private static let sinoDigits: [Character: Int] = [
        "영": 0, "공": 0, "일": 1, "이": 2, "삼": 3, "사": 4,
        "오": 5, "육": 6, "륙": 6, "칠": 7, "팔": 8, "구": 9
    ]

    private static let sinoUnits: [Character: Int] = [
        "십": 10, "백": 100
    ]

    private static let nativeTens: [(String, Int)] = [
        ("스물", 20), ("스무", 20), ("서른", 30), ("마흔", 40),
        ("예순", 60), ("일흔", 70), ("여든", 80), ("아흔", 90),
        ("열", 10), ("쉰", 50)
    ]

    private static let nativeOnes: [(String, Int)] = [
        ("하나", 1), ("다섯", 5), ("여섯", 6), ("일곱", 7), ("여덟", 8), ("아홉", 9),
        ("한", 1), ("두", 2), ("둘", 2), ("세", 3), ("셋", 3), ("석", 3),
        ("네", 4), ("넷", 4), ("넉", 4)
    ]

    /// Parses Arabic (`"15"`), Sino-Korean (`"십오"`, `"백"`, `"사십오"`),
    /// or Native Korean (`"한"`, `"열"`, `"스무"`, `"서른"`, `"열다섯"`) integers.
    private static func parseKoreanNumber(_ raw: String) -> Int? {
        let token = raw.replacingOccurrences(of: " ", with: "")
        guard !token.isEmpty else { return nil }

        if let arabic = Int(token) {
            return arabic
        }
        if let sino = parseSinoKorean(token) {
            return sino
        }
        if let native = parseNativeKorean(token) {
            return native
        }
        return nil
    }

    private static func parseSinoKorean(_ token: String) -> Int? {
        var total = 0
        var currentDigit: Int? = nil
        var sawAny = false

        for ch in token {
            if let d = sinoDigits[ch] {
                if currentDigit != nil { return nil }
                currentDigit = d
                sawAny = true
            } else if let u = sinoUnits[ch] {
                let mult = currentDigit ?? 1
                total += mult * u
                currentDigit = nil
                sawAny = true
            } else {
                return nil
            }
        }
        guard sawAny else { return nil }
        if let rem = currentDigit {
            total += rem
        }
        return total
    }

    private static func parseNativeKorean(_ token: String) -> Int? {
        var rest = token
        var total = 0
        var matchedTen = false

        for (prefix, val) in nativeTens {
            if rest.hasPrefix(prefix) {
                total += val
                rest.removeFirst(prefix.count)
                matchedTen = true
                break
            }
        }
        if rest.isEmpty {
            return matchedTen ? total : nil
        }
        for (word, val) in nativeOnes {
            if rest == word {
                return total + val
            }
        }
        return nil
    }

    // MARK: - Stage 2b: Duration & Percentage Normalization

    private static let numTokenPattern =
        #"(?:\d+|[영공일이삼사오육륙칠팔구]?백(?:\s?[영공일이삼사오육륙칠팔구]?십)?(?:\s?[영공일이삼사오육륙칠팔구])?|[영공일이삼사오육륙칠팔구]?십(?:\s?[영공일이삼사오육륙칠팔구])?|[영공일이삼사오육륙칠팔구]|(?:스물|스무|서른|마흔|예순|일흔|여든|아흔|열|쉰)(?:\s?(?:하나|다섯|여섯|일곱|여덟|아홉|한|두|둘|세|셋|석|네|넷|넉))?|하나|다섯|여섯|일곱|여덟|아홉|한|두|둘|세|셋|석|네|넷|넉)"#

    private static func normalizeDurations(_ text: String) -> String {
        var s = text

        // 1) "반 시간" / "반시간" -> "30분"
        s = replaceRegex(in: s, pattern: #"(?<![가-힣0-9])반\s*시간(?=$|[\s,.은는이가을를도만부터까지짜리동안간])"#, with: "30분")

        // 2) "<H>시간 반" or "<H>시간 <M>분" or "<H>시간" -> "<total>분"
        let hourPattern = #"(?<![가-힣0-9])("# + numTokenPattern + #")\s*시간(?:\s*(반)|(?:\s*("# + numTokenPattern + #")\s*분))?"#
        s = replaceMatches(in: s, pattern: hourPattern) { match, src in
            guard let hStr = capture(1, in: match, source: src),
                  let hours = parseKoreanNumber(hStr), hours > 0, hours <= 24 else {
                return nil
            }
            var mins = hours * 60
            if capture(2, in: match, source: src) != nil {
                mins += 30
            } else if let mStr = capture(3, in: match, source: src),
                      let extra = parseKoreanNumber(mStr), extra >= 0, extra < 60 {
                mins += extra
            } else if capture(3, in: match, source: src) != nil {
                return nil
            }
            return "\(mins)분"
        }

        // 3) "<M> 분" / "<M>분" -> "<M>분" (boundary-guarded against non-numeric words like 기분/부분)
        let minPattern = #"(?<![가-힣0-9])("# + numTokenPattern + #")\s*분(?=$|[\s,.은는이가을를도만부터까지으로로짜리동안간뒤후])"#
        s = replaceMatches(in: s, pattern: minPattern) { match, src in
            guard let mStr = capture(1, in: match, source: src),
                  let mins = parseKoreanNumber(mStr), mins > 0, mins <= 1440 else {
                return nil
            }
            return "\(mins)분"
        }

        return s
    }

    private static func normalizePercentages(_ text: String) -> String {
        let pctPattern = #"(?<![가-힣0-9])("# + numTokenPattern + #")\s*(?:퍼센트|퍼센|프로|%)"#
        return replaceMatches(in: text, pattern: pctPattern) { match, src in
            guard let nStr = capture(1, in: match, source: src),
                  let val = parseKoreanNumber(nStr), val >= 0, val <= 100 else {
                return nil
            }
            return "\(val)%"
        }
    }

    private static func normalizeBrightnessProportions(_ text: String) -> String {
        guard text.contains("밝기") else { return text }
        var s = text
        s = replaceRegex(
            in: s,
            pattern: #"(?<![가-힣0-9])절반(?=$|[\s,.]|으로|로|까지|만)"#,
            with: "50%"
        )
        s = replaceRegex(
            in: s,
            pattern: #"(밝기[은는을를도]?)\s+반(?=$|[\s,.]|으로|로|까지|만)"#,
            with: "$1 50%"
        )
        s = replaceRegex(
            in: s,
            pattern: #"(?<![가-힣0-9])(?:최대치|최대|풀|가장\s*밝게|제일\s*밝게|완전\s*밝게)(?=$|[\s,.]|으로|로|까지|만)"#,
            with: "100%"
        )
        s = replaceRegex(
            in: s,
            pattern: #"(?<![가-힣0-9])(?:최소치|최소)(?=$|[\s,.]|으로|로|까지|만)"#,
            with: "0%"
        )
        return s
    }

    // MARK: - Stage 3: Action Term & Compound Noun Normalization

    private static func normalizeActionTerms(_ text: String) -> String {
        var s = text
        let rules: [(String, String)] = [
            // Calendar (today / tomorrow) — preserves trailing verbs (조회/추가/삭제) untouched
            (#"(?<![가-힣])(?:오늘|금일)\s*(?:일정|스케줄|일과)"#, "오늘 일정"),
            (#"(?<![가-힣])(?:내일|낼)\s*(?:일정|스케줄|일과)"#, "내일 일정"),

            // Date & weekday
            (#"(?<![가-힣])(?:오늘\s*)?(?:며칠\s*(?:무슨\s*)?요일|무슨\s*요일|며칠)(?:인지|이야|야)?"#, "오늘 날짜"),
            (#"(?<![가-힣])(?:오늘|금일)\s*날짜"#, "오늘 날짜"),
            (#"(?<![가-힣])날짜(?=$|[\s,.은는이가을를도만부터까지랑와과])"#, "오늘 날짜"),
            (#"오늘\s+오늘\s+날짜"#, "오늘 날짜"),

            // Tasks / To-do
            (#"(?<![가-힣A-Za-z])(?:오늘\s*)?(?:할\s*일\s*(?:목록|리스트)?|투두\s*(?:리스트|목록)?|체크\s*리스트|todo(?:\s*list)?)"#, "할 일"),

            // Battery
            (#"(?<![가-힣])(?:남은\s*)?배터리(?:\s*(?:잔량|상태|수치|몇\s*(?:퍼센트|프로|%)\s*남았는지|얼마나\s*남았는지))?"#, "배터리"),

            // Brightness
            (#"(?<![가-힣])(?:화면\s*)?밝기"#, "밝기"),

            // Timer
            (#"(?<![가-힣])(?:집중\s*|카운트다운\s*)?(?:타이머|카운트다운)"#, "타이머")
        ]

        for (pattern, replacement) in rules {
            s = replaceRegex(in: s, pattern: pattern, with: replacement, options: [.caseInsensitive])
        }
        return s
    }

    // MARK: - Stage 4: Particle Stripping on Canonical Targets

    private static func stripAttachedParticles(_ text: String) -> String {
        var s = text
        let particles = #"(?:으로부터|부터|까지|이랑|하고|으로|에서|은|는|이|가|을|를|도|만|랑|와|과|로|에)"#

        // Strip trailing particles directly attached to normalized numeric units (<N>분, <N>%)
        s = replaceRegex(in: s, pattern: #"(\d+(?:분|%))"# + particles + #"(?=$|[\s,.])"#, with: "$1")

        // Strip trailing particles directly attached to canonical action nouns
        let nouns = #"(오늘 일정|내일 일정|오늘 날짜|할 일|배터리|밝기|타이머)"#
        s = replaceRegex(in: s, pattern: nouns + particles + #"(?=$|[\s,.])"#, with: "$1")

        return s
    }

    // MARK: - Stage 5: Completeness Check

    private static func hasUnderspecifiedParameter(_ text: String) -> Bool {
        if text.contains("타이머") && !matchesRegex(#"(?<![0-9])[1-9]\d*분"#, in: text) {
            return true
        }
        if text.contains("밝기") {
            let pctMatches = allMatches(#"(?<![0-9])(\d{1,3})%"#, in: text)
            let hasValidPercent = pctMatches.contains { match in
                guard let s = capture(1, in: match, source: text), let v = Int(s) else { return false }
                return (0...100).contains(v)
            }
            if !hasValidPercent {
                return true
            }
        }
        return false
    }

    // MARK: - Foundation Regex Utilities (UTF-16 Safe)

    private static func matchesRegex(
        _ pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return re.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func allMatches(
        _ pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> [NSTextCheckingResult] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return re.matches(in: text, options: [], range: range)
    }

    private static func replaceRegex(
        in text: String,
        pattern: String,
        with template: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return re.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func replaceMatches(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = [],
        transform: (NSTextCheckingResult, String) -> String?
    ) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = re.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else { return text }

        var result = text
        for match in matches.reversed() {
            guard let swiftRange = Range(match.range, in: result),
                  let replacement = transform(match, text) else {
                continue
            }
            result.replaceSubrange(swiftRange, with: replacement)
        }
        return result
    }

    private static func capture(_ index: Int, in match: NSTextCheckingResult, source: String) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let nsRange = match.range(at: index)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: source) else {
            return nil
        }
        return String(source[range])
    }
}
