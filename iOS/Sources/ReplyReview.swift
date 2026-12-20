import Foundation

/// Validate the model's output without substituting any words.
enum ReplyReview {
    static func prompt(_ input:String,tone:String)->String {
        let example:String
        switch tone {
        case "간결하게":example="한 문장으로 줄이세요.\n입력: 지금 이동 중입니다. 곧 도착할 예정입니다.\n출력: 곧 도착합니다."
        case "다정하게":example="친구에게 보내는 다정한 말투로 바꾸세요.\n입력: 오늘 수고했어.\n출력: 오늘 정말 고생 많았어. 푹 쉬어!"
        default:example="뜻과 숫자를 지키고 존댓말로 바꿔 주세요.\n입력: 내일 도착할 것 같아. 고마워.\n출력: 내일 도착할 것 같습니다. 감사합니다."
        }
        return example+"\n입력: "+input
    }
    static func isPolite(_ text:String)->Bool {
        let normalized=text.replacingOccurrences(of:#"(?<=[0-9])\.(?=[0-9]|\s)"#,with:" ",options:.regularExpression)
        let sentences=normalized.split(whereSeparator:{".?!。\n".contains($0)})
            .map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        guard !sentences.isEmpty,sentences.allSatisfy({$0.hasSuffix("니다") || $0.hasSuffix("요")}) else{return false}
        return text.range(of:#"(같아|미안해|고마워|할게|했어|있어|없어)\s*[,，]"#,options:.regularExpression)==nil
    }
    static func numbers(_ text:String)->[String] {
        let re = try! NSRegularExpression(pattern:#"[+-]?[0-9]+(?:[.,:/-][0-9]+)*"#)
        // 유니코드 마이너스(−)도 음수 부호로 비교합니다.
        let normalized=text.replacingOccurrences(of:"−",with:"-")
        let str=normalized as NSString
        return re.matches(in:normalized,range:NSRange(location:0,length:str.length)).map{str.substring(with:$0.range)}
    }
}
