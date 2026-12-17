import Foundation
import NaturalLanguage

/// Select sentences already present in the source. No link loading, inference, or writes.
enum Highlights {
    static func pick(_ input:String,limit:Int=3)throws->[String] {
        try SharedItem.validate(input)
        let text=SharedItem.clean(input)
        if text.range(of:#"^https?://\S+$"#,options:[.regularExpression,.caseInsensitive]) != nil {throw ImportFailure.badURL}
        var sentences=[String]()
        for line in text.split(whereSeparator:\.isNewline){
            let value=String(line)
            let tokenizer=NLTokenizer(unit:.sentence)
            tokenizer.string=value
            tokenizer.enumerateTokens(in:value.startIndex..<value.endIndex){range,_ in
                let s=SharedItem.clean(String(value[range]))
                if !s.isEmpty,!sentences.contains(s) {sentences.append(s)}
                return true
            }
        }
        guard !sentences.isEmpty else{throw ImportFailure.blank}
        guard sentences.count>limit else{return sentences}
        let words=sentences.map{line in
            Set(line.lowercased().split{!$0.isLetter && !$0.isNumber}.filter{$0.count>1}.map(String.init))
        }
        let freq=words.reduce(into:[String:Int]()){d,w in for token in w {d[token,default:0]+=1}}
        let score=sentences.indices.map{i->Double in
            let important=sentences[i].range(of:#"[0-9]+(?:[,.][0-9]+)*\s*(?:월|일|시|분|원|개|%|:)|마감|필수|장소|주소|일정|까지|변경|주의|확인|deadline|due|total"#,options:[.regularExpression,.caseInsensitive]) != nil
            let overlap=words[i].reduce(0){$0+max(0,(freq[$1] ?? 1)-1)}
            return (i==0 ? 1.2:0)+(important ? 2.0:0)+Double(overlap)/Double(max(1,words[i].count))
        }
        let ranked=sentences.indices.sorted{a,b in score[a]==score[b] ? a<b:score[a]>score[b]}
        return ranked.prefix(max(0,limit)).sorted().map{sentences[$0]}
    }
}
