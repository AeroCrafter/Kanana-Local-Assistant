import Foundation

extension Session {
    // This runs only under the existing development QA entry point. No address
    // book or calendar access, external requests, device changes or real chat files.
    func checkAgent(_ key:String, recovering:String?) async throws -> [String:String] {
        let fixture=recovering ?? key
        guard key==qaID,fixture.count==12,fixture.allSatisfy(\.isHexDigit) else{throw PetProblem.invalid}
        let dir=LocalHost.support.appendingPathComponent("AgentQA",isDirectory:true).appendingPathComponent(fixture,isDirectory:true)
        let disk=ConversationStore(root:dir)
        if recovering != nil {
            let ids=try disk.ordered()
            guard ids.count==1,let id=ids.first else{throw PetProblem.storage}
            let previous=try disk.read(id)
            guard previous.lines.last?.assignment?.title=="기차 여행 준비",
                  previous.lines.last?.assignment?.pending==true,
                  previous.lines.last?.assignment?.steps.first?.result==nil,
                  previous.draft=="내일 다시 확인",
                  previous.lines.first?.text=="두부야 온디바이스로 작동해?" else{throw PetProblem.storage}
            try FileManager.default.removeItem(at:disk.file(id))
            return ["restored":"true","draft":"true","pending":"true","removed":String(try disk.ordered().isEmpty)]
        }
        guard agentTest,try disk.ordered().isEmpty else{throw PetProblem.storage}
        let meter=InferenceControl.shared
        meter.startMeasurement()
        var result=[String:String]()
        defer{lines=[]}
        for (tag,q) in [
            ("identity","두부야 온디바이스로 작동해?"),
            ("energy","열이 나도 사용할 수 있어?"),
            ("settle","48,000원 3명이 나눠서 카톡으로 알려줘"),
            ("prices","네이버와 쿠팡에서 우유 가격 비교하고 카톡으로 알려줘"),
            ("civil","정부24 등본 발급 준비하고 카톡으로 알려줘"),
            ("market","당근에서 자전거 찾아보고 카톡으로 알려줘"),
            ("briefing","내일 부산 날씨랑 일정 확인하고 카톡으로 알려줘"),
            ("rail","내일 오후 3시 서울에서 부산 KTX 2명 예매하고 일정에 넣고 가족에게 카톡으로 알려줘")
        ]{
            // Never send a missing or ambiguous QA plan down a generic generation path.
            if tag != "identity" && tag != "energy" && AgentPlan.parse(q)==nil {
                result[tag]="unmatched";continue
            }
            await respond(q)
            if let work=lines.last?.assignment {
                result[tag]=work.steps.map{$0.tool.title}.joined(separator:"|")
                result[tag+".team"]=work.team.map(\.name).joined(separator:" ")
                result[tag+".done"]=String(work.doneCount)
                if tag=="settle" {result["message"]=work.steps.last?.input}
            }else{result[tag]=lines.last?.text}
        }
        let find="네이버와 쿠팡, 지마켓에서 제주 삼다수 500ml 20개 가격 비교해줘"
        await respond(find)
        if case .life(let comparison)=lines.last?.actions.first,comparison.tool == .shop{
            result["compareRoute"]=MarketCatalog.term(comparison.text)
        }
        lines.removeLast(2)
        let chat=SavedConversation(id:UUID(),lines:lines,draft:"내일 다시 확인")
        try disk.write(chat)
        let copy=try disk.read(chat.id)
        result["stored"]=String(copy.lines.count==lines.count && copy.draft==chat.draft)
        result["cancelledInput"]=String(AgentPlan.parse("KTX 예매하지 마. 카톡도 보내지 마")==nil)
        result["privateInput"]=String(AgentPlan.parse("인증번호 123456을 카톡으로 보내고 일정에 넣어줘")==nil)
        result["locallyCompared"]=AgentPlan.comparison(first:"14700",second:"13900",firstName:"네이버",secondName:"쿠팡")
        result["thermalPolicy"]=[0,1,2,3].map{String(InferenceControl.policy(stopped:false,heat:$0,lowPower:false))}.joined(separator:",")
        result["powerPolicy"]=String(InferenceControl.policy(stopped:false,heat:0,lowPower:true))
        for (k,v) in meter.finishMeasurement(){result[k]=v}
        return result
    }
}
