import SwiftUI
import AppIntents
import EventKit
import UserNotifications

@MainActor final class PocketAssistant:ObservableObject {
    static let shared=PocketAssistant()
    @Published private(set) var book=LocalBook()
    @Published var pending:UUID?
    @Published var busy=false
    @Published var alert=""
    @Published var previousLight:CGFloat?
    @Published var timers=[String:Date]()
    private var loaded=false
    private let events=EKEventStore()
    private let center=UNUserNotificationCenter.current()
    private let file:URL
    private let habits:HabitController
    init(root:URL=LocalHost.support,learning:HabitController?=nil){
        file=root.appendingPathComponent("PetLocal/assistant.json")
        habits=learning ?? HabitController.shared
    }
    func load()throws {
        guard !loaded else{return}
        var dir=file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags=URLResourceValues();flags.isExcludedFromBackup=true;try dir.setResourceValues(flags)
        book=try LocalBook.load(file)
        loaded=true
    }
    func start() async {
        do{try load()}catch{alert=PetProblem.storage.localizedDescription}
        habits.refresh()
        await reloadTimers()
    }
    func change(_ update:(inout LocalBook)throws->Void)throws {
        try load()
        var new=book
        try update(&new)
        try new.persist(file);book=new
    }
    func insertTask(_ text:String,operation:UUID?=nil)throws {
        let label=text.clean
        guard !label.isEmpty,label.count<=160,!LifeRequest.guarded(label),!SharedItem.sensitive(label),!label.contains("\n") else{throw PetProblem.invalid}
        try change { state in
            if let operation,let prior=state.tasks.first(where:{$0.id==operation}){
                guard prior.label==label else{throw PetProblem.duplicate}
                return
            }
            guard !state.tasks.contains(where:{!$0.done && $0.label==label}) else {throw PetProblem.duplicate}
            state.tasks.append(.init(id:operation ?? UUID(),label:label))
        }
    }
    func notifications(_ interactive:Bool)async throws {
        let current=await center.notificationSettings()
        if current.authorizationStatus == .notDetermined && interactive {
            guard try await center.requestAuthorization(options:[.alert,.sound]) else {throw PetProblem.notify}
        } else if current.authorizationStatus != .authorized {throw PetProblem.notify}
    }
    func reloadTimers()async {
        let requests=await center.pendingNotificationRequests()
        timers=Dictionary(uniqueKeysWithValues:requests.compactMap{r->(String,Date)? in
            guard r.identifier.hasPrefix("pet.timer."),let time=(r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate() else{return nil}
            return (r.identifier,time)
        })
    }
    func cancelTimer(_ id:String) {
        guard timers.removeValue(forKey:id) != nil else{return}
        center.removePendingNotificationRequests(withIdentifiers:[id])
    }
    private func reminders(_ r:PetRoutine)->[UNNotificationRequest] {
        guard let minute=r.alarm else{return []}
        return (r.repeatsOnWeekdays ? [2,3,4,5,6]:[0]).map{day in
            let c=UNMutableNotificationContent()
            c.title="두부 AI";c.body="저장한 일을 확인할 시간이에요.";c.sound = .default
            c.userInfo=["routine":r.id.uuidString]
            var when=DateComponents();when.hour=minute/60;when.minute=minute%60
            if day != 0 {when.weekday=day}
            let trigger=UNCalendarNotificationTrigger(dateMatching:when,repeats:true)
            return UNNotificationRequest(identifier:"pet.daily.\(r.id).\(day)",content:c,trigger:trigger)
        }
    }
    func save(_ r:PetRoutine) async throws {
        guard !busy else{throw PetProblem.interrupted}
        busy=true;defer{busy=false}
        try load()
        var trial=book;try trial.put(r)
        let old=book.routines.first(where:{$0.id==r.id}).map(reminders) ?? []
        let new=reminders(r)
        if !new.isEmpty {try await notifications(true)}
        do{
            for item in new {try await center.add(item)}
            try change{try $0.put(r)}
            let extra=Set(old.map(\.identifier)).subtracting(new.map(\.identifier))
            center.removePendingNotificationRequests(withIdentifiers:Array(extra))
        }catch{
            center.removePendingNotificationRequests(withIdentifiers:new.map(\.identifier))
            for item in old {try? await center.add(item)}
            throw error
        }
    }
    func remove(_ r:PetRoutine)throws {
        guard !busy else{throw PetProblem.interrupted}
        try load()
        guard let stored=book.routines.first(where:{$0.id==r.id}) else{throw PetProblem.missing}
        try change{$0.routines.removeAll{$0.id==r.id};$0.recent.removeAll{$0==stored.steps}}
        center.removePendingNotificationRequests(withIdentifiers:reminders(stored).map(\.identifier))
    }
    func restoreBrightness(){
        if let value=previousLight {UIScreen.main.brightness=value;previousLight=nil}
    }
    func readOnly(_ text:String)async throws->String{
        habits.refresh()
        try load()
        let input=text.clean
        guard !input.isEmpty,input.count<=480,input.utf8.count<=4096,!ConversationStore.sensitive(input),
              !ServiceBook.blocked(input),!input.has("삭제","보내","지워","하지","취소","제외","예약","켜줘","실행하지","말고") else{throw PetProblem.invalid}
        let saved=book.match(input)
        let learned=saved==nil ? habits.resolved(input):nil
        let routine:PetRoutine
        if let saved {routine=saved}
        else if let learned {routine=learned.routine}
        else if HabitCue.from(input) != nil {throw PetProblem.interrupted}
        else if case .plan(let generated)=HabitCue.readRequest(input){routine=generated}
        else{throw PetProblem.invalid}
        guard routine.valid,!routine.hasEffects,routine.alarm==nil,
              learned?.failure==nil else{throw PetProblem.interrupted}
        if saved != nil{return try await execute(routine,interactive:false)}
        let isPrivate=routine.steps.contains{if case .calendar=$0{return true};return $0 == .tasks}
        if isPrivate && HabitCue.from(input)==nil && !input.has("일정","캘린더","스케줄","할 일","할일"){throw PetProblem.interrupted}
        let known=learned ?? (habits.enabled ? habits.memory.exact(routine.steps,at:Date()):nil)
        guard known?.failure==nil else{throw PetProblem.interrupted}
        return try await execute(routine,interactive:false,learned:known?.id,learn:true)
    }
    func execute(_ routine:PetRoutine,interactive:Bool,learned:UUID?=nil,learn:Bool=false)async throws->String{
        try load()
        guard routine.valid,!busy else{throw PetProblem.interrupted}
        if (learn || learned != nil) && !book.routines.contains(where:{$0.id==routine.id}) {
            return try await habits.assess(routine,expect:learned){
                try await self.runSteps(routine,interactive:interactive,learned:learned)
            }
        }
        return try await runSteps(routine,interactive:interactive,learned:nil)
    }
    private func runSteps(_ routine:PetRoutine,interactive:Bool,learned:UUID?)async throws->String {
        guard routine.valid,!busy else{throw PetProblem.interrupted}
        busy=true;defer{busy=false}
        if !interactive && routine.hasEffects {throw PetProblem.interrupted}
        // Complete permission checks before changing any device state.
        if routine.steps.contains(where:{if case .calendar=$0{return true};return false}) && EKEventStore.authorizationStatus(for:.event) != .fullAccess {
            guard interactive else{throw PetProblem.calendar}
            guard try await events.requestFullAccessToEvents() else{throw PetProblem.calendar}
        }
        if routine.steps.contains(where:{if case .timer=$0{return true};return false}) {try await notifications(interactive)}
        if interactive && UIApplication.shared.applicationState != .active {throw PetProblem.interrupted}
        if let learned {try habits.check(learned,steps:routine.steps)}
        var timerID:String?,oldLevel:CGFloat?
        do{
            let result=try await routine.perform { step in
                switch step {
                case .tasks:
                    let todo=self.book.tasks.filter{!$0.done && !LifeRequest.guarded($0.label) && !SharedItem.sensitive($0.label)}
                    return "남은 할 일 \(todo.count)개"+todo.prefix(8).map{"\n• "+$0.label}.joined()
                case .calendar(let day):
                    guard let range=EventPlan.range(day==0 ? "오늘":"내일") else {throw PetProblem.calendar}
                    let predicate=self.events.predicateForEvents(withStart:range.start,end:range.end,calendars:nil)
                    let items=self.events.events(matching:predicate).sorted{$0.startDate<$1.startDate}
                    var result=step.title+" \(items.count)건"
                    for item in items.prefix(6) {
                        let title=item.title ?? "일정"
                        let safe=ConversationStore.sensitive(title) ? "비공개 일정":title
                        result+="\n"+(item.isAllDay ? "종일":clock(item.startDate))+"  "+safe
                    }
                    return result
                case .date:return Date().formatted(.dateTime.locale(Locale(identifier:"ko_KR")).month().day().weekday().hour().minute())
                case .battery:
                    let device=UIDevice.current,prior=device.isBatteryMonitoringEnabled
                    device.isBatteryMonitoringEnabled=true
                    let level=device.batteryLevel
                    device.isBatteryMonitoringEnabled=prior
                    guard level>=0 else{throw PetProblem.batteryUnknown}
                    return "배터리 \(Int((level*100).rounded()))%"
                case .brightness(let n):
                    guard interactive,UIApplication.shared.applicationState == .active else{throw PetProblem.interrupted}
                    oldLevel=UIScreen.main.brightness
                    UIScreen.main.brightness=CGFloat(n)/100
                    return "화면 밝기 \(n)%로 변경"
                case .timer(let n):
                    let id="pet.timer."+UUID().uuidString
                    let c=UNMutableNotificationContent();c.title="카나나 타이머";c.body="\(n)분이 지났어요.";c.sound = .default
                    let trigger=UNTimeIntervalNotificationTrigger(timeInterval:Double(n)*60,repeats:false)
                    try await self.center.add(UNNotificationRequest(identifier:id,content:c,trigger:trigger))
                    timerID=id;self.timers[id]=Date().addingTimeInterval(Double(n)*60)
                    return "\(n)분 타이머 시작 · 종료 시 알림"
                }
            }
            try Task.checkCancellation()
            if interactive && UIApplication.shared.applicationState != .active {throw PetProblem.interrupted}
            if let oldLevel {previousLight=oldLevel}
            return result.joined(separator:"\n\n")
        }catch{
            if let timerID {cancelTimer(timerID)}
            if let oldLevel {UIScreen.main.brightness=oldLevel}
            throw error
        }
    }
}
final class PetNotifications:NSObject,UIApplicationDelegate,UNUserNotificationCenterDelegate {
    func application(_ application:UIApplication,didFinishLaunchingWithOptions options:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool {
        UNUserNotificationCenter.current().delegate=self
        return true
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification)async->UNNotificationPresentationOptions {
        if notification.request.identifier.hasPrefix("pet.timer.") {
            let id=notification.request.identifier
            _ = await MainActor.run{PocketAssistant.shared.timers.removeValue(forKey:id)}
        }
        return [.banner,.sound]
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse)async {
        guard let raw=response.notification.request.content.userInfo["routine"] as? String,let id=UUID(uuidString:raw) else{return}
        await MainActor.run { PocketAssistant.shared.pending=id }
    }
}
struct RoutineItem:AppEntity {
    static var typeDisplayRepresentation:TypeDisplayRepresentation="저장한 일"
    static var defaultQuery=RoutineQuery()
    let id:UUID
    let name:String
    var displayRepresentation:DisplayRepresentation{.init(title:"\(name)")}
}
struct RoutineQuery:EntityQuery {
    @MainActor func suggestedEntities()async throws->[RoutineItem] {
        let assistant=PocketAssistant.shared;try assistant.load()
        return assistant.book.routines.filter{!$0.hasEffects}.map{RoutineItem(id:$0.id,name:$0.name)}
    }
    func entities(for identifiers:[UUID])async throws->[RoutineItem] {
        try await suggestedEntities().filter{identifiers.contains($0.id)}
    }
}
struct RunRoutineIntent:AppIntent {
    static var title:LocalizedStringResource="저장한 브리핑 실행"
    static var description=IntentDescription("카나나에 저장한 조회 전용 단축어의 결과를 텍스트로 돌려줍니다. 출력은 다음 동작에서 사용할 수 있습니다.")
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title:"저장한 일") var routine:RoutineItem
    static var parameterSummary:some ParameterSummary {Summary("\(\.$routine) 실행")}
    @MainActor func perform()async throws->some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let assistant=PocketAssistant.shared;try assistant.load()
        guard let r=assistant.book.routines.first(where:{$0.id==routine.id && !$0.hasEffects}) else{throw PetProblem.missing}
        let result=try await assistant.execute(r,interactive:false)
        return .result(value:result,dialog:"\(result)")
    }
}
struct PetTodoIntent:AppIntent {
    static var title:LocalizedStringResource="카나나 할 일 추가"
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title:"할 일") var text:String
    static var parameterSummary:some ParameterSummary {Summary("\(\.$text) 추가")}
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        try PocketAssistant.shared.insertTask(text)
        return .result(dialog:"할 일에 추가했어요.")
    }
}
struct PetAppShortcuts:AppShortcutsProvider {
    static var appShortcuts:[AppShortcut] {
        AppShortcut(intent:RunRoutineIntent(),phrases:["\(.applicationName) 브리핑 실행"],shortTitle:"저장한 브리핑",systemImageName:"list.bullet.rectangle")
        AppShortcut(intent:PetTodoIntent(),phrases:["\(.applicationName)에 할 일 추가"],shortTitle:"할 일 추가",systemImageName:"checkmark.circle")
        AppShortcut(intent:KeySentencesIntent(),phrases:["\(.applicationName) 핵심 문장 뽑기"],shortTitle:"핵심 문장 뽑기",systemImageName:"text.quote")
        AppShortcut(intent:CollectTextIntent(),phrases:["\(.applicationName) 공유함에 담기"],shortTitle:"공유함에 담기",systemImageName:"tray.and.arrow.down")
        AppShortcut(intent:PrepareRelayIntent(),phrases:["\(.applicationName) 전달문 만들기"],shortTitle:"전달문 만들기",systemImageName:"doc.text")
        AppShortcut(intent:RunLocalRequestIntent(),phrases:["\(.applicationName) 한마디 조회"],shortTitle:"한마디 조회",systemImageName:"bolt.circle")
        AppShortcut(intent:AskPet(),phrases:["\(.applicationName)에게 물어보기"],shortTitle:"내 펫에게 물어보기",systemImageName:"pawprint")
    }
}
