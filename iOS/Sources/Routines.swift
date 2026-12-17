import Foundation

enum LocalStep: Codable, Equatable, Hashable {
    case calendar(Int), tasks, battery, timer(Int), brightness(Int), date
    var title:String {
        switch self {
        case .calendar(let days): return days == 0 ? "오늘 일정" : "내일 일정"
        case .tasks:return "남은 할 일"
        case .battery:return "배터리 잔량"
        case .timer(let n):return "\(n)분 타이머 시작"
        case .brightness(let n):return "화면 밝기 \(n)%로 변경"
        case .date:return "현재 날짜와 시간"
        }
    }
    var icon:String {
        switch self {
        case .calendar:return "calendar"
        case .tasks:return "checklist"
        case .battery:return "battery.75percent"
        case .timer:return "timer"
        case .brightness:return "sun.max"
        case .date:return "clock"
        }
    }
    var valid:Bool {
        switch self {
        case .calendar(let n):return n==0 || n==1
        case .timer(let n):return (1...1440).contains(n)
        case .brightness(let n):return (1...100).contains(n)
        default:return true
        }
    }
    var changesDevice:Bool {
        switch self {case .timer,.brightness:return true;default:return false}
    }
}
struct PetRoutine:Identifiable,Codable,Equatable {
    var id=UUID()
    var name:String
    var steps:[LocalStep]
    var alarm:Int? // minutes after local midnight, reminder only
    var repeatsOnWeekdays=false
    var summary:String {steps.map(\.title).joined(separator:" → ")}
    var hasEffects:Bool {steps.contains(where:\.changesDevice)}
    var schedule:String? {
        guard let alarm else{return nil}
        return (repeatsOnWeekdays ? "평일 ":"매일 ")+String(format:"%02d:%02d",alarm/60,alarm%60)
    }
    var valid:Bool {
        !name.clean.isEmpty && name.count<=50 && !name.contains("\n") &&
        (1...6).contains(steps.count) && steps.allSatisfy(\.valid) &&
        Set(steps.map(\.icon)).count==steps.count && (alarm.map{(0..<1440).contains($0)} ?? true)
    }
    static var morning:PetRoutine {.init(name:"아침 준비",steps:[.calendar(0),.tasks,.battery])}
    static var evening:PetRoutine {.init(name:"내일 준비",steps:[.tasks,.calendar(1),.battery])}
    static var focus:PetRoutine {.init(name:"집중 시간",steps:[.timer(25)])}
}
struct PetTodo:Identifiable,Codable,Equatable {
    var id=UUID()
    var label:String
    var done=false
}
struct LocalBook:Codable {
    var routines=[PetRoutine]()
    var tasks=[PetTodo]()
    var recent=[[LocalStep]]()
    var suggested:PetRoutine? {
        for seq in recent.reversed() where !routines.contains(where:{$0.steps==seq}) {
            if recent.filter({$0==seq}).count>=2 {
                return PetRoutine(name:seq.count==1 ? seq[0].title:"자주 하는 일",steps:seq)
            }
        }
        return nil
    }
    mutating func remember(_ seq:[LocalStep]) {
        recent=Array((recent+[seq]).suffix(20))
    }
    func match(_ input:String)->PetRoutine? {
        let key=input.clean.sub(#"\s*(?:실행해\s*줘|실행|시작해\s*줘|열어\s*줘)$"#).clean
        if let exact=routines.first(where:{$0.name==input.clean || $0.name==key}) {return exact}
        let name=HabitCue.normalized(input)
        guard !name.isEmpty else{return nil}
        let candidates=routines.filter{HabitCue.normalized($0.name)==name}
        return candidates.count==1 ? candidates.first:nil
    }
    mutating func put(_ routine:PetRoutine)throws {
        guard routine.valid else {throw PetProblem.invalid}
        guard !routines.contains(where:{$0.id != routine.id && $0.name==routine.name}) else{throw PetProblem.duplicate}
        if let i=routines.firstIndex(where:{$0.id==routine.id}) {routines[i]=routine}
        else {routines.append(routine)}
    }
    func persist(_ url:URL)throws {
        let encoded=try JSONEncoder().encode(self)
        #if os(iOS)
        try encoded.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try encoded.write(to:url,options:.atomic)
        #endif
    }
    static func load(_ url:URL)throws->LocalBook {
        let book:LocalBook
        do{book=try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {return LocalBook()}
        guard book.routines.allSatisfy(\.valid),Set(book.routines.map(\.id)).count==book.routines.count else{throw PetProblem.invalid}
        return book
    }
}
enum PetProblem:Error,LocalizedError {
    case invalid,duplicate,calendar,notify,missing,interrupted,storage,batteryUnknown
    var errorDescription:String? {
        switch self {
        case .invalid:return "이름과 동작을 확인해 주세요. 같은 동작은 한 번씩 넣을 수 있어요."
        case .duplicate:return "같은 이름이 있어요. 다른 이름으로 저장해 주세요."
        case .calendar:return "일정은 캘린더 전체 접근을 허용해야 볼 수 있어요."
        case .notify:return "설정에서 두부 AI 알림을 허용해 주세요."
        case .missing:return "저장한 일을 찾을 수 없어요. 단축어에서 다시 선택해 주세요."
        case .interrupted:return "앱을 열고 내용을 확인한 뒤 다시 실행해 주세요."
        case .batteryUnknown:return "배터리 잔량을 확인하지 못했어요."
        case .storage:return "저장한 목록을 읽지 못했어요. 잠금 해제 후 앱을 다시 열어 주세요."
        }
    }
}
enum LocalRequest {
    case plan(PetRoutine), add(String), clarify(String)
    static func parse(_ raw:String)->Self? {
        guard raw.count<=480,raw.utf8.count<=4096 else{return nil}
        let q=raw.sub(#"\s+"#)
        if q.has("타이머","단축어","자동화","밝기","할일","일정","배터리","캘린더","스케줄","문자","검색","루틴","아침준비","내일준비") &&
            (q.has("하지마","말고","필요없","지않","지마","만약","있으면","하면","비어있으","이하면","이상이면","부족하면","때만","지말","금지해","마세요","지않아","알아서","적당히","그날","건드리지","하지는마","지말아","모르겠","혹은","잠깐만") ||
             (q.has("보내","전송","발송","문자") && q.has("검색","타이머","밝기","배터리")) ||
             (q.has("알람","타이머","밝기") && q.has("일정추가","일정새로추가","일정등록","일정삭제","일정변경"))){
            return .clarify("일부 동작이 모호하거나 지원되지 않아서 실행하지 않았어요. 필요한 동작만 다시 말해 주세요.")
        }
        let direct=compact(raw)
        if case .plan = direct{return direct}
        if case .add = direct{return direct}
        if q.has("할일추가","할일등록","할일에추가","할일로추가"){return direct}
        guard raw.has("시간","알림","날짜","며칠","요일","스케줄","일정","밝기","배터리","할 일","할일","투두","체크리스트","타이머","카운트다운","집중"),
              let clean=PetLanguage.normalize(raw) else{return direct}
        if case let .plan(r)=compact(clean){return .plan(r)}
        return direct
    }
    private static func compact(_ raw:String)->Self? {
        var q=raw.clean.replacingOccurrences(of:" ",with:"")
        if q.isEmpty || q.count>480 || q.has("설명만","번역","무슨뜻","초안","답장","하지마","하지말","말고","빼고","하지않","하지는마","취소","삭제","끄지","하지는말","기억해줘"){return nil}
        if q.has("할일추가","할일로추가","할일에추가","할일에넣어","할일등록","할일로등록","할일에등록") {
            let item=raw.sub(#"^할\s*일\s*(추가|등록)\s*[:：]?\s*"#).sub(#"\s*(?:을|를)?\s*할\s*일(?:로|에)?\s*(?:추가|등록|넣어)(?:해)?\s*(?:줘|주세요)?[.!]?$"#).clean
            guard !item.isEmpty,item != raw,item.count<=160,!item.has("\n","단축어","자동화","매일","내일","시까지","하지","보내줘","타이머","밝기","알려줘","알람","삭제해","완료해") else{return .clarify("‘우유 사기 할 일 추가’처럼 할 일 한 가지를 적어 주세요.")}
            return .add(item)
        }
        var alarm:Int?
        let weekdays=q.contains("평일")
        let time=q.groups(#"^(매일|평일)(오전|오후|아침|저녁)?(\d{1,2})(?:시(?:(\d{1,2})분|(반))?|:(\d{2}))에?"#)
        if !time.isEmpty {
            guard var hour=Int(time[3]),hour<24 else{return .clarify("알림 시간을 확인해 주세요.")}
            let minute=Int(time[4]) ?? Int(time[6]) ?? (time[5].isEmpty ? 0:30)
            if !time[2].isEmpty {
                guard (1...12).contains(hour) else{return .clarify("오전 또는 오후 1시부터 12시로 입력해 주세요.")}
                hour=hour%12+(time[2].has("오후","저녁") ? 12:0)
            }else if time[6].isEmpty && (1...12).contains(hour){return .clarify("알림을 받을 오전 또는 오후를 알려 주세요.")}
            guard minute<60 else{return .clarify("분은 0부터 59까지 입력해 주세요.")}
            alarm=hour*60+minute;q=String(q.dropFirst(time[0].count))
        }
        if q.has("매일","매주","평일","주말","시마다","도착하면","분후","끝나면","종료후","초뒤","분뒤","분마다"){return nil}
        let isPlan=q.has("단축어","루틴","자동화")
        q=q.sub(#"(?:단축어|루틴|자동화)(?:를|으로)?(?:만들어|생성해|짜|구성해|저장해|등록해)?(?:줘|주세요)?[.!?]?$"#)
        if q.has("시간표","체크해제","보내","발송","전화걸","메시지","방해금지","결제","볼륨","음량","잠금","저장하지"){return nil}
        let normalized=q.sub(#"(?:실행해줘|시작해줘|보여줘|알려줘|해줘|실행|시작|알림|확인|브리핑|[.!?])+$"#)
        if ["아침준비","아침","오늘","출근준비","오늘하루"].contains(normalized) && (q.has("브리핑","준비") || isPlan) {
            var r=PetRoutine.morning;r.alarm=alarm;r.repeatsOnWeekdays=weekdays;return .plan(r)
        }
        if ["퇴근준비","내일준비","저녁준비","저녁"].contains(normalized) {
            var r=PetRoutine.evening;r.alarm=alarm;r.repeatsOnWeekdays=weekdays;return .plan(r)
        }
        if !isPlan && alarm==nil && !q.has("타이머","집중","밝기","배터리","할일","현재시간","지금몇시","현재시각","지금시간","오늘날짜"){return nil}
        let pattern=#"(?:오늘|내일)?(?:일정|캘린더)|(?:남은|오늘)?할일(?:목록)?|배터리(?:잔량|상태)?|오늘날짜|현재시간|현재시각|지금시간|지금몇시|(?:화면)?밝기(?:를|는)?[0-9]{1,3}(?:%|퍼센트)|[0-9]{1,3}(?:%|퍼센트)(?:로)?(?:화면)?밝기|[0-9]{1,4}분(?:짜리)?(?:집중)?(?:타이머|카운트다운|집중)|(?:타이머|집중)[0-9]{1,4}분"#
        guard let rx=try? NSRegularExpression(pattern:pattern) else{return nil}
        var steps=[LocalStep]()
        for m in rx.matches(in:q,range:NSRange(q.startIndex...,in:q)) {
            guard let range=Range(m.range,in:q) else{return nil}
            let token=String(q[range])
            if token.has("일정","캘린더"){steps.append(.calendar(token.contains("내일") ? 1:0))}
            else if token.contains("할일"){steps.append(.tasks)}
            else if token.contains("배터리"){steps.append(.battery)}
            else if token.has("현재","지금","날짜"){steps.append(.date)}
            else if let n=Int(token.sub(#"\D"#)){
                steps.append(token.contains("밝기") ? .brightness(n):.timer(n))
            }
        }
        if steps.isEmpty{return nil}
        let residue=q.sub(pattern,"|")
            .sub(#"얼마나남았어|얼마남았어|같이|체크한|체크하고|확인한|설정하고|조절하고|열어주고|걸고|한뒤에|까지|알려주고|알려준|해주고|맞춘|줄여줘|올리고|올린|뒤|부터|지금|으로|이랑|끝나기전에|그런다음|그러고|그다음|한뒤|한다음|한다음에|뒤에|그리고|이어서|동시에|차례로|순서대로|한번에|먼저|마지막으로"#)
            .sub(#"보여주는|보여주고|보여줘|보여주세요|알려주는|알려주고|알려줘|틀어줘|맞춰줘|맞추는|맞추고|바꾼|바꿔줘|바꾸는|낮추고|낮춰줘|설정해줘|확인하는|확인한|확인해줘|확인하고|확인|시작하는|시작하고|시작한|시작해줘|시작|켜는|켠|켜고|켜줘|돌려줘|조회해줘|조회|보고|읽어줘|해줘|알림|브리핑|다음|하고"#)
            .sub(#"[|.,!?·+→랑와과도은는을를로에해후고줘]"#)
        guard residue.isEmpty else{return isPlan ? .clarify("일부 동작을 확인하기 어려워요. 단축어에서 동작과 순서를 직접 골라 주세요."):nil}
        let name=steps.count==1 ? steps[0].title : (steps.contains(.tasks) ? "하루 정리":"내 단축어")
        let r=PetRoutine(name:name,steps:steps,alarm:alarm,repeatsOnWeekdays:weekdays)
        guard r.valid else{return .clarify("밝기는 1~100%, 타이머는 1~1,440분으로 한 번씩 지정해 주세요.")}
        return .plan(r)
    }
}

extension PetRoutine {
    @MainActor func perform(_ execute:(LocalStep)async throws->String)async throws->[String] {
        guard valid else {throw PetProblem.invalid}
        var output=[String]()
        for step in steps {
            try Task.checkCancellation()
            output.append(try await execute(step))
        }
        return output
    }
}
