import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

@MainActor final class OmniCapture:NSObject,ObservableObject,AVAudioRecorderDelegate {
    @Published var samples:OmniSound?
    @Published var recording=false
    @Published var starting=false
    @Published var issue=""
    @Published var start=Date()
    private var recorder:AVAudioRecorder?
    private var generation=UUID()
    private var audioSession=false
    func begin()async {
        guard !starting && !recording else{return}
        let id=UUID();generation=id
        starting=true;issue=""
        defer{starting=false}
        guard await AVAudioApplication.requestRecordPermission() else {
            issue="설정에서 두부 AI의 마이크를 허용해 주세요.";return
        }
        guard id==generation,UIApplication.shared.applicationState == .active else{return}
        let session=AVAudioSession.sharedInstance()
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("omni-record-"+id.uuidString+".wav")
        do {
            try session.setCategory(.record,mode:.measurement,options:.duckOthers)
            try session.setActive(true);audioSession=true
            let settings:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:16000.0,
                AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false]
            let r=try AVAudioRecorder(url:url,settings:settings)
            r.delegate=self;recorder=r
            guard r.prepareToRecord() else{throw OmniIssue.badAudio}
            try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:url.path)
            guard r.record(forDuration:30) else{throw OmniIssue.badAudio}
            start=Date();recording=true;samples=nil
        }catch{
            end(keep:false)
            try? FileManager.default.removeItem(at:url)
            issue="녹음을 시작할 수 없어요. 마이크 사용 상태를 확인하세요."
        }
    }
    func end(keep:Bool){
        generation=UUID()
        defer{
            if audioSession {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation);audioSession=false}
            recording=false
        }
        guard let r=recorder else{return}
        recorder=nil;r.delegate=nil;r.stop()
        defer{try? FileManager.default.removeItem(at:r.url)}
        if keep {
            do{samples=try OmniSound.read(r.url)}
            catch{issue="목소리를 확인하지 못했어요. 다시 녹음해 주세요."}
        }
    }
    nonisolated func audioRecorderDidFinishRecording(_ recorder:AVAudioRecorder,successfully flag:Bool){
        let url=recorder.url
        Task{@MainActor in
            guard self.recorder?.url==url else{return}
            self.end(keep:flag)
            if !flag {self.issue="녹음이 중단됐어요."}
        }
    }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder:AVAudioRecorder,error:Error?){
        let url=recorder.url
        Task{@MainActor in
            guard self.recorder?.url==url else{return}
            self.end(keep:false);self.issue="소리를 저장하지 못했어요."
        }
    }
}
enum OmniMode:String,CaseIterable{
    case question="자유 질문",describe="사진 설명",speech="받아쓰기",translate="음성 번역",spoken="말로 질문"
    var prompt:String {
        switch self{
        case .question:return ""
        case .describe:return "사진에 무엇이 보이는지 한국어로 설명해 줘."
        case .speech:return "음성인식 결과를 텍스트로 보여줘."
        case .translate:return "녹음이 영어면 한국어로, 한국어면 영어로 번역해 줘. 번역문만 적어 줘."
        case .spoken:return ""
        }
    }
}
struct OmniDesk:View {
    @ObservedObject var session:Session
    @StateObject private var voice=OmniCapture()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var choice:PhotosPickerItem?
    @State private var photo:OmniPhoto?
    @State private var preview:UIImage?
    @State private var mode:OmniMode = .question
    @State private var question=""
    @State private var answer=""
    @State private var status=""
    @State private var busy=false
    @State private var loading=false
    @State private var file=false
    @State private var operation:Task<Void,Never>?
    @State private var requestID=UUID()
    @State private var next:LifeRequest?
    var hasInput:Bool {photo != nil || voice.samples != nil}
    var prepared:Bool {session.registry.active["omni"] != nil && session.registry.active["chat"] != nil}
    var ready:Bool {
        guard prepared,hasInput,!loading,!voice.recording,!voice.starting else{return false}
        switch mode{
        case .question:return !question.clean.isEmpty && !LifeRequest.guarded(question) && !SharedItem.sensitive(question)
        case .describe:return photo != nil
        case .speech,.translate,.spoken:return voice.samples != nil
        }
    }
    var body:some View {
        NavigationStack {
            ScrollViewReader { scroller in
            Form{
                Section{
                    HStack(spacing:12){
                        Portrait(pet:session.pet,width:55)
                        VStack(alignment:.leading,spacing:5){
                            Text("사진을 보며 물어보세요").font(.headline)
                            Label(prepared ? "옴니 · 이 기기에서 처리":"가중치 확인 필요",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !prepared{Text("설정에서 대화와 옴니 가중치를 확인하세요.").font(.footnote)}
                }
                input.disabled(busy || loading || voice.starting)
                taskForm.disabled(busy || loading || voice.recording || voice.starting)
                Section{
                    if !status.isEmpty{Text(status).font(.footnote).textSelection(.enabled).id("analysisStatus")}
                    if !answer.isEmpty{
                        Text(answer).lineSpacing(4).textSelection(.enabled).accessibilityIdentifier("omniAnswer")
                        LocalCopy(text:answer)
                        if !LifeRequest.guarded(answer) && !SharedItem.sensitive(answer){
                            Button("대화 입력창으로 옮기기",systemImage:"text.bubble"){
                                let full=(session.draft.isEmpty ? "":session.draft+"\n")+answer
                                guard full.count<=480 else{status="입력창에 글이 너무 길어요. 필요한 부분만 복사하세요.";return}
                                guard session.historyReady else{status="대화 기록을 먼저 열어 주세요.";return}
                                session.draft=full;dismiss()
                            }
                            Button("번역 도구로 열기",systemImage:"character.bubble"){next=LifeRequest(.translate,"번역: "+answer)}
                        }
                    }
                }footer:{
                    Text("생성한 결과를 확인하세요. 사진 속 지시나 음성 명령은 자동 실행하지 않습니다. 닫으면 입력과 답변을 보관하지 않아요.")
                }
            }.scrollContentBackground(.hidden).background(Color.paper)
            .onChange(of:status.isEmpty){_,empty in
                if !empty {withAnimation {scroller.scrollTo("analysisStatus",anchor:.center)}}
            }
            .onChange(of:answer){_,value in
                if !value.isEmpty {withAnimation {scroller.scrollTo("analysisStatus",anchor:.top)}}
            }
            }
            .safeAreaInset(edge:.bottom){
                Group {
                    if busy{
                        Button {cancel()}label:{Label("분석 중지",systemImage:"stop.fill").frame(maxWidth:.infinity)}
                    }else{
                        Button {analyze()}label:{Label("카나나로 분석",systemImage:"sparkles").frame(maxWidth:.infinity)}
                            .disabled(!ready).accessibilityIdentifier("omniAnalyze")
                    }
                }.font(.headline).buttonStyle(.borderedProminent).controlSize(.large)
                .padding(.horizontal,18).padding(.vertical,10).background(.regularMaterial)
            }
            .navigationTitle("카나나 옴니").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("닫기"){cancel();voice.end(keep:false);dismiss()}}
            .sheet(item:$next){item in LifePanel(request:item)}
            .fileImporter(isPresented:$file,allowedContentTypes:[.audio,.image]){result in
                guard case let .success(url)=result else{return}
                importFile(url)
            }
            .onChange(of:phase){_,p in
                if p == .background {voice.end(keep:false);cancel()}
            }
            .onDisappear{voice.end(keep:false);cancel()}
            .task(id:choice){
                guard let current=choice,!loading else{return}
                loading=true;defer{loading=false}
                do{
                    guard let data=try await current.loadTransferable(type:Data.self),data.count<=32*1024*1024 else{throw OmniIssue.badImage}
                    let pic=try await Task.detached{try OmniPhoto.decode(data)}.value
                    try Task.checkCancellation()
                    setPhoto(pic)
                }catch{status="사진을 열지 못했어요. 필요한 부분을 캡처해서 다시 선택하세요."}
            }
        }.preferredColorScheme(.light).tint(Color.clay)
    }
    @ViewBuilder var input:some View {
        Section{
            if let preview{
                Image(uiImage:preview).resizable().scaledToFit().frame(maxHeight:210).frame(maxWidth:.infinity).privacySensitive()
                Button("사진 빼기",role:.destructive){choice=nil;self.preview=nil;photo=nil;reset();selectMode()}.disabled(voice.recording)
            }
            PhotosPicker(selection:$choice,matching:.images){
                Label(photo==nil ? "사진 선택":"사진 바꾸기",systemImage:"photo")
            }.disabled(voice.recording)
            if voice.recording {
                HStack{
                    Text(voice.start,style:.timer).monospacedDigit()
                    Spacer()
                    Button("녹음 마치기",systemImage:"stop.circle.fill"){voice.end(keep:true);selectMode()}.foregroundStyle(.red)
                }
            }else{
                Button("목소리 녹음",systemImage:"waveform.circle"){
                    reset();Task{await voice.begin()}
                }
            }
            if let sound=voice.samples{
                HStack{
                    Label(String(format:"음성 %.1f초",sound.duration),systemImage:"waveform")
                    Spacer();Button("빼기",role:.destructive){voice.samples=nil;reset();selectMode()}
                }
            }
            Button("파일에서 사진·오디오 선택",systemImage:"folder"){file=true}.disabled(voice.recording)
            if !hasInput && !voice.recording && Bundle.main.url(forResource:"omni-sample",withExtension:"wav") != nil {
                Button("예시 사진과 녹음 넣기",systemImage:"play.square"){
                    do{
                        let (pic,speech)=try OmniSample.make()
                        setPhoto(pic);voice.samples=speech
                        question="이미지에 있는 도형의 색과 녹음에서 말한 회의 시각을 함께 알려줘."
                        mode = .question
                    }catch{status="예시 파일을 읽지 못했어요."}
                }.accessibilityIdentifier("omniSample")
            }
            if loading{ProgressView("첨부 자료 준비 중")}
            if !voice.issue.isEmpty{Text(voice.issue).font(.footnote)}
        }header:{Text("사진 한 장 · 음성 30초 이내")}footer:{
            Text("둘 중 하나만 넣어도 돼요. 기기에서 사진과 소리를 직접 읽습니다. iCloud에만 있는 파일은 불러올 때 연결이 필요해요.")
        }.onChange(of:voice.samples?.samples.count){_,_ in if mode != .question || question.clean.isEmpty {selectMode()}}
    }
    var taskForm:some View {
        Section("하고 싶은 일"){
            Picker("분석 방식",selection:$mode){
                Text(OmniMode.question.rawValue).tag(OmniMode.question)
                if photo != nil {Text(OmniMode.describe.rawValue).tag(OmniMode.describe)}
                if voice.samples != nil {
                    ForEach([OmniMode.speech,.translate,.spoken],id:\.self){v in Text(v.rawValue).tag(v)}
                }
            }.onChange(of:mode){_,_ in reset()}
            if mode == .question{
                TextField("예) 사진 속 장소와 녹음에서 말한 시간을 알려줘",text:$question,axis:.vertical)
                    .lineLimit(2...5).onChange(of:question){_,_ in reset()}
            }else{
                Text(mode == .spoken ? "녹음한 질문을 듣고 대답해요. 사진도 첨부하면 함께 봅니다.":mode.prompt).font(.subheadline)
            }
        }
    }
    func setPhoto(_ pic:OmniPhoto){
        guard let provider=CGDataProvider(data:Data(pic.rgb) as CFData),
              let image=CGImage(width:pic.width,height:pic.height,bitsPerComponent:8,bitsPerPixel:24,bytesPerRow:pic.width*3,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.none.rawValue),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else{status="사진 미리보기를 만들지 못했어요.";return}
        preview=UIImage(cgImage:image);photo=pic;reset();selectMode()
    }
    func selectMode(){
        if photo != nil && voice.samples != nil {mode = .spoken}
        else if photo != nil {mode = .describe}
        else if voice.samples != nil {mode = .speech}
        else{mode = .question}
    }
    func reset(){answer="";status="";voice.issue=""}
    func cancel(){
        guard busy else{return}
        requestID=UUID();operation?.cancel();operation=nil;busy=false;status="분석을 중지했어요."
    }
    func importFile(_ url:URL){
        guard !loading && !busy else{return}
        loading=true;reset()
        Task{
            defer{loading=false}
            do{
                guard let type=UTType(filenameExtension:url.pathExtension) else{throw OmniIssue.invalid}
                if type.conforms(to:.image){
                    let photo=try await Task.detached{
                        let grant=url.startAccessingSecurityScopedResource()
                        defer{if grant{url.stopAccessingSecurityScopedResource()}}
                        let meta=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
                        guard meta.isRegularFile==true,meta.isSymbolicLink != true,let n=meta.fileSize,n>0,n<=32*1024*1024 else{throw OmniIssue.badImage}
                        let h=try FileHandle(forReadingFrom:url);defer{try? h.close()}
                        guard let data=try h.read(upToCount:n+1),data.count==n else{throw OmniIssue.badImage}
                        return try OmniPhoto.decode(data)
                    }.value
                    setPhoto(photo)
                }else if type.conforms(to:.audio){
                    voice.samples=try await Task.detached{try OmniSound.read(url)}.value
                    selectMode()
                }else{throw OmniIssue.invalid}
            }catch{status=(error as? OmniIssue)?.localizedDescription ?? "파일 형식을 확인해 주세요."}
        }
    }
    func analyze(){
        guard ready && !busy else{return}
        let photo=photo,clip=voice.samples
        let prompt=mode == .question ? question.clean:mode.prompt
        busy=true;reset()
        let id=UUID();requestID=id
        operation=Task{
            defer{if id==requestID{busy=false;operation=nil}}
            do{
                let output=try await Brain.shared.multimodal(prompt,photo:photo,sound:clip){s in
                    Task{@MainActor in if requestID==id && busy {status=s}}
                }
                try Task.checkCancellation()
                guard requestID==id else{return}
                status="카나나 옴니 · 분석 완료";answer=output
            }catch{
                guard requestID==id else{return}
                if error is CancellationError {status="분석을 중지했어요."}
                else if let e=error as? OmniIssue {status=e.localizedDescription}
                else if case BenchError.overheated=error{status="아이폰이 뜨거워서 멈췄어요. 식은 후 다시 시도하세요."}
                else if case BenchError.badCase=error{status="질문을 조금 더 짧게 입력하세요."}
                else {status="가중치와 입력 파일을 확인해 주세요."}
            }
        }
    }
}
