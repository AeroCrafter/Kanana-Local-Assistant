import SwiftUI

struct HabitDraft:Identifiable {
    var id=UUID()
    var cue:HabitCue
    var steps:[LocalStep]
    var sourceID:UUID?=nil
    var routine:PetRoutine {PetRoutine(name:cue.rawValue,steps:steps)}
}

struct LearnedPreview:View {
    let id:UUID
    @ObservedObject var s:Session
    @ObservedObject private var habits=HabitController.shared
    @ObservedObject private var pocket=PocketAssistant.shared
    @State private var notice=""
    @State private var confirming=false
    @State private var editing:PetRoutine?
    var body:some View{
        Group{
            if let item=habits.item(id),!item.archived(Date()){
                VStack(alignment:.leading,spacing:10){
                    HStack {
                        Label(item.status(Date()),systemImage:item.pinned ? "pin.fill":"bolt.fill")
                            .font(.caption.bold()).foregroundStyle(Color.clay)
                        Spacer()
                        Text("최근 7일 \(habits.memory.successes(item,now:Date()).count)회").font(.caption).foregroundStyle(.secondary)
                    }
                    if let cue=item.cue {Text(cue.rawValue).font(.headline)}
                    Text(item.routine.summary).font(.subheadline)
                    if let expiry=item.expiry {
                        Text("다시 쓰지 않으면 "+expiry.formatted(.dateTime.locale(Locale(identifier:"ko_KR")).month().day().hour().minute())+"에 만료")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let failure=item.failure{Text(failure.rawValue).font(.footnote).foregroundStyle(Color.clay)}
                    ViewThatFits(in:.horizontal){
                        HStack{controls(item)}
                        VStack(alignment:.leading){controls(item)}
                    }
                    if !notice.isEmpty {Text(notice).font(.footnote)}
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
                    .background(.white,in:RoundedRectangle(cornerRadius:17))
                    .overlay(RoundedRectangle(cornerRadius:17).stroke(Color.oatmeal))
                    .disabled(s.busy || pocket.busy)
                    .confirmationDialog("이번에만 실행할까요?",isPresented:$confirming,titleVisibility:.visible){
                        Button("확인하고 실행"){run()}
                    }message:{Text(item.routine.summary)}
                    .sheet(item:$editing){r in RoutineEditor(routine:r){notice="내 단축어에 저장했어요."}}
            }else{
                Text(habits.enabled ? "이 실행 제안은 만료되었거나 변경됐어요.":"실행 학습을 꺼 두었어요.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func controls(_ item:LearnedRoutine)->some View{
        Button(item.failure==nil ? "지금 실행":"다시 시도"){
            if item.routine.hasEffects || item.failure != nil{confirming=true}else{run()}
        }.buttonStyle(.borderedProminent).foregroundStyle(.white).accessibilityIdentifier("learnedRun")
        Menu{
            Button("고쳐서 기억",systemImage:"slider.horizontal.3"){s.teaching=HabitDraft(cue:item.cue ?? .personal,steps:item.steps,sourceID:item.id)}
            if !item.pinned {Button("계속 보관",systemImage:"pin"){do{try habits.pin(id)}catch{notice=error.localizedDescription}}}
            Button("편집·저장",systemImage:"square.and.pencil"){editing=PetRoutine(name:item.name,steps:item.steps)}
            Button("이 동작은 틀렸어요",systemImage:"hand.thumbsdown"){do{try habits.markWrong(id)}catch{notice=error.localizedDescription}}
            Button("배운 일 보기",systemImage:"list.bullet"){s.showLearning=true}
        }label:{Label("관리",systemImage:"ellipsis.circle")}.buttonStyle(.bordered).accessibilityIdentifier("learnedOptions")
    }
    private func run(){
        guard !s.busy,!pocket.busy,let item=habits.item(id) else{return}
        let origin=s.chatID
        Task {
            do {
                let response=try await pocket.execute(item.routine,interactive:true,learned:id)
                if origin==s.chatID {s.append(response)}
            }catch{notice=error.localizedDescription}
        }
    }
}

struct HabitLibrary:View {
    @ObservedObject var s:Session
    @ObservedObject private var habits=HabitController.shared
    @ObservedObject private var assistant=PocketAssistant.shared
    @State private var deleting:LearnedRoutine?
    @State private var confirmClear=false
    @State private var editing:HabitDraft?
    @State private var saving:PetRoutine?
    @State private var message=""
    @State private var pending:LearnedRoutine?
    @State private var showRules=false
    @Environment(\.dismiss) private var dismiss

    var body:some View{
        NavigationStack{
            List {
                Section{
                    HStack(spacing:12){
                        Portrait(pet:.dog,width:52)
                        VStack(alignment:.leading,spacing:5){
                            Text("두부가 배운 일").font(.headline)
                            Text("이 아이폰에서만 기억해요.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Toggle("실행에서 배우기",isOn:Binding(get:{habits.enabled},set:{habits.setEnabled($0)}))
                        .accessibilityIdentifier("learnToggle")
                    DisclosureGroup("어떻게 배우나요?",isExpanded:$showRules){
                        Text("처음에는 3시간만 보관해요. 7일 안에 두 번 성공하면 7일 동안 더 보관하고, 세 번이면 자주 쓰는 일로 올려요. 30일간 안 쓰면 보관함으로 옮겨요. 고정한 일은 남겨요.")
                        Text("정해진 동작의 종류·값과 성공 시각을 사용해요. 임시 동작이 만료되면 반복 판별용 식별값과 시각만 7일간 남습니다. 대화 기록과 별도로 관리해요.")
                        Text("‘평소대로’는 자주 쓰는 일 중 최근에 같은 시간대에 성공한 일을 우선해요. ‘아까처럼’은 마지막으로 성공한 일을 찾아요. 타이머와 밝기는 매번 확인해요.")
                    }.font(.subheadline)
                }footer:{Text("끄면 학습과 추천을 멈춰요. 기존 대화와 직접 저장한 단축어는 유지돼요.")}
                if !message.isEmpty || !habits.notice.isEmpty {
                    Section{Text(message.isEmpty ? habits.notice:message).font(.footnote).textSelection(.enabled)}
                }
                if habits.enabled{
                    let now=Date()
                    let active=habits.memory.items.filter{$0.active(now)}
                    let favorites=habits.memory.ranked(at:now)
                    section("고정 · 자주 쓰는 일",favorites)
                    section("확인 필요",active.filter{!$0.archived(now) && $0.failure != nil})
                    section("다시 쓸 수 있는 임시 작업",active.filter{$0.failure==nil && $0.expiry != nil})
                    section("30일간 쓰지 않은 일",active.filter{$0.archived(now)})
                    if active.isEmpty {
                        Section {
                            Text("‘현재 시간 알려줘’라고 말해 보세요. 같은 동작을 반복하면 여기에 모여요.")
                        }
                    }
                    Section {
                        Button("아침 브리핑 구성하기",systemImage:"sunrise"){editing=HabitDraft(cue:.morning,steps:habits.resolved("아침 브리핑")?.steps ?? PetRoutine.morning.steps)}
                            .accessibilityIdentifier("configureMorning")
                        Button("내 단축어 보기",systemImage:"square.stack.3d.up"){s.openRoutinesAfterLearning=true;dismiss()}
                    }footer:{Text("Apple 단축어에서 ‘두부에게 한마디로 조회’를 고르고 요청을 입력하면 조회 결과를 다음 동작으로 넘길 수 있어요.")}
                }
                Section {
                    Button("학습 기록 지우기",role:.destructive){confirmClear=true}.accessibilityIdentifier("forgetLearning")
                }footer:{Text("새 학습 항목과 고정한 일, 성공 횟수를 지워요. 내 단축어·예약·할 일·대화는 유지해요. 예전 추천 기록은 ‘내 단축어 보기’에서 따로 지울 수 있어요.")}
            }
            .scrollContentBackground(.hidden).background(Color.paper)
            .navigationTitle("배운 일").navigationBarTitleDisplayMode(.inline)
            .toolbar {Button("닫기"){dismiss()}}
            .onAppear{habits.refresh()}
            .sheet(item:$editing){item in
                RoutineEditor(routine:item.routine,learnAs:item.cue,sourceID:item.sourceID){message="다음에 이 이름을 말하면 수정한 동작을 사용해요."}
            }
            .sheet(item:$saving){value in RoutineEditor(routine:value){message="내 단축어에 저장했어요."}}
            .confirmationDialog("동작과 순서를 확인하세요",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),titleVisibility:.visible,presenting:pending){item in
                Button("확인하고 실행"){execute(item)}
            }message:{item in Text(item.routine.summary)}
            .confirmationDialog("이 동작의 학습 기록을 지울까요?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible,presenting:deleting){item in
                Button("이 동작 잊기",role:.destructive){attempt{try habits.forget(item.id)}}
            }
            .confirmationDialog("고정한 학습 항목과 최근 성공 기록도 지울까요?",isPresented:$confirmClear,titleVisibility:.visible){
                Button("학습 기록만 지우기",role:.destructive){attempt{try habits.reset()}}
            }
        }.tint(Color.clay)
    }
    @ViewBuilder func section(_ title:String,_ values:[LearnedRoutine])->some View{
        if !values.isEmpty {
            Section(title) {
                ForEach(values){item in
                    VStack(alignment:.leading,spacing:6){
                        HStack{
                            Text(item.name).font(.headline)
                            Spacer()
                            Text(item.status(Date())).foregroundStyle(Color.clay).font(.caption.bold())
                        }
                        if item.steps.count>1 || item.cue != nil {Text(item.routine.summary).font(.subheadline)}
                        Text("최근 7일 성공 \(habits.memory.successes(item,now:Date()).count)회").font(.footnote).foregroundStyle(.secondary)
                        if let issue=item.failure {Text(issue.rawValue).font(.footnote).foregroundStyle(Color.clay)}
                        if let end=item.expiry {Text(end,style:.relative).font(.caption).foregroundStyle(.secondary).accessibilityLabel("만료까지 남은 시간")}
                        HStack {
                            if !item.archived(Date()) {
                                Button("실행",systemImage:"play.fill"){
                                    if item.routine.hasEffects || item.failure != nil {pending=item}else{execute(item)}
                                }.buttonStyle(.borderless)
                            }
                            Button("고쳐서 기억"){editing=HabitDraft(cue:item.cue ?? .personal,steps:item.steps,sourceID:item.id)}.buttonStyle(.borderless)
                            Spacer()
                            Menu {
                                if !item.pinned {Button("계속 보관",systemImage:"pin"){attempt{try habits.pin(item.id)}}}
                                Button("내 단축어에 저장"){saving=PetRoutine(name:item.name,steps:item.steps)}
                                Button("이 동작은 틀렸어요"){attempt{try habits.markWrong(item.id)}}
                                Button("잊기",role:.destructive){deleting=item}
                            }label:{Image(systemName:"ellipsis.circle").frame(width:44,height:44)}.buttonStyle(.borderless).accessibilityLabel("학습 관리")
                        }
                    }.disabled(assistant.busy).padding(.vertical,2)
                }
            }
        }
    }
    func attempt(_ block:()throws->Void){
        do{try block();message=""}catch{message=error.localizedDescription}
    }
    func execute(_ item:LearnedRoutine){
        Task{
            do{message=try await assistant.execute(item.routine,interactive:true,learned:item.id)}
            catch{message=error.localizedDescription}
        }
    }
}
