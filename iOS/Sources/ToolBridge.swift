import Foundation
import Contacts
import EventKit
import CryptoKit
import Darwin

struct Pack: Codable {
    let hash: String
    let output: [Int32]
    let prompts: [Question]
}
struct Observation: Codable {
    let id: String
    let mode, requestedRole, appliedRole: String
    let version, order: Int
    let choice: Int
    let action: String
    let result: String
    let measuredMS: Double
    let toolMS: Double
    let tokenCount: Int
    let scores: [Float]
}
struct Report: Codable {
    let hash: String
    let os: String
    let build, session: String
    let versions: [String:Manifest]
    let setupMS: Double
    let startThermal: Int
    var endThermal: Int
    var peakBytes: UInt64
    var rows: [Observation]
    var completed: Bool
}
enum BenchError: Error {
    case invalidFile, badCase, failed(Int32), overheated
}
enum LocalTools {
    static func call(_ v: [String]) -> String {
        guard let name = v.first, v.count <= 4, v.allSatisfy({$0.count <= 64}) else { return "거부" }
        let args = Array(v.dropFirst())
        func number(_ i: Int) -> Int? {
            guard i < args.count, let x = Int(args[i]), (-10000...10000).contains(x) else { return nil }
            return x
        }
        switch name {
        case "계산":
            if args.count == 3, let a=number(0), let b=number(1), let c=number(2) { return String((a+b)*c) }
        case "단위":
            if args.count == 1, let n=number(0) {return "\(n*1000)m"}
        case "시각":
            if args.count == 2, let n=number(1) {
                let parts=args[0].split(separator:":")
                if parts.count==2, let h=Int(parts[0]), (0...23).contains(h),let m=Int(parts[1]), (0...59).contains(m) {
                    let t=((h*60+m+n)%1440+1440)%1440
                    return String(format:"%02d:%02d",t/60,t%60)
                }
            }
        case "날짜":
            if args.count == 2, let n=number(1) {
                let fmt=DateFormatter()
                fmt.locale=Locale(identifier:"en_US_POSIX")
                fmt.calendar=Calendar(identifier:.gregorian)
                fmt.timeZone=TimeZone(secondsFromGMT:0)
                fmt.dateFormat="yyyy-MM-dd"
                if let d=fmt.date(from:args[0]){return fmt.string(from:d.addingTimeInterval(Double(n)*86400))}
            }
        case "권한":
            guard args.count==1 else {return "거부"}
            switch args[0] {
            case "일정": return EKEventStore.authorizationStatus(for:.event) == .fullAccess ? "허용" : "접근 불가"
            case "주소록": return CNContactStore.authorizationStatus(for:.contacts) == .authorized ? "허용" : "접근 불가"
            default:return "미지원"
            }
        case "권한안내":return "사용 전 권한 확인 필요"
        default:return "선택만 기록 · 실행 안 함"
        }
        return "인자 오류"
    }
}
// FileHandle may keep autoreleased NSData alive until the surrounding Swift
// task returns. Bound that lifetime even when hashing a multi-gigabyte file.
enum WeightChunks {
    static func read(_ handle: FileHandle, checking: () throws -> Void = {},
                     consume: (Data) throws -> Void) throws {
        while true {
            try checking()
            let more = try autoreleasepool { () throws -> Bool in
                guard let chunk = try handle.read(upToCount: 4 * 1024 * 1024),
                      !chunk.isEmpty else { return false }
                try consume(chunk)
                return true
            }
            if !more { return }
        }
    }
}
enum Bench {
    static func footprint() -> UInt64 {
        var info=mach_task_basic_info()
        var count=mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/MemoryLayout<integer_t>.stride)
        let kr=withUnsafeMutablePointer(to:&info) { p in
            p.withMemoryRebound(to:integer_t.self,capacity:Int(count)){ptr in
                task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),ptr,&count)
            }
        }
        return kr==KERN_SUCCESS ? UInt64(info.resident_size_max) : 0
    }
    static func check(_ url:URL, _ expected:String, checking:() throws -> Void = {}) throws {
        let handle=try FileHandle(forReadingFrom:url)
        defer {try? handle.close()}
        var h=SHA256()
        guard try handle.seekToEnd()==2582974464 else {throw BenchError.invalidFile}
        try handle.seek(toOffset:0)
        try WeightChunks.read(handle,checking:checking) { h.update(data:$0) }
        guard h.finalize().map({String(format:"%02x",$0)}).joined()==expected else {throw BenchError.invalidFile}
    }
    static func run(weights:URL, resources:URL, store:WeightStore, session:String,
                    to destination:URL?, custom:Question?=nil, range:Range<Int>?=nil,
                    step:@escaping(String)->Void) throws -> Report {
        let proc=ProcessInfo.processInfo
        let start=proc.systemUptime
        let p=try JSONDecoder().decode(Pack.self,from:Data(contentsOf:resources.appendingPathComponent("cases.json")))
        guard p.hash==Trust.base,p.prompts.count==21,p.output==[16,17,18,19,20] else { throw BenchError.badCase }
        let state=try store.read()
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:temp)}
        let files=try store.materialize(state,in:temp)
        let bpe=try KoreanBPE(resources.appendingPathComponent("vocab.bin"))
        let questions:[Question]
        if let custom { questions=[custom] }
        else if let range, range.lowerBound>=0,range.upperBound<=p.prompts.count { questions=Array(p.prompts[range]) }
        else { questions=p.prompts }
        for q in questions {
            guard q.options.count==5, !q.tokens.isEmpty, q.tokens.count<=256,
                  try bpe.prompt(q.body)==q.tokens else {throw BenchError.badCase}
        }
        step("T7과 특화 파일 무결성 확인 중")
        let control=InferenceControl.shared
        try check(weights,Trust.base){try control.check()}
        var report=Report(hash:p.hash,os:proc.operatingSystemVersionString,
                          build:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "Mac",
                          session:session, versions:state.active,setupMS:(proc.systemUptime-start)*1000,
                          startThermal:proc.thermalState.rawValue,endThermal:0,peakBytes:0,rows:[],completed:false)
        let target=questions.count*(custom == nil ? 2 : 1)
        let started=proc.systemUptime
        for (idx,q) in questions.enumerated() {
            let order=custom != nil ? [true] : (idx.isMultiple(of:2) ? [false,true] : [true,false])
            for automatic in order {
                try control.check()
                guard proc.systemUptime-started<420 else {throw BenchError.overheated}
                let tic=proc.systemUptime
                let role=automatic ? Role.select(q.goal) : nil
                let wanted=role?.rawValue ?? "T7"
                let patch=files[wanted]
                let actual=patch == nil ? "T7" : wanted
                let label=Role(rawValue:actual)?.label ?? "기본 T7"
                step("\(report.rows.count+1) / \(target)  ·  \(automatic ? "자동" : "기존")  ·  \(label)")
                var scores=[Float](repeating:0,count:5)
                let status=kt_run_guarded(weights.path,patch?.path ?? "",q.tokens,Int32(q.tokens.count),p.output,&scores,{ InferenceControl.shared.poll() })
                try control.check(status)
                let done=proc.systemUptime
                guard status==0 else {throw BenchError.failed(status)}
                let best=scores.indices.max(by:{scores[$0]<scores[$1]})!
                let action=q.options[best]
                let beginTool=proc.systemUptime
                let result=LocalTools.call(action)
                let ms=(proc.systemUptime-beginTool)*1000
                report.rows.append(Observation(id:q.id,mode:automatic ? "auto" : "T7",requestedRole:wanted,
                    appliedRole:actual,version:state.active[actual]?.version ?? 0,order:report.rows.count+1,
                    choice:best,action:action.joined(separator:" "),result:result,measuredMS:(done-tic)*1000,
                    toolMS:ms,tokenCount:q.tokens.count,scores:scores))
                report.peakBytes=footprint()
                report.endThermal=proc.thermalState.rawValue
                report.completed=report.rows.count==target
                if let destination {try JSONEncoder().encode(report).write(to:destination,options:.atomic)}
            }
        }
        return report
    }
}
