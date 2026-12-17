import SwiftUI
import Speech
import AVFoundation
import EventKit

@MainActor final class Dictation:ObservableObject {
    @Published var active=false
    @Published var message=""
    private let engine=AVAudioEngine()
    private var task:SFSpeechRecognitionTask?
    private var request:SFSpeechAudioBufferRecognitionRequest?
    private var nonce=UUID()
    private var tapped=false
    func stop(){
        nonce=UUID()
        if tapped {engine.inputNode.removeTap(onBus:0);tapped=false}
        engine.stop();request?.endAudio();task?.cancel();task=nil;request=nil
        if active {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
        active=false
    }
    func start(_ write:@escaping(String)->Void) async {
        guard !active else{return}
        active=true;message=""
        let key=nonce
        guard let r=SFSpeechRecognizer(locale:Locale(identifier:"ko-KR")),r.supportsOnDeviceRecognition,r.isAvailable else {
            stop();message="한국어 기기 내 음성 인식을 사용할 수 없어요. 키보드 받아쓰기를 이용해 주세요.";return
        }
        let auth=await withCheckedContinuation{ c in SFSpeechRecognizer.requestAuthorization{c.resume(returning:$0)} }
        guard nonce==key else{return}
        guard auth == .authorized,await AVAudioApplication.requestRecordPermission() else {
            stop();message="설정에서 마이크와 음성 인식을 허용해 주세요.";return
        }
        guard nonce==key else{return}
        do {
            let audio=AVAudioSession.sharedInstance()
            try audio.setCategory(.record,mode:.measurement,options:.duckOthers)
            try audio.setActive(true)
            let input=engine.inputNode,format=input.outputFormat(forBus:0)
            guard format.sampleRate>0,format.channelCount>0 else {throw BenchError.badCase}
            let req=SFSpeechAudioBufferRecognitionRequest()
            req.requiresOnDeviceRecognition=true;req.shouldReportPartialResults=true
            request=req
            input.installTap(onBus:0,bufferSize:1024,format:format){buffer,_ in req.append(buffer)}
            tapped=true
            task=r.recognitionTask(with:req){[weak self] result,error in
                Task{@MainActor in
                    guard let self,self.nonce==key else{return}
                    if let result {write(result.bestTranscription.formattedString)}
                    if error != nil || result?.isFinal==true {
                        self.stop();if error != nil {self.message="듣기를 마쳤어요. 입력 내용을 확인해 주세요."}
                    }
                }
            }
            try engine.start()
            Task{try? await Task.sleep(for:.seconds(55));if nonce==key{stop()}}
        }catch{stop();message="마이크를 시작하지 못했어요."}
    }
}
struct Note:Identifiable,Codable {
    var id=UUID()
    var text:String
}
enum ButtonKind:Codable {
    case learned(UUID),learnedList
    case date(EventPlan),list(DateInterval),link(URL),shortcuts,notes,plan(PetRoutine),tasks,life(LifeRequest),service(ServiceRequest)
}
struct Line:Identifiable,Codable {
    var id=UUID()
    var text:String
    var pet:Friend?
    var helpers:[Friend]=[]
    var actions:[ButtonKind]=[]
    var assignment:AgentPlan?
    var unfinished:Bool?
    var timestamp:Date? = Date()
}
struct SelectionEvent:Identifiable {let id=UUID();let event:EKEvent}
@MainActor final class Session:ObservableObject {
    @Published var lines=[Line]()
    @Published var life:LifeRequest?
    @Published var service:ServiceRequest?
    @Published var lessons=false
    @Published var pet:Friend
    @Published var draft="" {didSet{queueDraft()}}
    @Published var showHistory=false
    @Published var selectedWork:AgentPlan?
    @Published var showWorkInbox=false
    @Published var showInstructions=false
    @Published var relay:RelayText?
    var continueAfterInbox:AgentPlan?
    func checkpoint(_ plan:AgentPlan)->Bool {
        guard let i=lines.firstIndex(where:{$0.assignment?.id==plan.id}) else{return false}
        lines[i].assignment=plan
        return persistConversation()
    }
    @Published var favoriteService:ServiceKind?
    func learnPatterns(now:Date=Date()){
        guard qaID==nil,UserDefaults.standard.object(forKey:"agentSuggestions") as? Bool != false else{favoriteService=nil;return}
        var counts=[ServiceKind:Int]()
        func count(_ entries:[Line]){
            for line in entries {
                guard let stamp=line.timestamp, Calendar.current.component(.hour,from:stamp)/6 == Calendar.current.component(.hour,from:now)/6 else{continue}
                for action in line.actions{
                    if case .service(let request)=action {counts[request.kind,default:0]+=1}
                }
            }
        }
        count(lines)
        for id in ((try? chatFolder.ordered()) ?? []).filter({$0 != chatID}).prefix(12){
            if let past=try? chatFolder.read(id){count(past.lines)}
        }
        favoriteService=ServiceKind.allCases.filter{counts[$0,default:0]>=2}.max{counts[$0,default:0]<counts[$1,default:0]}
    }
    @Published var snapshots=[ChatPreview]()
    @Published var historyNotice=""
    @Published var historyReady=false
    @Published var chatID=UUID()
    var restoring=false
    var draftWrite:Task<Void,Never>?
    var chatFolder:ConversationStore { ConversationStore(root:LocalHost.support.appendingPathComponent("Assistant/Chats",isDirectory:true)) }
    @Published var deep=false
    @Published var diagnostics=""
    @Published var notes=[Note]()
    @Published var registry=Registry()
    @Published var transfer:Task<Void,Never>?
    @Published var busy=true
    @Published var status="모델 확인 중"
    @Published var info=""
    @Published var editing:SelectionEvent?
    @Published var events=[EKEvent]()
    @Published var listTitle=""
    @Published var showList=false
    @Published var showNotes=false
    @Published var showCuts=false
    @Published var showLearning=false
    var openRoutinesAfterLearning=false
    @Published var teaching:HabitDraft?
    @Published var showTasks=false
    @Published var plan:PetRoutine?
    @Published var showOmni=false
    @Published var showPets=false
    @Published var showSettings=false
    @Published var isGenerating=false
    let store=EKEventStore()
    let qaID:String?
    var work:Task<Void,Never>?
    var began=false
    private(set) var notesLoaded=false
    private var streamingID:UUID?
    var agentTest:Bool {qaID != nil && CommandLine.arguments.contains("--qa-agent")}
    var efficiencyTest:Bool {qaID != nil && CommandLine.arguments.contains("--qa-efficiency")}
    func releaseMemory() {
        work?.cancel()
        streamingID=nil
        Task{await Brain.shared.discardTransient()}
    }
    func retryNotes(){
        guard began,!notesLoaded else{return}
        do {
            notes=try JSONDecoder().decode([Note].self,from:Data(contentsOf:noteURL))
            notesLoaded=true
            if info.hasPrefix("기존 기억을 읽지 못해") {info=""}
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            notes=[]
            notesLoaded=true
        } catch {
            info="기존 기억을 읽지 못해 저장을 잠시 막았어요. 잠금을 풀고 다시 열어 주세요."
        }
    }
    var noteURL:URL {LocalHost.support.appendingPathComponent("Assistant").appendingPathComponent(qaID.map{"qa-\($0).json"} ?? "memory.json")}
    init(){
        let id=CommandLine.arguments.first{$0.hasPrefix("--pet-test=")}.map{String($0.dropFirst(11))}
        qaID=(id?.count==12 && id?.allSatisfy(\.isHexDigit)==true) ? id:nil
        pet=Friend(rawValue:UserDefaults.standard.integer(forKey:"pet")) ?? .dog
    }
    func choose(_ value:Friend){
        pet=value
        if qaID==nil {UserDefaults.standard.set(value.id,forKey:"pet")}
        showPets=false
    }
    func save(_ values:[Note])throws {
        guard notesLoaded else{throw PetProblem.storage}
        try JSONEncoder().encode(values).write(to:noteURL,options:[.atomic,.completeFileProtection])
        notes=values
    }
    func boot() async {
        guard !began else{return}
        began=true
        loadConversation()
        learnPatterns()
        retryNotes()
        do {
            registry=try await Brain.shared.boot()
            status=registry.label
        }catch{
            registry=(try? await Brain.shared.read()) ?? Registry()
            info=(error as? UpdateError)?.rawValue ?? "모델 또는 기억을 읽지 못했어요. 설정에서 파일을 확인해 주세요."
            status="확인 필요"
        }
        busy=false
        if let qaID {await deviceTest(qaID)}
    }
    func update(_ file:URL?,undo:String?=nil) async {
        guard !busy else{return}
        busy=true;defer{busy=false};info="서명과 파일 검사 중…"
        do {
            if let file {
                if ["zip","q8"].contains(file.pathExtension.lowercased()){
                    registry=try await Brain.shared.importQ8(file)
                }else{registry=try await Brain.shared.install(file)}
            }
            else if let undo {registry=try await Brain.shared.rollback(undo)}
            status=registry.label;info="적용했어요. 다음 질문부터 사용합니다."
        }catch{info=(error as? Q8Package.Issue)?.localizedDescription ?? (error as? UpdateError)?.rawValue ?? "파일을 읽지 못했어요."}
    }
    func checkOmni()async {
        guard !busy else{return}
        busy=true;defer{busy=false}
        diagnostics="샘플 이미지와 녹음을 준비하고 있어요."
        do{
            let (p,clip)=try OmniSample.make()
            let result=try await Brain.shared.multimodal("이미지에 있는 도형의 색과 녹음에서 말한 회의 시각을 함께 알려줘.",photo:p,sound:clip){_ in}
            diagnostics="옴니의 답변\n"+result+"\n\n비교할 정답 · 빨간 사각형, 오후 3시"
        }catch{
            diagnostics=(error as? OmniIssue)?.localizedDescription ?? "기기 발열과 모델 파일을 확인해 주세요."
        }
    }
    func checkRoutines() async {
        guard !busy else{return}
        busy=true;defer{busy=false}
        var passed=0
        let samples:[(String,[LocalStep])]=[
            ("오늘 일정 보고 십오 분 타이머 시작하는 단축어 만들어줘",[.calendar(0),.timer(15)]),
            ("배터리 잔량 확인하고 밝기 35%로 맞춰줘",[.battery,.brightness(35)]),
            ("아침 브리핑",[.calendar(0),.tasks,.battery]),
            ("한 시간 반 타이머 시작해줘",[.timer(90)]),
            ("밝기 조절하지 마",[])]
        for (input,expected) in samples {
            var observed=[LocalStep]()
            if case .plan(let plan)=LocalRequest.parse(input){
                _ = try? await plan.perform{step in observed.append(step);return step.title}
            }
            if observed==expected {passed+=1}
        }
        diagnostics="단축어 해석 "+String(passed)+"/5 · 실제 동작 없이 순서와 조건만 확인했어요."
    }
    func check() async {
        guard !busy else{return}
        busy=true;defer{busy=false}
        diagnostics="빠른 판단을 확인하고 있어요…"
        do{
            let q="내일 부산 날씨랑 일정 알려줘"
            let g=try await Brain.shared.classify(q)
            let jobs=JobType.route(q,g)
            diagnostics="친구 선택 · "+jobs.map{$0.helper.name}.joined(separator:", ")+"\n대화 모델을 확인하고 있어요…"
            let a=try await Brain.shared.talk("대한민국의 수도는 어디야? 도시 이름만 한 단어로 답해."){_ in}
            diagnostics="친구 선택 · "+jobs.map{$0.helper.name}.joined(separator:", ")+"\n수도 질문 · "+a+"\n비서 모델 확인 중…"
            let p=try await Brain.shared.propose("내일 서울 날씨 알려줘")
            diagnostics=diagnostics.replacingOccurrences(of:"비서 모델 확인 중…",with:(p?.name=="weather_get" && p?.args["location"]=="서울" && p?.args["timeframe"]=="tomorrow" ? "비서 · 내일 서울 날씨 인식 성공":"비서 · 날씨 인식 확인 필요"))
        }catch{diagnostics="검사를 완료하지 못했어요. 가중치와 기기 발열을 확인해 주세요."}
    }
    func suggestText(_ value:String,sendNow:Bool=false){
        guard historyReady else{return}
        guard draft.clean.isEmpty else{
            info="작성하던 글을 유지했어요. 예시를 쓰려면 새 대화를 열어 주세요."
            return
        }
        draft=value
        if sendNow {send()}
    }
    func send(){
        guard !busy,!draft.clean.isEmpty,qaID != nil || historyReady else{return}
        let help=PrivateHelp.sanitized(draft.clean)
        let q=help ?? draft.clean
        guard !LifeRequest.guarded(q),!SharedItem.sensitive(q) else{info="비밀번호·인증번호·카드번호는 여기에 입력하지 마세요. 로그인은 공식 앱에서 진행해 주세요.";return}
        guard q.utf8.count<=4096,q.count<=480,!q.has("<|","|>") else {info="제어 기호를 빼고 480자 이내로 적어 주세요.";return}
        draft="";busy=true;isGenerating=true;info=""
        work=Task{await respond(q,helpOnly:help != nil);busy=false;isGenerating=false;work=nil}
    }
    func append(_ text:String){lines.append(Line(text:text,pet:pet));persistConversation()}
    func respond(_ text:String,helpOnly:Bool=false) async {
        let previous=lines.suffix(2)
        lines.append(Line(text:text))
        let id=UUID(),origin=pet
        lines.append(Line(id:id,text:"확인하고 있어요…",pet:origin,unfinished:true))
        persistConversation()
        defer {persistConversation();if qaID==nil{learnPatterns()}}
        func render(_ value:String,_ helpers:[Friend],_ actions:[ButtonKind]){
            guard let index=lines.firstIndex(where:{$0.id==id}) else{return}
            lines[index]=Line(id:id,text:value,pet:origin,helpers:helpers,actions:actions)
        }
        
        if helpOnly {
            do {
                let reply=try await Brain.shared.talk(text){_ in}
                render(reply,[],[])
            } catch is CancellationError {render("작성을 중단했어요.",[],[])}
            catch BenchError.overheated {render("아이폰이 식은 뒤 다시 시도해 주세요.",[],[])}
            catch {render("설정에서 대화 모델을 확인해 주세요.",[],[])}
            return
        }
        let directed=text.sub(#"^(두부|모찌|단풍|보리|삐오|나비)(야|아)?[,! ]+"#).clean
        let retained=ServiceKind.withoutExclusions(directed)
        let isContent=directed.sub(#"\s+"#).has("기억해","메모해","번역","영어로","문구","초안","고쳐","다듬","요약","리뷰","후기","할일추가")
        let request=isContent ? directed:retained
        if request.isEmpty {
            render("제외한 앱에는 아무것도 전달하지 않았어요.",[],[]);return
        }
        if request.sub(" ","").has("발열","열이나도","열발생","뜨거워도","기기열상태","기기가뜨거","아이폰열상태") && !request.has("번역","초안","기억해","검색","전화") {
            let energy=DeviceEnergy.shared
            render(energy.detail+"\n조금 따뜻한 상태에서도 사용할 수 있어요. 열이 높으면 모델 생성을 멈추고 계산·일정 준비를 계속해요.",[],[]);return
        }
        if let reply=DeviceIdentity.answer(request,registry:registry) {
            render(reply,[],[]);return
        }
        if qaID==nil {
            let key=HabitCue.normalized(directed)
            if ["배운일","배운일열어줘","학습기록","내가자주하는일"].contains(key) {
                render("이 아이폰에서 배운 일을 확인해 보세요.",[],[.learnedList])
                showLearning=true
                return
            }
            if let (cue,r)=HabitCue.instruction(directed){
                guard HabitController.shared.enabled else{render("실행 학습이 꺼져 있어요.",[],[.learnedList]);return}
                render("‘"+cue.rawValue+"’에 연결할 동작을 확인해 주세요. 아직 실행하거나 저장하지 않았어요.",[],[.learnedList])
                teaching=HabitDraft(cue:cue,steps:r.steps)
                return
            }
            if directed.sub(#"\s+"#).hasPrefix("앞으로") && HabitCue.allCases.contains(where:{directed.sub(#"\s+"#).contains($0.rawValue.sub(" ",""))}) {
                render("바꾸려는 동작을 다시 확인해 주세요. 예를 들어 ‘앞으로 아침 브리핑은 배터리 잔량으로 바꿔줘’처럼 말해 주세요.",[],[.learnedList]);return
            }
        }
        if MarketCatalog.isComparison(request) && (qaID==nil || agentTest) {
            let item=LifeRequest(.shop,request)
            render("상품명과 규격을 확인하고 ‘판매처 가격 찾기’를 누르세요. 배송비를 더해 비교해 드려요.",[.fox,.cat].filter{$0 != origin},[.life(item)])
            if qaID==nil {life=item}
            return
        }
        if qaID==nil || agentTest {
            let prefs = qaID==nil ? try? LifeProfile.read():nil
            if var task=AgentPlan.parse(request,home:prefs?.home ?? "") {
                task.advanceLocally(style:prefs?.style ?? "정중하게")
                let team=task.team.filter{$0 != origin}
                render(task.pending ? "순서대로 준비했어요. 아래에서 이어갈 수 있어요.":"요청한 내용을 정리했어요.",team,[])
                if let n=lines.firstIndex(where:{$0.id==id}){lines[n].assignment=task}
                return
            }
        }
        if qaID==nil && (request.has("옴니","음성 파일","녹음 분석","사진 분석","사진 설명","이미지 분석") || request.sub(" ","").has("사진봐줘","사진설명해","녹음받아쓰기")) && !request.has("하지마","하지 마","열지 마") {
            render("사진이나 음성을 고른 다음 분석을 눌러 주세요.",[],[])
            showOmni=true;return
        }
        if qaID==nil && ["공유함","공유함열어줘","다른앱연결","공유함보여줘","앱연결"].contains(request.sub(#"\s+"#)) {
            InboxCenter.shared.refresh();InboxCenter.shared.visible=true
            render("공유함에서 원하는 글과 작업을 선택하세요.",[],[]);return
        }
        if Task.isCancelled {render("중지했어요.",[],[]);return}
        if qaID==nil || efficiencyTest {
            let services:ServiceBook
            if qaID==nil {
                DailyModel.shared.prepare()
                services=DailyModel.shared.book
            }else{services=ServiceBook()}
            let shouldKeepExisting=request.has("단축어","기억해","번역","영어로","리뷰","후기","자동화","할 일 추가","할일 추가","날씨","캘린더에")
            let kinds=ServiceKind.explicit(request)
            if kinds.count>0 && ServiceBook.blocked(request) && !shouldKeepExisting {
                render("앱에 요청을 전달하지 않았어요. 원하는 작업만 짧게 알려 주세요.",[],[])
                return
            }
            if !shouldKeepExisting,let r=services.suggest(directed) {
                let who:Friend = r.kind == .kakao ? .rabbit : (r.kind == .train ? .seal : .fox)
                let lead=r.example.map{"‘"+$0.phrase+"’으로 배운 "+r.kind.rawValue+" 작업이에요. "} ?? ""
                render(lead+r.kind.hint,who==origin ? []:[who],[.service(r)])
                return
            }
            if !isContent,retained != directed,kinds.isEmpty,!request.has("일정","날씨","계산","할 일","타이머","단축어") {
                render("제외한 앱에는 아무것도 전달하지 않았어요.",[],[]);return
            }
            if let r=LifeRequest.route(request) {
                let helper=r.tool.helper
                let response:String
                switch r.tool {
                case .shop:response="같은 상품의 배송비와 할인을 반영해 비교해 볼게요. 결제는 직접 확인해 주세요."
                case .review:response="직접 겪은 내용을 적어 주시면 기기에서 리뷰를 다듬을게요."
                case .translate:response="번역할 문장과 방향을 확인해 주세요. 사진 속 글자도 읽을 수 있어요."
                case .travel:response="여행 조건에 맞춰 일정을 짜고, 원하는 항목만 캘린더에 넣을 수 있어요."
                case .call,.mail,.sms:response="연락할 사람을 직접 골라 주세요. 아직 연락하지 않았어요."
                default:response="내용을 확인하고 진행하세요."
                }
                render(response,helper==origin ? []:[helper],[.life(r)])
                return
            }
            let pocket=PocketAssistant.shared
            let parsed:LocalRequest?
            let habits=HabitController.shared
            let saved=(qaID==nil ? pocket.book:LocalBook()).match(request)
            let recall=qaID==nil && saved==nil && directed==request ? habits.resolved(request):nil
            if let saved,!ServiceBook.blocked(request),!request.has("하지 마","지 마","말고","필요 없","하지마","취소","삭제","보내줘"){parsed = .plan(saved)}
            else if let recall{parsed = .plan(recall.routine)}
            else if ["평소대로","늘하던대로","자주하는일","아까처럼","한번더","방금한일다시","내루틴"].contains(HabitCue.normalized(request)) {
                render("지금 바로 다시 쓸 수 있는 일이 없어요. 배운 일에서 확인하거나 동작을 말해 주세요.",[],[.learnedList]);return
            }else {parsed=LocalRequest.parse(request)}
            if let parsed {
                switch parsed {
                case .add(let item):
                    guard qaID==nil else{render("테스트 중에는 저장하지 않아요.",[],[.tasks]);return}
                    do{try pocket.insertTask(item);render("할 일에 ‘"+item+"’ 추가했어요.",[],[.tasks])}
                    catch{render(error.localizedDescription,[],[.tasks])}
                case .clarify(let message):render(message,[],[.shortcuts])
                case .plan(let r):
                    let helpers:[Friend]=r.steps.contains(where:{if case .calendar=$0{return true};return false}) && origin != .seal ? [.seal]:[]
                    let learning=qaID==nil && saved==nil && r.alarm==nil && habits.enabled
                    let template=learning ? (recall ?? (try? habits.stage(r))):nil
                    let control:ButtonKind=template.map{.learned($0.id)} ?? .plan(r)
                    if let problem=template?.failure {
                        render(problem.rawValue+" 먼저 동작을 확인해 주세요.",helpers,[control]);return
                    }
                    let repeatRequest=["평소대로","늘하던대로","자주하는일","아까처럼","한번더","방금한일다시"].contains(HabitCue.normalized(request))
                    let broadDefault=recall==nil && saved==nil && (HabitCue.from(request) != nil || r.steps.count>1 && r.steps.contains(.tasks) && !request.has("할 일","할일"))
                    if qaID != nil || r.hasEffects || r.alarm != nil || broadDefault || (!repeatRequest && recall==nil && request.has("단축어","루틴","자동화","만들어","저장")) {
                        render("동작과 순서를 확인해 주세요.",helpers,[control])
                    }else {
                        do{
                            let result=try await pocket.execute(r,interactive:true,learned:template?.id,learn:learning)
                            if Task.isCancelled {render("중지했어요.",helpers,[]);return}
                            render(result,helpers,(r.steps.contains(.tasks) ? [.tasks]:[])+[control])
                        }catch{render(error.localizedDescription,helpers,[control])}
                    }
                }
                return
            }
            let short=request.sub(#"\s+"#)
            if short.has("타이머","밝기","자동화","할일","단축어") && short.has("하지마","말고","안돼","하지않","하지말","금지","보내지","하지는마","취소해","실행하지","만들지","켜지마") {
                render("실행하지 않았어요. 기존 타이머는 자주 하는 일에서 직접 취소할 수 있어요.",[],[.shortcuts]);return
            }
        }
        if let reply=JobType.quickReply(request,pet:origin) {
            render(reply,[],[])
            return
        }
        var jobs=JobType.certainRoute(request)
        if jobs.isEmpty {
            let guess=(try? await Brain.shared.classify(request)) ?? Guess(base:0,special:0,confidence:0,score:0)
            if Task.isCancelled {render("중지했어요.",[],[]);return}
            jobs=JobType.route(request,guess)
        }
        if jobs == [.talk] && request.has("예정","옮겨","브런치","미뤄","취소","시각을") && request.has("수정","변경","옮겨","미뤄","취소","삭제"){jobs=[.calendar]}
        let useExpert=JobType.needsProposal(jobs,request,requested:deep)
        var proposal:ToolProposal?
        var warm=false
        if useExpert && !deep && DeviceEnergy.shared.reduced {
            warm=DeviceEnergy.shared.paused
        } else if useExpert {
            render("비서 모델이 요청을 읽고 있어요…",[],[])
            do {
                proposal=try await Brain.shared.propose(request)
            } catch is CancellationError {
                render("중지했어요.",[],[]);return
            } catch BenchError.overheated {
                warm=true
            } catch { /* Validated, local previews are still available. */ }
        }
        let text=request
        var helpers=[Friend](),answers=[String](),actions=[ButtonKind]()
        for job in jobs where job != .talk && job.helper != origin && !helpers.contains(job.helper){helpers.append(job.helper)}
        render("확인하고 있어요…",helpers,[])
        for job in jobs {
            if Task.isCancelled {render("중지했어요.",helpers,[]);return}
            switch job {
            case .memory:
                retryNotes()
                guard notesLoaded else{answers.append("기존 기억에 접근할 수 없어 변경하지 않았어요.");continue}
                let note=text.sub(#"(?:을|를)?\s*(기억해\s*줘|기억해\s*둬|메모해\s*줘)[.!]?$"#).clean
                if !note.isEmpty,note != text {
                    do{
                        if !notes.contains(where:{$0.text==note}){try save(notes+[Note(text:note)])}
                        answers.append("‘\(note)’ 기억해 뒀어요.")
                    } catch{answers.append("기억을 저장하지 못했어요.")}
                }else{answers.append(notes.isEmpty ? "아직 기억한 내용이 없어요. ‘나는 라떼를 좋아해 기억해줘’라고 말해 보세요.":notes.map{"• "+$0.text}.joined(separator:"\n"))}
                actions.append(.notes)
            case .math:
                answers.append(JobType.calc(text) ?? "계산식을 확인해 주세요. 예를 들어 12800 × 3 또는 48000원 3명이 나눠줘처럼 적어 주세요.")
            case .weather:
                var weatherText=text
                if proposal?.name=="weather_get",let location=proposal?.args["location"],text.contains(location),Weather.cities[location] != nil {
                    weatherText=location+" "+text
                }
                if qaID==nil || efficiencyTest {
                    answers.append("지역을 확인하고 예보 조회를 누르면 날씨를 가져와요.")
                    actions.append(.life(LifeRequest(.weather,weatherText)))
                } else {
                    do{answers.append(try await Weather.get(weatherText))}
                    catch{answers.append("예보를 가져오지 못했어요. 인터넷 연결을 확인해 주세요.")}
                }
            case .create:
                if var plan=EventPlan.parse(text){
                    if let model=proposal?.event(text),model.date==plan.date {
                        plan.title=model.title
                        if plan.location==nil,let location=proposal?.args["location"],!location.isEmpty,text.contains(location){plan.location=location}
                    }
                    if plan.date < Date() {answers.append("이미 지난 시각이에요. 등록할 날짜와 시간을 다시 적어 주세요.")}
                    else {
                        actions.append(.date(plan))
                        if EventPlan.excludesAlarm(text) {
                            answers.append("알림은 제외했어요. 일정 내용을 확인해 주세요.")
                        } else if text.has("알림","알려") && plan.alertMinutes==nil {
                            answers.append("알림이 설정되지 않았어요. 필요하면 캘린더 편집창에서 시간을 선택해 주세요.")
                        } else {answers.append("이렇게 등록할까요? 편집창에서 내용을 바꿀 수 있어요.")}
                    }
                }
                else {answers.append("날짜와 오전·오후, 시간을 알려 주세요. 예를 들어 ‘내일 오후 3시 회의 등록’처럼요.")}
            case .calendar:
                if let day=EventPlan.range(text) {
                    if EKEventStore.authorizationStatus(for:.event) == .fullAccess && qaID==nil {
                        let items=fetch(day)
                        let summary=items.prefix(6).map{dayLabel($0.startDate)+" "+($0.isAllDay ? "종일" : clock($0.startDate))+"  "+($0.title ?? "일정")}.joined(separator:"\n")
                        answers.append(dayLabel(day)+" · \(items.count)건"+(items.isEmpty ? "":("\n"+summary)))
                    } else {answers.append(dayLabel(day)+" 일정은 아래에서 확인할 수 있어요.")}
                    actions.append(.list(day))
                } else {answers.append("어느 날의 일정을 볼까요? ‘오늘 일정 보여줘’라고 입력해 주세요.")}
            case .search:
                var query=text
                if proposal?.name=="naver_search",let q=proposal?.args["query"],!q.isEmpty,text.contains(q) {
                    let tag=["뉴스","지도","쇼핑","블로그"].first(where:{text.contains($0)}) ?? ""
                    query="네이버에서 "+tag+" "+q+" 검색해줘"
                }
                if let (q,url)=JobType.naver(query,original:text),WebAction.allowedQuery(q){answers.append("‘\(q)’\n버튼을 누르면 이 검색어를 네이버에 보냅니다.");actions.append(.link(url))}
                else {answers.append("네이버에서 찾을 검색어를 함께 적어 주세요.")}
            case .shortcut:
                if let routine=proposal?.routine {answers.append(routine+"\n직접 만들 때 참고해 주세요.")}
                answers.append("이 요청은 자동으로 실행하지 않았어요. ‘자주 하는 일’에서 가능한 동작을 조합하거나 Apple 단축어를 추가하세요.");actions.append(.shortcuts)
            case .talk,.draft:
                let context=previous.map{($0.pet==nil ? "사용자":"비서")+": "+$0.text.prefix(70)}.joined(separator:"\n")
                let ask=job == .draft ? "보낼 문구만 써 줘. 직접 전송하지 마." : "한국어로 \(origin.tone) 짧게 답해 줘. 실제 작업을 실행했다고 말하지 마."
                let memory=notes.suffix(3).map{String($0.text.prefix(36))}.joined(separator:", ")
                let prompt=[ask,memory.isEmpty ? "":"기억한 정보: "+memory,context,"현재 요청: "+text].filter{!$0.isEmpty}.joined(separator:"\n")
                let fixed=helpers
                streamingID=id
                defer{streamingID=nil}
                do {
                    let part:@Sendable(String)->Void={ [weak self] value in
                        Task{@MainActor in
                            guard let self,self.streamingID==id,let i=self.lines.firstIndex(where:{$0.id==id}),self.isGenerating else{return}
                            self.lines[i]=Line(id:id,text:value,pet:origin,helpers:fixed,unfinished:true)
                        }
                    }
                    do{answers.append(try await Brain.shared.talk(prompt,stream:part))}
                    catch BenchError.badCase{answers.append(try await Brain.shared.talk(text,stream:part))}
                }catch is CancellationError {
                    let partial=lines.last?.text ?? ""
                    answers.append(partial.isEmpty || partial=="확인하고 있어요…" ? "중지했어요." : partial+"\n· 중지했어요.")
                }
                catch BenchError.overheated {answers.append("아이폰이 뜨거워서 멈췄어요. 식은 뒤 다시 시도해 주세요.")}
                catch BenchError.badCase {answers.append("문장이 길어요. 두 번으로 나눠 보내 주세요.")}
                catch {answers.append("대화 모델을 열지 못했어요. 설정에서 대화 가중치를 확인해 주세요.")}
            }
        }
        if let proposal {answers.append("비서 모델 · "+(["calendar_create":"일정 등록","calendar_list":"일정 조회","calendar_modify":"일정 변경","weather_get":"날씨","naver_search":"검색","shortcut_create":"단축어"][proposal.name] ?? "판단")+" 제안")}
        else if warm {answers.append("기기가 뜨거워 기본 도구로만 준비했어요.")}
        else if useExpert && !deep && DeviceEnergy.shared.reduced {answers.append("지금은 절전 처리 중이라 기본 도구로 준비했어요.")}
        else if useExpert {answers.append("비서 모델의 제안이 없어 기본 도구를 사용했어요.")}
        render(answers.joined(separator:"\n\n"),helpers,actions)
    }
    func fetch(_ day:DateInterval)->[EKEvent] {
        let begin=day.start,end=day.end
        return store.events(matching:store.predicateForEvents(withStart:begin,end:end,calendars:nil)).sorted{$0.startDate<$1.startDate}
    }
    func list(_ day:DateInterval) async {
        do {
            guard try await store.requestFullAccessToEvents() else {throw BenchError.badCase}
            events=fetch(day);listTitle=dayLabel(day);showList=true
        }catch{info="일정 조회에는 설정 → 개인정보 보호 및 보안 → 캘린더에서 전체 접근을 허용해 주세요."}
    }
    func edit(_ plan:EventPlan) {
        let event=EKEvent(eventStore:store)
        event.title=plan.title;event.startDate=plan.date;event.endDate=plan.date.addingTimeInterval(Double(plan.minutes)*60)
        event.location=plan.location
        if let m=plan.alertMinutes {event.addAlarm(EKAlarm(relativeOffset:Double(-m*60)))}
        editing=SelectionEvent(event:event)
    }
}
func dayLabel(_ d:Date)->String {d.formatted(.dateTime.locale(Locale(identifier:"ko_KR")).month().day().weekday())}
func clock(_ d:Date)->String {d.formatted(.dateTime.locale(Locale(identifier:"ko_KR")).hour().minute())}

func dayLabel(_ span:DateInterval)->String {
    let last=span.end.addingTimeInterval(-1)
    return dayLabel(span.start)+(Calendar.current.isDate(span.start,inSameDayAs:last) ? "":" – "+dayLabel(last))
}
