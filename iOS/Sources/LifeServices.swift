import SwiftUI
import LocalAuthentication
import ContactsUI
import MessageUI
import PhotosUI
import Vision
import ImageIO
import Translation

@MainActor final class PrivacyGate:ObservableObject {
    static let shared=PrivacyGate()
    @Published var enabled=UserDefaults.standard.bool(forKey:"lockPet")
    @Published var failure=""
    @Published var working=false
    private var shield:UIWindow?
    private var locked=UserDefaults.standard.bool(forKey:"lockPet")
    func cover(_ scene:UIWindowScene) {
        if shield==nil {
            let window=UIWindow(windowScene:scene)
            window.windowLevel = .alert + 1
            window.rootViewController=UIHostingController(rootView:LockScreen(gate:self))
            window.backgroundColor = .systemBackground
            shield=window
        }
        shield?.isHidden=false
    }
    func refresh(_ phase:ScenePhase){
        guard let scene=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).first else{return}
        if phase != .active {
            if phase == .background && enabled {locked=true}
            cover(scene)
        } else if locked {
            cover(scene)
        } else {hide()}
    }
    func hide(){shield?.isHidden=true;shield=nil}
    func verify(change:Bool=false)async {
        guard !working else{return}
        working=true;defer{working=false}
        let context=LAContext()
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:change ? "비서 잠금 설정을 바꿉니다.":"저장한 개인 정보를 확인합니다.") else{return}
            if change {enabled.toggle();UserDefaults.standard.set(enabled,forKey:"lockPet")}
            failure="";locked=false;hide()
        }catch{failure="기기 암호 또는 Face ID로 다시 확인해 주세요."}
    }
}
struct LockScreen:View {
    @ObservedObject var gate:PrivacyGate
    var body:some View {
        VStack(spacing:18){
            Portrait(pet:.dog,width:94)
            Text("두부 AI").font(.title2.bold())
            if gate.enabled {
                Button("잠금 해제",systemImage:"faceid"){Task{await gate.verify()}}.buttonStyle(.borderedProminent).disabled(gate.working)
                Text(gate.failure).font(.footnote)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.paper.ignoresSafeArea()).tint(Color.clay).preferredColorScheme(.light)
    }
}
struct ProfilePane:View {
    @ObservedObject var gate=PrivacyGate.shared
    @State var p=LifeProfile()
    @State var message=""
    @State var removing=false
    @State var ready=false
    var body:some View {
        Form {
            Section {
                Button(gate.enabled ? "비서 잠금 해제 설정":"앱 잠금 켜기",systemImage:"lock.shield"){Task{await gate.verify(change:true)}}.disabled(gate.working)
                if !gate.failure.isEmpty {Text(gate.failure).font(.caption)}
            }header:{Text(gate.enabled ? "앱 잠금 켜짐":"앱 잠금 꺼짐")} footer:{Text("앱을 나갔다 돌아오면 Face ID 또는 기기 암호로 확인해요. Apple 단축어에서 쓰는 조회와 할 일 추가에는 따로 기기 인증이 필요해요.")}
            Section{
                Picker("날씨 지역",selection:$p.home){
                    Text("매번 선택").tag("")
                    ForEach(Weather.cities.keys.sorted(),id:\.self){Text($0).tag($0)}
                }
                Picker("글쓰기 말투",selection:$p.style){
                    ForEach(["정중하게","친근하게","짧고 간결하게"],id:\.self){Text($0).tag($0)}
                }
                TextField("여행 취향 · 여유롭게, 바다 산책",text:$p.travel,axis:.vertical)
                TextField("쇼핑 기준 · 무향, 낱개 가격 우선",text:$p.shopping,axis:.vertical)
                Button("기기에 저장"){
                    do{try p.save();message="다음에 도구를 열 때부터 적용해요."}
                    catch{message="항목별 140자 이내로 입력하고 비밀번호·인증번호 등은 빼 주세요."}
                }.disabled(!ready)
                if !message.isEmpty {Text(message).font(.footnote)}
            }header:{Text("내 생활 설정")}footer:{Text("이 정보는 기기에만 저장합니다. 검색어나 리뷰에 자동으로 넣지 않아요. 비밀번호와 결제 정보는 입력하지 마세요.")}
            Section("로그인과 구매"){
                Text("로그인은 각 서비스의 앱 또는 Safari에서 진행하세요. iPhone의 암호 자동 완성을 사용할 수 있어요. 카나나는 로그인 화면이나 비밀번호를 읽지 않습니다.").font(.subheadline)
                ExternalLink(title:"쿠팡 주문목록 열기",url:WebAction.orders.url)
                ExternalLink(title:"네이버 MY플레이스 열기",url:WebAction.place.url)
            }
            Button("생활 설정 지우기",role:.destructive){removing=true}
        }.navigationTitle("잠금과 개인정보").autocorrectionDisabled()
        .onAppear{do{p=try LifeProfile.read();ready=true}catch{message="생활 설정을 읽을 수 없어요."}}
        .confirmationDialog("기본 지역과 취향을 지울까요?",isPresented:$removing,titleVisibility:.visible){
            Button("삭제",role:.destructive){
                do{if FileManager.default.fileExists(atPath:LifeProfile.url.path){try FileManager.default.removeItem(at:LifeProfile.url)};p=LifeProfile();ready=true;message="생활 설정을 지웠습니다."}
                catch{message="설정을 지우지 못했어요."}
            }
        }
    }
}
struct ExternalLink:View {
    let title:String
    let url:URL?
    @Environment(\.openURL) var openURL
    @State var error=false
    var body:some View {
        Button{if let url{openURL(url){ok in error = !ok}}}label:{
            HStack{if let app=ServiceKind.owner(url){app.badge(25)};Text(title);Spacer();Image(systemName:"arrow.up.right.square")}
        }.disabled(url==nil).alert("열 수 없어요",isPresented:$error){Button("확인"){}}message:{Text("연결 상태와 설치된 앱을 확인해 주세요.")}
    }
}
struct ScanButton:View {
    let title:String
    let apply:(String)->Void
    @State var image:PhotosPickerItem?
    @State var busy=false
    @State var error=""
    var body:some View {
        VStack(alignment:.leading){
            PhotosPicker(selection:$image,matching:.images){
                Label(busy ? "기기에서 읽는 중…":title,systemImage:"text.viewfinder")
            }.disabled(busy)
            if !error.isEmpty {Text(error).font(.footnote)}
        }.task(id:image){
            guard let current=image,!busy else{return}
            busy=true;error=""
            defer{busy=false;image=nil}
            do{
                guard let bytes=try await current.loadTransferable(type:Data.self),bytes.count<=32*1024*1024 else {throw PetProblem.invalid}
                let text=try await LocalScan.read(bytes)
                try Task.checkCancellation()
                guard !text.isEmpty,!LifeRequest.guarded(text) else{error="글자를 읽지 못했거나 민감한 번호가 포함돼요. 필요한 부분만 잘라 다시 선택해 주세요.";return}
                apply(text)
            }catch{self.error="이 사진을 읽을 수 없어요. 필요한 부분을 캡처해서 선택해 주세요."}
        }
    }
}
enum LocalScan {
    nonisolated static func read(_ data:Data)async throws->String {
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2600]
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{throw PetProblem.invalid}
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection=true
        request.recognitionLanguages=["ko-KR","en-US"]
        try VNImageRequestHandler(cgImage:image).perform([request])
        return String((request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n").prefix(6000))
    }
}
@MainActor final class LocalWriter:ObservableObject {
    @Published var text=""
    @Published var busy=false
    @Published var problem=""
    var task:Task<Void,Never>?
    func write(_ prompt:String) {
        guard !busy else{return}
        guard !LifeRequest.guarded(prompt) else{problem="인증이나 결제 관련 번호는 지워 주세요.";return}
        busy=true;problem=""
        task=Task{
            defer{busy=false;task=nil}
            do{
                let value=try await Brain.shared.talk(prompt){_ in}
                try Task.checkCancellation()
                text=value
            }catch is CancellationError{problem="중지했어요."}
            catch BenchError.badCase {problem="글을 짧게 나눠서 다시 시도해 주세요."}
            catch BenchError.overheated {problem="기기가 식은 뒤 다시 시도해 주세요."}
            catch{problem="기기에서 카나나를 열 수 없어요. 설정에서 대화 모델을 확인해 주세요."}
        }
    }
}
struct WriterStatus:View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject var writer:LocalWriter
    var body:some View {
        if writer.busy {HStack{ProgressView();Text("카나나가 작성 중이에요").font(.footnote);Spacer();Button("중지"){writer.task?.cancel()}}.onChange(of:phase){_,value in if value == .background {writer.task?.cancel()}}}
        if !writer.problem.isEmpty {Text(writer.problem).font(.footnote)}
    }
}
struct LocalCopy:View {
    var text:String
    @State private var copied=false
    var body:some View {
        if !text.clean.isEmpty && !LifeRequest.guarded(text) && !SharedItem.sensitive(text) {
            ShareLink(item:text){Label("다른 앱으로 공유",systemImage:"square.and.arrow.up")}
        }
        Button(copied ? "복사했어요":"이 기기에 복사",systemImage:copied ? "checkmark":"doc.on.doc"){
            UIPasteboard.general.setItems([["public.utf8-plain-text":text]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
            copied=true
        }.disabled(text.clean.isEmpty || LifeRequest.guarded(text)).onChange(of:text){_,_ in copied=false}
    }
}
struct RecipientPicker:UIViewControllerRepresentable {
    let mail:Bool
    let selected:(String,String)->Void
    class Delegate:NSObject,CNContactPickerDelegate {
        var owner:RecipientPicker
        init(_ owner:RecipientPicker){self.owner=owner}
        func contactPicker(_ picker:CNContactPickerViewController,didSelect contactProperty:CNContactProperty) {
            let person=contactProperty.contact
            let name=person.isKeyAvailable(CNContactGivenNameKey) && person.isKeyAvailable(CNContactFamilyNameKey) ? person.familyName+person.givenName:""
            if let number=contactProperty.value as? CNPhoneNumber {owner.selected(name,number.stringValue)}
            else if let email=contactProperty.value as? String {owner.selected(name,email)}
        }
    }
    func makeCoordinator()->Delegate{Delegate(self)}
    func makeUIViewController(context:Context)->CNContactPickerViewController{
        let vc=CNContactPickerViewController()
        vc.delegate=context.coordinator
        let key=mail ? CNContactEmailAddressesKey:CNContactPhoneNumbersKey
        vc.displayedPropertyKeys=[key]
        vc.predicateForEnablingContact=NSPredicate(format:"%K.@count > 0",key)
        vc.predicateForSelectionOfContact=NSPredicate(value:false)
        vc.predicateForSelectionOfProperty=NSPredicate(format:"key == %@",key)
        return vc
    }
    func updateUIViewController(_ vc:CNContactPickerViewController,context:Context){}
}
struct ContactSheet:UIViewControllerRepresentable {
    let mail:Bool
    let address,subject,bodyText:String
    let finish:(String)->Void
    class Delegate:NSObject,MFMessageComposeViewControllerDelegate,MFMailComposeViewControllerDelegate {
        let done:(String)->Void
        init(_ done:@escaping(String)->Void){self.done=done}
        func messageComposeViewController(_ c:MFMessageComposeViewController,didFinishWith result:MessageComposeResult){
            done(result == .sent ? "메시지 앱에 전송을 요청했어요.":(result == .cancelled ? "보내지 않았어요.":"메시지를 보내지 못했어요."))
        }
        func mailComposeController(_ c:MFMailComposeViewController,didFinishWith result:MFMailComposeResult,error:Error?){
            switch result {
            case .sent:done("메일 앱에 전송을 요청했어요.")
            case .saved:done("메일 초안으로 저장했어요.")
            case .cancelled:done("보내지 않았어요.")
            default:done("메일을 보내지 못했어요.")
            }
        }
    }
    func makeCoordinator()->Delegate {Delegate(finish)}
    func makeUIViewController(context:Context)->UIViewController {
        if mail {
            let vc=MFMailComposeViewController();vc.mailComposeDelegate=context.coordinator
            if !address.isEmpty{vc.setToRecipients([address])}
            vc.setSubject(subject);vc.setMessageBody(bodyText,isHTML:false);return vc
        }
        let vc=MFMessageComposeViewController()
        vc.messageComposeDelegate=context.coordinator
        if !address.isEmpty{vc.recipients=[address]}
        vc.body=bodyText;return vc
    }
    func updateUIViewController(_ c:UIViewController,context:Context){}
}

