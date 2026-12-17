import SwiftUI
import AppIntents

struct RoutinePreview:View {
    let routine:PetRoutine
    @ObservedObject var s:Session
    @ObservedObject var assistant=PocketAssistant.shared
    @State private var editing=false
    @State private var confirm=false
    @State private var message=""
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Label(routine.name,systemImage:"square.stack.3d.up.fill").font(.headline).foregroundStyle(Color.clay)
            ForEach(routine.steps.indices,id:\.self){i in
                HStack{
                    Text("\(i+1)").font(.caption.bold()).frame(width:22,height:22).background(Color.oatmeal,in:Circle())
                    Label(routine.steps[i].title,systemImage:routine.steps[i].icon)
                }.font(.subheadline)
            }
            if let schedule=routine.schedule {Label(schedule+" 확인 알림",systemImage:"bell").font(.footnote)}
            ViewThatFits(in:.horizontal) {
                HStack{buttons}
                VStack(alignment:.leading){buttons}
            }
            if !message.isEmpty {Text(message).font(.footnote)}
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading).background(.white,in:RoundedRectangle(cornerRadius:19))
            .sheet(isPresented:$editing){RoutineEditor(routine:routine){message="저장했어요. ‘자주 하는 일’에서 다시 실행할 수 있어요."}}
            .confirmationDialog("지금 이대로 실행할까요?",isPresented:$confirm,titleVisibility:.visible) {
                Button("지금 실행"){run()}
            }message:{Text(routine.summary)}
    }
    @ViewBuilder var buttons:some View {
        Button("지금 실행"){if routine.hasEffects{confirm=true}else{run()}}.buttonStyle(.borderedProminent)
        Button("편집·저장"){editing=true}.buttonStyle(.bordered)
    }
    func run(){
        Task{
            let origin=s.chatID
            do{
                message=""
                let result=try await assistant.execute(routine,interactive:true,learn:true)
                if origin==s.chatID {s.append(result)}
            }
            catch{message=error.localizedDescription}
        }
    }
}
struct RoutineEditor:View {
    @State var routine:PetRoutine
    @State var learnAs:HabitCue?=nil
    var sourceID:UUID?=nil
    var saved:()->Void = {}
    @ObservedObject var assistant=PocketAssistant.shared
    @Environment(\.dismiss) var dismiss
    @State var error=""
    @State var deleting=false
    @State var confirm=false
    @State var output=""
    private var exists:Bool {assistant.book.routines.contains{$0.id==routine.id}}
    private var time:Binding<Date> {
        Binding(get:{
            let n=routine.alarm ?? 450
            return Calendar.current.date(bySettingHour:n/60,minute:n%60,second:0,of:Date()) ?? Date()
        },set:{d in
            let c=Calendar.current.dateComponents([.hour,.minute],from:d)
            routine.alarm=(c.hour ?? 0)*60+(c.minute ?? 0)
        })
    }
    var body:some View {
        NavigationStack {
            Form {
                if let cue=learnAs {
                    Section{
                        Picker("부르는 말",selection:Binding(get:{learnAs ?? cue},set:{learnAs=$0})){
                            ForEach(HabitCue.allCases){option in Text(option.rawValue).tag(option)}
                        }.accessibilityIdentifier("learnedCue")
                        if let prior=HabitController.shared.memory.resolve(cue.rawValue,at:Date()){
                            Text("기존 · "+prior.routine.summary).font(.footnote)
                        }
                        Text("변경 · "+routine.summary).font(.subheadline).accessibilityIdentifier("learnedSteps")
                    }header:{Text("다음부터 이 이름으로 실행")}footer:{
                        Text("‘기억하기’를 누르면 이 표현에 연결된 동작을 바꿔 고정해요. 지금 실행하거나 알림을 등록하지 않아요.")
                    }
                }else{Section("이름"){TextField("예) 출근 준비",text:$routine.name)}}
                Section{
                    ForEach(routine.steps.indices,id:\.self){i in
                        step(i,routine.steps[i])
                    }
                    Menu{
                        ForEach([LocalStep.calendar(0),.calendar(1),.tasks,.battery,.date,.timer(25),.brightness(50)],id:\.self){action in
                            Button(action.title,systemImage:action.icon){routine.steps.append(action)}
                                .disabled(routine.steps.contains{$0.icon==action.icon})
                        }
                    }label:{Label("동작 추가",systemImage:"plus.circle")}.disabled(routine.steps.count>=6)
                }header:{Text("실행 순서")} footer:{
                    if routine.hasEffects{Text("타이머는 카나나의 종료 알림을 사용해요. 밝기와 타이머는 직접 확인한 뒤에만 실행해요.")}
                    else if learnAs==nil{Text("저장하면 Apple 단축어의 ‘저장한 브리핑 실행’에서 선택할 수 있어요.")}
                }
                if learnAs==nil {
                Section{
                    Toggle("반복 알림",isOn:Binding(get:{routine.alarm != nil},set:{routine.alarm=$0 ? 450:nil}))
                    if routine.alarm != nil {
                        DatePicker("알림 시각",selection:time,displayedComponents:.hourAndMinute)
                        Toggle("평일만",isOn:$routine.repeatsOnWeekdays)
                    }
                }footer:{Text("저장하면 정해진 시각에 알림을 보냅니다. 알림을 눌러 내용을 확인한 뒤 실행하세요.")}
                Section{
                    Button("지금 실행",systemImage:"play.fill"){if routine.hasEffects {confirm=true}else{run()}}.disabled(!routine.valid)
                    if !output.isEmpty {Text(output).textSelection(.enabled)}
                    if assistant.previousLight != nil {Button("이전 밝기로 복원"){assistant.restoreBrightness()}}
                    if exists{Button("저장한 일 삭제",role:.destructive){deleting=true}}
                }
                }
            }.disabled(assistant.busy).scrollContentBackground(.hidden).background(Color.paper)
                .navigationTitle(learnAs != nil ? "고쳐서 기억":(exists ? "저장한 일 편집":"새 단축어")).navigationBarTitleDisplayMode(.inline)
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("닫기"){dismiss()}.disabled(assistant.busy)}
                    ToolbarItem(placement:.confirmationAction){
                        Button(learnAs==nil ? "저장":"기억하기"){
                            Task{
                                do{
                                    if let cue=learnAs{
                                        try assistant.load()
                                        try HabitController.shared.teach(cue,steps:routine.steps,saved:assistant.book,replacing:sourceID)
                                    }else{
                                        routine.name=routine.name.clean
                                        try await assistant.save(routine)
                                        PetAppShortcuts.updateAppShortcutParameters()
                                    }
                                    saved();dismiss()
                                }catch{self.error=error.localizedDescription}
                            }
                        }.disabled(assistant.busy || !routine.valid)
                    }
                }
                .confirmationDialog("저장한 일과 반복 알림을 지울까요?",isPresented:$deleting,titleVisibility:.visible){
                    Button("삭제",role:.destructive){do{try assistant.remove(routine);PetAppShortcuts.updateAppShortcutParameters();dismiss()}catch{self.error=error.localizedDescription}}
                }
                .confirmationDialog("실행 전 확인",isPresented:$confirm,titleVisibility:.visible){
                    Button("지금 실행"){run()}
                }message:{Text(routine.summary)}
                .alert("확인해 주세요",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){Button("확인"){}}message:{Text(error)}
        }.interactiveDismissDisabled(assistant.busy)
    }
    @ViewBuilder private func step(_ index:Int,_ action:LocalStep)->some View {
        VStack(alignment:.leading){
            HStack{
                Label(action.title,systemImage:action.icon).font(.subheadline)
                Spacer()
                Menu{
                    if index>0 {Button("위로",systemImage:"arrow.up"){routine.steps.swapAt(index,index-1)}}
                    if index+1<routine.steps.count {Button("아래로",systemImage:"arrow.down"){routine.steps.swapAt(index,index+1)}}
                    Button("빼기",systemImage:"minus.circle",role:.destructive){routine.steps.remove(at:index)}
                }label:{Image(systemName:"ellipsis.circle").frame(width:44,height:44)}.accessibilityLabel("동작 순서 변경 또는 빼기")
            }
            switch action {
            case .timer(let n):
                Stepper("시간 조절",value:Binding(get:{n},set:{routine.steps[index] = .timer($0)}),in:1...1440)
            case .brightness(let n):
                Slider(value:Binding(get:{Double(n)},set:{routine.steps[index] = .brightness(Int($0))}),in:1...100,step:1).accessibilityLabel("밝기")
            default:EmptyView()
            }
        }
    }
    func run(){Task{do{output=try await assistant.execute(routine,interactive:true,learn:true)}catch{self.error=error.localizedDescription}}}
}
struct RoutineLibrary:View {
    @ObservedObject var assistant=PocketAssistant.shared
    @ObservedObject var s:Session
    @State var editor:PetRoutine?
    @ObservedObject private var habits=HabitController.shared
    @State private var notice=""
    var body:some View {
        NavigationStack{
            List{
                if !notice.isEmpty {Text(notice).font(.footnote)}
                Section("내 단축어") {
                    Button("한 문장으로 만들기",systemImage:"text.bubble"){
                        s.suggestText("오늘 일정과 할 일 보여주고 25분 타이머 시작하는 단축어 만들어줘");s.showCuts=false
                    }
                    Button("동작 직접 고르기",systemImage:"plus.circle"){editor=PetRoutine(name:"",steps:[])}
                    ForEach(assistant.book.routines){row($0)}
                }
                if habits.enabled,let candidate=assistant.book.suggested,
                   habits.memory.items.isEmpty && !UserDefaults.standard.bool(forKey:"habitLegacyHidden") {
                    Section("이전 버전에서 추천한 일"){row(candidate)}
                }
                if !assistant.timers.isEmpty {
                    Section("진행 중인 타이머") {
                        ForEach(assistant.timers.keys.sorted(),id:\.self){id in
                            if let end=assistant.timers[id] {
                                HStack{Label("종료 "+clock(end),systemImage:"timer");Spacer();Button("취소"){assistant.cancelTimer(id)}}
                            }
                        }
                    }
                }
                Section("추천하는 일"){row(.morning);row(.evening);row(.focus)}
                Section {
                    Toggle("실행에서 배우기",isOn:Binding(get:{habits.enabled},set:{habits.setEnabled($0)}))
                    if !assistant.book.recent.isEmpty {
                        Button("이전 버전의 추천 기록 지우기",role:.destructive){
                            do{try assistant.change{$0.recent=[]}}catch{notice=error.localizedDescription}
                        }
                    }
                }footer:{Text("자동으로 만든 임시 작업과 자주 쓰는 작업은 입력창 위 ‘배운 일’에서 확인하세요. 직접 저장한 내 단축어와 예약은 자동 정리되지 않아요.")}
                Section("아이폰 자동화"){
                    Text("① 위에서 일정·할 일·배터리 등 조회할 일을 저장하세요.\n② 단축어 앱 → 자동화 → +에서 시간이나 장소를 정하세요.\n③ ‘저장한 브리핑 실행’에서 이름을 고르고 ‘결과 보기’를 연결하세요.").font(.subheadline).lineSpacing(4)
                    Text("기기 인증이 필요할 수 있어요. 앱 알림은 자동 실행과 별개예요.").font(.footnote).foregroundStyle(.secondary)
                    Link("Apple 단축어 열기",destination:URL(string:"shortcuts://")!)
                }
                if Bundle.main.url(forResource:"Upcoming",withExtension:"shortcut") != nil {
                Section{
                    ForEach(["집중 25분","아침 날씨","Upcoming"],id:\.self){key in
                        if let file=Bundle.main.url(forResource:key,withExtension:"shortcut"){
                            ShareLink(item:file){Label(key=="Upcoming" ? "다가오는 일정":key,systemImage:"square.and.arrow.up")}
                        }
                    }
                }header:{Text("파일로 추가하기")}footer:{Text("선택 후 파일에 저장하고 파일 앱에서 열어 동작을 확인한 다음 추가하세요.")}
                }
            }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("자주 하는 일")
                .toolbar{Button("닫기"){s.showCuts=false}}
                .sheet(item:$editor){item in RoutineEditor(routine:item){notice="저장했어요."}}
                .task{await assistant.reloadTimers()}
        }
    }
    func row(_ r:PetRoutine)->some View {
        Button{editor=r}label:{
            HStack{
                Image(systemName:r.steps.first?.icon ?? "bolt").frame(width:32)
                VStack(alignment:.leading,spacing:4){
                    Text(r.name).font(.headline).foregroundStyle(Color.ink)
                    Text(r.summary).font(.footnote).foregroundStyle(.secondary)
                    if let alarm=r.schedule {Label(alarm,systemImage:"bell").font(.caption)}
                }
                Spacer();Image(systemName:"chevron.right").font(.caption)
            }.padding(.vertical,5)
        }
    }
}
struct PetTasks:View {
    @ObservedObject var assistant=PocketAssistant.shared
    @Environment(\.dismiss) var dismiss
    @State var input=""
    @State var error=""
    @State var deletion:PetTodo?
    var body:some View {
        NavigationStack{
            List{
                HStack{
                    TextField("새 할 일",text:$input).onSubmit(add)
                    Button("추가"){add()}.disabled(input.clean.isEmpty || input.count>160)
                }
                if !error.isEmpty{Text(error).font(.footnote)}
                ForEach([false,true],id:\.self){done in
                    Section(done ? "완료":"남은 할 일"){
                        ForEach(assistant.book.tasks.filter{$0.done==done}){item in
                            Button{
                                do{
                                    try assistant.change{book in
                                        if let i=book.tasks.firstIndex(where:{$0.id==item.id}){book.tasks[i].done.toggle()}
                                    }
                                }catch{self.error=error.localizedDescription}
                            }label:{Label(item.label,systemImage:item.done ? "checkmark.circle.fill":"circle").strikethrough(item.done)}
                                .swipeActions{Button("삭제",role:.destructive){deletion=item}}.accessibilityHint("누르면 완료 상태가 바뀌어요")
                        }
                    }
                }
            }.navigationTitle("내 할 일").toolbar{Button("완료"){dismiss()}}
            .confirmationDialog("할 일을 지울까요?",isPresented:Binding(get:{deletion != nil},set:{if !$0{deletion=nil}}),presenting:deletion){item in
                Button("삭제",role:.destructive){do{try assistant.change{$0.tasks.removeAll{$0.id==item.id}}}catch{self.error=error.localizedDescription}}
            }
        }
    }
    func add(){
        do{try assistant.insertTask(input);input="";error=""}
        catch{self.error=error.localizedDescription}
    }
}

struct DailyDashboard:View {
    @ObservedObject var s:Session
    @ObservedObject var assistant=PocketAssistant.shared
    @ObservedObject private var habits=HabitController.shared
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("오늘의 비서").font(.headline)
                Spacer()
                Button("할 일 \(assistant.book.tasks.filter{!$0.done}.count)개"){s.showTasks=true}.font(.subheadline.weight(.medium)).foregroundStyle(Color.clay)
            }
            HStack(spacing:10){
                Button{s.plan = .morning}label:{Label("아침 준비",systemImage:"sunrise")}
                Spacer()
                Button{s.plan = .focus}label:{Label("25분 집중",systemImage:"timer")}
            }.font(.subheadline.weight(.medium)).buttonStyle(.bordered).controlSize(.large)
            ForEach(assistant.book.routines.prefix(3)){r in
                Button{s.plan=r}label:{
                    HStack{Image(systemName:"play.circle.fill").foregroundStyle(Color.clay);Text(r.name).lineLimit(1);Spacer();Text(r.schedule ?? "열기").foregroundStyle(.secondary)}
                        .frame(minHeight:44)
                }
            }
            if habits.enabled,let top=habits.memory.ranked(at:Date()).first {
                Button{s.showLearning=true}label:{
                    Label("추천 · "+top.routine.summary,systemImage:"sparkles").font(.subheadline).multilineTextAlignment(.leading)
                }
            }else if habits.enabled,let item=assistant.book.suggested,habits.memory.items.isEmpty && !UserDefaults.standard.bool(forKey:"habitLegacyHidden") {
                Button{s.plan=item}label:{Label("자주 하던 일을 저장할까요?\n"+item.summary,systemImage:"sparkles").multilineTextAlignment(.leading).font(.subheadline)}
            }
        }.padding(16).background(.white,in:RoundedRectangle(cornerRadius:22)).disabled(s.busy || assistant.busy)
    }
}
