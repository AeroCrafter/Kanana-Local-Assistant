import Foundation

enum LifeTool:String,CaseIterable,Identifiable,Codable {
    case shop="가격 비교",translate="영어 번역",travel="여행 계획",review="리뷰 쓰기",call="전화",sms="문자",mail="이메일",weather="날씨",search="네이버 검색"
    var id:String {rawValue}
    var icon:String {
        switch self {
        case .shop:return "bag"
        case .translate:return "character.bubble"
        case .travel:return "map"
        case .review:return "square.and.pencil"
        case .call:return "phone"
        case .sms:return "message"
        case .mail:return "envelope"
        case .weather:return "cloud.sun"
        case .search:return "magnifyingglass"
        }
    }
    var helper:Friend {
        switch self {
        case .shop,.search:return .fox
        case .review,.translate,.sms,.mail:return .rabbit
        case .weather:return .chick
        case .travel:return .seal
        case .call:return .dog
        }
    }
}
struct LifeRequest:Identifiable,Equatable,Codable {
    var id=UUID()
    let tool:LifeTool
    var importedQuote:String?
    var text:String
    init(_ tool:LifeTool,_ text:String=""){self.tool=tool;self.text=text}
    static func guarded(_ text:String)->Bool {
        let s=text.lowercased().sub(#"\s+"#)
        return s.has("비밀번호","비번은","비번기억","카드번호","계좌비번","인증번호","주민등록번호","공동인증서","개인키","password=","password:","otp번호","cvc번호") ||
        !text.groups(#"(?<!\d)(?:\d{4}[- ]?){3}\d{4}(?!\d)|(?<!\d)\d{6}-[1-4]\d{6}(?!\d)"#).isEmpty
    }
    static func route(_ text:String)->LifeRequest? {
        let s=text.lowercased().sub(#"\s+"#)
        guard !s.has("하지마","하지말","지말고","지마세요","보내지마","걸지마","취소","삭제","설명만","단축어","자동화","기억해줘","할일추가") else{return nil}
        if s.has("번역","영어로바꿔","영어로해줘","한국어로바꿔","영어로뭐","한글로옮겨") {return .init(.translate,text)}
        if s.has("리뷰","후기") && s.has("쓰","써","작성","초안","리뷰해","남기","다듬","쿠팡","네이버","영수증","만들") {return .init(.review,text)}
        if s.has("여행","여정","관광코스","여행코스") && !s.has("네이버","검색","캘린더에","일정등록","약속등록","날씨"){return .init(.travel,text)}
        if s.has("쿠팡","최저가","가격비교","싸게살","구매해","주문해","주문하기","장바구니","저렴한곳","가장싼","사줘","사야해","어디가싸","얼마가싸") {return .init(.shop,text)}
        if s.has("이메일","메일보내","메일작성","메일써","메일답장","메일초안","메일로","이메일보내기"){return .init(.mail,text)}
        if s.has("문자","sms","아이메시지","문자메시지") && !s.has("문자열","문자수","문자코드"){return .init(.sms,text)}
        if s.has("전화걸","전화해","통화해","전화좀","전화연결","전화하기","연락처찾","주소록") || s.hasSuffix("전화"){return .init(.call,text)}
        return nil
    }
    var seed:String {
        switch tool {
        case .translate:
            return text.sub(#"^(?:이거\s*)?(?:영어|한국어|한글|영문)?(?:로|으로)?\s*(?:번역|바꿔|옮겨)(?:해)?\s*(?:줘|주세요)?\s*[:：]?\s*"#).sub(#"\s*(?:을|를)?\s*(?:영어|한국어|한글|영문)(?:로|으로)\s*(?:번역|바꿔|옮겨|해)(?:해)?\s*(?:줘|주세요)?[.?！!]?$"#).clean
        case .shop:
            return text.sub(#"(?:쿠팡|네이버\s*쇼핑)(?:에서|으로|에|로)?\s*"#).sub(#"(?:최저가|가격\s*비교|가장\s*싼|제일\s*싼|싸게|저렴한\s*곳)(?:로|으로|에)?\s*"#).sub(#"\s*(?:을|를)?\s*(?:찾아|검색|구매|주문|사|비교)(?:하|해)?\s*(?:줘|주세요|하기|기)?[.!?]?$"#).clean
        case .mail,.sms:
            if let i=text.firstIndex(where:{":：".contains($0)}) {return String(text[text.index(after:i)...]).clean}
            return ""
        case .review:
            if let i=text.firstIndex(where:{":：".contains($0)}){return String(text[text.index(after:i)...]).clean}
            return ""
        default:return text.clean
        }
    }
}
enum WebAction {
    case coupang(String),prices(String),orders,place,search(String),map(String)
    var url:URL? {
        var c=URLComponents()
        c.scheme="https"
        var query=[URLQueryItem]()
        switch self {
        case .orders:c.host="mc.coupang.com";c.path="/ssr/desktop/order/list"
        case .place:c.host="m.place.naver.com";c.path="/my"
        case .map(let x):
            guard Self.allowedQuery(x) else{return nil}
            return JobType.naver("네이버 지도 "+x+" 검색해줘")?.1
        case .search(let x):
            guard Self.allowedQuery(x) else{return nil}
            c.host="m.search.naver.com";c.path="/search.naver"
            query=[.init(name:"query",value:x.clean)]
        case .coupang(let x):
            guard Self.allowedQuery(x) else{return nil}
            c.host="www.coupang.com";c.path="/np/search"
            query=[.init(name:"q",value:x.clean),.init(name:"sorter",value:"salePriceAsc")]
        case .prices(let x):
            guard Self.allowedQuery(x) else{return nil}
            c.host="search.shopping.naver.com";c.path="/search/all"
            query=[.init(name:"query",value:x.clean),.init(name:"sort",value:"price_asc")]
        }
        if !query.isEmpty {
            c.queryItems=query
            c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        }
        return c.url
    }
    static func allowedQuery(_ value:String)->Bool {
        guard !value.contains(where:{$0.isNewline}),!value.unicodeScalars.contains(where:{$0.properties.generalCategory == .format}) else{return false}
        let s=value.clean
        let normalized=(s.removingPercentEncoding ?? s).precomposedStringWithCompatibilityMapping
        let compact=normalized.sub(#"[\s\p{P}\p{S}]+"#)
        guard compact.groups(#"(?:010|011|016|017|018|019)[0-9]{7,8}|[0-9]{6}[1-4][0-9]{6}|[0-9]{15,16}"#).isEmpty,
              !SharedItem.sensitive(normalized), !LifeRequest.guarded(normalized), !normalized.contains(where:{$0.isNewline}) else{return false}
        return !s.isEmpty && s.count<=120 && !LifeRequest.guarded(s) && !s.has("\n","\r","@","https://","http://") && s.groups(#"01[016789][- ]?\d{3,4}[- ]?\d{4}"#).isEmpty
    }
}
struct Quote:Identifiable,Equatable {
    let id=UUID()
    let seller:String
    let price,fee,discount,count:Int
    let link:URL?
    var total:Int {price+fee-discount}
    var unit:Double {Double(total)/Double(count)}
    static func amount(_ input:String)->Int? {
        let s=input.clean
        guard !s.groups(#"^(?:[0-9]{1,10}|[0-9]{1,3}(?:,[0-9]{3}){1,3})\s*원?$"#).isEmpty,
              let a=Int(s.sub(#"[\s,원]"#)),a<=1_000_000_000 else{return nil}
        return a
    }
    static func make(_ seller:String,_ price:String,_ fee:String,_ discount:String,_ count:String,_ link:String)->Quote? {
        guard !seller.clean.isEmpty,seller.count<=60,let p=amount(price),p>0,
              let f=amount(fee),let d=amount(discount),d<=p,let n=Int(count.clean),(1...100000).contains(n) else{return nil}
        var dest:URL?
        if !link.clean.isEmpty {
            guard let u=URL(string:link.clean),u.scheme=="https",u.user==nil,u.password==nil,u.port==nil,
                  let h=u.host?.lowercased(),["www.coupang.com","m.coupang.com","link.coupang.com","smartstore.naver.com","m.smartstore.naver.com","brand.naver.com","shopping.naver.com","search.shopping.naver.com","m.shopping.naver.com","naver.me","item.gmarket.co.kr","m.gmarket.co.kr"].contains(h),link.count<=2048 else{return nil}
            dest=u
        }
        return .init(seller:seller.clean,price:p,fee:f,discount:d,count:n,link:dest)
    }
    static func prices(in text:String)->[Int] {
        guard let regex=try? NSRegularExpression(pattern:#"(?<![\d,.])(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]{2,9})\s*원"#) else{return []}
        let s=String(text.prefix(6000))
        var list=[Int]()
        for m in regex.matches(in:s,range:NSRange(s.startIndex...,in:s)){
            if let r=Range(m.range,in:s),let a=amount(String(s[r])),!list.contains(a){list.append(a)}
        }
        return list
    }
}
struct LifeProfile:Codable {
    var home="",style="정중하게",travel="",shopping=""
    static var url:URL {LocalHost.support.appendingPathComponent("PetLocal/preferences.json")}
    static func read()throws->LifeProfile {
        guard FileManager.default.fileExists(atPath:url.path) else{return .init()}
        return try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
    }
    func save()throws {
        guard [home,style,travel,shopping].allSatisfy({!LifeRequest.guarded($0) && $0.count<=140}) else{throw PetProblem.invalid}
        var folder=Self.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var options=URLResourceValues();options.isExcludedFromBackup=true
        try folder.setResourceValues(options)
        try JSONEncoder().encode(self).write(to:Self.url,options:[.atomic,.completeFileProtection])
    }
}
struct TripStop:Identifiable,Codable {
    var id=UUID()
    var day:Int
    var hour:Int
    var title:String
}
struct TripPlan:Codable,Identifiable {
    var id=UUID()
    var city:String
    var start:Date
    var days:Int
    var stops:[TripStop]
    var notes:String
    static let clusters:[String:[[String]]]=[
        "부산":[["해운대 해수욕장","동백섬","광안리 해수욕장"],["감천문화마을","국제시장","자갈치시장"],["해동용궁사","송정해수욕장","청사포"]],
        "서울":[["경복궁","국립민속박물관","서촌"],["서울숲","성수동","뚝섬한강공원"],["남산공원","명동","청계천"]],
        "제주":[["함덕해수욕장","김녕해수욕장","월정리"],["성산일출봉","섭지코지","광치기해변"],["천지연폭포","서귀포매일올레시장","새연교"]],
        "경주":[["대릉원","첨성대","동궁과 월지"],["불국사","석굴암","보문호"],["국립경주박물관","교촌마을","월정교"]],
        "강릉":[["오죽헌","경포호","강문해변"],["정동진","안목해변","강릉중앙시장"]],
        "도쿄":[["센소지","나카미세 거리","도쿄 스카이트리"],["메이지 신궁","하라주쿠","시부야 스크램블 교차로"],["우에노 공원","도쿄 국립박물관","아메요코"]],
        "오사카":[["오사카성","신사이바시","도톤보리"],["가이유칸","덴포잔","우메다"]]
    ]
    static func destination(_ input:String)->String {
        if let city=clusters.keys.sorted().first(where:{input.contains($0)}){return city}
        return input.sub(#"\d+\s*박|\d+\s*일|일정|여행|추천|계획|짜\s*줘|만들어\s*줘|코스|당일치기"#).clean
    }
    static func length(_ input:String)->Int {
        if input.contains("당일치기"){return 1}
        let m=input.groups(#"(?:(\d+)\s*박\s*)?(\d+)\s*일(?:간|\s|$|여행)"#)
        if !m.isEmpty && (!m[1].isEmpty || !input.contains("월")) {return min(14,max(1,Int(m[2]) ?? 2))}
        return 2
    }
    static func make(_ city:String,_ days:Int,_ start:Date,_ preferences:String,_ places:[String])->Self {
        let gentle=preferences.has("여유","천천히","아이와","느긋","휴식")
        let times=gentle ? [10,15]:[10,14,18]
        var entries=[TripStop]()
        for day in 0..<days {
            let cluster=clusters[city].flatMap{day<$0.count ? $0[day]:nil}
            for j in times.indices {
                let k=day*times.count+j
                let label=k<places.count ? places[k] : cluster?[j] ?? ["오전 산책","주변 명소 둘러보기","저녁 식사"][j]
                entries.append(.init(day:day,hour:times[j],title:label))
            }
        }
        return .init(city:city,start:start,days:days,stops:entries,notes:preferences)
    }
    func date(_ stop:TripStop)->Date? {
        let c=Calendar.current
        guard let d=c.date(byAdding:.day,value:stop.day,to:start) else{return nil}
        return c.date(bySettingHour:stop.hour,minute:0,second:0,of:d)
    }
    var summary:String {
        (["\(city) \(days)일 여행"]+stops.map{stop in
            let when=date(stop)?.formatted(.dateTime.locale(Locale(identifier:"ko_KR")).month().day().hour().minute()) ?? ""
            return when+"  "+stop.title
        }).joined(separator:"\n")
    }
}

