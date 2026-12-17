import Foundation
import CryptoKit

enum HabitCue:String,Codable,CaseIterable,Identifiable {
    case morning="아침 브리핑", evening="퇴근 준비", focus="집중 시간", personal="내 루틴"
    var id:String {rawValue}
    static func normalized(_ text:String)->String {
        text.clean.sub(#"^(두부|모찌|단풍|보리|삐오|나비)(?:야|아)?[!, ]+"#)
            .sub(#"[\s.!?]+"#).sub(#"(?:실행해주세요|실행해줘|시작해줘|확인해줘|부탁해|실행|시작|확인|알림|보여줘|알려줘|해줘|열어줘)+$"#)
    }
    static func from(_ text:String)->Self?{
        let key=normalized(text)
        if ["아침준비","출근준비","오늘브리핑"].contains(key) {return .morning}
        if ["저녁준비","내일준비","저녁브리핑"].contains(key) {return .evening}
        return allCases.first{$0.rawValue.sub(" ","")==key}
    }
    static func readRequest(_ text:String)->LocalRequest? {
        let q=text.sub(#"\s+"#)
        let calendar=q.groups(#"^(오늘|내일)(?:일정|캘린더|스케줄)(?:만|을|를)?(?:확인|조회|보여줘|알려줘|확인해줘|조회해줘|보여주세요|알려주세요)?[.!?]?$"#)
        if calendar.count==2 {
            let day=calendar[1]=="오늘" ? 0:1
            return .plan(PetRoutine(name:calendar[1]+" 일정",steps:[.calendar(day)]))
        }
        return LocalRequest.parse(text)
    }
    // Only explicitly named slots can be redefined. Do not store arbitrary spoken text.
    static func instruction(_ raw:String)->(HabitCue,PetRoutine)? {
        let query=raw.clean.sub(#"\s+"#)
        guard query.hasPrefix("앞으로"),!query.has("말고","하지마","하지말","취소","제외","없이","삭제","빼고","보내","예약","매일","평일","알림","비번","인증","전송","전화") else{return nil}
        for cue in allCases {
            let name="앞으로"+cue.rawValue.sub(" ","")
            guard query.hasPrefix(name+"은") || query.hasPrefix(name+"는") else{continue}
            let body=String(query.dropFirst(name.count+1))
                .sub(#"[.!?]+$"#).sub(#"(?:으로|로)?(?:기억해줘|저장해줘|바꿔줘|알려줘|보여줘|해줘)$"#).sub(#"만$"#)
            guard case .plan(var routine)=readRequest(body),routine.valid,routine.alarm==nil else{return nil}
            routine.name=cue.rawValue
            return (cue,routine)
        }
        return nil
    }
}

enum RoutineFailure:String,Codable {
    case calendar="일정 접근 권한을 확인해 주세요."
    case notifications="알림 권한을 확인해 주세요."
    case declined="원하는 동작과 달라 자동 실행을 멈췄어요."
    case other="이전 실행에 실패했어요. 동작을 확인해 주세요."
}
struct LearnedRoutine:Codable,Identifiable,Equatable {
    var id=UUID()
    var steps:[LocalStep]
    var cue:HabitCue?
    var pinned=false
    var established=false
    var created:Date
    var lastSuccess:Date?
    var expiry:Date?
    var failure:RoutineFailure?
    var name:String {cue?.rawValue ?? (steps.count==1 ? steps[0].title:"내 작업 \(steps.count)단계")}
    var routine:PetRoutine {PetRoutine(id:id,name:name,steps:steps)}
    func active(_ now:Date)->Bool {expiry.map{now<$0} ?? true}
    func archived(_ now:Date)->Bool {
        !pinned && established && now.timeIntervalSince(lastSuccess ?? created)>=30*86400
    }
    var valid:Bool{
        !steps.isEmpty && routine.valid && (cue==nil || pinned) &&
        ((pinned || established) ? expiry==nil : expiry != nil)
    }
    func status(_ now:Date)->String {
        if !active(now) {return "만료"}
        if archived(now) {return "보관함"}
        if failure != nil {return "확인 필요"}
        if pinned {return "고정"}
        if established {return "자주 쓰는 일"}
        return "임시"
    }
}

// Counters survive a one-off recipe's expiry to recognize the same steps later.
// They contain only a fingerprint of typed step IDs/values and successful run times.
struct RoutineLearning:Codable,Equatable {
    static let lifetime:TimeInterval=3*3600
    static let window:TimeInterval=7*86400
    private(set) var items=[LearnedRoutine]()
    private var counts=[String:[Date]]()
    private static func key(_ steps:[LocalStep])->String {
        let code=steps.map { step -> String in
            switch step {
            case .calendar(let n):return "c\(n)"
            case .timer(let n):return "t\(n)"
            case .brightness(let n):return "b\(n)"
            case .date:return "date"
            case .tasks:return "tasks"
            case .battery:return "battery"
            }
        }.joined(separator:"/")
        return SHA256.hash(data:Data(code.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    var valid:Bool {
        let cues=items.compactMap(\.cue)
        return items.allSatisfy(\.valid) && Set(items.map(\.id)).count==items.count &&
               Set(cues).count==cues.count && Set(items.map(\.steps)).count==items.count
    }
    func successes(_ item:LearnedRoutine,now:Date)->[Date] {
        (counts[Self.key(item.steps)] ?? []).filter{$0<=now && now.timeIntervalSince($0)<Self.window}
    }
    func lookup(_ id:UUID,at now:Date)->LearnedRoutine? {
        items.first{$0.id==id && $0.active(now)}
    }
    func exact(_ steps:[LocalStep],at now:Date)->LearnedRoutine?{
        items.first{$0.steps==steps && $0.active(now) && !$0.archived(now)}
    }
    mutating func clean(_ now:Date) {
        items.removeAll{!$0.active(now)}
        counts=counts.compactMapValues{dates in
            let kept=dates.filter{now.timeIntervalSince($0)<Self.window}
            return kept.isEmpty ? nil:kept
        }
    }
    func nextExpiry(_ now:Date)->Date?{
        (items.compactMap(\.expiry)+counts.values.compactMap{$0.min()?.addingTimeInterval(Self.window)}).filter{$0>now}.min()
    }
    @discardableResult mutating func preview(_ steps:[LocalStep],at now:Date)throws->LearnedRoutine {
        clean(now)
        if let item=items.first(where:{$0.steps==steps}) {
            if !item.archived(now) {return item}
            // A fresh explicit request re-learns the pattern. Old chat buttons stay inactive.
            forget(item.id)
        }
        let item=LearnedRoutine(steps:steps,created:now,expiry:now.addingTimeInterval(Self.lifetime))
        guard item.valid else{throw PetProblem.invalid}
        items.append(item)
        return item
    }
    @discardableResult mutating func record(_ steps:[LocalStep],failure:RoutineFailure?=nil,at now:Date)throws->LearnedRoutine{
        var item=try preview(steps,at:now)
        item.failure=failure
        if failure==nil {
            let key=Self.key(steps)
            var dates=successes(item,now:now)
            dates.append(now)
            counts[key]=dates
            item.lastSuccess=now
            item.established=item.established || dates.count>=3
            if !item.pinned && !item.established {
                item.expiry=now.addingTimeInterval(dates.count==1 ? Self.lifetime:Self.window)
            }else {item.expiry=nil}
        }
        items.removeAll{$0.id==item.id}
        items.insert(item,at:0)
        return item
    }
    mutating func forget(_ id:UUID) {
        if let item=items.first(where:{$0.id==id}){counts.removeValue(forKey:Self.key(item.steps))}
        items.removeAll{$0.id==id}
    }
    // A changed recipe gets a new ID so that old previews can't silently change meaning.
    @discardableResult mutating func teach(_ cue:HabitCue,steps:[LocalStep],now:Date,replacing sourceID:UUID?=nil)throws->LearnedRoutine {
        guard PetRoutine(name:cue.rawValue,steps:steps).valid else{throw PetProblem.invalid}
        clean(now)
        if let existing=items.first(where:{$0.steps==steps && $0.cue != nil && $0.cue != cue}) {
            throw LearningIssue.assigned(existing.name)
        }
        if let sourceID{
            guard let old=lookup(sourceID,at:now) else{throw PetProblem.missing}
            if old.steps != steps {forget(sourceID)}
        }
        if let previous=items.first(where:{$0.cue==cue && $0.steps != steps}) {forget(previous.id)}
        var item=try preview(steps,at:now)
        item.cue=cue;item.pinned=true;item.expiry=nil;item.failure=nil
        items.removeAll{$0.id==item.id}
        items.insert(item,at:0)
        return item
    }
    mutating func pin(_ id:UUID,at now:Date)throws{
        guard let index=items.firstIndex(where:{$0.id==id && $0.active(now)}) else{throw PetProblem.missing}
        items[index].pinned=true
        items[index].expiry=nil
    }
    func ranked(at now:Date,calendar:Calendar = .current)->[LearnedRoutine]{
        func score(_ item:LearnedRoutine)->Double{
            successes(item,now:now).reduce(0.0){sum,time in
                let samePart=calendar.component(.hour,from:time)/6==calendar.component(.hour,from:now)/6
                return sum+(samePart ? 2:1)*exp(-now.timeIntervalSince(time)/Self.window)
            }
        }
        return items.filter{$0.active(now) && !$0.archived(now) && $0.failure==nil && ($0.pinned || $0.established)}
            .sorted{a,b in
                let l=score(a),r=score(b)
                return l==r ? (a.lastSuccess ?? a.created)>(b.lastSuccess ?? b.created) : l>r
            }
    }
    func resolve(_ input:String,at now:Date)->LearnedRoutine?{
        let key=HabitCue.normalized(input)
        if let cue=HabitCue.from(input) {return items.first{$0.cue==cue && $0.active(now)}}
        if ["평소대로","늘하던대로","자주하는일"].contains(key) {return ranked(at:now).first}
        if ["아까처럼","한번더","방금한일다시"].contains(key) {
            return items.filter{$0.active(now) && !$0.archived(now) && $0.lastSuccess != nil && $0.failure==nil}
                .max{($0.lastSuccess ?? .distantPast)<($1.lastSuccess ?? .distantPast)}
        }
        return nil
    }
}

enum LearningIssue:LocalizedError{
    case assigned(String),conflict,disabled
    var errorDescription:String?{
        switch self {
        case .assigned(let name):return "이미 ‘\(name)’에 연결된 동작이에요. 먼저 해당 연결을 지워 주세요."
        case .conflict:return "같은 이름으로 직접 저장한 일이 있어요. 그 일을 편집하거나 다른 이름을 선택하세요."
        case .disabled:return "설정에서 실행 학습을 켜 주세요."
        }
    }
}

