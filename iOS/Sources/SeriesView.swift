import SwiftUI

// Developer-signed benchmark. Only these fixed synthetic prompts are recorded.
struct SeriesView:View {
    @State private var status="가중치 검증 중"
    @Environment(\.scenePhase) var phase
    var body:some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing:16){
                Text("두부 AI · 기기 성능 검사").font(.headline)
                Text(status).monospacedDigit()
                Text("자동으로 진행합니다. 앱을 열어 두세요.").font(.footnote)
            }.foregroundStyle(Color(white:0.56))
        }.task {await run()}.onChange(of:phase){_,p in InferenceControl.shared.setBackground(p != .active)}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)){_ in InferenceControl.shared.interrupt()}
    }
    static let cases=[
        "오늘 회의에 10분 늦을 것 같아. 미안해.",
        "자료는 내일 오후 3시에 보낼게. 기다려줘서 고마워.",
        "내일 오후 2시에 전화할게. 고마워.",
        "지금 가는 중이야. 5분만 기다려줘.",
        "오늘은 참석할 수 없어. 미안해.",
        "금요일까지 견적서 2부 부탁해.",
        "택배는 경비실에 맡겨줘. 고마워.",
        "예약을 토요일 오전 11시로 변경할 수 있을까?",
        "지하철이 늦어서 약속에 15분 늦을 것 같아.",
        "보내준 파일 확인했어. 수정할 부분은 없어.",
    ]
    static let chat=["대한민국의 수도는 어디야? 도시 이름만 답해.","무지개는 몇 가지 색이야? 한 단어로만 답해.","힘든 하루를 보낸 친구에게 짧은 응원 한 문장만 써 줘."]
    @MainActor func run() async {
        let args=CommandLine.arguments
        guard let key=args.first(where:{$0.hasPrefix("--run=")})?.dropFirst(6),key.count==12,key.allSatisfy(\.isHexDigit) else{return}
        let tag=String(key),clock=ProcessInfo.processInfo,phone=UIDevice.current,brain=Brain.shared
        let url=LocalHost.documents.appendingPathComponent("q25-"+tag+".json")
        let cue=LocalHost.documents.appendingPathComponent("go-"+tag)
        let control=InferenceControl.shared
        var records=[[String:Any]]()
        let old=UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled=true;phone.isBatteryMonitoringEnabled=true
        defer{UIApplication.shared.isIdleTimerDisabled=old}
        let started=Date().timeIntervalSince1970
        func state()->[String:Any] {
            ["wall":Date().timeIntervalSince1970,"uptime":clock.systemUptime,"battery":phone.batteryLevel,"charge":phone.batteryState.rawValue,"heat":clock.thermalState.rawValue,"brightness":UIScreen.main.brightness,"low":clock.isLowPowerModeEnabled]
        }
        func note(_ stage:String) throws {
            let data:[String:Any]=["key":tag,"stage":stage,"start":started,"rows":records,"now":state(),"build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""]
            try JSONSerialization.data(withJSONObject:data).write(to:url,options:[.atomic,.completeFileProtection])
            status=stage
        }
        func cool(_ name:String,limit:Double=240)async throws {
            let end=clock.systemUptime+limit
            while clock.thermalState.rawValue>=2 || UIApplication.shared.applicationState != .active {
                try note("cool "+name)
                guard clock.systemUptime<end else{throw BenchError.overheated}
                try await Task.sleep(for:.seconds(5))
            }
        }
        do{
            try await Task.sleep(for:.seconds(1))
            let formats=args.contains("--only8") ? [8] : args.contains("--only4") ? [4] : args.contains("--only16") ? [16]:[8,4,16]
            for bits in formats {
                try await cool("prepare")
                try note("prepare-\(bits)")
                let start=clock.systemUptime
                try await brain.ready(bits)
                records.append(["bits":bits,"kind":"setup","seconds":clock.systemUptime-start,"state":state()])
            }
            try note("ready")
            let deadline=clock.systemUptime+1200
            while !FileManager.default.fileExists(atPath:cue.path){
                try await Task.sleep(for:.seconds(1))
                guard clock.systemUptime<deadline else {throw CancellationError()}
            }
            try await Task.sleep(for:.seconds(3))
            let normal=args.contains("--only8")
            for mode in (normal ? ["chat","reply"] : ["reply","chat"]) {
                let reply=mode=="reply"
                let prompts=reply ? Self.cases:Self.chat
                for bits in formats {
                    let name="\(bits) · "+mode
                    if !records.filter({$0["kind"] as? String != "setup"}).isEmpty {
                        try note("rest "+name)
                        try await Task.sleep(for:.seconds(15))
                    }
                    let settle=clock.systemUptime+90
                    while clock.thermalState.rawValue>0 && clock.systemUptime<settle {
                        try note("settle "+name)
                        try await Task.sleep(for:.seconds(5))
                    }
                    for (index,input) in prompts.enumerated(){
                        var attempt=0
                        repeat {
                            try await cool(name)
                            try note(name+" · \(index+1)/\(prompts.count)")
                            let task=reply ? ReplyReview.prompt(input,tone:"정중하게"):input
                            let before=state()
                            control.updateBattery(Int(phone.batteryLevel*100))
                            control.startMeasurement()
                            var row:[String:Any]=["bits":bits,"index":index,"kind":mode,"input":input,"before":before,"attempt":attempt]
                            var retry=false
                            do {
                                let requested=normal ? await brain.preferredBits():bits
                                let r=try await brain.generate(task,reply:reply,bits:requested,comparison:!normal){_ in}
                                guard r.precision==bits else{throw BenchError.invalidFile}
                                row["text"]=r.text;row["seconds"]=r.seconds;row["first"]=r.first
                                row["prefill"]=r.prefill;row["tokens"]=r.tokens;row["prompt"]=r.count
                                row["formatOK"] = reply ? (ReplyReview.numbers(input)==ReplyReview.numbers(r.text) && ReplyReview.isPolite(r.text) && !r.text.contains("입력:") && !r.text.contains("출력:")) : (r.tokens>0 && r.first>0)
                            } catch BenchError.overheated {row["error"]="thermal";retry=true}
                            catch {row["error"]=String(describing:error)}
                            row["stats"]=control.finishMeasurement()
                            row["after"]=state()
                            records.append(row)
                            try note(name+" · \(index+1) 기록")
                            if !retry {break}
                            try await Task.sleep(for:.seconds(15))
                            attempt+=1
                        }while attempt<3
                    }
                }
            }
            let delivered=records.filter{$0["text"] != nil}
            try note(delivered.count==formats.count*(Self.cases.count+Self.chat.count) ? "complete" : "stopped missing")
        }catch{try? note("stopped "+String(describing:error))}
    }
}
