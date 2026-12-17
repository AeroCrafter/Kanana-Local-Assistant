import Foundation

/// Conservative post-processing. Review the generated text only, never send it.
enum ReplyReview {
    static func polish(_ source:String)->String? {
        let endings=[
            ("같아","같습니다"),("미안해","죄송합니다"),("고마워","감사합니다"),
            ("할게","하겠습니다"),("보낼게","보내겠습니다"),("연락줘","연락 주세요"),
            ("알려줘","알려 주세요"),("부탁해","부탁드립니다"),("괜찮아","괜찮아요"),
            ("될까","될까요"),("했어","했습니다"),("있어","있습니다"),("없어","없습니다")
        ]
        var text=source
        for (short,formal) in endings {
            text=text.replacingOccurrences(of:short+"(?=[ \\t]*[,.!?。\\n]|\\s*$)",with:formal,options:.regularExpression)
        }
        let normalized=text.replacingOccurrences(of:#"(?<=[0-9])\.(?=[0-9]|\s)"#,with:" ",options:.regularExpression)
        let sentences=normalized.split(whereSeparator:{".?!。\n".contains($0)})
            .map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        guard !sentences.isEmpty,sentences.allSatisfy({$0.hasSuffix("니다") || $0.hasSuffix("요")}) else{return nil}
        return text
    }
    static func numbers(_ text:String)->[String] {
        let re = try! NSRegularExpression(pattern:#"[+-]?[0-9]+(?:[.,:/-][0-9]+)*"#)
        let str=text as NSString
        return re.matches(in:text,range:NSRange(location:0,length:str.length)).map{str.substring(with:$0.range)}
    }
}
