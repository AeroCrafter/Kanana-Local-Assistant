import Foundation

enum ServiceKind:String,Codable,CaseIterable,Identifiable {
    case kakao="카카오톡",naver="네이버",gov="정부24",train="KTX",market="당근",coupang="쿠팡"
    var id:String {rawValue}
    var symbol:String {
        switch self{
        case .kakao:return "bubble.left.and.text.bubble.right"
        case .naver:return "magnifyingglass"
        case .gov:return "doc.text"
        case .train:return "tram.fill"
        case .market:return "storefront"
        case .coupang:return "cart"
        }
    }
    var hint:String {
        switch self{
        case .kakao:return "보낼 글을 준비하고 공유창에서 카카오톡과 대화 상대를 직접 고르세요."
        case .naver:return "검색어와 검색 종류를 확인한 뒤 네이버를 열어 보세요."
        case .gov:return "공식 안내를 엽니다. 본인 인증과 신청은 정부24에서 직접 진행하세요."
        case .train:return "예매 조건을 정리합니다. 코레일에서 역·날짜·인원을 다시 선택하고 결제하세요."
        case .market:return "상품 검색과 문의 글을 준비합니다. 지역과 거래 상대는 당근에서 확인하세요."
        case .coupang:return "상품을 찾고 총액을 비교할 수 있어요. 주문은 쿠팡에서 직접 확인하세요."
        }
    }
    var example:String {
        switch self{
        case .kakao:return "퇴근 소식"
        case .naver:return "관심 기사"
        case .gov:return "이사 서류"
        case .train:return "본가 가는 표"
        case .market:return "동네 장터"
        case .coupang:return "생필품 채우기"
        }
    }
    var sampleInput:String {
        switch self{
        case .kakao:return "이제 출발해요."
        case .naver:return "오늘 주요 뉴스"
        case .gov:return "전입신고"
        case .train:return "서울에서 부산 1명"
        case .market:return "자전거"
        case .coupang:return "생수 500ml"
        }
    }
    static func withoutExclusions(_ text:String)->String{
        text.sub(#"(?i)(?:카카오톡|카톡|카카오메시지|네이버|naver|정부\s*24|민원\s*24|KTX|기차표|코레일|당근마켓|당근|쿠팡|coupang)(?:은|는|을|를|으로|로|만|도)?\s*(?:빼고|빼줘|제외(?:하고|해줘)?|없이|쓰지\s*마|사용하지\s*마)"#," ").clean
    }
    static func explicit(_ text:String)->[Self]{
        let v=ServiceBook.normalize(withoutExclusions(text))
        return allCases.filter{app in
            switch app{
            case .kakao:return v.has("카톡","카카오톡","카카오메시지")
            case .naver:return v.has("네이버","naver")
            case .gov:return v.has("정부24","정부이십사","민원24","gov24")
            case .train:return v.has("ktx","케이티엑스","코레일","기차표","열차표","기차예매","열차예매")
            case .market:return v.has("당근마켓","당근에서","당근에올","당근문의","당근채팅","중고거래") || v=="당근" || (withoutExclusions(text).hasPrefix("당근 ") && !v.has("당근주스","당근쥬스","당근케이크","당근라페","당근요리"))
            case .coupang:return v.has("쿠팡","coupang")
            }
        }
    }
    static func suggestion(_ text:String)->Self?{
        let types=explicit(text)
        if types.count==1{return types[0]}
        if types.isEmpty,let detected=CivilService.detect(text),detected != .other,text.has("발급","떼","신청","열람","신고","뽑아"){return .gov}
        return nil
    }
    func seed(_ text:String)->String {
        let stripped=text.clean
        switch self{
        case .kakao:
            if let mark=stripped.firstIndex(where:{"：:".contains($0)}),stripped[..<mark].hasSuffix("톡") || stripped[..<mark].contains("보내") || stripped[..<mark].contains("초안"){
                return String(stripped[stripped.index(after:mark)...]).clean
            }
            return ""
        case .gov,.train:return stripped
        case .naver,.market,.coupang:
            let service:String
            switch self {
            case .market:service="당근(?:마켓)?|중고거래"
            case .coupang:service="쿠팡|coupang"
            default:service="네이버|naver"
            }
            let q=stripped.sub("(?i)(?:"+service+")(?:에서|으로|로|에)?\\s*")
                .sub(#"^(?:판매\s*중인|최저가|중고)\s+"#)
                .sub(#"\s*(?:최저가|가격\s*비교)?\s*(?:찾아|검색|사|구매|주문|알아봐|조회|구해|보여)(?:해)?\s*(?:줘|주세요|줄래|부탁해|하기)?[.!?]?$"#)
            return q.clean
        }
    }
}
enum CivilService:String,Codable,CaseIterable,Identifiable {
    case resident="주민등록표 등본·초본",building="건축물대장",moving="전입신고",parcel="지적도·임야도",other="그 밖의 민원"
    var id:String {rawValue}
    var url:URL {
        let code:String
        switch self{
        case .resident:code="13100000015"
        case .building:code="15000000098"
        case .moving:code="13100000016"
        case .parcel:code="13100000027"
        case .other:return URL(string:"https://plus.gov.kr/search/")!
        }
        return URL(string:"https://plus.gov.kr/search/searchdtl/?srvcId="+code+"&typeSn=01")!
    }
    static func detect(_ text:String)->Self?{
        let v=ServiceBook.normalize(text)
        if v.has("건축물대장","건물대장"){return .building}
        if v.has("전입신고"){return .moving}
        if v.has("지적도","임야도"){return .parcel}
        if v.has("등기부","가족관계","법인","토지대장"){return .other}
        if v.has("주민등록표","주민등록등본","주민등록초본","주민등본","주민초본") || v.hasPrefix("등본") || v.hasPrefix("초본") || v.hasPrefix("정부24등본") || v.hasPrefix("정부24초본") || v.hasPrefix("정부24에서등본") || v.hasPrefix("정부24에서초본"){return .resident}
        return nil
    }
}
enum ServiceLinks {
    static let rail=URL(string:"https://www.korail.com/ticket/main")!
    static func safe(_ value:String)->Bool {
        guard WebAction.allowedQuery(value),!SharedItem.sensitive(value),value.utf8.count<=450 else{return false}
        return value.groups(#"(?<!\d)(?:\d[-\s]?){9,}(?!\d)"#).isEmpty
    }
    static func market(_ text:String,onlyAvailable:Bool)->URL?{
        guard safe(text) else{return nil}
        var c=URLComponents()
        c.scheme="https";c.host="www.daangn.com";c.path="/kr/search/buy-sell/"
        var params=[URLQueryItem(name:"q",value:text.clean)]
        if onlyAvailable{params.append(URLQueryItem(name:"only_on_sale",value:"true"))}
        c.queryItems=params
        c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return c.url
    }
}
struct TrainPlan {
    var from="",to="",people=1
    var date:Date
    var hasDay=false,hasTime=false
    var parsedCount=false
    static let stations=["인천공항","서울","부산","수서","대전","광명","천안아산","오송","동대구","서대구","대구","경주","울산","포항","구포","밀양","대전","김천구미","용산","익산","전주","정읍","광주송정","목포","여수엑스포","순천","여천","광양","강릉","청량리","상봉","평창","진부","원주","안동","마산","진주","창원중앙","행신","수원","춘천","영등포","강릉","동해","공주","나주","남원","곡성","구례구","제천","단양","영주","경산"]
    init(_ text:String,now:Date=Date()){
        date=now
        let input=text.replacingOccurrences(of:"역에서",with:"에서")
        let names=Set(Self.stations).sorted{$0.count>$1.count}.joined(separator:"|")
        if let re=try? NSRegularExpression(pattern:"("+names+")역?"){
            let hits=re.matches(in:input,range:NSRange(input.startIndex...,in:input)).compactMap{r->String? in
                guard let range=Range(r.range(at:1),in:input) else{return nil}
                return String(input[range])
            }
            if hits.count==2 {from=hits[0];to=hits[1]}
            else if hits.count==1 {if input.has("에서","출발"){from=hits[0]}else{to=hits[0]}}
        }
        let n=text.groups(#"(?<!\d)(\d{1,2})\s*(?:명|인|매)"#)
        if n.count>1,let a=Int(n[1]),(1...99).contains(a){people=a;parsedCount=true}
        if let d=EventPlan.day(text,now:now){date=d;hasDay=true}
        let m=text.groups(#"(오전|오후|아침|저녁|밤)?\s*(?<!\d)(\d{1,2})(?:시(?:\s*(\d{1,2})분|\s*(반))?|:(\d{2}))"#)
        if m.count==6,var hour=Int(m[2]),hour<=23 {
            let min=Int(m[3]) ?? Int(m[5]) ?? (m[4].isEmpty ? 0:30)
            if !m[1].isEmpty && (1...12).contains(hour){hour=hour%12+(m[1].has("오후","저녁","밤") ? 12:0)}
            else if !m[1].isEmpty || (m[5].isEmpty && (1...12).contains(hour)) {return}
            if min<=59,let target=Calendar.current.date(bySettingHour:hour,minute:min,second:0,of:date){date=target;hasTime=true}
        }
    }
    var details:String {
        let day=hasDay ? dayLabel(date):"날짜 미정"
        let when=hasTime ? clock(date):"시각 미정"
        return "KTX \(from.clean.isEmpty ? "출발역 미정":from.clean) → \(to.clean.isEmpty ? "도착역 미정":to.clean) · \(day) \(when) · \(people)명"
    }
}
struct PersonalExample:Codable,Identifiable,Equatable {
    var id=UUID()
    let phrase:String
    let kind:ServiceKind
    let value:String
}
struct ServiceRequest:Identifiable,Codable {
    var id=UUID()
    let kind:ServiceKind
    let input:String
    var example:PersonalExample?
    var seed:String {example?.value ?? kind.seed(input)}
}
struct ServiceBook:Codable {
    var lessons=[PersonalExample]()
    var shortcuts=[String:String]()
    static func normalize(_ raw:String)->String {
        raw.lowercased().precomposedStringWithCanonicalMapping.sub(#"[\s\p{P}\p{S}]+"#)
    }
    static func blocked(_ raw:String)->Bool {
        let s=normalize(raw)
        return s.has("하지마","말고","보내지","안할래","하지는말","하지는마","건드리지","열지말","필요없","예약말","찾지말","주문말","실행말","만약","해지","하지않","취소","지워","삭제","탈퇴","해지","비번","인증번호","열지마","실행하지","설명만","단축어","자동화","기억해","하지말","발급하지","사지마","사주지마","예약하지","주문하지","찾지마","안해도","하지는마","하고싶지","지말아") || SharedItem.sensitive(raw) || LifeRequest.guarded(raw)
    }
    mutating func teach(_ phrase:String,kind:ServiceKind,value:String)throws{
        let key=Self.normalize(phrase)
        guard (2...60).contains(key.count),phrase.count<=80,!Self.blocked(phrase),ServiceLinks.safe(phrase),
              ServiceKind.explicit(phrase).allSatisfy({$0==kind}),
              value.isEmpty || ServiceLinks.safe(value) else {throw PetProblem.invalid}
        let new=PersonalExample(phrase:phrase.clean,kind:kind,value:value.clean)
        if let index=lessons.firstIndex(where:{Self.normalize($0.phrase)==key}) {lessons[index]=new}
        else{lessons.append(new)}
    }
    func suggest(_ text:String)->ServiceRequest?{
        guard !Self.blocked(text),text.count<=480 else{return nil}
        let kept=ServiceKind.withoutExclusions(text)
        if kept != text.clean {
            guard !kept.isEmpty,let kind=ServiceKind.suggestion(kept) else{return nil}
            return .init(kind:kind,input:kept)
        }
        let explicit=ServiceKind.explicit(text)
        let key=Self.normalize(text)
        if let exact=lessons.first(where:{Self.normalize($0.phrase)==key}),explicit.allSatisfy({$0==exact.kind}) {
            return ServiceRequest(kind:exact.kind,input:text,example:exact)
        }
        if let app=ServiceKind.suggestion(text){return .init(kind:app,input:text)}
        guard explicit.isEmpty,!key.has("전화","문자","번역","타이머","캘린더","일정등록","메일","계산","날씨","리뷰","할일","잠금") else{return nil}
        guard let learned=localMatch(key) else{return nil}
        let digits=key.filter(\.isNumber)
        guard digits==Self.normalize(learned.phrase).filter(\.isNumber) else{return nil}
        return .init(kind:learned.kind,input:text,example:learned)
    }
    // An on-device nearest-neighbour classifier over normalized Korean character n-grams.
    // It learns only examples the owner explicitly saves. Ambiguous matches abstain.
    static func grams(_ key:String)->Set<String>{
        let letters=Array(key)
        var tokens=Set<String>()
        for size in [2,3] where letters.count>=size{
            for i in 0...(letters.count-size){tokens.insert(String(letters[i..<(i+size)]))}
        }
        return tokens
    }
    func localMatch(_ raw:String)->PersonalExample?{
        // Wording specific to messaging or reading must have an exact learned
        // phrase for the corresponding app. Never pass it to the fuzzy matcher.
        if let ending=raw.groups(#"(?:보내자|보낼래|보내줘|읽자|읽을래|읽어줘)$"#).first {
            let expected:ServiceKind=ending.hasPrefix("보") ? .kakao:.naver
            let phrase=String(raw.dropLast(ending.count))
            let matches=lessons.filter{$0.kind==expected && Self.normalize($0.phrase)==phrase}
            return matches.count==1 ? matches.first:nil
        }
        let key=raw.sub(#"(?:좀)?(?:준비해줘|부탁해|열어줘|보여줘|도와줘|해줘|좀|열어|부탁|주세요)$"#)
        guard key.count>=3 else{return nil}
        let input=Self.grams(key)
        var results=[(PersonalExample,Double)]()
        for lesson in lessons {
            let base=Self.normalize(lesson.phrase)
            guard base.count>=3,abs(base.count-key.count)<=max(3,base.count/2) else{continue}
            let target=Self.grams(base)
            let overlap=Double(input.intersection(target).count)
            let score=2*overlap/Double(input.count+target.count)
            if score>=0.56 {results.append((lesson,score))}
        }
        results.sort{$0.1>$1.1}
        guard let best=results.first,best.1>=0.7 else{return nil}
        if results.count>1 && best.1-results[1].1<0.14{return nil}
        return best.0
    }
    static func read(_ file:URL)throws->Self {
        guard FileManager.default.fileExists(atPath:file.path) else{return .init()}
        return try JSONDecoder().decode(Self.self,from:Data(contentsOf:file))
    }
    func write(_ file:URL)throws {
        var dir=file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags=URLResourceValues();flags.isExcludedFromBackup=true;try dir.setResourceValues(flags)
        try JSONEncoder().encode(self).write(to:file,options:[.atomic,.completeFileProtection])
    }
}

