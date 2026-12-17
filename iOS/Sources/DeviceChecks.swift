import SwiftUI
import Speech
import CryptoKit

// Only synthetic conversations, in the development-signed QA session selected by the Mac.
extension Session {
    func deviceTest(_ id:String) async {
        let docs=LocalHost.documents, args=CommandLine.arguments
        let report=docs.appendingPathComponent("pet-\(id).json")
        var result=["build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "",
                    "session":id,"config":registry.label,"device":UIDevice.current.model]
        func flush(_ stage:String){
            result["stage"]=stage
            result["thermal"]=String(ProcessInfo.processInfo.thermalState.rawValue)
            try? JSONEncoder().encode(result).write(to:report,options:.atomic)
        }
        guard Bundle.main.url(forResource:"embedded",withExtension:"mobileprovision") != nil,notes.isEmpty,lines.isEmpty else{return}
        UIApplication.shared.isIdleTimerDisabled=true
        defer{UIApplication.shared.isIdleTimerDisabled=false}
        func snap(_ name:String) async{
            try? await Task.sleep(for:.milliseconds(700))
            guard let scene=UIApplication.shared.connectedScenes.first as? UIWindowScene,let win=scene.windows.first(where:{$0.isKeyWindow}) else{return}
            let image=UIGraphicsImageRenderer(bounds:win.bounds).image{_ in win.drawHierarchy(in:win.bounds,afterScreenUpdates:true)}
            try? image.pngData()?.write(to:docs.appendingPathComponent("pet-\(id)-\(name).png"),options:.atomic)
        }
        flush("start")
        if args.contains("--qa-learn") {
            do{
                let prefix="--restore-learning="
                let key=args.first{$0.hasPrefix(prefix)}.map{String($0.dropFirst(prefix.count))}
                result.merge(try await checkLearning(id,restore:key)){_,new in new}
            }catch{result["error"]=String(describing:error)}
            flush("complete");return
        }
        if args.contains("--qa-market") {
            result.merge(await checkMarkets()){_,new in new}
            flush("complete");return
        }
        if agentTest {
            do {
                let prefix="--recover-agent="
                let key=args.first{$0.hasPrefix(prefix)}.map{String($0.dropFirst(prefix.count))}
                result.merge(try await checkAgent(id,recovering:key)){_,new in new}
            }catch{result["error"]="agent-fixture-failed"}
            flush("complete");return
        }
        if args.contains("--qa-efficiency") || args.contains("--qa-generation") || args.contains("--qa-media") {
            let meter=InferenceControl.shared
            func start(_ key:String)->Date {
                result[key+".before"]=String(ProcessInfo.processInfo.thermalState.rawValue)
                result[key+".initialBytes"]=String(ka_footprint())
                meter.startMeasurement()
                return Date()
            }
            func finish(_ key:String,_ began:Date){
                result[key+".seconds"]=String(Date().timeIntervalSince(began))
                for (k,v) in meter.finishMeasurement(){result[key+"."+k]=v}
                result[key+".after"]=String(ProcessInfo.processInfo.thermalState.rawValue)
                flush(key)
            }
            if args.contains("--qa-efficiency") {
                let samples=[
                    ("split","48,000원 3명이 나눠줘"),("meeting","내일 오후 3시 회의 등록"),
                    ("alarm","내일 오후 3시 회의 30분 동안 등록 10분 전 알림"),
                    ("hour","내일 오후 3시 회의 등록 1시간 전 알림"),
                    ("ambiguous","내일 오후 3시 회의 등록 미리 알림"),
                    ("declined","내일 오후 3시 회의 등록 1시간 전 알림은 빼줘"),
                    ("timer","25분 타이머 단축어 만들어줘"),
                    ("forecast","내일 부산 날씨랑 일정 알려줘"),
                    ("rail","서울에서 부산 KTX 2명"),("search","네이버에서 부산 맛집 검색해줘"),
                    ("hello","안녕"),("thanks","고마워"),("now","지금 몇 시야?"),
                    ("date","오늘 날짜"),("translate","영어로 번역해 줘"),
                    ("recall","기억 목록")]
                for (key,input) in samples {
                    lines=[]
                    let t=start(key)
                    await respond(input)
                    let item=lines.last
                    result[key+".text"]=item?.text
                    result[key+".actions"]=item?.actions.map { action in
                        switch action {
                        case .date(let event):return "calendar "+event.title+" "+clock(event.date)+" "+String(event.minutes)+" "+String(event.alertMinutes ?? -1)
                        case .service(let s):return s.kind.rawValue
                        case .plan(let p):return p.steps.map(\.title).joined(separator:",")
                        case .life(let l):return l.tool.rawValue
                        case .list:return "list"
                        case .notes:return "notes"
                        default:return "other"
                        }
                    }.joined(separator:"|")
                    finish(key,t)
                }
                // Corrupt fixture in an unused, random QA file only.
                if !FileManager.default.fileExists(atPath:noteURL.path) {
                    do{
                        let bytes=Data("invalid".utf8)
                        try bytes.write(to:noteURL,options:[.withoutOverwriting,.completeFileProtection])
                        defer{try? FileManager.default.removeItem(at:noteURL)}
                        let other=Session()
                        guard other.qaID==id else{return}
                        other.began=true
                        other.retryNotes()
                        await other.respond("테스트라떼 기억해줘")
                        let unchanged=try Data(contentsOf:noteURL)==bytes
                        result["notesProtected"]=String(!other.notesLoaded && unchanged)
                        try JSONEncoder().encode([Note(text:"복구용")]).write(to:noteURL,options:[.atomic,.completeFileProtection])
                        other.retryNotes()
                        result["notesRecovered"]=String(other.notesLoaded && other.notes.first?.text=="복구용")
                    }catch{result["noteError"]="failed"}
                }
                lines=[]
                flush("complete");return
            }
            // Separate runs keep the quick-path measurements independent of model heat.
            let keys=args.contains("--qa-media") ? ["media"]:["chat","expert"]
            for key in keys {
                guard ProcessInfo.processInfo.thermalState == .nominal else {
                    result[key+".skipped"]="thermal"; continue
                }
                flush("starting-"+key)
                let t=start(key)
                do {
                    if key=="chat" {
                        result[key]=try await Brain.shared.talk("대한민국의 수도는 어디야? 도시 이름만 한 단어로 답해."){_ in}
                    }else if key=="expert" {
                        let p=try await Brain.shared.propose("내일 서울 날씨 알려줘")
                        result[key]=[p?.name,p?.args["location"],p?.args["timeframe"]].compactMap{$0}.joined(separator:" ")
                    }else {
                        let (photo,clip)=try OmniSample.make()
                        result[key]=try await Brain.shared.multimodal("이미지에 있는 도형의 색과 녹음에서 말한 회의 시각을 함께 알려줘.",photo:photo,sound:clip){_ in}
                    }
                }catch{
                    result[key+".error"]=String(describing:error)
                    finish(key,t)
                    break
                }
                finish(key,t)
            }
            flush("complete");return
        }
        if args.contains("--qa-patch") {
            let file=docs.appendingPathComponent("patch-\(id).kpack")
            do {
                defer{try? FileManager.default.removeItem(at:file)}
                let old=registry.active["reflex"]
                if old?.version==2 && registry.prior["reflex"]?.version==1 {
                    registry=try await Brain.shared.rollback("reflex")
                    result["rollback"]=registry.label
                    registry=try await Brain.shared.rollback("reflex")
                    result["restored"]=String(registry.active["reflex"]==old)
                    result["final"]=registry.label
                    result["afterIntent"]=String(try await Brain.shared.classify("내일 부산 날씨").special)
                    flush("complete");return
                }
                var bytes=try Data(contentsOf:file)
                guard bytes.count==3152874 else {throw UpdateError.format}
                let bad=docs.appendingPathComponent("bad-\(id).kpack")
                defer{try? FileManager.default.removeItem(at:bad)}
                for position in [33,bytes.count-1] {
                    bytes[position]^=1;try bytes.write(to:bad,options:.atomic)
                    do{_=try await Brain.shared.install(bad);result["reject\(position)"]="failed"}
                    catch {result["reject\(position)"]=String(describing:error)}
                    bytes[position]^=1
                }
                registry=try await Brain.shared.install(file)
                result["new"]=registry.label
                result["newHash"]=registry.active["reflex"]?.digest
                _=try await Brain.shared.classify("두부야 오늘은 어땠어")
                do{_=try await Brain.shared.install(file);result["replay"]="failed"}catch{result["replay"]=String(describing:error)}
                registry=try await Brain.shared.rollback("reflex")
                result["restored"]=String(registry.active["reflex"]==old)
                registry=try await Brain.shared.rollback("reflex")
                result["final"]=registry.label
                let guess=try await Brain.shared.classify("두부야 부산 날씨 알려줘")
                result["afterIntent"]=String(guess.special)
                status=registry.label
            }catch{result["error"]=String(describing:error)}
            flush("complete");return
        }
        if args.contains("--qa-check") {
            result["hash"]=registry.active["reflex"]?.digest
            result["assistant"]=String((try? await Brain.shared.classify("두부야 부산 날씨 알려줘").special) ?? -1)
            flush("complete");return
        }
        await checkRoutines()
        result["localShortcuts"]=diagnostics
        await snap("home")
        showPets=true;await snap("pets");showPets=false
        for f in Friend.allCases {choose(f);if pet==f{result["pet\(f.id)"]=pet.name}}
        choose(.dog)
        result["avatars"]=String(Portrait.photos.filter{$0.size.width>0}.count)
        result["shortcuts"]=String(["집중 25분","아침 날씨","Upcoming"].compactMap{Bundle.main.url(forResource:$0,withExtension:"shortcut")}.count)
        result["onDeviceKorean"]=String(SFSpeechRecognizer(locale:Locale(identifier:"ko-KR"))?.supportsOnDeviceRecognition ?? false)
        result["calendarPrivacy"]=String(Bundle.main.object(forInfoDictionaryKey:"NSCalendarsFullAccessUsageDescription") != nil)
        result["time"]=JobType.calc("09:10에서 25분 전")
        result["zero"]=JobType.calc("5/0")
        result["money"]=JobType.calc("10000원에서 2300원 쓰면")
        result["math"]=JobType.calc("12 × 3")
        result["search"]=JobType.naver("네이버에서 부산 맛집 검색해줘")?.1.absoluteString
        result["missingDate"]=String(EventPlan.parse("회의 등록해줘")==nil)
        for (key,prompt) in [("split","48,000원 3명이 나눠줘"),("schedule","내일 오후 3시 회의 등록"),("combo","내일 부산 날씨랑 일정 알려줘"),("searchPreview","네이버에서 부산 맛집 검색해줘"),("cuts","집중 단축어 만들어줘"),("memo","테스트라떼 기억해줘"),("recall","기억 목록")] {
            await respond(prompt)
            result[key]=lines.last?.text
            result[key+"Help"]=lines.last?.helpers.map(\.name).joined(separator:",")
            if key=="schedule",case .date(let plan)=lines.last?.actions.first {
                result["plan"]=plan.title+" "+clock(plan.date)
                await snap("calendar")
            }
            if key=="combo" {await snap("combo")}
            flush(key)
        }
        result["memoryRead"]=String((try? JSONDecoder().decode([Note].self,from:Data(contentsOf:noteURL)).first?.text)=="테스트라떼")
        try? save([]);try? FileManager.default.removeItem(at:noteURL)
        lines=[]
        if !args.contains("--qa-tools") {
            let start=Date()
            flush("generating")
            do{
                let answer=try await Brain.shared.talk("대한민국의 수도는 어디야? 도시 이름만 한 단어로 답해."){_ in}
                result["generated"]=answer
                result["seconds"]=String(Date().timeIntervalSince(start))
                lines=[Line(text:"대한민국의 수도는 어디야? 도시 이름만 한 단어로 답해."),Line(text:answer,pet:pet)]
                await snap("answer")
            }catch{result["chatError"]=String(describing:error)}
        }
        if args.contains("--qa-smoke") {
            flush("specialist")
            let start=Date()
            do{
                let p=try await Brain.shared.propose("내일 서울 날씨 알려줘")
                result["function"]=p?.name
                result["location"]=p?.args["location"]
                result["timeframe"]=p?.args["timeframe"]
                result["expertSeconds"]=String(Date().timeIntervalSince(start))
            }catch{result["expertError"]=String(describing:error)}
        }
        flush("complete")
    }
}
