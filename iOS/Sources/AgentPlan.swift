import Foundation

// A plan is data. Only the in-app executor can turn an approved step into an action.
enum AgentTool: Codable, Equatable {
    case service(ServiceKind), weather, calendar, agenda, todo, calculate, compare, summarize, compose
}
struct AgentStep: Codable, Identifiable, Equatable {
    var id=UUID()
    var tool:AgentTool
    var input:String
    var result:String?
    var note=""
    var secondary=""
    var handedOff=false
    var skipped=false
}
struct AgentPlan: Codable, Identifiable, Equatable {
    var id=UUID()
    var title:String
    var steps:[AgentStep]
    var created=Date()
    var cancelled=false
    var problem:String?
    var event:EventPlan?
    var ticketFrom=""
    var ticketTo=""
    var ticketDate:Date?
    var tripMinutes=120
    var city=""
    var audit=[String]()
    var waitingOnEditor=false
    var current:Int? {cancelled ? nil:steps.firstIndex{$0.result==nil}}
    var pending:Bool {current != nil}
    var doneCount:Int {steps.filter{$0.result != nil}.count}
    var previous:String {steps.compactMap{$0.skipped ? nil:$0.result}.last ?? ""}
    var progress:String {
        if cancelled {return "취소됨"}
        if problem != nil {return "확인 필요"}
        if pending {return "\(doneCount)/\(steps.count) · 진행 중"}
        if steps.contains(where:\.skipped) {return "일부 건너뜀"}
        return "준비 완료"
    }

    static func parse(_ raw:String, now:Date=Date(),home:String="")->Self? {
        if raw.sub(#"\s+"#).has("기억해","메모해","영어로번역","번역해"){return nil}
        let text=ServiceKind.withoutExclusions(raw)
        let q=ServiceBook.normalize(text)
        guard !q.isEmpty, text.count<=480, !ServiceBook.blocked(text),
              !q.has("하지마","보내지","말아줘","하지않","건드리지","열지","금지","취소","삭제","안보내","안할래","안해도","하지말","하지는","필요없","설명만","예시만","번역해","기억해","자동화","단축어") else{return nil}
        let kinds=ServiceKind.explicit(text)
        let rail=kinds.contains(.train)
        let send=kinds.contains(.kakao) || q.has("가족한테알려","가족에게알려","엄마에게알려","아내에게알려","와이프한테알려","문구까지","문구도","문구를","알릴문구")
        let calendar=q.has("캘린더","달력","일정","스케줄") && q.has("등록","저장","추가","넣","기록","잡아","만들")
        let agenda=q.has("일정","캘린더","약속") && !calendar && q.has("알려","정리","확인","조회","보여","브리핑")
        let weather=q.has("날씨","예보","우산")
        let todo=q.has("할일") && q.has("추가","저장","넣","등록")
        let summary=q.has("요약","핵심문장")
        let prices=q.has("가격비교","최저가","비교해","가격을비교","가격비교하고") && (kinds.contains(.coupang) || kinds.contains(.market))
        let split=JobType.settlement(text)
        let calc=split != nil && q.has("나눠","나누","더치","정산","분할")
        let twoApps=kinds.count>=2 && q.has("비교","하고","찾아","알려","보고","보내","정리","준비","검색")
        let multi=(send && (rail || calendar || agenda || weather || todo || summary || calc || twoApps)) ||
            (rail && calendar) || prices || (weather && agenda && q.has("브리핑","함께정리","한번에","정리해")) ||
            (todo && calendar)
        guard multi else{return nil}
        var steps=[AgentStep]()
        func add(_ tool:AgentTool,_ input:String){steps.append(AgentStep(tool:tool,input:input))}
        let first=text.components(separatedBy:CharacterSet(charactersIn:"\n;")).first ?? text
        let fragment=first.sub(#"\s*(?:알아보(?:고|면)|예매하(?:고|면)|예약하(?:고|면)|찾(?:고|아서)|검색하(?:고|면)|확인하(?:고|면)|한\s*뒤|그리고|카톡으로|카카오톡으로|일정에|캘린더에).*"#).clean
        var event:EventPlan?
        if rail {
            let anchor=EventPlan.day(text,now:now).map { value -> String in
                let df=DateFormatter()
                df.locale=Locale(identifier:"ko_KR");df.dateFormat="yyyy년 M월 d일"
                return df.string(from:value)+" "
            } ?? ""
            let railway=fragment.sub(#"(?:다음\s*주|이번\s*주)?\s*[월화수목금토일]요일|내일|모레|오늘"#).clean
            add(.service(.train),anchor+(railway.isEmpty ? "KTX":railway))
        }
        if weather {
            let city=Weather.cities.keys.sorted{$0.count>$1.count}.first{text.contains($0)} ?? home
            add(.weather,(city+" "+text).clean)
        }
        if agenda {add(.agenda,text)}
        if calc,let split {add(.calculate,split)}
        if summary {
            let source=text.components(separatedBy:"요약").first?.clean ?? ""
            add(.summarize,source)
        }
        if prices {
            let item=fragment.sub(#"(?i)(?:네이버|쿠팡|당근마켓|당근)(?:에서|이랑|하고|과|랑|와|도)?|(?:의\s*)?(?:최저가|가격|비교).*"#).clean
            let stores=kinds.filter{[ServiceKind.naver,.market,.coupang].contains($0)}
            for provider in stores {add(.service(provider),item)}
            add(.compare,item)
        } else if twoApps {
            for provider in kinds where provider != .kakao && provider != .train {
                add(.service(provider),provider.seed(fragment))
            }
        }
        if calendar {
            if !rail {
                let subject=text.sub(#"\s*(?:등록|추가|저장|넣어|넣)(?:해)?\s*(?:주고|하고|고|한\s*뒤).*"#).clean
                event=EventPlan.parse(subject)
            }
            add(.calendar,rail ? "예매한 승차권을 기준으로 등록":text)
        }
        if todo {
            let label=text.sub(#"^(?:할\s*일(?:에|로)?\s*)"#).sub(#"\s*(?:할\s*일(?:에|로)?\s*)?(?:추가|등록|넣어|저장).*"#).clean
            add(.todo,label)
        }
        if send {
            add(.compose,"")
            if kinds.contains(.kakao) {add(.service(.kakao),"")}
        }
        guard steps.count>=2 else{return nil}
        let title=rail ? "기차 여행 준비":(prices ? "쇼핑 가격 비교":(calc ? "함께 쓴 돈 정산":(weather ? "생활 브리핑":(calendar ? "일정과 연락":(summary ? "요약과 전달":"내가 맡긴 일")))))
        var plan=Self(title:title,steps:steps,created:now,event:event)
        if rail {
            let train=TrainPlan(text,now:now)
            plan.ticketFrom=train.from
            plan.ticketTo=train.to
            if train.hasDay && train.hasTime {plan.ticketDate=train.date}
        }
        if let weather=steps.first(where:{$0.tool == .weather}){
            plan.city=Weather.cities.keys.first{weather.input.contains($0)} ?? ""
        }
        return plan
    }
}
