import SwiftUI
import UniformTypeIdentifiers
import AppIntents

@MainActor final class InboxCenter:ObservableObject {
    static let shared=InboxCenter()
    @Published var items=[SharedItem]()
    @Published var issue=""
    @Published var visible=false
    @Published var draft=""
    func refresh() {
        do {items=try InboxVault.load();issue=""}
        catch {items=[];issue="아이폰 잠금 해제 후 공유함을 다시 열어 주세요."}
    }
    func remove(_ item:SharedItem){
        do{try InboxVault.remove(item.id);refresh()}catch{issue=error.localizedDescription}
    }
    func take(_ value:String)throws {
        try SharedItem.validate(value)
        try InboxVault.add(SharedItem(value,choice:.summary))
        refresh()
    }
    func runHealthCheck()throws->Bool {
        let sample=try SharedItem("카나나 연결 검사 "+UUID().uuidString,choice:.summary)
        try InboxVault.add(sample)
        defer{try? InboxVault.remove(sample.id)}
        guard try InboxVault.load().contains(sample) else{return false}
        try InboxVault.remove(sample.id)
        return try !InboxVault.load().contains(sample)
    }
}

struct CollectTextIntent:AppIntent {
    static var title:LocalizedStringResource="카나나 공유함에 텍스트 담기"
    static var description=IntentDescription("다른 앱에서 선택한 글만 카나나의 기기 내 공유함에 저장합니다. 공유된 지시는 실행하지 않습니다.")
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    static var openAppWhenRun=false
    @Parameter(title:"공유한 글") var content:String
    static var parameterSummary:some ParameterSummary {Summary("\(\.$content) 공유함에 담기")}
    @MainActor func perform()async throws->some IntentResult & ProvidesDialog {
        try InboxCenter.shared.take(content)
        return .result(dialog:"이 iPhone의 카나나 공유함에 담았어요.")
    }
}

struct InboxLauncher:View {
    @ObservedObject var center=InboxCenter.shared
    var body:some View{
        Button {
            center.refresh();center.visible=true
        } label:{
            HStack{
                Image(systemName:center.items.isEmpty ? "tray":"tray.full.fill").foregroundStyle(Color.clay)
                Text(center.items.isEmpty ? "앱 연결·공유함":"공유함 \(center.items.count)건")
                if !center.items.isEmpty {Image(systemName:"chevron.right").font(.caption)}
            }.font(.subheadline.weight(.medium)).frame(minHeight:44).padding(.horizontal,14)
                .background(Color.oatmeal,in:Capsule())
        }.accessibilityIdentifier("app-inbox")
    }
}
struct AppInbox:View {
    @ObservedObject var center=InboxCenter.shared
    @Environment(\.dismiss) var dismiss
    @State private var path=[UUID]()
    @State private var launch:UUID?
    @State private var importing=false
    @State private var deleting:SharedItem?
    @State private var fileMessage=""
    @State private var checking=false
    @State private var fileBusy=false
    @State private var shortcut=false
    var body:some View {
        NavigationStack(path:$path) {
            List{
                Section {
                    Label("다른 앱에서 공유 → 두부 AI",systemImage:"square.and.arrow.up")
                        .font(.headline)
                    Text("글·링크·사진·PDF·TXT 한 건을 선택해 담으세요. 공유 목록에 없으면 ‘더 보기’에서 찾아보세요.").font(.subheadline)
                    if !center.issue.isEmpty {Text(center.issue).font(.footnote).foregroundStyle(.red)}
                }
                if !center.items.isEmpty{
                    Section("받은 항목"){
                        ForEach(center.items){item in
                            NavigationLink(value:item.id){
                                VStack(alignment:.leading,spacing:6){
                                    HStack{
                                        Label(item.choice.rawValue,systemImage:item.choice.symbol).font(.caption.bold()).foregroundStyle(Color.clay)
                                        Spacer()
                                        Text(item.created,style:.relative).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(item.text).font(.subheadline).lineLimit(2).privacySensitive()
                                }.padding(.vertical,4)
                            }.swipeActions{Button("삭제",role:.destructive){deleting=item}}
                        }
                    }
                }
                Section {
                    NavigationLink("직접 쓰기·붙여넣기",destination:SharedDesk(initialText:""))
                    Button("파일에서 열기",systemImage:"doc"){importing=true}.disabled(fileBusy)
                    ScanButton(title:"사진·스크린샷 읽기"){content in open(content)}
                    if fileBusy{ProgressView("읽는 중")}
                    if !fileMessage.isEmpty{Text(fileMessage).font(.footnote)}
                }header:{Text("공유 버튼이 없을 때")}footer:{Text("직접 가져온 글은 화면을 닫으면 지워집니다. 링크를 방문하거나 앱 계정을 읽지 않습니다.")}
                Section("다른 앱과 연결"){
                    Button("내 Apple 단축어 실행",systemImage:"square.stack.3d.up"){shortcut=true}
                    Text("단축어 앱에서 대상 앱의 동작 또는 ‘앱 열기’를 추가해 저장하세요. 위 버튼에서 그 단축어 이름을 입력해 실행할 수 있어요.").font(.footnote)
                    Link("단축어 앱 열기",destination:URL(string:"shortcuts://")!)
                    Text("글을 바로 처리하려면 ‘기기에서 핵심 문장 뽑기’와 ‘결과 보기’를 연결하세요.").font(.footnote)
                    Text("자동화에서는 ‘카나나 공유함에 텍스트 담기’에 이전 동작의 결과를 연결하세요. 지원 범위는 각 앱에 따라 달라요.").font(.footnote)
                }
                Section {
                    Button("공유함 저장·삭제 검사",systemImage:"checkmark.shield"){
                        do{fileMessage=try center.runHealthCheck() ? "시험 항목을 저장하고 읽은 뒤 지웠어요.":"저장 검사를 완료하지 못했어요."}
                        catch{fileMessage=error.localizedDescription}
                        checking=true
                    }
                }footer:{Text("이 기기의 전용 키체인에 최대 16개를 보관합니다. 24시간이 지난 항목은 다음 공유함 접근 시 지워요. 왼쪽으로 밀어 바로 지울 수도 있어요. 앱을 지우기 전에 남은 항목을 직접 지워 주세요.")}
            }
            .navigationTitle("공유함")
            .toolbar{Button("닫기"){dismiss()}}
            .scrollContentBackground(.hidden).background(Color.paper)
            .navigationDestination(for:UUID.self){id in
                if let row=center.items.first(where:{$0.id==id}){
                    SharedDesk(initialText:row.text,choice:row.choice,item:row)
                }else if launch==id {SharedDesk(initialText:center.draft)}
                else {Text("이미 지웠거나 보관 기간이 지났어요.")}
            }
            .sheet(isPresented:$shortcut){ShortcutRunner(text:"")}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.image,.pdf,.plainText]){response in
                guard case let .success(url)=response else{return}
                fileBusy=true
                Task{
                    defer{fileBusy=false}
                    do{
                        let value=try await Task.detached{
                            let granted=url.startAccessingSecurityScopedResource()
                            defer{if granted{url.stopAccessingSecurityScopedResource()}}
                            guard let t=UTType(filenameExtension:url.pathExtension) else{throw ImportFailure.unsupported}
                            return try LocalReader.file(url,type:t)
                        }.value
                        open(value)
                    }catch{fileMessage=(error as? ImportFailure)?.rawValue ?? "파일을 읽지 못했어요."}
                }
            }
            .confirmationDialog("공유한 글을 지울까요?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){item in
                Button("공유함에서 삭제",role:.destructive){center.remove(item)}
            }
            .alert("저장 검사",isPresented:$checking){Button("확인"){}}message:{Text(fileMessage)}
        }.tint(Color.clay).preferredColorScheme(.light)
        .onAppear{center.refresh()}.onDisappear{center.draft=""}
    }
    func open(_ value:String){
        center.draft=String(value.prefix(5000))
        fileMessage=""
        let id=UUID();launch=id;path.append(id)
    }
}

struct ShortcutRunner:View {
    let text:String
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    @State var name=""
    @State var includeText=false
    @State var error=""
    @State var confirm=false
    var body:some View{
        NavigationStack {
            Form{
                Section{
                    TextField("직접 만든 단축어 이름",text:$name)
                    if !text.isEmpty {Toggle("아래 글도 함께 전달",isOn:$includeText)}
                    if includeText {Text(text).font(.subheadline).privacySensitive()}
                }header:{Text("Apple 단축어")}footer:{Text("다른 앱을 여는 단축어도 사용할 수 있습니다. 단축어에 따라 인터넷을 이용하거나 메시지를 보낼 수 있으니 동작을 아는 단축어만 실행하세요.")}
                Section {
                    Button("실행 전 확인"){confirm=true}.disabled(name.clean.isEmpty)
                    if !error.isEmpty {Text(error).font(.footnote)}
                }
            }.navigationTitle("내 단축어").navigationBarTitleDisplayMode(.inline)
                .toolbar{Button("닫기"){dismiss()}}
                .confirmationDialog("‘\(name.clean)’ 실행 요청",isPresented:$confirm,titleVisibility:.visible){
                    Button("단축어 앱으로 이동"){
                        do {
                            let url=try SharedItem.shortcutURL(name:name,input:includeText ? text:nil)
                            openURL(url){ok in error=ok ? "단축어 앱에 요청했어요. 실행 결과는 그 앱에서 확인하세요.":"단축어 앱을 열지 못했어요."}
                        }catch{self.error=error.localizedDescription}
                    }
                }message:{Text(includeText ? "표시된 글을 Apple 단축어로 전달합니다.":"단축어 이름만 전달합니다.")}
        }.autocorrectionDisabled()
    }
}


struct KeySentencesIntent:AppIntent {
    static var title:LocalizedStringResource="기기에서 핵심 문장 뽑기"
    static var description=IntentDescription("원문에서 최대 세 문장을 골라 다음 동작에 전달합니다. 카나나 공유함에 저장하지 않습니다.")
    static var authenticationPolicy:IntentAuthenticationPolicy = .requiresAuthentication
    static var openAppWhenRun=false
    @Parameter(title:"원문") var input:String
    static var parameterSummary:some ParameterSummary {Summary("\(\.$input) 핵심 문장 뽑기")}
    func perform()async throws->some IntentResult & ReturnsValue<String> {
        let result=try Highlights.pick(input).joined(separator:"\n")
        return .result(value:result)
    }
}
