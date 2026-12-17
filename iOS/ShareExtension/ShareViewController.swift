import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController:UIViewController {
    private var loader:Task<Void,Never>?
    private var completed=false
    private let model=IncomingModel()
    override func viewDidLoad(){
        super.viewDidLoad()
        let page=ShareComposer(model:model){[weak self] send in
            guard let self,!self.completed else{return}
            self.completed=true
            self.loader?.cancel()
            self.model.content=""
            if send {self.extensionContext?.completeRequest(returningItems:[],completionHandler:nil)}
            else {self.extensionContext?.cancelRequest(withError:NSError(domain:NSCocoaErrorDomain,code:NSUserCancelledError))}
        }
        let host=UIHostingController(rootView:page)
        addChild(host);host.view.frame=view.bounds;host.view.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        view.addSubview(host.view);host.didMove(toParent:self)
        let entries=extensionContext?.inputItems.compactMap{$0 as? NSExtensionItem} ?? []
        let list=entries.flatMap{$0.attachments ?? []}
        loader=Task { [weak self] in
            guard let self else{return}
            defer{model.loading=false}
            do {
                let result:String
                if list.count==1,let provider=list.first {
                    result=try await Self.receive(provider)
                }else if list.isEmpty,let raw=entries.first?.attributedContentText?.string {
                    result=String(raw.prefix(5000))
                }else {throw ImportFailure.unsupported}
                try Task.checkCancellation()
                model.content=result
                if result.contains("원"){model.choice = .shop}
                else if result.hasPrefix("https://") || result.hasPrefix("http://"){model.choice = .ask}
            }catch{model.error=(error as? ImportFailure)?.rawValue ?? "내용을 읽을 수 없어요. 필요한 글을 붙여 넣어 주세요."}
        }
    }
    private static func receive(_ p:NSItemProvider)async throws->String {
        for type in [UTType.pdf,.image,.plainText,.url,.fileURL] where p.hasItemConformingToTypeIdentifier(type.identifier) {
            if type == .url || type == .fileURL {
                let item=try await p.loadItem(forTypeIdentifier:type.identifier,options:nil)
                guard let url=item as? URL else {throw ImportFailure.badURL}
                if url.isFileURL {throw ImportFailure.unsupported}
                return try SharedItem.link(url)
            }
            if type == .plainText {
                let item=try await p.loadItem(forTypeIdentifier:type.identifier,options:nil)
                if let string=item as? String{return String(string.prefix(5000))}
                if let data=item as? Data{return try LocalReader.extract(data,type:.plainText)}
                if let url=item as? URL,url.isFileURL{
                    return try await withCheckedThrowingContinuation{continuation in
                        p.loadFileRepresentation(forTypeIdentifier:type.identifier){file,_ in
                            guard let file else{continuation.resume(throwing:ImportFailure.unsupported);return}
                            do {continuation.resume(returning:try LocalReader.file(file,type:.plainText))}
                            catch{continuation.resume(throwing:error)}
                        }
                    }
                }
                if let rich=item as? NSAttributedString{return String(rich.string.prefix(5000))}
                continue
            }
            let id=p.registeredTypeIdentifiers.first{UTType($0)?.conforms(to:type)==true} ?? type.identifier
            return try await withCheckedThrowingContinuation{continuation in
                p.loadFileRepresentation(forTypeIdentifier:id){url,_ in
                    guard let url else{continuation.resume(throwing:ImportFailure.unsupported);return}
                    // File representation is valid only inside the callback.
                    do{continuation.resume(returning:try LocalReader.file(url,type:type))}
                    catch{continuation.resume(throwing:error)}
                }
            }
        }
        throw ImportFailure.unsupported
    }
}
@MainActor final class IncomingModel:ObservableObject {
    @Published var content=""
    @Published var choice:InboxChoice = .summary
    @Published var error=""
    @Published var loading=true
}
struct ShareComposer:View {
    @ObservedObject var model:IncomingModel
    let finish:(Bool)->Void
    @State private var saved=false
    @State private var extracted=""
    @State private var copied=false
    @Environment(\.scenePhase) private var phase
    var body:some View {
        NavigationStack{
            if saved {
                VStack(spacing:16){
                    Image(systemName:"checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                    Text("공유함에 담았어요").font(.title2.bold())
                    Text("두부 AI를 열고 ‘공유함’에서\n\(model.choice.rawValue) 작업을 이어가세요.").multilineTextAlignment(.center)
                    Button("완료"){finish(true)}.buttonStyle(.borderedProminent)
                }.padding()
            }else{
                Form {
                    Section{
                        Picker("할 일",selection:$model.choice){
                            ForEach(InboxChoice.allCases){action in Label(action.rawValue,systemImage:action.symbol).tag(action)}
                        }
                        if model.loading {ProgressView("이 기기에서 글자 읽는 중")}
                        else {
                            TextEditor(text:$model.content).frame(minHeight:144).autocorrectionDisabled().textInputAutocapitalization(.never)
                            Text("\(model.content.utf8.count.formatted()) / 3,000 바이트").font(.caption).foregroundStyle(.secondary)
                        }
                    }header:{Label("기기에 남길 내용",systemImage:"lock")}footer:{
                        Text("앞부분 최대 5,000자, PDF는 첫 3쪽에서 글만 읽어요. 필요한 부분만 남기세요. 링크는 자동으로 열지 않아요.")
                    }
                    if !model.loading && !model.content.isEmpty {
                        Section{
                            Button("지금 핵심 문장 뽑기",systemImage:"text.quote"){
                                do{
                                    extracted=try Highlights.pick(model.content).joined(separator:"\n")
                                    model.error="";copied=false
                                }catch ImportFailure.badURL{model.error="링크만 받았어요. 페이지에서 글을 선택해 공유해 주세요."}
                                catch{model.error=error.localizedDescription}
                            }
                            if !extracted.isEmpty{
                                Text(extracted).font(.subheadline).textSelection(.enabled)
                                Button(copied ? "이 기기에 복사했어요":"핵심 문장 복사",systemImage:"doc.on.doc"){
                                    UIPasteboard.general.setItems([["public.utf8-plain-text":extracted]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                                    copied=true
                                }
                            }
                        }footer:{Text("원문에서 최대 세 문장을 고릅니다. 공유함에 담기 전에는 저장하지 않아요.")}
                        .onChange(of:model.content){_,_ in extracted="";copied=false}
                    }
                    Section{
                        if !model.error.isEmpty{Text(model.error).foregroundStyle(.red).font(.footnote)}
                        Button("카나나 공유함에 담기",systemImage:"tray.and.arrow.down"){
                            do{
                                try InboxVault.add(SharedItem(model.content,choice:model.choice))
                                model.content="";saved=true
                            }catch{model.error=error.localizedDescription}
                        }.disabled(model.loading || model.content.isEmpty)
                    }footer:{Text("글만 이 iPhone에 저장해요. 24시간이 지난 항목은 다음에 공유함에 접근할 때 지워집니다. 비밀 번호는 넣지 마세요.")}
                }.navigationTitle("두부 AI").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("취소"){finish(false)}}}
            }
        }.tint(Color(red:0.69,green:0.29,blue:0.16))
        .overlay{if phase == .background {Color(uiColor:.systemBackground).ignoresSafeArea()}}
    }
}
