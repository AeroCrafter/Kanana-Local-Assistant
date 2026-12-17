import SwiftUI

struct WorkRow:Identifiable {
    let chatID:UUID
    let plan:AgentPlan
    let question:String
    var id:UUID {plan.id}
    var status:WorkFilter {
        if plan.cancelled{return .cancelled}
        if plan.problem != nil || plan.waitingOnEditor || plan.steps.contains(where:{$0.skipped}) {return .attention}
        if let i=plan.current {
            if plan.steps[i].tool == .compare || plan.steps[i].tool == .compose || plan.steps[i].handoffWaiting {return .attention}
            return .active
        }
        return .finished
    }
    var next:String {
        if let i=plan.current {return plan.steps[i].tool.owner.name+" · "+plan.steps[i].tool.title}
        return plan.progress
    }
    func matches(_ term:String,filter:WorkFilter,today:Bool,now:Date=Date())->Bool{
        guard filter == .all || filter==status,!today || Calendar.current.isDate(plan.created,inSameDayAs:now) else{return false}
        let words=term.lowercased().split(whereSeparator:{$0.isWhitespace})
        var fields=[question,plan.title,next,plan.draft]+plan.steps.map{$0.tool.title}
        for step in plan.steps {
            switch step.tool{
            case .calculate:fields.append("모임 정산 더치페이 나눠 비용")
            case .service(.train):fields.append("KTX 기차 코레일 열차 승차권")
            case .service(.kakao):fields.append("카톡 카카오톡 문자 전달")
            case .compare:fields.append("쇼핑 가격 비교 최저가")
            default:break
            }
        }
        let all=fields.joined(separator:" ").lowercased()
        return words.allSatisfy{all.contains($0)}
    }
}
extension AgentStep {
    var handoffWaiting:Bool {handedOff && result==nil}
}
enum WorkFilter:String,CaseIterable,Identifiable{
    case all="전체",attention="확인 필요",active="진행 중",finished="준비 완료",cancelled="취소"
    var id:String{rawValue}
}
extension ConversationStore{
    func workRows()throws->([WorkRow],Int){
        var unreadable=0
        var result=[WorkRow]()
        for id in try ordered(){
            guard let chat=try? read(id) else{unreadable+=1;continue}
            var prompt=""
            for line in chat.lines{
                if line.pet==nil{prompt=line.text}
                if let plan=line.assignment{result.append(WorkRow(chatID:id,plan:plan,question:prompt))}
            }
        }
        return (result.sorted{$0.plan.created>$1.plan.created},unreadable)
    }
}

struct WorkInbox:View {
    @ObservedObject var s:Session
    @State private var rows=[WorkRow]()
    @State private var term=""
    @State private var filter=WorkFilter.all
    @State private var today=false
    @State private var issue=""
    @Environment(\.dismiss) var dismiss
    var body:some View{
        NavigationStack{
            List {
                Section{
                    SearchEntry("맡긴 일이나 결과 찾기",text:$term,id:"workSearch")
                    Picker("상태",selection:$filter){ForEach(WorkFilter.allCases){Text($0.rawValue).tag($0)}}
                    Toggle("오늘 맡긴 일만",isOn:$today)
                }
                if !issue.isEmpty {Text(issue).foregroundStyle(.red)}
                let visible=rows.filter{$0.matches(term,filter:filter,today:today)}
                if visible.isEmpty{
                    ContentUnavailableView("표시할 작업이 없어요",systemImage:"tray",description:Text("입력창 위 ‘일 맡기기’에서 예시를 선택하거나 필터를 바꿔 보세요."))
                }else{
                    Section("이 아이폰 · \(visible.count)건") {
                        ForEach(visible){row in
                            Button{
                                if row.chatID != s.chatID{s.openConversation(row.chatID)}
                                guard s.chatID==row.chatID,let work=s.lines.compactMap(\.assignment).first(where:{$0.id==row.id}) else{issue="대화를 복구하지 못했어요. 기록을 다시 확인하세요.";return}
                                s.continueAfterInbox=work
                                dismiss()
                            }label:{
                                VStack(alignment:.leading,spacing:7){
                                    HStack{Text(row.plan.title).font(.headline).foregroundStyle(Color.ink);Spacer();Text(row.status.rawValue).font(.caption.bold())}
                                    Text(row.question).foregroundStyle(.secondary).lineLimit(2)
                                    Label(row.next,systemImage:"arrow.turn.down.right").font(.footnote)
                                }.padding(.vertical,6).privacySensitive()
                            }.accessibilityIdentifier("workRow")
                        }
                    }
                }
            }.scrollContentBackground(.hidden).background(Color.paper)
            .navigationTitle("작업함").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("닫기"){dismiss()}}
            .task{
                guard s.qaID==nil,!s.historyReady || s.persistConversation() else{issue="기록을 저장할 수 없어요.";return}
                let disk=s.chatFolder
                do {
                    let (found,skipped)=try await Task.detached(priority:.userInitiated){try disk.workRows()}.value
                    rows=found
                    if skipped>0 {issue="대화 \(skipped)개를 읽지 못해 제외했어요. 잠금을 풀고 작업함을 다시 열어 주세요."}
                }
                catch{issue="잠금 해제 후 기록을 확인해 주세요. 읽지 못한 파일은 그대로 유지했어요."}
            }
        }.tint(Color.clay)
    }
}

