import SwiftUI
import UniformTypeIdentifiers
import EventKit
import SafariServices

extension Color {
    static let paper=Color(red:0.987,green:0.982,blue:0.971)
    static let clay=Color(red:0.69,green:0.29,blue:0.16)
    static let ink=Color(red:0.20,green:0.18,blue:0.16)
    static let oatmeal=Color(red:0.946,green:0.927,blue:0.90)
}
struct Portrait:View {
    let pet:Friend
    var width:CGFloat=44
    static let photos:[UIImage] = {
        guard let sheet=UIImage(named:"Friends")?.cgImage else{return []}
        let cells=[CGRect(x:32,y:72,width:494,height:382),CGRect(x:559,y:109,width:416,height:344),CGRect(x:1034,y:64,width:454,height:389),CGRect(x:48,y:518,width:442,height:437),CGRect(x:535,y:570,width:464,height:384),CGRect(x:1030,y:564,width:448,height:391)]
        return cells.map{rect in sheet.cropping(to:rect).map{UIImage(cgImage:$0)} ?? UIImage()}
    }()
    var body:some View {
        Group {
            if Self.photos.indices.contains(pet.id){Image(uiImage:Self.photos[pet.id]).resizable().scaledToFit().blendMode(.multiply)}
            else {Image(systemName:"pawprint.fill")}
        }.frame(width:width,height:width*0.92).accessibilityLabel(pet.animal)
    }
}
struct WebPage:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->SFSafariViewController {SFSafariViewController(url:url)}
    func updateUIViewController(_ ui:SFSafariViewController,context:Context){}
}
struct Site:Identifiable {let id=UUID();let url:URL}
struct AssistantView:View {
    @StateObject var s=Session()
    @ObservedObject private var habits=HabitController.shared
    @ObservedObject var inbox=InboxCenter.shared
    @ObservedObject var pocket=PocketAssistant.shared
    @StateObject var voice=Dictation()
    @ObservedObject var incoming=PetInput.shared
    @Environment(\.scenePhase) var phase
    @ObservedObject private var energy=DeviceEnergy.shared
    @AppStorage("agentSuggestions") var agentSuggestions=true
    @State var page:Site?
    @State var quickDesk=false
    @State var dubuTask:DubuTask?
    @State var importer=false
    @State var editingNote:Note?
    @State var deleting:Note?
    @State var undo:String?
    @State var pendingEvent:EKEvent?
    @FocusState var focused:Bool
    let actions=[("일정","calendar","내일 오후 3시 회의 등록"),("날씨","cloud.sun","내일 서울 날씨"),("검색","magnifyingglass","네이버에서 경주 여행 검색해줘"),("글쓰기","pencil","감사 인사 문구 써줘"),("계산","plus.forwardslash.minus","48000원 3명이 나눠줘"),("단축어","square.stack.3d.up","단축어 만들어줘"),("기억","heart","기억 목록")]
    var body:some View {
        VStack(spacing:0) {
            header.fullScreenCover(isPresented:$quickDesk){DubuHome()}
            if energy.paused {
                Label("기기가 식을 때까지 대화 생성은 쉬어요. 계산과 일정은 계속 쓸 수 있어요.",systemImage:"thermometer.high")
                    .font(.footnote).foregroundStyle(Color.clay).padding(.horizontal,18).padding(.vertical,6)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:20){
                        if s.lines.isEmpty {welcome.disabled(!s.historyReady && s.qaID==nil).id("welcome")}
                        ForEach(s.lines){row in chat(row)}
                        Color.clear.frame(height:2).id("end")
                    }.padding(.horizontal,18).padding(.top,18)
                }.scrollDismissesKeyboard(.interactively)
                .id(s.chatID)
                .defaultScrollAnchor(s.lines.isEmpty ? .top:.bottom)
                .onChange(of:s.chatID){_,_ in
                    if s.lines.isEmpty {reader.scrollTo("welcome",anchor:.top)}
                    else {reader.scrollTo("end",anchor:.bottom)}
                }
                .onChange(of:s.lines.last?.text){_,value in
                    if value != nil {reader.scrollTo("end",anchor:.bottom)}
                }
                .onTapGesture{focused=false}
            }
            if !s.historyNotice.isEmpty {Text(s.historyNotice).font(.footnote).foregroundStyle(.red).padding(6)}
            if !s.info.isEmpty && !s.showSettings {Text(s.info).font(.footnote).padding(6)}
            if !voice.message.isEmpty {Text(voice.message).font(.footnote).padding(6)}
            if let end=pocket.timers.values.min(){
                TimelineView(.periodic(from:.now,by:1)){tick in
                    if end>tick.date {
                        Button{s.showCuts=true}label:{HStack{Image(systemName:"timer");Text(end,style:.timer).monospacedDigit();Text("타이머 관리")}.font(.footnote.bold()).foregroundStyle(Color.clay).padding(.horizontal,18).frame(minHeight:44)}
                    }
                }
            }
            if pocket.previousLight != nil {Button("이전 밝기로 복원"){pocket.restoreBrightness()}.font(.footnote).padding(6)}
            if !pocket.alert.isEmpty {Text(pocket.alert).font(.caption)}
            if !focused {suggestions.disabled(!s.historyReady)}
            composer.disabled(!s.historyReady)
        }
        .background(Color.paper.ignoresSafeArea()).foregroundStyle(Color.ink).tint(Color.clay).preferredColorScheme(.light)
        .onAppear{energy.refresh();PrivacyGate.shared.refresh(phase)}
        .task{if s.qaID==nil {await pocket.start();inbox.refresh()};await s.boot();receive();receiveReminder()}
        .onChange(of:pocket.pending){_,_ in receiveReminder()}
        .onChange(of:s.chatID){_,_ in focused=false}
        .onChange(of:s.busy){_,busy in if !busy{receiveReminder()}}
        .onChange(of:s.historyReady){_,ready in if ready {receive();receiveReminder()}}
        .onChange(of:incoming.pending){_,_ in receive()}
        .onChange(of:phase){_,v in
            PrivacyGate.shared.refresh(v)
            if v == .background {
                InferenceControl.shared.setBackground(true)
                voice.stop()
                s.persistConversation()
                s.releaseMemory()
            } else if v == .active {
                energy.refresh()
                InferenceControl.shared.setBackground(false)
                if s.qaID==nil {
                    s.loadConversation()
                    s.retryNotes()
                    Task{await pocket.start();inbox.refresh();receiveReminder()}
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:ProcessInfo.thermalStateDidChangeNotification).receive(on:RunLoop.main)){_ in
            energy.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for:UIDevice.batteryLevelDidChangeNotification).receive(on:RunLoop.main)){_ in energy.refresh()}
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange).receive(on:RunLoop.main)){_ in energy.refresh()}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in
            InferenceControl.shared.interrupt()
            s.releaseMemory()
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataDidBecomeAvailableNotification)){_ in
            s.loadConversation();s.retryNotes()
            if s.qaID==nil{habits.refresh()}
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)){_ in
            if s.qaID==nil{habits.refresh()}
        }
        .sheet(isPresented:$s.showWorkInbox,onDismiss:{
            if let plan=s.continueAfterInbox {s.continueAfterInbox=nil;s.selectedWork=plan}
        }){WorkInbox(s:s)}
        .sheet(isPresented:$s.showInstructions){GettingStarted(s:s)}
        .sheet(item:$s.relay){RelayDesk(source:$0.text)}
        .sheet(item:$s.selectedWork){plan in AgentDesk(s:s,plan:plan)}
        .sheet(isPresented:$s.showHistory){ConversationList(s:s)}
        .sheet(item:$s.service){selection in ServiceDesk(request:selection)}
        .sheet(isPresented:$s.lessons){TeachService()}
        .sheet(isPresented:$s.showOmni){OmniDesk(session:s)}
        .sheet(isPresented:$inbox.visible){AppInbox()}
        .sheet(item:$s.life){r in LifePanel(request:r)}
        .sheet(isPresented:$s.showPets){petSheet}
        .sheet(isPresented:$s.showSettings){settings}
        .sheet(isPresented:$s.showNotes){memories}
        .sheet(isPresented:$s.showLearning,onDismiss:{
            if s.openRoutinesAfterLearning{s.openRoutinesAfterLearning=false;s.showCuts=true}
        }){HabitLibrary(s:s)}
        .sheet(item:$s.teaching){item in
            RoutineEditor(routine:item.routine,learnAs:item.cue,sourceID:item.sourceID){s.append("수정한 동작을 이 아이폰에 기억했어요. 다음부터 해당 이름으로 불러 주세요.")}
        }
        .sheet(isPresented:$s.showCuts){RoutineLibrary(s:s)}
        .sheet(isPresented:$s.showTasks){PetTasks()}
        .sheet(item:$s.plan){r in RoutineEditor(routine:r){s.append("저장했어요. 자주 하는 일에서 확인하세요.")}}
        .sheet(item:$page){WebPage(url:$0.url).ignoresSafeArea()}
        .sheet(isPresented:$s.showList,onDismiss:{if let e=pendingEvent{s.editing=SelectionEvent(event:e);pendingEvent=nil};s.events=[]}){agenda}
        .sheet(item:$s.editing){item in
            Editor(store:s.store,event:item.event){result in
                s.editing=nil
                s.append(result == .saved ? "캘린더에 저장했어요." : (result == .deleted ? "일정을 삭제했어요." : "변경하지 않았어요."))
            }.ignoresSafeArea()
        }

    }
    func receiveReminder(){
        guard s.historyReady,!s.busy,s.qaID==nil,let id=pocket.pending else{return}
        pocket.pending=nil
        if let entry=pocket.book.routines.first(where:{$0.id==id}){
            s.lines.append(Line(text:"확인할 시간이에요.",pet:s.pet,actions:[.plan(entry)]))
            s.persistConversation()
        }else{s.info=PetProblem.missing.localizedDescription}
    }
    func receive(){
        guard s.historyReady,s.qaID==nil,!incoming.pending.isEmpty else{return}
        s.draft+=(s.draft.isEmpty ? "":"\n")+incoming.pending
        incoming.pending=""
    }
    var header:some View {
        HStack{
            Menu{
                Button("작업함",systemImage:"tray.full"){s.showWorkInbox=true}
                Button("사용법과 예시",systemImage:"questionmark.circle"){s.showInstructions=true}
                Button("내 표현 가르치기",systemImage:"sparkles"){s.lessons=true}
                Button("카나나 옴니",systemImage:"photo.on.rectangle.angled"){s.showOmni=true}.disabled(!s.historyReady)
                Button("앱 연결·공유함",systemImage:"tray"){inbox.refresh();inbox.visible=true}
                Button("내 펫 선택",systemImage:"pawprint"){s.showPets=true}
                Button("저장한 기억",systemImage:"heart"){s.showNotes=true}
                Button("내 할 일",systemImage:"checklist"){s.showTasks=true}
                Button("배운 일",systemImage:"sparkles"){s.showLearning=true}
                Button("자주 하는 일",systemImage:"square.stack.3d.up"){s.showCuts=true}
                ForEach(s.lines.compactMap(\.assignment).filter(\.pending)){pending in
                    Button("이어가기 · "+pending.title,systemImage:"arrow.turn.down.right"){s.selectedWork=pending}
                }
                Button("대화 기록",systemImage:"clock.arrow.circlepath"){s.listConversations();s.showHistory=true}
                Button("새 대화",systemImage:"square.and.pencil"){s.newConversation()}
            } label:{Image(systemName:"line.3.horizontal").frame(width:44,height:44)}.accessibilityLabel("메뉴")
            Spacer()
            Button{ s.showPets=true }label:{
                HStack(spacing:7){Portrait(pet:s.pet,width:34);Text(s.pet.name+(s.pet == .fox ? "과 친구들":"와 친구들")).font(.headline);Image(systemName:"chevron.down").font(.caption)}
            }.accessibilityIdentifier("pets").frame(minHeight:44)
            Spacer()
            Button{focused=false;quickDesk=true} label:{Image(systemName:"sparkles").frame(width:44,height:44)}
            .accessibilityLabel("두부 AI 도구").accessibilityIdentifier("dubuMenu")
            Button{ s.listConversations();s.showHistory=true }label:{Image(systemName:"clock.arrow.circlepath").frame(width:44,height:44)}.accessibilityLabel("대화 기록").accessibilityIdentifier("history")
            Button{ s.showSettings=true }label:{Image(systemName:"gearshape").frame(width:44,height:44)}.accessibilityLabel("설정")
        }.font(.title3).padding(.horizontal,10).padding(.vertical,5).disabled(s.busy || voice.active)
    }
    var welcome:some View {
        VStack(spacing:12){
            Portrait(pet:s.pet,width:60)
            if !s.registry.hasQ8 && s.registry.active["chat"]==nil {
                Button("대화 모델 설치하기",systemImage:"arrow.down.circle"){s.showSettings=true}
                    .frame(minHeight:44).disabled(s.busy)
            }
            Text("안녕, 나는 "+s.pet.name+(s.pet == .fox ? "이에요":"예요")).font(.system(.title,design:.serif,weight:.semibold))
            Text("두부 AI · Powered by Kanana").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            DubuCards(dubuTask:$dubuTask).disabled(s.busy || voice.active)
                .fullScreenCover(item:$dubuTask){DubuDesk(kind:$0)}
            HStack(spacing:9){
                quickTool("가격 비교","cart","quickShop"){s.life=LifeRequest(.shop)}
                quickTool("작업함","tray.full","quickWork"){s.showWorkInbox=true}
                quickTool("사용법","questionmark.circle","quickHelp"){s.showInstructions=true}
            }
            Button{ s.showPets=true } label:{
                HStack(spacing:-4){ForEach(Friend.allCases.filter{$0 != s.pet}){f in Portrait(pet:f,width:34)};Text("내 펫 바꾸기").font(.footnote.weight(.medium)).padding(.leading,14)}
                    .frame(minHeight:44)
            }.disabled(s.busy)
            Button{ s.showOmni=true }label:{
                HStack(spacing:14){
                    Image(systemName:"photo.on.rectangle.angled").font(.title2)
                    VStack(alignment:.leading,spacing:4){
                        Text("사진과 목소리로 묻기").font(.headline)
                        Text("카나나 옴니 · 내 아이폰에서 분석").font(.caption)
                    }
                    Spacer();Image(systemName:"waveform")
                }.padding(16).foregroundStyle(.white).background(Color.clay,in:RoundedRectangle(cornerRadius:18))
            }.disabled(s.busy || voice.active).accessibilityIdentifier("openOmni")
            if s.qaID==nil && !inbox.items.isEmpty {InboxLauncher().disabled(s.busy || voice.active)}
            if s.qaID==nil {DailyLauncher(s:s).disabled(voice.active)}
            LifeLauncher(s:s)
            DailyDashboard(s:s)
            VStack(spacing:10){
                ForEach(["내일 부산 날씨랑 일정 알려줘","내일 오후 3시 회의 등록"],id:\.self){sample in
                    Button{ s.suggestText(sample,sendNow:true) }label:{
                        HStack{Text(sample).multilineTextAlignment(.leading);Spacer();Image(systemName:"arrow.up.right").foregroundStyle(Color.clay)}
                            .font(.subheadline).padding(15).background(.white,in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(Color.oatmeal))
                    }.disabled(s.busy || voice.active)
                }
            }.padding(.top,8)
            if s.busy {ProgressView(s.status).font(.footnote)}
        }.padding(.top,10)
    }
    private func quickTool(_ title:String,_ symbol:String,_ identifier:String,action:@escaping ()->Void)->some View {
        Button(action:action){
            VStack(spacing:6){Image(systemName:symbol).font(.title3);Text(title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.86)}
                .frame(maxWidth:.infinity,minHeight:62).background(.white,in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(Color.oatmeal))
        }.accessibilityIdentifier(identifier)
    }
    @ViewBuilder func chat(_ r:Line)->some View {
        if let pet=r.pet {
            HStack(alignment:.top,spacing:10){
                Portrait(pet:pet,width:38)
                VStack(alignment:.leading,spacing:10){
                    HStack(spacing:5){
                        Text(pet.name).font(.subheadline.bold())
                        ForEach(r.helpers){p in Portrait(pet:p,width:23);Text(p.name).font(.caption)}
                        if !r.helpers.isEmpty {Text("도움").foregroundStyle(.secondary).font(.caption)}
                    }
                    Text(r.text).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    if let work=r.assignment {
                        AgentCard(plan:work){s.selectedWork=work}.disabled(s.busy || voice.active)
                    }
                    if r.assignment==nil && !s.busy && !r.text.isEmpty && !SharedItem.sensitive(r.text) && !LifeRequest.guarded(r.text) {
                        Button{s.relay=RelayText(text:r.text)}label:{Label("다른 앱으로 전달",systemImage:"square.and.arrow.up").font(.footnote).frame(minHeight:44)}.accessibilityIdentifier("replyRelay")
                    }
                    ForEach(r.actions.indices,id:\.self){i in control(r.actions[i])}
                }
                Spacer(minLength:0)
            }.padding(.trailing,4)
        }else {
            HStack{Spacer(minLength:34);Text(r.text).textSelection(.enabled).padding(.vertical,12).padding(.horizontal,16).background(Color.oatmeal,in:RoundedRectangle(cornerRadius:20))}
        }
    }
    @ViewBuilder func control(_ a:ButtonKind)->some View {
        Group {
            switch a {
            case .date(let e):
                VStack(alignment:.leading,spacing:12){
                    Label("일정 미리보기",systemImage:"calendar").font(.footnote.bold()).foregroundStyle(Color.clay)
                    Text(e.title).font(.headline)
                    Text(dayLabel(e.date)+"  "+clock(e.date)+" · \(e.minutes)분").font(.subheadline)
                    if !e.detail.isEmpty {Text(e.detail).font(.footnote)}
                    Button("캘린더에서 확인·저장"){s.edit(e)}.buttonStyle(.borderedProminent).foregroundStyle(.white)
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(.white,in:RoundedRectangle(cornerRadius:18))
            case .list(let d):Button("일정 보기·수정"){Task{await s.list(d)}}.buttonStyle(.bordered)
            case .link(let url):Button(url.host=="map.naver.com" ? "네이버지도에서 검색 ↗" : (url.host=="search.shopping.naver.com" ? "네이버 쇼핑에서 검색 ↗":(url.query?.contains("m_news")==true ? "네이버 뉴스에서 검색 ↗":(url.query?.contains("m_blog")==true ? "네이버 블로그에서 검색 ↗":"네이버에서 검색 ↗")))){page=Site(url:url)}.buttonStyle(.bordered)
            case .service(let r):
                Button{s.service=r}label:{HStack{r.kind.badge(28);Text(r.kind.rawValue+" 준비하기")}}
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("openService")
            case .life(let r):Button(r.tool.rawValue+" 열기",systemImage:r.tool.icon){s.life=r}.buttonStyle(.borderedProminent)
            case .notes:Button("기억 관리"){s.showNotes=true}.buttonStyle(.bordered)
            case .tasks:Button("내 할 일"){s.showTasks=true}.buttonStyle(.bordered)
            case .learned(let id):LearnedPreview(id:id,s:s)
            case .learnedList:Button("배운 일 열기"){s.showLearning=true}.buttonStyle(.bordered)
            case .plan(let routine):RoutinePreview(routine:routine,s:s)
            case .shortcuts:Button("자주 하는 일"){s.showCuts=true}.buttonStyle(.bordered)
            }
        }.disabled(s.busy)
    }
    var suggestions:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:8){
                Button{s.showOmni=true}label:{Label("옴니",systemImage:"waveform").font(.subheadline.bold()).padding(.horizontal,14).frame(minHeight:44).foregroundStyle(.white).background(Color.clay,in:Capsule())}
                Menu{
                    Button("전체 작업함",systemImage:"tray.full"){s.showWorkInbox=true}
                    Button("바로 가격 비교",systemImage:"cart"){s.life=LifeRequest(.shop)}
                    Button("사용법과 예시",systemImage:"questionmark.circle"){s.showInstructions=true}
                    Button("기차 예매와 일정·공유",systemImage:"tram.fill"){s.suggestText("내일 오후 3시 서울에서 부산 KTX 2명 예매하고 일정에 넣고 가족에게 카톡으로 알려줘");focused=true}
                    Button("모임 정산과 카톡 초안",systemImage:"wonsign.circle"){s.suggestText("48,000원 3명이 나눠서 카톡으로 알려줘");focused=true}
                    Button("네이버·쿠팡·G마켓 비교 예시",systemImage:"cart"){s.suggestText("제주 삼다수 500ml 20개 가격 비교해줘");focused=true}
                    Button("날씨와 일정 브리핑",systemImage:"cloud.sun"){s.suggestText("내일 서울 날씨랑 일정 확인하고 카톡으로 알려줘");focused=true}
                    ForEach(s.lines.compactMap(\.assignment).filter(\.pending)){pending in
                        Button("이어가기 · "+pending.title,systemImage:"arrow.turn.down.right"){s.selectedWork=pending}
                    }
                }label:{Label("일 맡기기",systemImage:"checklist").font(.subheadline.bold()).padding(.horizontal,14).frame(minHeight:44).foregroundStyle(Color.clay).background(Color.oatmeal,in:Capsule())}
                .accessibilityIdentifier("delegate")
                if s.qaID==nil {
                    Button{s.showLearning=true}label:{
                        Label("배운 일",systemImage:"sparkles").font(.subheadline.bold()).padding(.horizontal,13).frame(minHeight:44)
                            .background(.white,in:Capsule()).overlay(Capsule().stroke(Color.oatmeal))
                    }.accessibilityIdentifier("habitLibrary")
                }
                Menu{
                    ForEach(ServiceKind.allCases){kind in Button{s.service=ServiceRequest(kind:kind,input:"")}label:{Label{Text(kind.rawValue)}icon:{kind.menuArtwork}}}
                    Button("내 표현 가르치기",systemImage:"sparkles"){s.lessons=true}
                }label:{Label("내 앱",systemImage:"square.grid.2x2").font(.subheadline.bold()).padding(.horizontal,14).frame(minHeight:44).background(Color.oatmeal,in:Capsule())}
                if agentSuggestions,let kind=s.favoriteService {
                    Button{s.service=ServiceRequest(kind:kind,input:"")}label:{
                        HStack{kind.badge(24);Text("이 시간에 자주 찾는 "+kind.rawValue)}
                          .font(.footnote.bold()).frame(minHeight:44)
                    }
                }
                if s.qaID==nil {InboxLauncher()}
                OpenLifeMenu(s:s)
                Button{s.showCuts=true}label:{Label("자주 하는 일",systemImage:"bolt.fill").font(.subheadline.bold()).padding(.horizontal,15).frame(minHeight:44).background(Color.clay,in:Capsule()).foregroundStyle(.white)}
                Button{s.showTasks=true}label:{Label("할 일",systemImage:"checklist").font(.subheadline).padding(.horizontal,13).frame(minHeight:44).background(.white,in:Capsule())}
                ForEach(actions.indices.filter{$0 != 5},id:\.self){i in
                    let a=actions[i]
                    Button{
                        if i==5 {s.showCuts=true}
                        else if i==6 {s.showNotes=true}
                        else {s.suggestText(a.2);focused=true}
                    }label:{Label(a.0,systemImage:a.1).font(.subheadline).padding(.horizontal,13).frame(minHeight:44).background(.white,in:Capsule()).overlay(Capsule().stroke(Color.oatmeal))}
                }
            }.padding(.horizontal,16).padding(.vertical,5)
        }.disabled(s.busy || voice.active)
    }
    var composer:some View {
        HStack(alignment:.bottom,spacing:5){
            Button{
                if voice.active {voice.stop()}
                else {let prefix=s.draft;Task{await voice.start{s.draft=prefix+$0}}}
            }label:{Image(systemName:voice.active ? "stop.circle.fill":"mic").font(.title3).foregroundStyle(Color.clay).frame(width:44,height:44)}.disabled(s.busy).accessibilityLabel(voice.active ? "듣기 중지":"음성 입력")
            TextField(voice.active ? "듣고 있어요…":"\(s.pet.name)에게 물어보기",text:$s.draft,axis:.vertical)
                .focused($focused)
                .task(id:focused,priority:.utility) {
                    if focused && !s.busy && s.qaID==nil {await Brain.shared.prepareForTyping()}
                }.lineLimit(1...5).padding(.vertical,12).accessibilityIdentifier("prompt")
            Button{
                if s.isGenerating {s.work?.cancel()}
                else {focused=false;voice.stop();s.send()}
            }label:{Image(systemName:s.isGenerating ? "stop.fill":"arrow.up").font(.headline).foregroundStyle(.white).frame(width:44,height:44).background(Color.clay,in:Circle())}
                .disabled(!s.isGenerating && (s.busy || s.draft.clean.isEmpty)).opacity(!s.isGenerating && s.draft.clean.isEmpty ? 0.5:1)
                .accessibilityLabel(s.isGenerating ? "답변 중지":"보내기")
        }.padding(6).background(.white,in:RoundedRectangle(cornerRadius:28)).overlay(RoundedRectangle(cornerRadius:28).stroke(Color.oatmeal)).padding(.horizontal,14).padding(.vertical,10)
    }
    var petSheet:some View {
        NavigationStack {
            ScrollView{
                Text("내 펫이 대화를 맡고, 필요한 친구를 불러요.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical,12)
                LazyVGrid(columns:[.init(.flexible()),.init(.flexible())],spacing:12){
                    ForEach(Friend.allCases){ pet in
                        Button{s.choose(pet)}label:{
                            VStack(spacing:7){Portrait(pet:pet,width:80);Text(pet.name).font(.headline);Text(pet.duty).font(.footnote).foregroundStyle(.secondary)}
                                .padding(14).frame(maxWidth:.infinity).background(.white,in:RoundedRectangle(cornerRadius:22))
                                .overlay(RoundedRectangle(cornerRadius:22).stroke(s.pet==pet ? Color.clay:Color.oatmeal,lineWidth:2))
                                .overlay(alignment:.topTrailing){if s.pet==pet{Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.clay).padding(10)}}
                        }.buttonStyle(.plain).accessibilityIdentifier("pet\(pet.id)")
                    }
                }.padding(.horizontal,16)
                Text("친구들은 같은 카나나 모델과 기억을 공유합니다.").font(.caption).foregroundStyle(.secondary).padding()
            }.background(Color.paper).navigationTitle("내 펫 고르기").navigationBarTitleDisplayMode(.inline).toolbar{Button("닫기"){s.showPets=false}}
        }
    }
    var settings:some View {
        NavigationStack {
            Form{
                Section{
                    NavigationLink{ProfilePane()}label:{Label("잠금과 개인정보",systemImage:"lock.shield")}
                }
                Section {
                    Text(s.registry.hasQ8 ? "8비트 대화 모델 설치됨" : "대화와 답장을 위한 8비트 모델").font(.headline)
                    if s.registry.q8Damaged {Text("8비트 파일이 손상됐어요. 다시 받아 주세요.").foregroundStyle(.red)}
                    if !s.registry.compatible {Text("다른 대화 모델이 활성화되어 기존 가중치를 유지합니다.").font(.footnote)}
                    Text("Powered by Kanana · 1.37GB").font(.subheadline)
                    Text("GitHub에서 모델 파일만 받습니다. Wi-Fi와 여유 공간 3GB 이상을 권장합니다. 설치가 끝날 때까지 앱을 열어 두세요.").font(.footnote)
                    if s.transfer != nil {
                        Button("다운로드 취소",role:.destructive){s.transfer?.cancel()}
                    }else{
                        Button(s.registry.hasQ8 ? "8비트 모델 다시 받기" : "8비트 모델 받기",systemImage:"arrow.down.circle"){s.getQ8()}.disabled(s.busy || !s.registry.compatible)
                        Button("ZIP 또는 가중치 파일 열기",systemImage:"folder"){importer=true}.disabled(s.busy)
                    }
                    if s.busy {ProgressView()}
                    if !s.info.isEmpty {Text(s.info).font(.footnote)}
                    NavigationLink("모델 라이선스 및 사용 제한"){
                        ScrollView{Text((try? String(contentsOf:Bundle.main.bundleURL.appendingPathComponent("LICENSE.txt"),encoding:.utf8)) ?? "Kanana Open License Agreement").font(.footnote).padding()}
                    }
                    Text("사용과 재배포에는 Kanana 라이선스 및 제2.2조의 사용 제한이 적용됩니다. 재배포할 때에도 같은 의무를 안내하세요.").font(.caption)
                } header:{Text("처음 시작하기")}
                Section("기기 안의 카나나"){
                    Text(s.registry.label)
                    EnergyPanel()
                    Toggle("실행에서 배우기",isOn:Binding(get:{habits.enabled},set:{habits.setEnabled($0)}))
                    Text("이 아이폰에서만 동작과 성공 시각을 기억해요. 입력창 위 ‘배운 일’에서 수정하거나 지울 수 있어요.").font(.footnote)
                    Toggle("대화 기록으로 자주 쓰는 앱 추천",isOn:$agentSuggestions)
                      .onChange(of:agentSuggestions){_,_ in s.learnPatterns()}
                    Text("최근 대화에서 같은 시간대에 두 번 이상 찾은 앱을 이 기기에서 추천해요. 기록을 지우면 추천에서도 빠져요.").font(.footnote)
                    Toggle("도구 요청 정밀 분석",isOn:$s.deep)
                    Text("간단한 요청은 바로 처리해요. 켜면 일정 등록·검색·날씨·단축어 제안에도 비서 모델을 사용해요. 기기가 뜨거울 땐 기본 도구만 사용해요.").font(.footnote)
                    ForEach(s.registry.prior.keys.sorted(),id:\.self){k in Button((k=="chat" ? "대화":(k=="tools" ? "비서":(k=="omni" ? "옴니":"빠른 판단")))+" 직전 버전으로 전환"){undo=k}}
                    Text("옴니와 정밀 도구 분석에는 별도의 BF16 패키지가 필요해요.").font(.footnote)
                }.disabled(s.busy)
                Section("작동 확인"){
                    if Bundle.main.url(forResource:"omni-sample",withExtension:"wav") != nil {
                        Button("옴니 사진·음성 검사"){Task{await s.checkOmni()}}.disabled(s.busy)
                    }
                    Button("단축어 해석 검사"){Task{await s.checkRoutines()}}.disabled(s.busy)
                    Button("내 아이폰에서 검사하기"){Task{await s.check()}}.disabled(s.busy)
                    if !s.diagnostics.isEmpty {Text(s.diagnostics).font(.footnote).textSelection(.enabled)}
                    Text("샘플 질문만 기기에서 실행합니다. 일정, 마이크, 네트워크를 사용하지 않습니다.").font(.caption)
                }
                Section("개인정보"){
                    Text("옴니는 선택한 사진과 녹음을 이 기기에서 직접 분석합니다. 대화는 앱 실행 중에만 유지됩니다. 직접 저장한 기억은 모든 펫이 공유하고 이 기기에만 보관합니다. 대화창 마이크는 기기 내 받아쓰기를 사용합니다.")
                    Text("날씨는 조회를 누른 뒤 지역 좌표를 보냅니다. 쇼핑과 검색은 공식 서비스로 이동할 때 검색어가 전달돼요. 여행과 할 일은 직접 저장한 경우 기기에 남습니다.")
                }.font(.footnote)
                Section {NavigationLink("도구 실험실 · .kana"){Dashboard()}.disabled(s.busy);Text("Powered by Kanana  ·  Open-Meteo").font(.caption)}
            }.navigationTitle("설정").navigationBarTitleDisplayMode(.inline).toolbar{Button("완료"){s.showSettings=false}.disabled(s.busy)}
            .task {
                if let current=try? await Brain.shared.read(),!s.busy {
                    s.registry=current
                    s.status=current.label
                }
            }
            .fileImporter(isPresented:$importer,allowedContentTypes:[.data]) {r in if case .success(let file)=r {Task{await s.update(file)}}}
            .confirmationDialog("이전 버전으로 전환할까요?",isPresented:Binding(get:{undo != nil},set:{if !$0{undo=nil}}),presenting:undo){k in Button("전환"){Task{await s.update(nil,undo:k)}}}
        }.interactiveDismissDisabled(s.busy)
    }
    var memories:some View {
        NavigationStack {
            List{
                Section{ForEach(s.notes){n in
                    Button(n.text){editingNote=n}.foregroundStyle(Color.ink).swipeActions{Button("삭제",role:.destructive){deleting=n}}
                }}footer:{Text("‘기억해줘’라고 부탁하거나 +를 눌러 저장하세요. 항목을 누르면 수정하고 왼쪽으로 밀면 삭제할 수 있어요.")}
            }.navigationTitle("저장한 기억").toolbar{
                ToolbarItem(placement:.topBarLeading){Button("닫기"){s.showNotes=false}}
                ToolbarItem(placement:.topBarTrailing){Button("추가",systemImage:"plus"){editingNote=Note(text:"")}}
            }.sheet(item:$editingNote){n in NoteEditor(note:n,session:s)}
            .confirmationDialog("이 기억을 지울까요?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){n in
                Button("삭제",role:.destructive){do{try s.save(s.notes.filter{$0.id != n.id})}catch{s.info="삭제하지 못했어요."}}
            }
        }
    }
    var agenda:some View {
        NavigationStack{
            List{
                if s.events.isEmpty{Text("등록된 일정이 없어요.")}
                ForEach(s.events.indices,id:\.self){i in
                    let e=s.events[i]
                    Button{pendingEvent=e;s.showList=false}label:{VStack(alignment:.leading){Text(e.title ?? "일정");Text(dayLabel(e.startDate)+" "+(e.isAllDay ? "종일":clock(e.startDate))).font(.footnote)}}
                }
            }.navigationTitle(s.listTitle).toolbar{Button("닫기"){s.showList=false}}
        }
    }
}
struct NoteEditor:View {
    @State var note:Note
    let session:Session
    @Environment(\.dismiss) var dismiss
    @State var message=""
    var body:some View {
        NavigationStack{
            Form{TextField("기억할 내용",text:$note.text,axis:.vertical);Text(message)}
                .navigationTitle("기억 편집").toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("취소"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button("저장"){
                        var a=session.notes
                        if let i=a.firstIndex(where:{$0.id==note.id}){a[i]=note}else{a.append(note)}
                        do{try session.save(a);dismiss()}catch{message="저장하지 못했어요."}
                    }.disabled(note.text.clean.isEmpty || note.text.count>480 || LifeRequest.guarded(note.text))}
                }
        }
    }
}
