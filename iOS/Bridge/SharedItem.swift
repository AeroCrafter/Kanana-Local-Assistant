import Foundation

enum InboxChoice:String,CaseIterable,Codable,Identifiable {
    case summary="요약",translate="번역",reply="답장",shop="가격 비교",task="할 일",schedule="일정",ask="질문",review="리뷰 초안"
    var id:String {rawValue}
    var symbol:String {
        switch self {
        case .summary:return "text.alignleft"
        case .translate:return "character.bubble"
        case .reply:return "arrowshape.turn.up.left"
        case .shop:return "bag"
        case .task:return "checklist"
        case .schedule:return "calendar"
        case .ask:return "bubble.left"
        case .review:return "pencil.line"
        }
    }
}
enum ImportFailure:String,LocalizedError {
    case unsupported="한 번에 글, 웹 주소, 사진, PDF 또는 TXT 한 개를 선택해 주세요."
    case blank="읽을 수 있는 글자가 없어요. 글을 직접 선택하거나 화면을 캡처해 주세요."
    case tooLarge="파일이 너무 커요. 필요한 부분만 선택해 주세요."
    case tooLong="내용이 길어요. 필요한 부분만 남겨 주세요."
    case sensitive="비밀번호·인증번호·카드번호 또는 로그인 링크가 포함될 수 있어요. 해당 부분을 지워 주세요."
    case full="공유함에 항목이 많아요. 두부 AI에서 읽은 항목을 먼저 지워 주세요."
    case locked="공유함을 열지 못했어요. 아이폰 잠금을 풀고 다시 시도해 주세요."
    case badURL="일반 웹 주소만 보관할 수 있습니다. 로그인 정보가 포함되지 않은 주소를 선택하세요."
    case badPDF="암호가 걸렸거나 읽을 수 없는 PDF입니다."
    var errorDescription:String? {rawValue}
}
struct SharedItem:Identifiable,Codable,Equatable {
    let id:UUID
    let created:Date
    let choice:InboxChoice
    let text:String
    static let lifetime:TimeInterval=86400
    static let byteLimit=3000
    static let maxCount=16
    static let fileLimit=20*1024*1024
    static func clean(_ text:String)->String{
        text.precomposedStringWithCanonicalMapping.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func sensitive(_ value:String)->Bool {
        let t=value.lowercased().replacingOccurrences(of:#"[\s\p{Cf}]+"#,with:"",options:.regularExpression)
        if ["비밀번호","인증번호","주민등록번호","비번은","일회용암호","보안코드","카드번호","개인키","인증코드","password:","password=","authorization:","bearerey","beginprivatekey","otp:","cvc:"].contains(where:{t.contains($0)}) {return true}
        let decoded=t.removingPercentEncoding ?? t
        return decoded.range(of:#"(?:[?&#](?:code|password|secret|access_token|refresh_token|token|id_token|auth|session|signature|api_key|apikey|key|credential|x-amz-signature)=|https?://[^/\s]+@|(?<!\d)\d{6}-?[1-4]\d{6}(?!\d)|(?<!\d)(?:\d[-]?){15}\d(?!\d)|<\||\|>)"#,options:.regularExpression) != nil
    }
    static func validate(_ text:String)throws {
        let v=clean(text)
        guard !v.isEmpty else{throw ImportFailure.blank}
        guard v.utf8.count<=byteLimit else{throw ImportFailure.tooLong}
        guard !sensitive(v),!v.unicodeScalars.contains(where:{$0.value<32 && ![9,10,13].contains($0.value)}) else{throw ImportFailure.sensitive}
    }
    init(_ value:String,choice:InboxChoice,now:Date=Date())throws {
        try Self.validate(value)
        self.id=UUID();self.created=now;self.text=Self.clean(value);self.choice=choice
    }
    func expired(_ now:Date)->Bool{
        now.timeIntervalSince(created)>=Self.lifetime || created.timeIntervalSince(now)>300
    }
    static func link(_ url:URL)throws->String {
        guard let c=URLComponents(url:url,resolvingAgainstBaseURL:false),let scheme=c.scheme?.lowercased(),
              ["http","https"].contains(scheme),let host=c.host,!host.isEmpty,c.user==nil,c.password==nil else{throw ImportFailure.badURL}
        let str=url.absoluteString
        try validate(str)
        return str
    }
    static func shortcutURL(name:String,input:String?)throws->URL{
        let n=clean(name)
        guard !n.isEmpty,n.count<=120,!n.contains("\n"),!sensitive(n) else {throw ImportFailure.badURL}
        var c=URLComponents();c.scheme="shortcuts";c.host="run-shortcut"
        var pairs=[URLQueryItem(name:"name",value:n)]
        if let input {
            try validate(input)
            pairs.append(URLQueryItem(name:"input",value:"text"))
            pairs.append(URLQueryItem(name:"text",value:input))
        }
        c.queryItems=pairs;c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let u=c.url else{throw ImportFailure.badURL}
        return u
    }
    static func segment(_ text:String,limit:Int=115)->[String] {
        guard limit>0 else{return []}
        var rest=text[...],chunks=[String]()
        while !rest.isEmpty {
            var end=rest.index(rest.startIndex,offsetBy:min(rest.count,limit))
            if end<rest.endIndex{
                let part=rest[..<end]
                if let i=part.lastIndex(where:{$0.isWhitespace || "。.!?".contains($0)}),part.distance(from:part.startIndex,to:i)>limit/2 {end=part.index(after:i)}
            }
            let s=clean(String(rest[..<end]));if !s.isEmpty{chunks.append(s)}
            rest=rest[end...]
        }
        return chunks
    }
}

