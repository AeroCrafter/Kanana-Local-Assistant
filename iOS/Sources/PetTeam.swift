import Foundation

extension AgentTool {
    var owner:Friend {
        switch self {
        case .weather:return .chick
        case .calendar,.agenda,.service(.train):return .seal
        case .calculate,.compare:return .cat
        case .service(.kakao),.compose,.summarize:return .rabbit
        case .service:return .fox
        case .todo:return .dog
        }
    }
    var title:String {
        switch self {
        case .service(.train):return "코레일 예매 준비"
        case .service(.kakao):return "카카오톡 공유 준비"
        case .service(let app):return app.rawValue+"에서 확인"
        case .calendar:return "캘린더에 일정 저장"
        case .agenda:return "일정 확인"
        case .weather:return "예보 확인"
        case .todo:return "내 할 일에 추가"
        case .calculate:return "한 사람당 금액 계산"
        case .compare:return "배송비 포함 금액 비교"
        case .summarize:return "핵심 문장 추출"
        case .compose:return "전달할 문구 작성"
        }
    }
}

extension AgentPlan {
    var team:[Friend] {
        steps.reduce(into:[Friend.dog]){ if !$0.contains($1.tool.owner){$0.append($1.tool.owner)} }
    }
    var draft:String {
        let parts=steps.compactMap { step -> String? in
            guard !step.skipped,let result=step.result else{return nil}
            switch step.tool {
            case .service(.kakao),.compose:return nil
            case .service(.train) where steps.contains(where:{$0.tool == .calendar && $0.result != nil && !$0.skipped}):return nil
            default:return result
            }
        }
        return parts.joined(separator:"\n")
    }
    // These steps only transform the supplied values. No permissions or app launches.
    mutating func advanceLocally(style:String="정중하게") {
        problem=nil
        while let i=current {
            let step=steps[i]
            switch step.tool {
            case .calculate:
                guard let result=JobType.calc(step.input) else{problem="나눌 금액과 인원수를 확인해 주세요.";return}
                steps[i].result=result
            case .summarize:
                guard let lines=try? Highlights.pick(step.input),!lines.isEmpty else{problem="요약할 원문을 확인해 주세요.";return}
                steps[i].result=lines.joined(separator:" ")
            case .compose:
                let body=draft
                guard !body.isEmpty else{return}
                let intro=style.has("친근","편하게","반말") ? "알려줄게! ":"안녕하세요. "
                steps[i].result=intro+body
            case .service(.kakao):
                if steps[i].input.isEmpty,let line=steps.last(where:{$0.tool == .compose && !$0.skipped})?.result {
                    steps[i].input=line
                }
                return
            default:return
            }
        }
    }
    mutating func accept(_ stepID:UUID,_ result:String,style:String="정중하게",skip:Bool=false) {
        guard let i=current,steps[i].id==stepID,!result.clean.isEmpty else{return}
        steps[i].skipped=skip
        steps[i].result=result
        advanceLocally(style:style)
    }
    mutating func setTicket(_ stepID:UUID,from:String,to:String,departure:Date,minutes:Int) throws {
        guard let i=current,steps[i].id==stepID,steps[i].tool == .service(.train),
              !from.clean.isEmpty,!to.clean.isEmpty,from.clean != to.clean,
              [from,to].allSatisfy({$0.count<=30 && !ConversationStore.sensitive($0) && !$0.contains("\n")}),
              departure>Date(),(1...1440).contains(minutes) else{throw PetProblem.invalid}
        let trip=from.clean+" → "+to.clean+" KTX"
        event=EventPlan(title:trip,date:departure,minutes:minutes)
        accept(stepID,"\(dayLabel(departure)) \(clock(departure)) \(trip)")
    }
    static func comparison(first:String,second:String,firstName:String,secondName:String)->String? {
        guard let a=Quote.amount(first),let b=Quote.amount(second),a>0,b>0 else{return nil}
        if a==b{return "두 곳 모두 \(a.formatted())원이에요."}
        return "\(a<b ? firstName:secondName) \(min(a,b).formatted())원 · \((max(a,b)-min(a,b)).formatted())원 더 저렴해요."
    }
}
