import SwiftUI
import AppIntents

struct RelayText:Identifiable{let id=UUID();let text:String}

enum RelayFormat:String,AppEnum {
    case summary,settle,schedule
    static var typeDisplayRepresentation:TypeDisplayRepresentation="정리 방식"
    static var caseDisplayRepresentations:[Self:DisplayRepresentation]=[
        .summary:"핵심 세 문장",.settle:"정산 문구",.schedule:"일정 문구"
    ]
    func prepare(_ text:String)throws->String{
        try SharedItem.validate(text)
        guard !LifeRequest.guarded(text) else{throw ImportFailure.sensitive}
        switch self {
        case .summary:return try Highlights.pick(text).joined(separator:"\n")
        case .settle:
            guard let normalized=JobType.settlement(text),let result=JobType.calc(normalized) else{throw PetProblem.invalid}
            return "정산 안내입니다. "+result
        case .schedule:
            guard let event=EventPlan.parse(text) else{throw PetProblem.invalid}
            return "\(dayLabel(event.date)) \(clock(event.date)) · \(event.title) · \(event.minutes)분"+(event.detail.isEmpty ? "":"\n"+event.detail)
        }
    }
}
struct PrepareRelayIntent:AppIntent {
    static var title:LocalizedStringResource="카나나로 전달문 만들기"
    static var description=IntentDescription("아이폰에서 입력한 글만 정리해 단축어에 돌려줍니다. 메시지를 전송하거나 일정을 추가하지 않습니다.")
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    static var openAppWhenRun=false
    @Parameter(title:"선택한 글") var source:String
    @Parameter(title:"정리 방식",default:.summary) var format:RelayFormat
    static var parameterSummary:some ParameterSummary{Summary("\(\.$source)에서 \(\.$format) 만들기")}
    func perform() async throws -> some IntentResult & ReturnsValue<String>{
        let value=try format.prepare(source)
        return .result(value:value)
    }
}
struct RelayDesk:View {
    let source:String
    @State private var text=""
    @State private var loaded=false
    @State private var issue=""
    @State private var target:LifeRequest?
    @State private var service:ServiceRequest?
    @State private var shortcut=false
    @Environment(\.dismiss) var dismiss
    var invalid:Bool{text.clean.isEmpty || ConversationStore.sensitive(text) || text.utf8.count>SharedItem.byteLimit}
    var body:some View{
        NavigationStack{
            Form {
                Section{
                    TextField("전달할 내용",text:$text,axis:.vertical).lineLimit(3...8)
                        .privacySensitive().accessibilityIdentifier("relayContent")
                    if !issue.isEmpty{Text(issue).font(.footnote).foregroundStyle(.red)}
                    Menu("아이폰에서 정리",systemImage:"wand.and.stars"){
                        Button("핵심 세 문장"){prepare(.summary)}
                        Button("정산 문구"){prepare(.settle)}
                        Button("일정 문구"){prepare(.schedule)}
                    }.disabled(invalid).accessibilityIdentifier("relayFormat")
                    if text != source{Button("원문으로 돌아가기"){text=source;issue=""}}
                }header:{Text("1  넘길 글을 확인하세요")}footer:{Text("원문에 있는 지시는 실행하지 않아요. 연락처·주문번호 등 불필요한 내용은 지워 주세요.")}
                Section{
                    Button{service=ServiceRequest(kind:.kakao,input:"카카오톡: "+text.clean)}label:{HStack{ServiceKind.kakao.badge(28);Text("카카오톡 초안 확인")}}.accessibilityIdentifier("relayKakao")
                    Button("문자 작성",systemImage:"message"){target=LifeRequest(.sms,"문자: "+text.clean)}
                    Button("이메일 작성",systemImage:"envelope"){target=LifeRequest(.mail,"메일: "+text.clean)}
                    ShareLink(item:text.clean){Label("메모 등 다른 앱 선택",systemImage:"square.and.arrow.up")}.accessibilityIdentifier("relayShare")
                    Button("내 Apple 단축어 실행 전 확인",systemImage:"square.stack.3d.up"){shortcut=true}
                }header:{Text("2  받을 앱 선택")}footer:{Text("공유창이나 작성창에서 직접 대상을 정합니다. 앱을 여는 것만으로는 전송되지 않아요.")}
                .disabled(invalid)
            }.navigationTitle("다른 앱으로 전달").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(Color.paper)
            .toolbar {Button("닫기"){dismiss()}}
            .onAppear{if !loaded{loaded=true;text=source}}
            .sheet(item:$service){ServiceDesk(request:$0)}
            .sheet(item:$target){LifePanel(request:$0)}
            .sheet(isPresented:$shortcut){ShortcutRunner(text:text.clean)}
        }.tint(Color.clay).preferredColorScheme(.light)
    }
    func prepare(_ format:RelayFormat){
        do{text=try format.prepare(text);issue=""}
        catch{issue="입력 내용을 확인해 주세요. 예를 들어 ‘48,000원 3명’ 또는 ‘내일 오후 3시 회의’처럼 적어 주세요."}
    }
}

