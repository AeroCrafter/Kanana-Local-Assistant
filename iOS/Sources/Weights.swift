import Foundation
import CryptoKit

enum Role: String, Codable, CaseIterable {
    case mobile, flow, verify
    var label: String {
        switch self {
        case .mobile: return "기기 권한"
        case .flow: return "연속 업무"
        case .verify: return "근거 확인"
        }
    }
    static func select(_ request: String) -> Role? {
        let text = request.lowercased().filter { !$0.isWhitespace }
        func any(_ keywords: [String]) -> Bool { keywords.contains { text.contains($0) } }
        if any(["권한","접근상태","허가","열람전","상태인지","접근가능","허용된경우","허용여부"]) { return .mobile }
        if any(["원문","고정판","공식","출처","자료의","근거","공지의","인용","문서","발행기관"]) { return .verify }
        if any(["스마트폰","아이폰","내폰","연락처","주소록"]) { return .mobile }
        if any(["확정","예약","재시도","실패","캐시를","대상","동명이인","연락하기전","등록한","기억","선호","평소","기본","도착","언제","미팅","약속","출발","소요시간","전에","기록해","준비물","알림시각","승인","빈시간","일정","회의","교통"]) { return .flow }
        return nil
    }
}
enum UpdateError: String, Error {
    case format = "지원하지 않는 가중치 파일입니다."
    case signature = "Mac 서명이 맞지 않습니다."
    case corrupt = "가중치가 손상되었습니다."
    case wrongBase = "현재 T7과 호환되지 않습니다."
    case version = "이미 설치한 버전이거나 이전 버전입니다."
    case noUndo = "복원할 이전 버전이 없습니다."
    case duplicate = "같은 역할을 두 번 선택했습니다."
}
struct Manifest: Codable, Equatable {
    let role: Role
    let version: Int
    let base, layout, digest: String
    var key: String { "\(role.rawValue)-\(version)-\(digest).kana" }
}
struct SignedWeight {
    let info: Manifest
    let raw: Data
    let payload: Data
    init(_ file: URL) throws {
        let size = 6_430_720
        let meta = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard meta.isRegularFile == true, meta.isSymbolicLink != true, let n = meta.fileSize,
              (size+73...size+1096).contains(n) else { throw UpdateError.format }
        let f = try FileHandle(forReadingFrom: file)
        defer { try? f.close() }
        guard let bytes = try f.read(upToCount: n+1), bytes.count == n, bytes.prefix(4) == Data("KNA1".utf8)
        else { throw UpdateError.format }
        let len = Int(bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset:4,as:UInt32.self)) })
        guard (1...1024).contains(len), n == 72+len+size else { throw UpdateError.format }
        let message = bytes.subdata(in: 8..<(8+len))
        let signature = bytes.subdata(in: (8+len)..<(72+len))
        guard let pub = Data(base64Encoded: Trust.key),
              try Curve25519.Signing.PublicKey(rawRepresentation:pub).isValidSignature(signature,for:message)
        else { throw UpdateError.signature }
        let record = try JSONDecoder().decode(Manifest.self,from:message)
        guard record.layout == "t7-l22-31-qvod-r8-f32-v1", record.base == Trust.base,
              (1...2147483647).contains(record.version) else { throw UpdateError.wrongBase }
        let body = bytes.subdata(in: (72+len)..<n)
        guard SHA256.hash(data:body).map({String(format:"%02x",$0)}).joined() == record.digest,
              body.withUnsafeBytes({ data in
                  data.bindMemory(to:Float.self).allSatisfy { $0.isFinite && abs($0) <= 32 }
              }) else { throw UpdateError.corrupt }
        info=record
        raw=bytes
        payload=body
    }
}
struct Selection: Codable {
    var active: [String:Manifest] = [:]
    var previous: [String:Manifest]?
    var highest: [String:Int] = [:]
    var summary: String {
        Role.allCases.map { r in r.label+" "+(active[r.rawValue].map{"v\($0.version)"} ?? "미설치") }.joined(separator:" · ")
    }
}
struct WeightStore {
    let root: URL
    private var index: URL { root.appendingPathComponent("active.json") }
    private let fm = FileManager.default
    init(root: URL) throws {
        self.root = root
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        #if os(iOS)
        var flags=URLResourceValues()
        flags.isExcludedFromBackup=true
        var location=root
        try location.setResourceValues(flags)
        try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],ofItemAtPath:root.path)
        #endif
    }
    func read() throws -> Selection {
        guard fm.fileExists(atPath:index.path) else { return Selection() }
        return try JSONDecoder().decode(Selection.self,from:Data(contentsOf:index))
    }
    private func verified(_ meta: Manifest) throws -> SignedWeight {
        guard meta.digest.count==64, meta.digest.allSatisfy({$0.isHexDigit}) else {throw UpdateError.format}
        let blob=try SignedWeight(root.appendingPathComponent(meta.key))
        guard blob.info==meta else { throw UpdateError.corrupt }
        return blob
    }
    private func commit(_ new:Selection) throws {
        for item in new.active.values { _ = try verified(item) }
        try JSONEncoder().encode(new).write(to:index,options:.atomic)
        let keep=Set(new.active.values.map(\.key) + (new.previous ?? [:]).values.map(\.key))
        for path in (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? [] {
            if path.pathExtension=="kana" && !keep.contains(path.lastPathComponent) { try? fm.removeItem(at:path) }
        }
    }
    @discardableResult func install(_ files:[URL]) throws -> Selection {
        guard (1...3).contains(files.count) else { throw UpdateError.format }
        var state=try read()
        var changes=[String:SignedWeight]()
        for file in files {
            let blob=try SignedWeight(file)
            let name=blob.info.role.rawValue
            guard changes[name]==nil else { throw UpdateError.duplicate }
            guard blob.info.version > (state.highest[name] ?? 0) else { throw UpdateError.version }
            changes[name]=blob
        }
        state.previous=state.active
        for (name,blob) in changes {
            try blob.raw.write(to:root.appendingPathComponent(blob.info.key),options:.atomic)
            state.active[name]=blob.info
            state.highest[name]=blob.info.version
        }
        try commit(state)
        return state
    }
    @discardableResult func undo() throws -> Selection {
        var state=try read()
        guard let old=state.previous else { throw UpdateError.noUndo }
        state.previous=state.active
        state.active=old
        try commit(state)
        return state
    }
    func materialize(_ state:Selection, in dir:URL) throws -> [String:URL] {
        var result=[String:URL]()
        for (name,meta) in state.active {
            guard name==meta.role.rawValue else { throw UpdateError.format }
            let patch=try verified(meta)
            let dst=dir.appendingPathComponent(meta.role.rawValue+".bin")
            try patch.payload.write(to:dst,options:.atomic)
            result[name]=dst
        }
        return result
    }
}
