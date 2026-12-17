import SwiftUI

struct PriceBoard:View {
    let request:LifeRequest
    let profile:LifeProfile
    @State private var query=""
    @State private var ready=false
    @State private var products=[CatalogProduct]()
    @State private var chosen:CatalogProduct?
    @State private var result=[Listing]()
    @State private var date:Date?
    @State private var message=""
    @State private var busy=false
    @State private var worker:Task<Void,Never>?
    @State private var version=UUID()
    @State private var manualByProduct=[String:[String:Int]]()
    var priceKey:String {chosen.map{"product-"+$0.id} ?? "query-"+query.clean}
    var manual:[String:Int] {manualByProduct[priceKey] ?? [:]}
    @State private var editing:Mall?
    @State private var details=false
    @State private var handoff:RelayText?
    @Environment(\.scenePhase) var phase
    var ranked:[Listing] {
        var all=result.filter{manual[$0.shop]==nil}
        all += manual.map{Listing(shop:$0.key,title:"직접 확인한 총액",price:$0.value,delivery:0,conditional:false)}
        return all.sorted { a,b in
            if a.conditional != b.conditional{return !a.conditional}
            return a.total==b.total ? a.shop<b.shop:a.total<b.total
        }
    }
    var body:some View {
        Form{
            if chosen==nil {
            Section {
                SearchEntry("예) 제주 삼다수 500ml 20개",text:$query,id:"comparisonQuery",submit:{search()})
                Button{search()}label:{
                    Label("판매처 가격 찾기",systemImage:"magnifyingglass")
                        .frame(maxWidth:.infinity,minHeight:35)
                }.buttonStyle(.borderedProminent).foregroundStyle(.white)
                    .disabled(!MarketCatalog.allowed(query) || busy).accessibilityIdentifier("lookupPrices")
                if busy {HStack{ProgressView("가격표를 확인하고 있어요");Spacer();Button("중지"){stop()}}}
                if !query.clean.isEmpty && !MarketCatalog.allowed(query) {Text("검색어에서 개인정보·링크를 빼고 120자 이내로 입력해 주세요.").font(.footnote).foregroundStyle(.red)}
                if !message.isEmpty {Text(message).font(.footnote).foregroundStyle(.secondary)}
            }header:{Text("1  상품 이름과 규격을 한 번만 입력하세요")}
            footer:{Text("버튼이나 키보드 검색을 누르면 입력한 글 전체를 다나와로 보내요. 연락처 등은 빼 주세요. 같은 규격을 고르면 해당 상품 번호로 판매처와 배송비를 조회해요.")}
            }
            if !products.isEmpty && chosen==nil {
                Section("2  같은 규격의 상품을 고르세요"){
                    ForEach(products){item in
                        Button {load(item)} label:{
                            HStack{Text(item.title).multilineTextAlignment(.leading);Spacer();Image(systemName:"chevron.right")}
                        }.disabled(busy).accessibilityIdentifier("catalogProduct")
                    }
                }
            }
            if let chosen {
                Section("선택한 상품"){
                    Text(chosen.title).font(.headline)
                    if busy {HStack{ProgressView("판매처 가격 확인 중");Spacer();Button("중지"){stop();self.chosen=nil}}}
                    if !message.isEmpty{Text(message).font(.footnote)}
                    Button("다른 규격 선택"){stop();self.chosen=nil;result=[];date=nil}
                    if let date {
                        Text("다나와 조회 · "+date.formatted(.dateTime.locale(Locale(identifier:"ko_KR")).hour().minute())).font(.caption)
                        ExternalLink(title:"다나와에서 이 상품 확인",url:chosen.page)
                    }
                }
            }
            if !ranked.isEmpty {
                Section{
                    ForEach(ranked.prefix(details ? ranked.count:4)){item in
                        VStack(alignment:.leading,spacing:5){
                            HStack{
                                Text(item.shop).font(.headline)
                                Spacer()
                                Text("\(item.total.formatted())원").monospacedDigit().bold()
                            }
                            if manual[item.shop] != nil {Text("직접 확인한 총액").font(.caption)}
                            else{
                                Text("상품 \(item.price.formatted())원 + 배송 \(item.delivery.formatted())원").font(.footnote).accessibilityIdentifier("shippingPrice")
                                Text(item.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            if item.conditional {
                                Text("옵션·결제 조건 확인 필요").font(.caption).foregroundStyle(.orange)
                            }else if ranked.filter({!$0.conditional}).count>1,ranked.first?.total==item.total{
                                Label("비교한 일반가 중 최저",systemImage:"checkmark.circle.fill").foregroundStyle(Color.clay).font(.caption.bold())
                            }
                        }
                    }
                    if ranked.count>4 {Button(details ? "접기":"판매처 \(ranked.count)곳 모두 보기"){details.toggle()}}
                    Button("비교 결과 전달하기",systemImage:"square.and.arrow.up"){
                        let text=([chosen?.title ?? query]+ranked.prefix(6).map{$0.shop+" "+$0.total.formatted()+"원"+($0.conditional ? " (옵션·결제 조건 확인)":"")+" · "+String($0.title.prefix(65))}).joined(separator:"\n")
                        handoff=RelayText(text:text)
                    }
                }header:{Text("배송 포함 · 일반가 먼저, 조건가는 따로")}
                footer:{Text("공개 목록에 나온 후보와 직접 입력한 총액을 비교해요. 옵션·회원 혜택·제주 추가 배송비와 최종 결제액은 판매처에서 확인하세요.")}
            }
            Section{
                if MarketCatalog.allowed(query){
                    VStack(alignment:.leading,spacing:4) {
                        Text("로그인이나 접근 제한이 보이면 검색어를 복사해 해당 앱에서 직접 검색하세요.").font(.footnote).foregroundStyle(.secondary)
                        LocalCopy(text:query.clean)
                    }
                }
                ForEach(Mall.allCases){mall in
                    VStack(alignment:.leading,spacing:8){
                        HStack {
                            Text(mall.rawValue).font(.headline)
                            Spacer()
                            if let offer=ranked.first(where:{$0.shop==mall.rawValue}) {
                                Text(offer.total.formatted()+"원"+(offer.conditional ? " · 조건부":"")).bold()
                            }else{Text("직접 확인").font(.footnote).foregroundStyle(.secondary)}
                        }
                        HStack{
                            ExternalLink(title:mall.rawValue+" 검색",url:mall.search(query))
                                .accessibilityIdentifier("shop-"+mall.id)
                            Spacer()
                            Button("가격 반영"){editing=mall}.disabled(!MarketCatalog.allowed(query))
                                .accessibilityIdentifier("manual-"+mall.id)
                        }.font(.subheadline).buttonStyle(.borderless)
                    }.padding(.vertical,4)
                }
                NavigationLink("수량·할인·배송비 상세 계산"){
                    ShopDesk(request:LifeRequest(.shop,query),profile:profile).navigationTitle("상세 계산")
                }
            }header:{Text("판매처에서 직접 확인")}
            footer:{Text("선택한 상품별로 직접 넣은 금액을 이 화면에서 따로 보관해요. 화면을 닫으면 지워집니다. 검색 버튼은 해당 판매처로 검색어를 전달합니다.")}
        }.onAppear{
            if !ready {
                ready=true
                query=MarketCatalog.term(request.text)
            }
        }
        .onChange(of:query){_,_ in stop();products=[];chosen=nil;result=[];message="";date=nil;details=false}
        .onDisappear{stop()}
        .onChange(of:phase){_,v in if v == .background{stop()}}
        .sheet(item:$editing){mall in
            PriceEntry(mall:mall,product:chosen?.title ?? query,existing:manual[mall.rawValue]){n in
                manualByProduct[priceKey,default:[:]][mall.rawValue]=n
            }
        }
        .sheet(item:$handoff){item in RelayDesk(source:item.text)}
    }
    func stop(){
        worker?.cancel();worker=nil;version=UUID();busy=false
    }
    func search(){
        let text=query.clean
        guard MarketCatalog.allowed(text),!busy else{return}
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        stop();let id=version
        products=[];chosen=nil;date=nil;result=[];message="";busy=true
        worker=Task{
            defer{if id==version{busy=false;worker=nil}}
            do{
                let items=try await MarketCatalog.search(text)
                guard id==version,!Task.isCancelled else{return}
                products=items
            }catch{if id==version {message=(error as? CatalogIssue)?.localizedDescription ?? CatalogIssue.unavailable.localizedDescription}}
        }
    }
    func load(_ item:CatalogProduct){
        guard !busy else{return}
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        stop();let id=version
        chosen=item;message="";busy=true
        worker=Task{
            defer{if id==version{busy=false;worker=nil}}
            do {
                let offers=try await MarketCatalog.load(item)
                guard id==version,!Task.isCancelled else{return}
                date=Date();result=offers
            }catch{if id==version{message=CatalogIssue.unavailable.localizedDescription}}
        }
    }
}

struct PriceEntry:View {
    let mall:Mall
    let product:String
    let existing:Int?
    let save:(Int?)->Void
    @Environment(\.dismiss) var dismiss
    @State private var price=""
    @State private var scanned=[Int]()
    var body:some View{
        NavigationStack{
            Form{
                Section {
                    Text(product).bold()
                    TextField("배송비와 할인 포함 총액",text:$price).keyboardType(.numberPad).accessibilityIdentifier("manualAmount")
                    ScanButton(title:"상품 캡처에서 금액 찾기"){scanned=Quote.prices(in:$0)}
                    ForEach(scanned,id:\.self){n in Button(n.formatted()+"원"){price=String(n)}}
                    Button("이 가격으로 비교"){
                        if let n=Quote.amount(price),n>0 {save(n);dismiss()}
                    }.disabled((Quote.amount(price) ?? 0)<1).accessibilityIdentifier("applyPrice")
                    if existing != nil {Button("직접 넣은 가격 지우기",role:.destructive){save(nil);dismiss()}}
                }footer:{Text("같은 수량과 옵션의 실제 총액을 확인하세요. 직접 반영한 가격이 이 판매처의 공개 가격보다 우선합니다.")}
            }.navigationTitle(mall.rawValue).navigationBarTitleDisplayMode(.inline)
             .toolbar{Button("닫기"){dismiss()}}
             .onAppear{if let existing {price=String(existing)}}
        }.tint(Color.clay)
    }
}
