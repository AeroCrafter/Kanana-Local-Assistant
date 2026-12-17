import Foundation
import SwiftUI
import AppIntents

struct HabitDisk {
    let url:URL
    func read() throws -> RoutineLearning {
        do {
            let value=try JSONDecoder().decode(RoutineLearning.self,from:Data(contentsOf:url))
            guard value.valid else{throw PetProblem.invalid}
            return value
        }catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return RoutineLearning()
        }
    }
    func save(_ value:RoutineLearning)throws {
        guard value.valid else{throw PetProblem.invalid}
        var dir=url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags=URLResourceValues()
        flags.isExcludedFromBackup=true
        try dir.setResourceValues(flags)
        try JSONEncoder().encode(value).write(to:url,options:[.atomic,.completeFileProtection])
    }
}

@MainActor final class HabitController:ObservableObject {
    static let shared=HabitController()
    @Published private(set) var memory=RoutineLearning()
    @Published private(set) var enabled:Bool
    @Published var notice=""
    private let disk:HabitDisk
    private let defaults:UserDefaults?
    private var expiryTask:Task<Void,Never>?
    private var loaded=false
    private var epoch=UUID()
    init(root:URL=LocalHost.support,defaults:UserDefaults? = .standard){
        self.defaults=defaults
        enabled=(defaults?.object(forKey:"petSuggestions") as? Bool) ?? true
        disk=HabitDisk(url:root.appendingPathComponent("PetLocal/learned-routines.json"))
    }
    func setEnabled(_ new:Bool) {
        guard enabled != new else{return}
        epoch=UUID()
        defaults?.set(new,forKey:"petSuggestions")
        enabled=new
        refresh()
    }
    func refresh(now:Date=Date()){
        do{try prepare(now)}
        catch{notice="배운 일을 읽거나 정리하지 못했어요. 기존 파일은 유지했어요."}
    }
    private func prepare(_ now:Date)throws {
        if !loaded {
            memory=try disk.read()
            loaded=true
        }
        var pruned=memory
        pruned.clean(now)
        if pruned != memory {
            try disk.save(pruned)
            memory=pruned
        }
        schedule(now)
    }
    private func schedule(_ now:Date){
        expiryTask?.cancel()
        guard let next=memory.nextExpiry(now) else{return}
        expiryTask=Task{ [weak self] in
            do {try await Task.sleep(for:.seconds(max(0.1,next.timeIntervalSince(now))))}
            catch{return}
            self?.refresh()
        }
    }
    private func change<T>(_ now:Date,_ block:(inout RoutineLearning)throws->T)throws->T {
        try prepare(now)
        var candidate=memory
        let result=try block(&candidate)
        try disk.save(candidate)
        defaults?.set(true,forKey:"habitLegacyHidden")
        memory=candidate
        notice=""
        schedule(now)
        return result
    }
    func forget(_ id:UUID)throws {
        _=try change(Date()){$0.forget(id)}
        epoch=UUID()
    }
    func reset()throws {
        try change(Date()){$0=RoutineLearning()}
        epoch=UUID()
    }
    func pin(_ id:UUID)throws {
        let now=Date()
        try change(now){try $0.pin(id,at:now)}
    }
    func teach(_ cue:HabitCue,steps:[LocalStep],saved:LocalBook,replacing sourceID:UUID?=nil)throws{
        guard enabled else{throw LearningIssue.disabled}
        guard !saved.routines.contains(where:{HabitCue.from($0.name)==cue}) else{throw LearningIssue.conflict}
        let now=Date()
        _=try change(now){try $0.teach(cue,steps:steps,now:now,replacing:sourceID)}
        epoch=UUID()
    }
    func markWrong(_ id:UUID)throws{
        let now=Date()
        try change(now){state in
            guard let item=state.lookup(id,at:now) else{throw PetProblem.missing}
            _=try state.record(item.steps,failure:.declined,at:now)
        }
        epoch=UUID()
    }
    func stage(_ routine:PetRoutine)throws->LearnedRoutine{
        guard enabled,routine.valid,routine.alarm==nil else{throw PetProblem.invalid}
        let now=Date()
        return try change(now){try $0.preview(routine.steps,at:now)}
    }
    func resolved(_ request:String)->LearnedRoutine? {
        guard enabled else{return nil}
        refresh()
        return memory.resolve(request,at:Date())
    }
    func item(_ id:UUID)->LearnedRoutine? {
        enabled ? memory.lookup(id,at:Date()):nil
    }
    func check(_ id:UUID,steps:[LocalStep])throws{
        guard let record=item(id),record.steps==steps,!record.archived(Date()) else{throw PetProblem.missing}
    }
    func assess(_ routine:PetRoutine,expect id:UUID?,execute:()async throws->String)async throws->String {
        if let id{try check(id,steps:routine.steps)}
        let key=epoch
        let shouldLearn=enabled && routine.valid && routine.alarm==nil
        func finish(_ issue:RoutineFailure?) {
            guard key==epoch,enabled,shouldLearn else{return}
            do{
                let now=Date()
                _=try change(now){try $0.record(routine.steps,failure:issue,at:now)}
            }catch{
                // An executed action must not be retried because saving statistics failed.
                notice="실행 기록을 저장할 수 없어 이번 학습을 건너뛰었어요."
            }
        }
        do {
            let answer=try await execute()
            finish(nil)
            return answer
        }catch{
            switch error {
            case PetProblem.calendar:finish(.calendar)
            case PetProblem.notify:finish(.notifications)
            case is CancellationError, PetProblem.interrupted, PetProblem.missing, PetProblem.invalid:break
            default:finish(.other)
            }
            throw error
        }
    }
}

// One declared system action. The parameter selects only validated local, read-only
// steps. Arbitrary shortcut names, URLs and generated commands never run here.
struct RunLocalRequestIntent:AppIntent {
    static var title:LocalizedStringResource="두부에게 한마디로 조회"
    static var description=IntentDescription("저장된 브리핑, 배터리, 시간, 일정과 할 일을 이 기기에서 확인합니다. 밝기 변경과 타이머는 앱에서 직접 확인하세요.")
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    static var openAppWhenRun=false
    @Parameter(title:"부탁할 일") var request:String
    static var parameterSummary:some ParameterSummary {Summary("\(\.$request) 조회")}
    @MainActor func perform()async throws->some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let pocket=PocketAssistant.shared
        try pocket.load()
        let result=try await pocket.readOnly(request)
        return .result(value:result,dialog:"\(result)")
    }
}

