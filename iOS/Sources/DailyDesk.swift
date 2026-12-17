import SwiftUI

@MainActor final class DailyModel:ObservableObject {
    static let shared=DailyModel()
    @Published private(set) var book=ServiceBook()
    @Published var notice=""
    private var loaded=false
    private let file=LocalHost.support.appendingPathComponent("PetLocal/service-choices.json")
    func prepare(){
        guard !loaded else{return}
        do{book=try ServiceBook.read(file);loaded=true;notice=""}
        catch{notice="저장한 표현을 읽을 수 없어요. 잠금 해제 후 다시 열어 주세요."}
    }
    func change(_ modify:(inout ServiceBook)throws->Void)throws{
        prepare()
        guard loaded else{throw PetProblem.storage}
        var candidate=book
        try modify(&candidate)
        try candidate.write(file)
        book=candidate
    }
}
extension ServiceKind {
    var artwork:String {
        switch self{
        case .kakao:return "ServiceKakao.jpg"
        case .naver:return "ServiceNaver.jpg"
        case .gov:return "ServiceGovernment.jpg"
        case .train:return "ServiceRail.jpg"
        case .market:return "ServiceKarrot.jpg"
        case .coupang:return "ServiceCoupang.jpg"
        }
    }
    static func owner(_ url:URL?) -> ServiceKind?{
        guard let host=url?.host?.lowercased() else{return nil}
        let domains:[(String,ServiceKind)]=[("naver.com",.naver),("naver.me",.naver),("daangn.com",.market),("korail.com",.train),("gov.kr",.gov),("coupang.com",.coupang)]
        return domains.first{host==$0.0 || host.hasSuffix("."+$0.0)}?.1
    }
    private var original:UIImage? {UIImage(named:artwork,in:.main,compatibleWith:nil)}
    func badge(_ size:CGFloat=36)->some View {
        let photo=original.map{Image(uiImage:$0)} ?? Image(systemName:symbol)
        return photo.renderingMode(.original).resizable().scaledToFit()
            .frame(width:size,height:size)
            .clipShape(RoundedRectangle(cornerRadius:size*0.225,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:size*0.225,style:.continuous).stroke(.black.opacity(0.09),lineWidth:0.6))
            .accessibilityHidden(true)
    }
    var menuArtwork:Image{
        let thumb=original?.preparingThumbnail(of:CGSize(width:72,height:72))
        if let cg=thumb?.cgImage {return Image(uiImage:UIImage(cgImage:cg,scale:3,orientation:.up)).renderingMode(.original)}
        return Image(systemName:symbol)
    }
}
struct DailyLauncher:View {
    @ObservedObject var s:Session
    @ObservedObject var personal=DailyModel.shared
    @Environment(\.dynamicTypeSize) var typeSize
    var body:some View{
        VStack(spacing:12){
            HStack{
                Label("자주 쓰는 앱",systemImage:"square.grid.2x2").font(.headline)
                Spacer()
                Button("내 표현 가르치기"){s.lessons=true}.font(.subheadline.weight(.medium)).foregroundStyle(Color.clay)
                    .frame(minHeight:44).accessibilityIdentifier("teachService")
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:typeSize.isAccessibilitySize ? 2 : (typeSize >= .xxLarge ? 3 : 6)),spacing:12){
                ForEach(ServiceKind.allCases){kind in
                    Button{s.service=ServiceRequest(kind:kind,input:"")}label:{
                        VStack(spacing:7){
                            kind.badge(47).shadow(color:.black.opacity(0.055),radius:2,y:1)
                            Text(kind.rawValue).font(.caption.weight(.medium)).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.82)
                        }.frame(maxWidth:.infinity,minHeight:72).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(kind.rawValue)
                        .accessibilityHint(kind == .train ? "코레일 플러스 예매 준비":"서비스 열기 전 확인")
                        .accessibilityIdentifier("daily-"+kind.rawValue)
                }
            }
            if !personal.book.lessons.isEmpty {
                ScrollView(.horizontal,showsIndicators:false){
                    HStack{
                        ForEach(personal.book.lessons.suffix(6).reversed()){item in
                            Button{s.service=ServiceRequest(kind:item.kind,input:item.phrase,example:item)}label:{
                                HStack{item.kind.badge(23);Text(item.phrase).lineLimit(1).privacySensitive()}
                                    .padding(.horizontal,12).frame(minHeight:44).background(Color.oatmeal,in:Capsule())
                            }.accessibilityIdentifier("trained-"+item.phrase)
                        }
                    }
                }
            }
        }.disabled(s.busy).onAppear{personal.prepare()}
    }
}
struct TeachService:View{
    @ObservedObject var model=DailyModel.shared
    @Environment(\.dismiss) var dismiss
    @State var phrase=""
    @State var kind=ServiceKind.kakao
    @State var value=""
    @State var test=""
    @State var delete:PersonalExample?
    @State var message=""
    @State var replacing=false
    @State var editingID:UUID?
    @State var clear=false
    private var current:PersonalExample? {model.book.lessons.first{ServiceBook.normalize($0.phrase)==ServiceBook.normalize(phrase)}}
    var body:some View {
        NavigationStack{
            Form{
                Section{
                    Picker("연결할 앱",selection:$kind){
                        ForEach(ServiceKind.allCases){app in Label{Text(app.rawValue)}icon:{app.menuArtwork}.tag(app)}
                    }.accessibilityIdentifier("learnKind")
                    TextField("내가 하는 말 · "+kind.example,text:$phrase).accessibilityIdentifier("learnPhrase")
                    TextField("준비할 내용 · "+kind.sampleInput,text:$value,axis:.vertical).lineLimit(1...4).accessibilityIdentifier("learnValue")
                    Button("이 예시 채우기"){phrase=kind.example;value=kind.sampleInput;editingID=nil;message=""}
                    Button("내 표현으로 저장"){
                        if current != nil && current?.id != editingID {replacing=true}
                        else{save()}
                    }.disabled(phrase.clean.isEmpty).accessibilityIdentifier("saveLesson")
                    if !message.isEmpty {Text(message).font(.footnote)}
                    if !model.notice.isEmpty{Text(model.notice).font(.footnote)}
                }header:{Text("이렇게 말하면 이 앱을 추천해 줘")}footer:{
                    Text("내가 저장한 표현과 준비할 내용만 기기에 보관해요. 비슷하게 말해도 앱을 추천하고, 열거나 보내기 전에는 확인합니다. 인증·결제 정보는 넣지 마세요.")
                }
                Section("직접 시험하기"){
                    TextField("다른 말로 부탁해 보세요",text:$test).accessibilityIdentifier("tryLesson")
                    if !test.clean.isEmpty {
                        if let r=model.book.suggest(test){
                            HStack{r.kind.badge(25);Text(r.kind.rawValue+(r.example == nil ? " · 앱 이름 인식":" · 내 표현으로 추천")).accessibilityIdentifier("tryResult")}
                        }else{Text("확신하기 어려워요. 앱 이름을 말하거나 표현을 가르쳐 주세요.").accessibilityIdentifier("tryUnknown")}
                    }
                }
                if !model.book.lessons.isEmpty{
                    Section("저장한 표현 \(model.book.lessons.count)개"){
                        ForEach(model.book.lessons.reversed()){row in
                            HStack{
                                Button{
                                    kind=row.kind;phrase=row.phrase;value=row.value;editingID=row.id;message="위에서 내용을 고쳐 저장하세요."
                                }label:{
                                    HStack{
                                        row.kind.badge()
                                        VStack(alignment:.leading){
                                            Text(row.phrase).font(.headline)
                                            Text(row.kind.rawValue+(row.value.isEmpty ? "":" · "+row.value)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                        }.privacySensitive()
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                Button(role:.destructive){delete=row}label:{Image(systemName:"trash").frame(width:44,height:44)}.buttonStyle(.borderless).accessibilityLabel("이 표현 삭제")
                            }
                        }
                        Button("학습한 표현 모두 지우기",role:.destructive){clear=true}
                    }
                }
            }.navigationTitle("내 표현 가르치기").navigationBarTitleDisplayMode(.inline).toolbar{Button("완료"){dismiss()}}
            .scrollDismissesKeyboard(.interactively).autocorrectionDisabled().task{model.prepare()}
            .confirmationDialog("같은 표현의 연결을 바꿀까요?",isPresented:$replacing,titleVisibility:.visible){Button("바꾸기"){save()}}
            .confirmationDialog("표현을 지울까요?",isPresented:Binding(get:{delete != nil},set:{if !$0{delete=nil}}),presenting:delete){row in
                Button("삭제",role:.destructive){remove(row)}
            }
            .confirmationDialog("이 기기에서 배운 표현을 모두 지울까요?",isPresented:$clear,titleVisibility:.visible){Button("모두 삭제",role:.destructive){remove(nil)}}
        }.preferredColorScheme(.light).tint(Color.clay)
    }
    func save(){
        do{
            try model.change{book in
                if let id=editingID {book.lessons.removeAll{$0.id==id}}
                try book.teach(phrase.clean,kind:kind,value:value.clean)
            }
            message="‘\(phrase.clean)’을 \(kind.rawValue)에 연결했어요."
            test=phrase.clean+" 부탁해";editingID=nil;phrase="";value=""
        }catch{message="다른 앱 이름이나 개인 번호는 빼고 표현 2~60자, 준비 내용 120자 이내로 적어 주세요."}
    }
    func remove(_ row:PersonalExample?){
        do{try model.change{b in
            if let row {b.lessons.removeAll{$0.id==row.id}}else{b.lessons=[]}
        };message="학습한 연결을 지웠어요.";phrase="";value="";editingID=nil;test=""}
        catch{message=error.localizedDescription}
    }
}
struct ServiceDesk:View {
    let request:ServiceRequest
    @Environment(\.dismiss) var dismiss
    @ObservedObject var model=DailyModel.shared
    @State var shortcutName=""
    @State var message=""
    @State var shortcut=false
    @State var teach=false
    @State var expanded=false
    @State var initialized=false
    @State var shareValue=""
    @State var life:LifeRequest?
    @State var draft=""
    @State var gov=CivilService.other
    @State var train=TrainPlan("")
    @State var category=0
    @State var onlyAvailable=true
    @StateObject var writer=LocalWriter()
    var kind:ServiceKind {request.kind}
    var body:some View{
        NavigationStack{
            Form{
                Section {
                    HStack(spacing:12){
                        kind.badge(47)
                        Text(kind.hint).font(.subheadline).fixedSize(horizontal:false,vertical:true)
                    }
                    if !request.input.isEmpty{
                        Text(request.input).font(.footnote).foregroundStyle(.secondary).privacySensitive().textSelection(.enabled)
                    }
                    if let example=request.example {
                        Label("배운 표현 · "+example.phrase,systemImage:"sparkles").font(.caption.weight(.semibold))
                    }
                }
                switch kind{
                case .kakao:kakao
                case .gov:government
                case .train:rail
                case .market:market
                case .naver:search
                case .coupang:shopping
                }
                connections
            }.scrollContentBackground(.hidden).background(Color.paper).scrollDismissesKeyboard(.interactively)
            .navigationTitle(kind.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("닫기"){dismiss()}}
            .onAppear{setup()}.onDisappear{writer.task?.cancel()}
            .sheet(item:$life){r in LifePanel(request:r)}
            .sheet(isPresented:$shortcut){ShortcutRunner(text:shareValue,name:shortcutName.clean)}
            .sheet(isPresented:$teach){TeachService(phrase:request.example?.phrase ?? "",kind:kind,value:kind == .train ? (train.from.clean+"에서 "+train.to.clean+" "+String(train.people)+"명"):prepared)}
        }.tint(Color.clay).preferredColorScheme(.light).autocorrectionDisabled()
    }
    var prepared:String {
        switch kind{
        case .kakao:return writer.text.clean
        case .gov:return gov == .other ? draft.clean:gov.rawValue
        case .train:return train.details
        default:return draft.clean
        }
    }
    var connections:some View{
        Section {
            Button("내 표현으로 가르치기",systemImage:"sparkles"){teach=true}
            DisclosureGroup("내 Apple 단축어 연결",isExpanded:$expanded){
                Text("단축어 앱에서 ‘앱 열기’ 또는 해당 앱의 동작을 만들어 이름을 적으세요. 전달할 글은 다음 화면에서 따로 선택해요.").font(.footnote)
                TextField("내 단축어 이름",text:$shortcutName)
                Button(shortcutName.clean.isEmpty ? "연결 지우기":"이 기기에 이름 저장"){
                    do{
                        let name=shortcutName.clean
                        guard name.isEmpty || ServiceLinks.safe(name) else{throw PetProblem.invalid}
                        try model.change{$0.shortcuts[kind.rawValue]=name.isEmpty ? nil:name}
                        message=name.isEmpty ? "연결을 지웠어요.":"다음에 이 이름을 불러옵니다."
                    }catch{message="저장할 이름을 확인해 주세요."}
                }
                if !message.isEmpty{Text(message).font(.footnote)}
            }
            if !shortcutName.clean.isEmpty {
                Button("단축어 실행 전 확인",systemImage:"play.circle"){shareValue=prepared;shortcut=true}
            }
        }footer:{Text("다른 앱의 내부 기록은 읽지 않아요. 직접 누른 서비스 또는 단축어에만 필요한 내용을 전달합니다.")}
    }
    func setup(){
        guard !initialized else{return}
        initialized=true;model.prepare()
        shortcutName=model.book.shortcuts[kind.rawValue] ?? ""
        draft=request.seed
        switch kind{
        case .kakao:
            writer.text=draft
            draft=request.example?.value ?? request.input
        case .gov:
            gov=CivilService.detect(draft) ?? .other
            if gov == .other {draft=draft.sub(#"정부\s*24(?:에서|로)?|민원24"#).clean}
        case .train:
            train=TrainPlan(draft)
            if request.example != nil {
                let recent=TrainPlan(request.input)
                if recent.hasDay || recent.hasTime {train.date=recent.date;train.hasDay=recent.hasDay;train.hasTime=recent.hasTime}
            }
        case .naver:
            if draft.has("뉴스","블로그","쇼핑","지도"){
                category=draft.contains("뉴스") ? 1:draft.contains("블로그") ? 2:draft.contains("쇼핑") ? 3:4
                draft=draft.sub(#"^(뉴스|블로그|쇼핑|지도)(에서)?\s+"#).clean
            }
        case .market:
            draft=draft.sub(#"^(중고|판매 중인)\s+"#).clean
        case .coupang:break
        }
    }
    var kakao:some View{
        Group{
            Section("내가 전할 말"){
                TextField("요점이나 받은 메시지",text:$draft,axis:.vertical).lineLimit(2...6)
                ScanButton(title:"대화 캡처에서 읽기"){draft=$0}
                Button("카나나로 카톡 초안 쓰기",systemImage:"sparkles"){
                    let style=(try? LifeProfile.read().style) ?? "정중하게"
                    writer.write("아래 정보를 바탕으로 카카오톡에 보낼 짧은 글 한 개만 \(style) 작성해. 실제 전송했다는 말이나 새로운 사실은 넣지 마.\n"+draft)
                }.disabled(draft.clean.isEmpty || writer.busy || SharedItem.sensitive(draft))
                Button("그대로 쓰기"){writer.text=draft}.disabled(draft.clean.isEmpty || writer.busy)
                WriterStatus(writer:writer)
            }
            Section{
                TextField("보낼 문장",text:$writer.text,axis:.vertical).lineLimit(3...10).accessibilityIdentifier("talkBody")
                ShareLink(item:writer.text){Label("공유창에서 카카오톡 선택",systemImage:"square.and.arrow.up")}
                    .disabled(writer.busy || writer.text.clean.isEmpty || SharedItem.sensitive(writer.text) || LifeRequest.guarded(writer.text)).accessibilityIdentifier("talkShare")
                if !writer.text.isEmpty && !SharedItem.sensitive(writer.text){Button("이 기기에 글 복사",systemImage:"doc.on.doc"){copy(writer.text)}}
                if !message.isEmpty {Text(message).font(.caption)}
            }header:{Text("받는 사람은 공유창에서 선택")}footer:{Text("목록에 없으면 카카오톡 설치와 공유창의 더 보기를 확인하세요. 글을 복사해 직접 붙여 넣을 수도 있어요.")}
        }
    }
    func copy(_ text:String){
        guard !SharedItem.sensitive(text),!LifeRequest.guarded(text) else{message="민감한 정보를 제외해 주세요.";return}
        UIPasteboard.general.setItems([["public.utf8-plain-text":text]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
        message="이 기기에 2분간 복사했어요."
    }
    var government:some View{
        Section {
            Picker("민원 선택",selection:$gov){
                ForEach(CivilService.allCases){service in Text(service.rawValue).tag(service)}
            }.accessibilityIdentifier("civilPicker")
            if gov == .other {
                TextField("민원 이름만 입력",text:$draft)
                Button("검색할 민원명 복사"){copy(draft)}.disabled(!ServiceLinks.safe(draft))
                if !message.isEmpty{Text(message).font(.footnote)}
            }
            ExternalLink(title:gov == .other ? "정부24 통합검색 열기":"정부24에서 "+gov.rawValue+" 안내 보기",url:gov.url)
        }header:{Text("공식 민원 안내")}footer:{Text(gov == .other ? "정부24 검색창에 민원명을 붙여 넣으세요. 주민번호나 주소를 적지 마세요.":"선택한 민원 안내 코드만 전달합니다. 주민번호·인증서·신청서 정보는 입력하지 마세요.")}
    }
    var rail:some View{
        Group{
            Section("승차 조건"){
                TextField("출발역",text:$train.from).accessibilityIdentifier("railFrom")
                TextField("도착역",text:$train.to).accessibilityIdentifier("railTo")
                Button("출발·도착 바꾸기",systemImage:"arrow.up.arrow.down"){let from=train.from;train.from=train.to;train.to=from}
                Toggle("날짜 지정",isOn:$train.hasDay)
                if train.hasDay {DatePicker("출발일",selection:$train.date,displayedComponents:.date)}
                Toggle("시각 지정",isOn:$train.hasTime)
                if train.hasTime {DatePicker("출발 시각",selection:$train.date,displayedComponents:.hourAndMinute)}
                Stepper("인원 \(train.people)명",value:$train.people,in:1...99)
                if !train.parsedCount && train.people==1 {Text("인원 미지정 시 기본 1명입니다. 어린이 등 승객 구분은 코레일에서 선택하세요.").font(.caption).foregroundStyle(.secondary)}
            }
            Section{
                Text(train.details).accessibilityIdentifier("railSummary")
                LocalCopy(text:train.details)
                ExternalLink(title:"코레일 승차권 예매 화면 열기",url:ServiceLinks.rail)
            }header:{Text("예매 전 확인")}footer:{Text("승차권과 좌석을 조회하거나 확보한 상태가 아닙니다. 공식 예매 화면에서 구간·날짜·시각·인원·승객 구분을 확인하고 직접 선택하세요.")}
        }
    }
    var market:some View{
        Group{
            Section{
                SearchEntry("상품 검색어",text:$draft,id:"marketQuery")
                Toggle("판매 중인 상품만",isOn:$onlyAvailable)
                ExternalLink(title:"당근에서 중고 물품 검색",url:ServiceLinks.market(draft,onlyAvailable:onlyAvailable))
            }header:{Text("동네 중고거래")}footer:{Text("검색어와 판매 중 조건만 보내요. 동네는 당근에서 확인하세요.")}
            Section("판매자에게 문의하기"){
                Button("거래 가능 여부 묻기"){
                    writer.text="안녕하세요. "+draft.clean+" 아직 거래할 수 있을까요?"
                }.disabled(!ServiceLinks.safe(draft))
                TextField("문의할 내용",text:$writer.text,axis:.vertical).lineLimit(2...6)
                LocalCopy(text:writer.text)
                Text("상대방을 확인하고 당근 채팅에 붙여 넣으세요.").font(.footnote)
            }
        }
    }
    var search:some View{
        let modes=["통합","뉴스","블로그","쇼핑","지도"]
        let q="네이버 "+modes[category]+" "+draft+" 검색해줘"
        let endpoint:URL?=category==0 ? WebAction.search(draft).url:JobType.naver(q,original:q+" "+request.input)?.1
        return Section{
            Picker("검색 종류",selection:$category){ForEach(modes.indices,id:\.self){i in Text(modes[i]).tag(i)}}
            SearchEntry("네이버 검색어",text:$draft,id:"naverQuery")
            ExternalLink(title:"네이버 "+modes[category]+" 검색 열기",url:ServiceLinks.safe(draft) ? endpoint:nil)
            Button("여러 판매처 가격 비교"){life=LifeRequest(.shop,draft)}.disabled(!ServiceLinks.safe(draft))
            Button("네이버 플레이스 리뷰 쓰기"){life=LifeRequest(.review,"네이버 리뷰")}
        }footer:{Text("검색어만 확인하고 열어 주세요. 지도는 브라우저에서 로딩이 늦을 수 있어요.")}
    }
    var shopping:some View {
        Section{
            SearchEntry("쿠팡 상품명·규격",text:$draft,id:"shopQuery")
            ExternalLink(title:"쿠팡에서 상품 검색",url:ServiceLinks.safe(draft) ? WebAction.coupang(draft).url:nil)
            ExternalLink(title:"네이버 쇼핑에서 가격 비교",url:ServiceLinks.safe(draft) ? WebAction.prices(draft).url:nil)
            Button("네이버·쿠팡·G마켓 가격 비교"){life=LifeRequest(.shop,draft)}.disabled(!ServiceLinks.safe(draft))
            Button("구매 후기 쓰기"){life=LifeRequest(.review,"쿠팡 리뷰")}
        }footer:{Text("비교표에서는 같은 규격 상품의 수량과 실제 배송비를 직접 확인하세요.")}
    }
}
