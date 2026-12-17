import SwiftUI
import EventKit
import EventKitUI

struct ShopDesk:View {
    let request:LifeRequest
    let profile:LifeProfile
    @State var query=""
    @State var seller=""
    @State var price=""
    @State var fee="0"
    @State var discount="0"
    @State var count="1"
    @State var link=""
    @State var prices=[Int]()
    @State var choices=[Quote]()
    @State var message=""
    @State var ready=false
    @State var perUnit=false
    @State var confirmReset=false
    @State var selected:Quote?
    @State var product=""
    var ranked:[Quote] {
        choices.sorted{a,b in
            if perUnit && a.unit != b.unit {return a.unit<b.unit}
            return a.total<b.total
        }
    }
    var body:some View {
        Form{
            Section{
                SearchEntry("같은 규격의 상품명 · 예) 생수 500ml",text:$query,id:"detailQuery")
                if !profile.shopping.isEmpty{Label(profile.shopping,systemImage:"heart").font(.footnote)}
                ExternalLink(title:"쿠팡에서 상품 찾기",url:WebAction.coupang(query).url)
                ExternalLink(title:"네이버 쇼핑 낮은 가격순",url:WebAction.prices(query).url)
                ExternalLink(title:"G마켓 상품 검색",url:Mall.gmarket.search(query))
                ExternalLink(title:"쿠팡 주문목록 열기",url:WebAction.orders.url)
            }header:{Text("상품 찾기")}footer:{Text("상품 검색 버튼을 누르면 검색어만 해당 서비스에 전달해요. 로그인과 결제는 공식 앱 또는 Safari에서 직접 진행하세요.")}
            Section{
                ScanButton(title:"상품 화면에서 가격 읽기"){s in
                    prices=Quote.prices(in:s)
                    message=prices.isEmpty ? "원 단위 금액을 찾지 못했어요. 직접 입력해 주세요.":"판매가에 해당하는 금액을 눌러 주세요."
                }
                if !prices.isEmpty{
                    ScrollView(.horizontal,showsIndicators:false){
                        HStack{ForEach(prices,id:\.self){n in Button(n.formatted()+"원"){price=String(n);message="선택한 가격과 수량을 확인하세요."}.buttonStyle(.bordered)}}
                    }
                }
                TextField("판매처와 옵션",text:$seller)
                number("묶음 가격",value:$price,unit:"원")
                number("묶음 수량",value:$count,unit:"개")
                number("배송비",value:$fee,unit:"원")
                number("할인",value:$discount,unit:"원")
                TextField("상품 링크 붙여넣기 (선택)",text:$link).keyboardType(.URL).textInputAutocapitalization(.never)
                Button("비교 목록에 넣기",systemImage:"plus.circle"){add()}
                if !message.isEmpty {Text(message).font(.footnote)}
            }header:{Text("가격표 읽기 · 기기 안에서 처리")}footer:{Text("직접 확인한 가격만 비교합니다. 최종 결제액과 수량이 맞는지 확인하세요. 같은 크기의 제품끼리 비교해야 개당 가격이 정확해요.")}
            if !choices.isEmpty{
                Section {
                    Picker("비교 기준",selection:$perUnit){Text("결제 총액").tag(false);Text("개당 가격").tag(true)}.pickerStyle(.segmented)
                    ForEach(ranked){item in row(item)}
                    Button("다른 상품 비교하기",role:.destructive){confirmReset=true}
                }header:{Text(product+" · 입력한 후보 \(choices.count)개")}footer:{Text("현재 비교표는 이 화면을 닫을 때 지워집니다. 가려진 배송비나 회원 전용 혜택은 직접 반영하세요.")}
            }
        }.onAppear{
            if !ready{
                ready=true;query=request.seed
                if let incoming=request.importedQuote {
                    prices=Quote.prices(in:incoming)
                    if let url=URL(string:incoming),url.scheme=="https",Quote.make("상품","1","0","0","1",incoming) != nil {link=incoming}
                    message=prices.isEmpty ? "상품명과 판매가를 직접 확인해 주세요.":"공유한 금액에서 판매가를 선택하고 상품명과 수량을 확인하세요."
                }
            }
        }
        .confirmationDialog("현재 비교 목록을 지울까요?",isPresented:$confirmReset,titleVisibility:.visible){
            Button("비우기",role:.destructive){choices=[];prices=[];product="";message=""}
        }
    }
    func number(_ title:String,value:Binding<String>,unit:String)->some View {
        HStack{Text(title);Spacer();TextField("입력",text:value).keyboardType(.numberPad).multilineTextAlignment(.trailing);Text(unit).foregroundStyle(.secondary)}
    }
    @ViewBuilder func row(_ item:Quote)->some View {
        VStack(alignment:.leading,spacing:7){
            if choices.count>1,let best=ranked.first,perUnit ? item.unit==best.unit:item.total==best.total {
                Label(perUnit ? "후보 중 개당 최저":"후보 중 총액 최저",systemImage:"checkmark.seal.fill").font(.caption.bold()).foregroundStyle(Color.clay)
            }
            HStack{Text(item.seller).font(.headline);Spacer();Text(item.total.formatted()+"원").bold()}
            Text("\(item.count)개 · 개당 \(item.unit.formatted(.number.precision(.fractionLength(0...2))))원").font(.subheadline)
            Text("\(item.price.formatted()) + 배송 \(item.fee.formatted()) − 할인 \(item.discount.formatted())").font(.caption).foregroundStyle(.secondary)
            if let link=item.link {
                Text(link.host ?? "").font(.caption)
                ExternalLink(title:link.host?.contains("coupang") == true ? "쿠팡 상품 확인·구매":"네이버 상품 확인·구매",url:link).buttonStyle(.borderless)
            }
        }.swipeActions{Button("빼기",role:.destructive){choices.removeAll{$0.id==item.id}}}
    }
    func add() {
        guard WebAction.allowedQuery(query) else{message="비교할 상품 이름을 입력해 주세요.";return}
        guard choices.isEmpty || product==query.clean else{message="다른 상품은 기존 비교 목록을 비운 뒤 추가해 주세요.";return}
        guard let quote=Quote.make(seller,price,fee,discount,count,link) else{message="판매처, 금액과 수량, 쿠팡·네이버 상품 링크를 확인해 주세요.";return}
        product=query.clean;choices.append(quote);seller="";price="";fee="0";discount="0";count="1";link="";prices=[]
        message="아래에 추가했어요. \(choices.count)개 후보를 비교합니다."
    }
}
struct TripDesk:View {
    let request:LifeRequest
    let profile:LifeProfile
    @Binding var next:LifeRequest?
    @State var city=""
    @State var preferences=""
    @State var spots=""
    @State var message=""
    @State var days=2
    @State var date=Date()
    @State var plan:TripPlan?
    @State var saved=[TripPlan]()
    @State var ready=false
    @State var canSave=false
    @State var deleting:TripPlan?
    @StateObject var writer=LocalWriter()
    @State var editing:SelectionEvent?
    @State private var events=EKEventStore()
    var file:URL {LifeProfile.url.deletingLastPathComponent().appendingPathComponent("trips.json")}
    var body:some View {
        Form{
            if !saved.isEmpty {
                Section("이 기기에 저장한 여행"){
                    ForEach(saved){p in
                        Button{plan=p;city=p.city;days=p.days;date=p.start;preferences=p.notes;spots="";message="";writer.text=""}label:{
                            HStack{Text(p.city);Spacer();Text(dayLabel(p.start)+" · \(p.days)일").font(.footnote)}
                        }.swipeActions{Button("삭제",role:.destructive){deleting=p}}
                    }
                }
            }
            Section{
                TextField("목적지",text:$city)
                DatePicker("출발일",selection:$date,displayedComponents:.date)
                Stepper("여행 기간 \(days)일",value:$days,in:1...14)
                TextField("취향 · 여유롭게, 아이와, 바다 산책",text:$preferences,axis:.vertical)
                TextField("가고 싶은 곳을 쉼표로 구분",text:$spots,axis:.vertical).lineLimit(2...6)
                Button("카나나에게 장소 추천받기",systemImage:"pawprint"){
                    writer.write(city+" 여행, "+preferences+" 조건에 맞는 실제 명소 "+String(min(9,days*3))+"곳의 이름만 이동 순서대로 쉼표로 구분해 줘. 가격, 운영 정보는 쓰지 마.")
                }.disabled(city.clean.isEmpty || writer.busy)
                WriterStatus(writer:writer)
                if !writer.text.isEmpty{
                    TextField("추천 후보",text:$writer.text,axis:.vertical).lineLimit(2...10)
                    Button("후보를 방문 목록에 넣기"){spots=writer.text;writer.text=""}
                }
                Button("일정표 만들기",systemImage:"calendar.badge.plus"){create()}.disabled(city.clean.isEmpty || writer.busy)
            }header:{Text("여행 조건")}footer:{Text("‘여유’나 ‘아이와’를 넣으면 하루 두 곳으로 줄여요. 장소·이동 시간·휴무는 예약 전 확인하세요. 시각은 아이폰의 시간대 기준입니다.")}
            if !message.isEmpty {Section{Text(message).font(.footnote)}}
            if let p=plan {
                Section{
                    Button("이 기기에 일정 저장",systemImage:"square.and.arrow.down"){persist(p)}.disabled(!canSave)
                    SendDraft(text:p.summary,next:$next)
                    LocalCopy(text:p.summary)
                }header:{Text(p.city+" · "+String(p.days)+"일 일정표")}
                ForEach(0..<p.days,id:\.self){day in
                    Section("\(day+1)일차"){
                        ForEach(p.stops.indices.filter{p.stops[$0].day==day},id:\.self){index in
                            stopRow(p,index)
                        }
                    }
                }
            }
        }
        .onAppear{setup()}.onDisappear{writer.task?.cancel()}
        .sheet(item:$editing){item in
            Editor(store:events,event:item.event){action in
                editing=nil;message=action == .saved ? "캘린더에 저장했어요.":"캘린더에 추가하지 않았어요."
            }.ignoresSafeArea()
        }
        .confirmationDialog("이 여행을 기기에서 지울까요?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){p in
            Button("여행 삭제",role:.destructive){
                do{try write(saved.filter{$0.id != p.id});if plan?.id==p.id{plan=nil};message="여행을 삭제했어요. 캘린더에 저장한 일정은 유지됩니다."}catch{message="삭제하지 못했어요."}
            }
        }
    }
    func setup(){
        guard !ready else{return};ready=true
        city=TripPlan.destination(request.text);days=TripPlan.length(request.text)
        date=EventPlan.day(request.text) ?? Date()
        preferences=profile.travel
        if request.text.has("아이와","여유","천천히"){preferences+=" 여유롭게"}
        do{
            if FileManager.default.fileExists(atPath:file.path) {
                saved=try JSONDecoder().decode([TripPlan].self,from:Data(contentsOf:file))
                guard saved.allSatisfy({(1...14).contains($0.days) && $0.stops.count<=42}) else{saved=[];throw PetProblem.invalid}
            }
            canSave=true
        }catch{message="저장된 일정을 읽을 수 없어 덮어쓰지 않습니다."}
    }
    func create(){
        guard city.count<=50,preferences.count<=140,spots.count<=2000,!LifeRequest.guarded(city+" "+preferences+" "+spots) else{message="여행 조건을 짧게 입력하고 민감한 번호를 제외해 주세요.";return}
        let list=spots.components(separatedBy:CharacterSet(charactersIn:",，\n")).map{$0.clean}.filter{!$0.isEmpty}
        let result=TripPlan.make(city.clean,days,date,preferences,list)
        guard list.count<=result.stops.count else{message="장소가 \(list.count)개입니다. 일정을 늘리거나 \(result.stops.count)개 이내로 골라 주세요.";return}
        plan=result;message="초안이에요. 아래에서 장소를 수정하고 저장할 수 있어요."
    }
    func stopRow(_ p:TripPlan,_ i:Int)->some View {
        let stop=p.stops[i]
        return VStack(alignment:.leading,spacing:6){
            if let d=p.date(stop){
                Text(dayLabel(d)+"  "+clock(d)).font(.caption.bold()).foregroundStyle(Color.clay)
                TextField("장소",text:Binding(get:{stop.title},set:{v in
                    if plan?.id==p.id,plan?.stops.indices.contains(i)==true {plan?.stops[i].title=String(v.prefix(100))}
                }))
                Button("캘린더에서 확인",systemImage:"calendar"){
                    let e=EKEvent(eventStore:events);e.title=stop.title;e.location=p.city+" "+stop.title
                    e.startDate=d;e.endDate=d.addingTimeInterval(5400)
                    editing=SelectionEvent(event:e)
                }.buttonStyle(.borderless).disabled(stop.title.clean.isEmpty)
                ExternalLink(title:"네이버지도에서 장소 검색",url:WebAction.map(p.city+" "+stop.title).url).buttonStyle(.borderless)
            }
        }.font(.subheadline)
    }
    func persist(_ p:TripPlan){
        guard !p.stops.contains(where:{$0.title.clean.isEmpty || LifeRequest.guarded($0.title)}) else{message="장소 입력을 확인하세요.";return}
        do{try write([p]+saved.filter{$0.id != p.id});message="이 아이폰에 저장했어요."}
        catch{message="저장하지 못했어요."}
    }
    func write(_ trips:[TripPlan])throws{
        var folder=file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var flags=URLResourceValues();flags.isExcludedFromBackup=true;try folder.setResourceValues(flags)
        try JSONEncoder().encode(trips).write(to:file,options:[.atomic,.completeFileProtection])
        saved=trips
    }
}
