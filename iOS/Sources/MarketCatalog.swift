import Foundation

enum Mall: String, CaseIterable, Identifiable {
    case naver="네이버쇼핑", coupang="쿠팡", gmarket="G마켓"
    var id:String {rawValue}
    func search(_ term:String)->URL? {
        guard MarketCatalog.allowed(term) else{return nil}
        switch self {
        case .naver: return WebAction.prices(term).url
        case .coupang: return WebAction.coupang(term).url
        case .gmarket: return MarketCatalog.url("browse.gmarket.co.kr","/search","keyword",term.clean)
        }
    }
    static func normalize(_ name:String)->String {
        switch name.lowercased().sub(#"\s+"#) {
        case "네이버","네이버쇼핑","네이버플러스스토어":return Self.naver.rawValue
        case "g마켓","지마켓","gmarket":return Self.gmarket.rawValue
        case "쿠팡","coupang":return Self.coupang.rawValue
        default:return name
        }
    }
}
struct CatalogProduct:Identifiable,Equatable {
    let id:String
    let title:String
    var page:URL? {MarketCatalog.url("prod.danawa.com","/info/","pcode",id)}
}
struct Listing:Identifiable,Equatable {
    let shop:String
    let title:String
    let price:Int
    let delivery:Int
    let conditional:Bool
    var total:Int {price+delivery}
    var id:String{shop}
}
enum CatalogIssue:Error,LocalizedError {
    case input, unavailable, empty, oversized
    var errorDescription:String?{
        switch self{
        case .input:return "개인정보나 링크를 빼고 상품명과 규격을 입력해 주세요."
        case .unavailable:return "공개 가격을 불러오지 못했어요. 판매처 검색이나 캡처 비교를 이용하세요."
        case .empty:return "비교 가능한 상품이 없어요. 모델명이나 용량을 바꿔 보세요."
        case .oversized:return "응답이 너무 커서 중단했어요. 검색어를 더 구체적으로 적어 주세요."
        }
    }
}

private final class CatalogTransport:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    // The two public, unauthenticated pages are the entire network surface.
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){
        completionHandler(nil)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didReceive challenge:URLAuthenticationChallenge,completionHandler:@escaping @Sendable (URLSession.AuthChallengeDisposition,URLCredential?)->Void){
        completionHandler(challenge.protectionSpace.authenticationMethod==NSURLAuthenticationMethodServerTrust ? .performDefaultHandling:.cancelAuthenticationChallenge,nil)
    }
}

enum MarketCatalog {
    static func allowed(_ query:String)->Bool {
        ServiceLinks.safe(query) && query.utf8.count<=360 && !query.has("://","비밀번호","계좌번호","인증번호","개인키")
    }
    static func term(_ text:String)->String {
        text.sub(#"(?i)(?:네이버\s*(?:쇼핑)?|쿠팡|g마켓|지마켓|gmarket|coupang)(?:에서|이랑|하고|과|랑|와|도|별)?\s*[,·]?\s*"#)
            .sub(#"^(?:최저가|가격\s*비교)\s*"#)
            .sub(#"\s*(?:을|를)?\s*(?:최저가|최저가로|가격\s*비교|가격을\s*비교|얼마(?:인지|야)?|가격\s*좀|비교)(?:\s*(?:해서|해|찾아|검색해|알려|조회해|좀|줘|주세요|봐|줄래))*[.!?]?$"#).clean
    }
    static func isComparison(_ text:String)->Bool{
        let q=text.lowercased().sub(#"\s+"#)
        guard !ServiceBook.blocked(text),!q.has("기억해","리뷰","취소","하지마","안찾아","설명만","번역","발급","카톡","카카오톡","일정","메일","단축어","당근") else{return false}
        let shops=[q.contains("네이버"),q.contains("쿠팡"),q.has("지마켓","g마켓","gmarket")].filter{$0}.count
        return q.has("가격비교","가격을비교","최저가","어디가싸","제일싼곳") || (shops>=2 && q.has("비교","저렴","가격")) || q.has("지마켓","g마켓","gmarket")
    }
    static func url(_ host:String,_ path:String,_ key:String,_ value:String)->URL?{
        var c=URLComponents()
        c.scheme="https";c.host=host;c.path=path
        c.queryItems=[URLQueryItem(name:key,value:value)]
        c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return c.url
    }
    static func search(_ text:String)async throws->[CatalogProduct]{
        guard allowed(text),let page=url("search.danawa.com","/","query",text.clean) else{throw CatalogIssue.input}
        let html=try await fetch(page,search:true)
        try Task.checkCancellation()
        let list=products(html)
        guard !list.isEmpty else{throw CatalogIssue.empty}
        return list
    }
    static func load(_ product:CatalogProduct)async throws->[Listing]{
        guard validID(product.id),let page=product.page else{throw CatalogIssue.input}
        let html=try await fetch(page,search:false)
        try Task.checkCancellation()
        let rows=offers(html,code:product.id)
        guard !rows.isEmpty else{throw CatalogIssue.unavailable}
        return rows
    }
    private static func fetch(_ url:URL,search:Bool)async throws -> String {
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.timeoutIntervalForResource=35
        let session=URLSession(configuration:config,delegate:CatalogTransport(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (stream,response)=try await session.bytes(for:URLRequest(url:url,timeoutInterval:16))
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.mimeType=="text/html",http.url?.host==url.host else{throw CatalogIssue.unavailable}
        var bytes=Data()
        let maxSize=search ? 1_200_000:3_200_000
        for try await b in stream {
            bytes.append(b)
            if bytes.count % 16384 == 0 {
                try Task.checkCancellation()
                if search && bytes.range(of:Data("itemListElement".utf8)) != nil {
                    let html=String(decoding:bytes,as:UTF8.self)
                    if !products(html).isEmpty {return html}
                }
            }
            if bytes.count>maxSize {throw CatalogIssue.oversized}
        }
        return String(decoding:bytes,as:UTF8.self)
    }
    static func validID(_ id:String)->Bool {
        (1...15).contains(id.utf8.count) && id.utf8.allSatisfy{(48...57).contains($0)}
    }
    private static func parts(_ html:String,start:String,end:String)->[String] {
        var body=html[...],parts=[String]()
        while let begin=body.range(of:start),let stop=body[begin.upperBound...].range(of:end) {
            parts.append(String(body[begin.upperBound..<stop.lowerBound]))
            body=body[stop.upperBound...]
        }
        return parts
    }
    static func products(_ html:String)->[CatalogProduct]{
        var entries=[CatalogProduct]()
        for body in parts(html,start:"<script type=\"application/ld+json\">",end:"</script>"){
            guard let obj=try? JSONSerialization.jsonObject(with:Data(body.utf8)) as? [String:Any],
                  let items=obj["itemListElement"] as? [[String:Any]] else{continue}
            for row in items {
                guard let value=row["url"] as? String,let title=row["name"] as? String,
                      !title.clean.isEmpty,title.count<=240,let url=URLComponents(string:value),
                      url.scheme=="https",url.host=="prod.danawa.com",url.path=="/info/",
                      let code=url.queryItems?.first(where:{$0.name=="pcode"})?.value,
                      validID(code),!entries.contains(where:{$0.id==code}) else{continue}
                entries.append(CatalogProduct(id:code,title:title))
            }
        }
        return entries
    }
    // Read only literal JSON payloads. Never evaluate scripts or follow a retailer URL from HTML.
    static func offers(_ html:String,code:String)->[Listing] {
        guard validID(code) else{return []}
        var payload=""
        for source in parts(html,start:"self.__next_f.push(",end:")</script>"){
            if let pair=try? JSONSerialization.jsonObject(with:Data(source.utf8)) as? [Any],pair.count==2,
               pair.first as? Int==1,let text=pair.last as? String {payload+=text}
        }
        var rows=[String:Listing]()
        let start="\"shop\":"
        var remainder=payload[...]
        var scanned=0
        while let pos=remainder.range(of:"{"+start) {
            scanned+=1
            if Task.isCancelled || scanned>500 {break}
            let begin=pos.lowerBound
            remainder=remainder[pos.upperBound...]
            var depth=0,quoted=false,escape=false
            for i in payload[begin...].prefix(16384).indices {
                let c=payload[i]
                if escape{escape=false;continue}
                if c=="\\" && quoted{escape=true;continue}
                if c=="\""{quoted.toggle();continue}
                if quoted {continue}
                if c=="{"{depth+=1}
                if c=="}"{
                    depth-=1
                    if depth==0 {
                        let block=Data(payload[begin...i].utf8)
                        if let record=try? JSONSerialization.jsonObject(with:block) as? [String:Any],
                           let offer=listing(record,code:code) {
                            if rows[offer.shop].map({rank(offer,$0)}) ?? true {rows[offer.shop]=offer}
                        }
                        remainder=payload[payload.index(after:i)...]
                        break
                    }
                }
            }
        }
        return rows.values.sorted(by:rank)
    }
    private static func rank(_ a:Listing,_ b:Listing)->Bool{
        if a.conditional != b.conditional{return !a.conditional}
        return a.total==b.total ? a.shop<b.shop : a.total<b.total
    }
    private static func listing(_ r:[String:Any],code:String)->Listing? {
        guard let id=r["productCode"] as? Int,String(id)==code,
              let shop=r["shop"] as? String,!shop.clean.isEmpty,shop.count<=60,
              let title=r["productName"] as? String,!title.clean.isEmpty,title.count<=300,
              let price=r["rawPrice"] as? Int,(1...1_000_000_000).contains(price),
              let fee=r["deliveryPrice"] as? Int,(0...1_000_000_000).contains(fee),
              let total=r["rawPriceWithDelivery"] as? Int,total==price+fee,
              let shipping=r["delivery"] as? String,
              (fee==0 && shipping.sub(" ","")=="무료배송") || (fee>0 && Quote.amount(shipping.sub("배송비","").clean)==fee) else{return nil}
        let normalized=title.sub(" ","")
        let special=(r["isCash"] as? Bool)==true || (r["hasCoupon"] as? Bool)==true ||
            normalized.has("멤버십","회원전용","카드할인","랜덤","대체발송","임의발송","혼합발송","혼합배송","재고에따라","무작위")
        return Listing(shop:Mall.normalize(shop.clean),title:title,price:price,delivery:fee,conditional:special)
    }
}

