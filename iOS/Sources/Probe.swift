import SwiftUI
import UniformTypeIdentifiers

@main struct KananaProbe: App {
    @UIApplicationDelegateAdaptor(PetNotifications.self) var notifications
    var body: some Scene { WindowGroup {
        if CommandLine.arguments.contains("--q25"),Bundle.main.url(forResource:"embedded",withExtension:"mobileprovision") != nil {
            SeriesView()
        } else if CommandLine.arguments.contains("--dubu-tools") {
            DubuHome(standalone:true)
        } else {AssistantView()}
    } }
}
struct DeviceNote: Codable {
    let session, build, operation, status: String
    let selection: Selection?
    let thermal: Int
    let basePresent: Bool
}
enum Job {
    case install([URL]), undo, compare, inspect, custom(String,String,[String])
    var label:String {
        switch self {
        case .install: return "install"
        case .undo: return "undo"
        case .compare: return "compare"
        case .inspect: return "inspect"
        case .custom: return "custom"
        }
    }
}
struct LocalHost {
    static let fm=FileManager.default
    static let documents=fm.urls(for:.documentDirectory,in:.userDomainMask)[0]
    static let support=fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
    static let weights=support.appendingPathComponent("T7.bin")
    static let cache=fm.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("T7.bin")
    static func store() throws -> WeightStore { try WeightStore(root:support.appendingPathComponent("KananaWeights")) }
    static func base() throws -> URL {
        if fm.fileExists(atPath:weights.path) {return weights}
        guard fm.fileExists(atPath:cache.path) else { throw BenchError.invalidFile }
        try Bench.check(cache,Trust.base){try InferenceControl.shared.check()}
        var url=weights
        try fm.moveItem(at:cache,to:url)
        var flags=URLResourceValues()
        flags.isExcludedFromBackup=true
        try url.setResourceValues(flags)
        return url
    }
    static func process(_ job:Job, session:String?, progress:@escaping(String)->Void) -> (String,Selection?,Report?) {
        let id=session ?? "screen"
        var message="완료", status="ok"
        var result:Report?
        do {
            let db=try store()
            switch job {
            case .install(let urls):
                let grants=urls.filter{$0.startAccessingSecurityScopedResource()}
                defer { for url in grants {url.stopAccessingSecurityScopedResource()} }
                progress("서명과 가중치 확인 중")
                try db.install(urls)
                message="가중치를 교체했습니다. 다음 요청부터 적용됩니다."
            case .undo:
                try db.undo()
                message="직전 구성으로 전환했습니다."
            case .inspect:
                message="요청을 입력하면 특화 모델을 고릅니다."
            case .custom,.compare:
                try InferenceControl.shared.begin()
                guard let resources=Bundle.main.resourceURL else { throw BenchError.badCase }
                var q:Question?
                if case let .custom(text,history,actions)=job {
                    q=try Question.custom(text,history,actions,KoreanBPE(resources.appendingPathComponent("vocab.bin")))
                }
                progress("모델 파일 확인 중")
                let path=try base()
                result=try Bench.run(weights:path,resources:resources,store:db,session:id,
                                     to:q == nil ? documents.appendingPathComponent("paired-\(id).json") : nil,
                                     custom:q,step:progress)
                if q==nil {message="비교 완료 · 정답은 Mac에서 채점합니다."}
                else if let row=result?.rows.first {
                    message="\(Role(rawValue:row.appliedRole)?.label ?? "기본 T7") · \(row.action)\n\(row.result)"
                }
            }
        } catch let error as UpdateError {
            message=error.rawValue+" 기존 설정을 유지합니다."
            status="rejected: "+error.rawValue
        } catch is CancellationError {
            message="측정을 중지했어요."
            status="cancelled"
        } catch BenchError.overheated {
            message="기기가 뜨거워 중지했습니다. 식은 후 다시 측정해 주세요."
            status="thermal"
        } catch BenchError.badCase {
            message="입력 길이와 행동 후보 5개를 확인해 주세요. 한 번에 256토큰까지 가능합니다."
            status="invalid-input"
        } catch BenchError.invalidFile {
            message="기본 가중치가 없거나 일치하지 않습니다. Mac에서 T7을 복원해 주세요."
            status="missing-base"
        } catch {
            message="파일을 열거나 계산을 마치지 못했습니다."
            status="failed"
        }
        let state=try? store().read()
        if let session {
            let note=DeviceNote(session:session,build:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "",
                                operation:job.label,status:status,selection:state,thermal:ProcessInfo.processInfo.thermalState.rawValue,
                                basePresent:fm.fileExists(atPath:weights.path)||fm.fileExists(atPath:cache.path))
            try? JSONEncoder().encode(note).write(to:documents.appendingPathComponent("status-\(session).json"),options:.atomic)
            if case .install(let paths)=job {
                for file in paths where file.deletingLastPathComponent().standardizedFileURL==documents.standardizedFileURL {
                    try? fm.removeItem(at:file)
                }
            }
        }
        return (message,state,result)
    }
}
extension Brain {
    func laboratory(_ job:Job,session:String?,progress:@escaping(String)->Void) -> (String,Selection?,Report?) {
        LocalHost.process(job,session:session,progress:progress)
    }
}
struct Dashboard: View {
    @Environment(\.scenePhase) private var phase
    @State private var measurement:Task<Void,Never>?
    @State private var status="요청을 입력하면 특화 모델을 고릅니다."
    @State private var state=Selection()
    @State private var current:Report?
    @State private var running=false
    @State private var started=false
    @State private var importing=false
    @State private var showEditor=false
    @State private var restore=false
    @State private var goal=""
    @State private var context=""
    @State private var options=Dashboard.suggestions(nil)
    @State private var edited=false
    static func suggestions(_ role:Role?) -> [String] {
        switch role {
        case .mobile: return ["권한(일정)","권한(주소록)","추가질문(대상)","권한안내(일정)","권한안내(주소록)"]
        case .verify: return ["원문(A)","원문(B)","원문(C)","검색(공식 자료)","답(확인불가)"]
        case .flow: return ["교통(출발지,도착지)","일정(내일)","시각(09:00,-10)","승인요청(예약)","추가질문(시각)"]
        case nil: return ["계산(3,4,2)","날짜(2027-01-01,7)","시각(12:00,10)","단위(5)","추가질문(조건)"]
        }
    }
    var role:Role? { Role.select(goal) }
    var selected:String {
        guard let r=role else {return "기본 T7"}
        if let v=state.active[r.rawValue] {return "\(r.label) v\(v.version)"}
        return "기본 T7 · \(r.label) 미설치"
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("예) 연락처 접근 권한이 있어?",text:$goal,axis:.vertical).lineLimit(1...4)
                        .onChange(of:role) { _,next in if !edited {options=Self.suggestions(next)} }
                    Label("자동 선택 · "+selected,systemImage:"arrow.triangle.branch").font(.subheadline)
                    DisclosureGroup("직전 결과와 행동 후보 5개",isExpanded:$showEditor) {
                        TextField("직전 결과 (선택)",text:$context,axis:.vertical)
                        ForEach(0..<5,id:\.self) { i in
                            HStack {
                                Text("\(i+1)").foregroundStyle(.secondary)
                                TextField("행동",text:Binding(get:{options[i]},set:{options[i]=$0;edited=true}))
                            }
                        }
                        Button("추천 후보로 재설정"){options=Self.suggestions(role);edited=false}
                    }
                    Button("다음 행동 선택") {run(.custom(goal,context,options))}
                        .disabled(goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                } header:{Text("내 요청")} footer:{
                    Text("후보를 요청에 맞춰 수정하세요. 기기 권한 상태와 간단한 계산만 실행합니다. 예약·검색 등은 제안만 표시합니다.")
                }.disabled(running)
                Section {
                    if running {ProgressView().accessibilityLabel("처리 중")}
                    if let measurement {Button("측정 중지"){measurement.cancel()}}
                    Text(status).accessibilityIdentifier("status").textSelection(.enabled)
                }
                Section("특화 가중치") {
                    ForEach(Role.allCases,id:\.rawValue) { r in
                        LabeledContent(r.label,value:state.active[r.rawValue].map{"v\($0.version)"} ?? "미설치")
                    }
                    Button("파일에서 가중치 가져오기",systemImage:"square.and.arrow.down"){importing=true}
                    Button("직전 구성으로 전환",systemImage:"arrow.uturn.backward"){restore=true}
                        .disabled(state.previous==nil)
                }.disabled(running)
                Section {
                    Button("기존 T7과 자동 선택 비교") {run(.compare)}.disabled(running)
                } footer:{Text("같은 21개 요청을 두 번씩 계산합니다. 일정·연락처 내용은 읽지 않으며 직접 입력한 요청은 파일에 남기지 않습니다.")}
                if let r=current, r.rows.count>1 {
                    Section("모델별 선택 기록") {
                        ForEach(r.rows,id:\.order) { row in
                            VStack(alignment:.leading,spacing:4) {
                                Text(row.action).font(.headline)
                                Text(row.result)
                                Text("\(row.id) · \(row.mode=="auto" ? "자동" : "기존") · \(Role(rawValue:row.appliedRole)?.label ?? "T7") · \(Int(row.measuredMS)) ms")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {Text("Powered by Kanana").font(.caption)}
            }
            .navigationTitle("도구 실험실").navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented:$importing,allowedContentTypes:[.data],allowsMultipleSelection:true) { answer in
                do {run(.install(try answer.get()))} catch { status="가져오기를 취소했습니다." }
            }
            .confirmationDialog("직전 구성으로 전환할까요?",isPresented:$restore) {
                Button("전환하기"){run(.undo)}
            }
            .interactiveDismissDisabled(running).onAppear(perform:startup)
            .onChange(of:phase){_,value in if value == .background {measurement?.cancel()}}
            .onDisappear{measurement?.cancel()}
        }
    }
    func startup() {
        guard !started else {return}
        started=true
        state=(try? LocalHost.store().read()) ?? Selection()
        let args=CommandLine.arguments
        guard let token=args.first(where:{$0.hasPrefix("--session=")}) else {return}
        let id=String(token.dropFirst(10))
        guard id.utf8.count==12,id.allSatisfy({$0.isHexDigit}) else {return}
        if args.contains("--import-one") || args.contains("--import-three") {
            let files=(0..<(args.contains("--import-one") ? 1 : 3)).map {
                LocalHost.documents.appendingPathComponent("in-\(id)-\($0).kana")
            }
            run(.install(files),session:id)
        } else if args.contains("--undo") {run(.undo,session:id)}
        else if args.contains("--compare") {run(.compare,session:id)}
        else {run(.inspect,session:id)}
    }
    func run(_ job:Job,session:String?=nil) {
        guard !running else{return}
        running=true
        status="준비 중"
        current=nil
        let idle=UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled=true
        let task=Task { @MainActor in
            let (message,installed,report)=await Brain.shared.laboratory(job,session:session){ text in
                DispatchQueue.main.async {if running {status=text}}
            }
            UIApplication.shared.isIdleTimerDisabled=idle
            if let installed {state=installed}
            current=report
            status=message
            running=false
            measurement=nil
        }
        switch job {
        case .compare,.custom:measurement=task
        default:break
        }
    }
}
