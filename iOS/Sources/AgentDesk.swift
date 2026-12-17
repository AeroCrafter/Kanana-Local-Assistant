import SwiftUI
import EventKit
import EventKitUI
import LocalAuthentication

struct AgentCard:View {
    let plan:AgentPlan
    let open:()->Void
    var body:some View {
        Button(action:open){
            VStack(alignment:.leading,spacing:10){
                HStack {
                    Text(plan.title).font(.headline)
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption.bold())
                }
                Text(plan.progress).font(.subheadline.bold()).foregroundStyle(Color.clay)
                ProgressView(value:Double(plan.doneCount),total:Double(max(plan.steps.count,1)))
                ForEach(plan.steps) { step in
                    HStack(spacing:7){
                        Portrait(pet:step.tool.owner,width:24)
                        Text(step.tool.title).font(.subheadline).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName:step.skipped ? "minus.circle":(step.result==nil ? "circle":"checkmark.circle.fill"))
                            .foregroundStyle(step.result==nil ? Color.secondary:Color.clay)
                    }
                }
                if let result=plan.steps.last(where:{$0.result != nil})?.result {
                    Text(result).font(.footnote).multilineTextAlignment(.leading).lineLimit(3).privacySensitive()
                }
                Text(plan.pending ? "이어가기":"처리 내역 보기").font(.subheadline.bold()).foregroundStyle(Color.clay)
            }.padding(15).background(.white,in:RoundedRectangle(cornerRadius:20))
             .overlay(RoundedRectangle(cornerRadius:20).stroke(Color.oatmeal))
        }.buttonStyle(.plain).accessibilityIdentifier("agentCard")
    }
}

struct AgentDesk:View {
    @ObservedObject var s:Session
    @State var plan:AgentPlan
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @State var service:ServiceRequest?
    @State var editor:SelectionEvent?
    @State var eventStep:UUID?
    @State var running=false
    @State var cancelPrompt=false
    @State var skipPrompt=false
    @State var authPrompt:Approval?
    @State var operation:Task<Void,Never>?
    @State var failure=""
    @State var saving:Task<Void,Never>?
    @State var didLoad=false
    @StateObject private var writer=LocalWriter()
    struct Approval:Identifiable {
        var id=UUID()
        let step:UUID
        let description:String
        let action:@MainActor ()async throws->Void
    }
    var body:some View {
        NavigationStack{
            Form{
                Section {
                    HStack(spacing:10){
                        Portrait(pet:.dog,width:46)
                        VStack(alignment:.leading,spacing:4){
                            Text(plan.title).font(.headline)
                            Text(plan.progress).font(.subheadline).foregroundStyle(Color.clay)
                        }
                    }
                    ForEach(plan.steps){step in
                        HStack(alignment:.top){
                            Portrait(pet:step.tool.owner,width:30)
                            VStack(alignment:.leading,spacing:5){
                                Text(step.tool.owner.name+" · "+step.tool.title).font(.subheadline.bold())
                                if let result=step.result {Text(result).font(.footnote).textSelection(.enabled).privacySensitive()}
                            }
                            Spacer()
                            Image(systemName:step.skipped ? "minus.circle":(step.result==nil ? "circle":"checkmark.circle.fill"))
                                .foregroundStyle(step.result==nil ? Color.secondary:Color.clay)
                        }
                    }
                } header:{Text("두부와 친구들")}
                if let i=plan.current {
                    Section {
                        stepPanel(i).disabled(running)
                        if running {ProgressView("확인하고 있어요…")}
                        if let problem=plan.problem {Text(problem).font(.footnote).foregroundStyle(.red)}
                        Button("이 단계 건너뛰기"){skipPrompt=true}.disabled(running).accessibilityIdentifier("skipStep")
                    }header:{Text("다음 단계 · "+plan.steps[i].tool.owner.name)}
                    Section {Button("작업 취소",role:.destructive){cancelPrompt=true}.disabled(running).accessibilityIdentifier("cancelWork")}
                } else if plan.cancelled {
                    Section {Button("작업 다시 열기"){plan.cancelled=false;plan.problem=nil;saveNow()}.accessibilityIdentifier("resumeWork")}
                }
                if !failure.isEmpty || !s.historyNotice.isEmpty {
                    Section {Text(failure.isEmpty ? s.historyNotice:failure).font(.footnote).foregroundStyle(.red)}
                }
                if !plan.audit.isEmpty {
                    Section("확인 내역"){ForEach(Array(plan.audit.enumerated()),id:\.offset){_,entry in Text(entry).font(.footnote)}}
                }
            }.scrollContentBackground(.hidden).background(Color.paper).scrollDismissesKeyboard(.interactively)
            .navigationTitle("맡긴 일").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("닫기"){
                if !saveNow(){s.info="이 작업은 메모리에만 남아 있어요. 저장 공간과 기기 잠금을 확인해 주세요."}
                dismiss()
            }.disabled(running)}
            .interactiveDismissDisabled(running || !s.historyNotice.isEmpty)
            .sheet(item:$service){ServiceDesk(request:$0)}
            .sheet(item:$editor){ item in
                Editor(store:s.store,event:item.event){ action in
                    editor=nil
                    guard let id=eventStep,let i=plan.current,plan.steps[i].id==id else{return}
                    eventStep=nil
                    plan.waitingOnEditor=false
                    if action == .saved {
                        let label=item.event.title ?? "일정"
                        let safeTitle=(ConversationStore.sensitive(label) || label.count>180) ? "일정 저장됨 · 제목 제외":label
                        let when=item.event.startDate.map{dayLabel($0)+" "+clock($0)+" "} ?? ""
                        finish(id,when+safeTitle)
                    }else{plan.problem="캘린더에 새 일정을 저장하지 않았어요.";saveNow()}
                }.ignoresSafeArea()
            }
            .confirmationDialog("여기서 멈출까요? 이미 저장한 일정이나 보낸 글은 되돌리지 않아요.",isPresented:$cancelPrompt,titleVisibility:.visible){
                Button("작업 멈추기",role:.destructive){plan.cancelled=true;saveNow()}
            }
            .confirmationDialog("이 단계는 실행하지 않고 다음으로 넘어갈까요?",isPresented:$skipPrompt,titleVisibility:.visible){
                Button("건너뛰기"){if let i=plan.current{finish(plan.steps[i].id,"건너뜀",skip:true)}}
            }
            .alert("이 단계만 진행할까요?",isPresented:Binding(get:{authPrompt != nil},set:{if !$0{authPrompt=nil}}),presenting:authPrompt){request in
                Button("취소",role:.cancel){}
                Button("본인 확인 후 진행"){runApproved(request)}
            }message:{request in Text(request.description+"\nFace ID 또는 기기 암호로 확인합니다.")}
            .onChange(of:plan){_,_ in
                saving?.cancel()
                saving=Task{
                    do{try await Task.sleep(for:.milliseconds(250))}catch{return}
                    saveNow()
                }
            }
            .onChange(of:phase){_,v in
                if v == .background {operation?.cancel();writer.task?.cancel();authPrompt=nil;saveNow()}
            }
            .onDisappear{saving?.cancel();writer.task?.cancel();operation?.cancel();saveNow()}
            .onAppear{if !didLoad {didLoad=true;prepareEditor()}}
        }.tint(Color.clay).preferredColorScheme(.light)
    }

    @ViewBuilder func stepPanel(_ index:Int)->some View {
        let step=plan.steps[index]
        switch step.tool {
        case .service(let app):
            HStack{app.badge(34);Text(app.hint).font(.footnote)}
            if app == .train {
                Text(step.input).font(.callout)
                openService(index,app)
                Text("코레일에서 예매한 다음 실제 승차권의 정보를 확인해 주세요. 예매 여부를 자동으로 읽지는 않아요.").font(.footnote)
                ScanButton(title:"승차권 사진에서 역 읽기"){text in
                    let train=TrainPlan(text)
                    if !train.from.isEmpty{plan.ticketFrom=train.from}
                    if !train.to.isEmpty{plan.ticketTo=train.to}
                    if train.hasDay && train.hasTime {plan.ticketDate=train.date}
                    failure="인식한 정보와 실제 출발 일시를 대조해 주세요."
                }
                TextField("출발역",text:safe($plan.ticketFrom)).accessibilityIdentifier("ticketFrom")
                TextField("도착역",text:safe($plan.ticketTo)).accessibilityIdentifier("ticketTo")
                if plan.ticketDate==nil {
                    Button("승차권 출발 일시 선택"){plan.ticketDate=Date().addingTimeInterval(3600)}
                }else{
                    DatePicker("출발 일시",selection:Binding(get:{plan.ticketDate ?? Date()},set:{plan.ticketDate=$0}))
                }
                Stepper("이동 시간 \(plan.tripMinutes)분",value:$plan.tripMinutes,in:1...1440)
                Button("승차권 확인 후 일정에 반영"){
                    do {
                        guard let date=plan.ticketDate else{throw PetProblem.invalid}
                        try plan.setTicket(step.id,from:plan.ticketFrom,to:plan.ticketTo,departure:date,minutes:plan.tripMinutes)
                        plan.audit.append("승차권 정보 · 사용자 확인")
                        prepareEditor();saveNow()
                    }catch{failure="출발역과 도착역, 미래 출발 시각을 확인해 주세요."}
                }.disabled(plan.ticketDate==nil || plan.ticketFrom.clean.isEmpty || plan.ticketTo.clean.isEmpty)
            } else if app == .kakao {
                TextField("전달할 문구",text:safe($plan.steps[index].input),axis:.vertical).lineLimit(2...7)
                Button("카나나로 다듬기"){
                    writer.write("뜻을 바꾸지 말고 보낼 한국어 문구만 다듬어 줘. 실제로 전송하지 마.\n"+step.input)
                }.disabled(writer.busy || step.input.clean.isEmpty)
                WriterStatus(writer:writer)
                if !writer.text.isEmpty {
                    Text(writer.text).font(.callout).privacySensitive()
                    Button("다듬은 문구 사용"){safe($plan.steps[index].input).wrappedValue=writer.text;writer.text=""}
                }
                openService(index,app)
                if step.handedOff {
                    Button("공유 준비 마치기"){finish(step.id,"공유 준비 종료 · 실제 전송 여부는 카카오톡에서 확인하세요.")}
                }
            } else {
                TextField("앱에서 확인할 내용",text:safe($plan.steps[index].input),axis:.vertical)
                openService(index,app)
                TextField("확인한 내용이나 최종 가격",text:safe($plan.steps[index].note),axis:.vertical)
                Button("확인한 내용으로 계속"){finish(step.id,app.rawValue+" · "+step.note.clean)}
                    .disabled(step.note.clean.isEmpty)
            }
        case .weather:
            Picker("지역",selection:$plan.city){
                Text("선택해 주세요").tag("")
                ForEach(Weather.cities.keys.sorted(),id:\.self){Text($0).tag($0)}
            }
            let target=EventPlan.day(step.input,now:plan.created) ?? plan.created
            let day=dayLabel(target)
            Text(day+" 예보를 조회할 때 선택한 지역의 대표 좌표를 Open-Meteo에 보냅니다.").font(.footnote)
            if !Weather.inRange(target) {Text("조회 기간이 지났어요. 새 날짜로 다시 요청해 주세요.").font(.footnote)}
            Button("예보 조회"){
                approve(step.id,plan.city+"의 대표 좌표로 예보를 조회합니다."){
                    let output=try await Weather.get(plan.city,targetDay:target)
                    try Task.checkCancellation()
                    finish(step.id,output)
                }
            }.disabled(Weather.cities[plan.city]==nil || !Weather.inRange(target))
        case .agenda:
            Text("개인 일정의 제목은 전달하지 않아요. 해당 기간의 건수만 확인해요.").font(.footnote)
            Button("일정 건수 확인"){
                approve(step.id,"캘린더에서 해당 기간의 일정 수를 확인합니다."){
                    guard let date=EventPlan.range(step.input,now:plan.created) else{throw PetProblem.invalid}
                    guard try await s.store.requestFullAccessToEvents() else{throw PetProblem.calendar}
                    try Task.checkCancellation()
                    finish(step.id,dayLabel(date)+" 일정 \(s.fetch(date).count)건")
                }
            }
        case .calendar:calendarPanel(step)
        case .todo:
            TextField("할 일",text:safe($plan.steps[index].input))
            Button("할 일에 저장"){
                approve(step.id,"카나나 할 일에 ‘"+step.input.clean+"’을 저장합니다."){
                    try PocketAssistant.shared.insertTask(step.input,operation:step.id)
                    finish(step.id,"할 일 · "+step.input.clean)
                }
            }.disabled(step.input.clean.isEmpty)
        case .compare:
            let stores=plan.steps.compactMap{ item -> String? in
                if case .service(let kind)=item.tool,kind != .kakao{return kind.rawValue}
                return nil
            }
            let a=stores.first ?? "첫 번째",b=stores.dropFirst().first ?? "두 번째"
            Text("할인과 배송비를 반영한 같은 수량의 총액을 입력하세요.").font(.footnote)
            TextField(a+" 최종가",text:safe($plan.steps[index].note)).keyboardType(.numberPad)
            TextField(b+" 최종가",text:safe($plan.steps[index].secondary)).keyboardType(.numberPad)
            Button("두 금액 비교하기"){
                guard let result=AgentPlan.comparison(first:step.note,second:step.secondary,firstName:a,secondName:b) else{failure="두 금액을 원 단위로 입력해 주세요.";return}
                finish(step.id,result)
            }
        case .compose,.calculate,.summarize:
            TextField(step.tool == .compose ? "작성할 문구":"확인할 내용",text:safe($plan.steps[index].input),axis:.vertical)
            Button("다시 준비하기"){
                if step.tool == .compose,!step.input.clean.isEmpty {finish(step.id,step.input.clean)}
                else{plan.advanceLocally();saveNow()}
            }
        }
    }

    func openService(_ index:Int,_ app:ServiceKind)->some View {
        let step=plan.steps[index]
        return Button {
            let text=step.input.clean
            guard !ConversationStore.sensitive(text) else{failure="민감한 정보를 지워 주세요.";return}
            approve(step.id,app.rawValue+" 준비 화면을 엽니다.\n"+text) {
                plan.steps[index].handedOff=true
                guard saveNow() else{return}
                let input=app == .kakao ? "카카오톡: "+text:text
                service=ServiceRequest(kind:app,input:input)
            }
        } label: {
            Label(app.rawValue+" 준비 화면 열기",systemImage:"arrow.up.right.square")
        }.disabled(app == .kakao && step.input.clean.isEmpty).accessibilityIdentifier("agentOpenService")
    }

    @ViewBuilder func calendarPanel(_ step:AgentStep)->some View {
        if var proposed=plan.event {
            TextField("일정 제목",text:Binding(get:{plan.event?.title ?? ""},set:{value in
                if valid(value){plan.event?.title=value}
            }))
            DatePicker("일정 시작",selection:Binding(get:{plan.event?.date ?? proposed.date},set:{plan.event?.date=$0}))
            Stepper("소요 시간 \(proposed.minutes)분",value:Binding(get:{plan.event?.minutes ?? proposed.minutes},set:{plan.event?.minutes=$0}),in:1...1440)
            if plan.waitingOnEditor {
                Text("이전 저장 결과를 확인할 수 없어요. 중복 저장을 막으려면 캘린더를 먼저 확인하세요.")
                Button("이미 저장했어요"){finish(step.id,dayLabel(proposed.date)+" "+clock(proposed.date)+" "+proposed.title+" · 직접 확인")}
                Button("미저장 확인 후 다시 준비"){plan.waitingOnEditor=false;saveNow()}
            }else{
                Button("캘린더 편집창 열기"){
                    proposed.title=proposed.title.clean
                    guard !proposed.title.isEmpty,proposed.date>Date() else{failure="제목과 미래 시각을 확인해 주세요.";return}
                    approve(step.id,"일정 편집창을 엽니다. 마지막 저장은 직접 확인하세요.\n"+proposed.title){
                        plan.waitingOnEditor=true
                        guard saveNow() else{plan.waitingOnEditor=false;return}
                        let event=EKEvent(eventStore:s.store)
                        event.title=proposed.title;event.startDate=proposed.date
                        event.endDate=proposed.date.addingTimeInterval(Double(proposed.minutes)*60)
                        event.location=proposed.location
                        if let m=proposed.alertMinutes {event.addAlarm(EKAlarm(relativeOffset:Double(-m*60)))}
                        eventStep=step.id;editor=SelectionEvent(event:event)
                    }
                }
            }
        }else{
            Text("확정된 제목과 시각을 직접 선택해 주세요.")
            Button("일정 입력하기"){plan.event=EventPlan(title:"",date:Date().addingTimeInterval(3600))}
        }
    }

    func approve(_ id:UUID,_ explanation:String,action:@escaping @MainActor ()async throws->Void){
        guard !running,s.qaID==nil,let i=plan.current,plan.steps[i].id==id,
              !ConversationStore.sensitive(explanation),saveNow() else{
            failure="작업 상태와 민감한 정보를 확인해 주세요.";return
        }
        failure=""
        authPrompt=Approval(step:id,description:explanation,action:action)
    }
    func runApproved(_ request:Approval){
        guard !running,let i=plan.current,plan.steps[i].id==request.step else{return}
        running=true
        operation=Task { @MainActor in
            defer{running=false;operation=nil}
            do{
                let context=LAContext()
                context.localizedCancelTitle="취소"
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"카나나가 이 단계만 진행하도록 확인합니다.") else{throw CancellationError()}
                try Task.checkCancellation()
                guard phase == .active,let current=plan.current,plan.steps[current].id==request.step,
                      s.qaID==nil,UIApplication.shared.isProtectedDataAvailable else{throw CancellationError()}
                let tool=plan.steps[current].tool.title
                plan.audit.append(clock(Date())+" · "+tool+" 승인")
                guard saveNow() else{return}
                try await request.action()
            }catch is CancellationError{failure="진행을 중지했어요. 저장된 상태부터 이어갈 수 있어요."}
            catch let error as LAError {
                failure=error.code == .userCancel ? "본인 확인을 취소했어요.":"기기 암호 또는 Face ID 설정을 확인해 주세요."
            }
            catch {
                plan.problem=(error as? PetProblem)?.localizedDescription ?? "연결이나 권한을 확인하고 이 단계를 다시 시도해 주세요."
                saveNow()
            }
        }
    }
    func prepareEditor(){
        failure=""
        guard let i=plan.current,plan.steps[i].tool == .compare else{return}
        let previous=plan.steps.filter{if case .service=$0.tool{return true};return false}
        if plan.steps[i].note.isEmpty,let first=previous.first,Quote.amount(first.note) != nil{plan.steps[i].note=first.note}
        if plan.steps[i].secondary.isEmpty,previous.count>1,Quote.amount(previous[1].note) != nil{plan.steps[i].secondary=previous[1].note}
    }
    func valid(_ value:String)->Bool{
        guard value.count<=1800,!ConversationStore.sensitive(value) else{
            failure="민감한 정보를 제외하고 길이를 확인해 주세요.";return false
        }
        return true
    }
    func safe(_ binding:Binding<String>)->Binding<String>{
        Binding(get:{binding.wrappedValue},set:{if valid($0){binding.wrappedValue=$0}})
    }
    @discardableResult func saveNow()->Bool{
        saving?.cancel()
        return s.checkpoint(plan)
    }
    func finish(_ id:UUID,_ result:String,skip:Bool=false){
        guard let i=plan.current,plan.steps[i].id==id,valid(result) else{return}
        let style=(try? LifeProfile.read().style) ?? "정중하게"
        plan.accept(id,result,style:style,skip:skip)
        prepareEditor()
        saveNow()
    }
}
