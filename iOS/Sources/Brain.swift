import Foundation
import CryptoKit

struct Stamp: Codable, Equatable {
    var layout,kind:String
    var version:Int
    var digest:String
    var file:String { kind+"-"+digest+".bin" }
    var size:Int {
        switch kind {
        case "chat":return 2582974464
        case "tools":return 18677760
        case "reflex":return 3148778
        case "omni":return 477074176
        default:return 0
        }
    }
}
struct Registry: Codable {
    var active=[String:Stamp](), prior=[String:Stamp](), ceiling=[String:Int]()
    private enum CodingKeys:String,CodingKey {case active,prior,ceiling}
    var q8Damaged=false
    var compatible:Bool {active["chat"] == nil || active["chat"]==Brain.foundation}
    var hasQ8:Bool {
        !q8Damaged && compatible &&
        FileManager.default.fileExists(atPath:LocalHost.support.appendingPathComponent("Assistant").appendingPathComponent(Q8Package.file).path)
    }
    var label:String {
        let keys=[("chat","대화"),("reflex","빠른 판단"),("tools","비서"),("omni","옴니")]
        return keys.map { k,title in k=="chat" && hasQ8 ? "대화 8비트" : title+" "+(active[k].map{"v\($0.version)"} ?? "미설치") }.joined(separator:"  ·  ")
    }
}
actor Brain {
    static let shared=Brain()
    // Only the fixed, validated raw language model can host the 16-layer tool adapters.
    static let foundation=Stamp(layout:"kanana1.3-v1",kind:"chat",version:1,digest:"f282cc3489202445c43d5fb60f2c3f248a85411b981f45d47cad334dbf0c1a53")
    let dir=LocalHost.support.appendingPathComponent("Assistant")
    var index:URL {dir.appendingPathComponent("registry.json")}
    var checked=Set<String>()
    var bpe:KoreanBPE?
    var nn:Reflex?
    func read() throws -> Registry {
        var state=Registry()
        if FileManager.default.fileExists(atPath:index.path){
            state=try JSONDecoder().decode(Registry.self,from:Data(contentsOf:index))
        }
        state.q8Damaged=badCompact
        return state
    }
    func boot() throws -> Registry {
        var folder=dir
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var attr=URLResourceValues()
        attr.isExcludedFromBackup=true
        try folder.setResourceValues(attr)
        Q8Package.discardStaleParts(in:folder)
        if try read().active["reflex"] == nil, let file=Bundle.main.url(forResource:"default",withExtension:"kpack"){_ = try install(file)}
        if try read().active["tools"] == nil,let file=Bundle.main.url(forResource:"specialist",withExtension:"kpack"){_ = try install(file)}
        let first=LocalHost.documents.appendingPathComponent("initial-f282cc3489.kpack")
        if FileManager.default.fileExists(atPath:first.path), try read().active["chat"] == nil {
            _ = try install(first)
            try? FileManager.default.removeItem(at:first)
        }
        let omni=LocalHost.documents.appendingPathComponent("initial-omni-90078384.kpack")
        if FileManager.default.fileExists(atPath:omni.path),try read().active["omni"] == nil {
            _=try install(omni,expectedKind:"omni")
            try? FileManager.default.removeItem(at:omni)
        }
        let pending=LocalHost.documents.appendingPathComponent("pending.kpack")
        if FileManager.default.fileExists(atPath:pending.path) {
            do{
                let state=try install(pending)
                try? JSONEncoder().encode(state).write(to:LocalHost.documents.appendingPathComponent("applied.json"),options:[.atomic,.completeFileProtection])
                try? FileManager.default.removeItem(at:pending)
            }catch let error as UpdateError{
                try? FileManager.default.removeItem(at:pending)
                throw error
            }
        }
        if try read().hasQ8 {
            do {try ready(8)}
            catch BenchError.invalidFile {badCompact=true}
            catch is CancellationError {throw CancellationError()}
            catch BenchError.overheated { /* Defer verification until it cools. */ }
        }
        return try read()
    }
    func commit(_ state:Registry) throws -> Registry {
        try JSONEncoder().encode(state).write(to:index,options:[.atomic,.completeFileProtection])
        nn=nil
        var keep=Set((Array(state.active.values)+Array(state.prior.values)).map(\.file))
        keep.insert(Self.foundation.file)
        for url in (try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)) ?? [] where url.pathExtension=="bin" && !keep.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at:url)
        }
        return state
    }
    func discardTransient() {
        bpe=nil
        nn=nil
    }
    func path(_ m:Stamp, inference:Bool=false) throws -> URL {
        guard ["chat","reflex","tools","omni"].contains(m.kind),m.digest.count==64,m.digest.allSatisfy(\.isHexDigit) else {throw UpdateError.format}
        if inference {try InferenceControl.shared.check()}
        let url=dir.appendingPathComponent(m.file)
        if !checked.contains(m.digest) {
            if m.kind=="chat" {try Bench.check(url,m.digest){if inference {try InferenceControl.shared.check()}}}
            else if m.kind=="omni" {
                let h=try FileHandle(forReadingFrom:url)
                defer{try? h.close()}
                var hash=SHA256(),length=0
                try WeightChunks.read(h,checking:{if inference {try InferenceControl.shared.check()}}) { block in
                    length+=block.count
                    guard length<=m.size else{throw UpdateError.corrupt}
                    hash.update(data:block)
                }
                guard length==m.size,hash.finalize().map({String(format:"%02x",$0)}).joined()==m.digest else{throw UpdateError.corrupt}
            }
            else {
                let b=try Data(contentsOf:url)
                guard b.count==m.size,SHA256.hash(data:b).map({String(format:"%02x",$0)}).joined()==m.digest else {throw UpdateError.corrupt}
            }
            checked.insert(m.digest)
        }
        if inference {try InferenceControl.shared.check()}
        return url
    }
    func rollback(_ kind:String) throws -> Registry {
        var r=try read()
        guard let old=r.prior[kind] else {throw UpdateError.noUndo}
        checked.remove(old.digest)
        _=try path(old)
        r.prior[kind]=r.active[kind]
        r.active[kind]=old
        return try commit(r)
    }
    func install(_ url:URL,expectedKind:String?=nil) throws -> Registry {
        let access=url.startAccessingSecurityScopedResource()
        defer {if access{url.stopAccessingSecurityScopedResource()}}
        let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true else {throw UpdateError.format}
        let h=try FileHandle(forReadingFrom:url)
        defer {try? h.close()}
        guard let head=try h.read(upToCount:4096),head.count==4096,head.prefix(4)==Data("KPA1".utf8) else {throw UpdateError.format}
        let n=Int(head.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:4,as:UInt32.self)})
        guard (1...1024).contains(n) else {throw UpdateError.format}
        let msg=head[8..<(8+n)]
        guard let key=Data(base64Encoded:Trust.key),try Curve25519.Signing.PublicKey(rawRepresentation:key).isValidSignature(head[(8+n)..<(72+n)],for:msg) else {throw UpdateError.signature}
        let m=try JSONDecoder().decode(Stamp.self,from:msg)
        if let expectedKind,expectedKind != m.kind {throw UpdateError.format}
        guard m.layout=="kanana1.3-v1",["chat","reflex","tools","omni"].contains(m.kind),info.fileSize==4096+m.size else {throw UpdateError.format}
        var r=try read()
        guard m.version > (r.ceiling[m.kind] ?? 0) else {throw UpdateError.version}
        let tmp=dir.appendingPathComponent(UUID().uuidString+".part")
        defer {try? FileManager.default.removeItem(at:tmp)}
        try Data().write(to:tmp,options:.completeFileProtection)
        let out=try FileHandle(forWritingTo:tmp)
        var hash=SHA256(),size=0
        try WeightChunks.read(h) { data in
            size+=data.count
            guard size<=m.size else {throw UpdateError.format}
            hash.update(data:data)
            try out.write(contentsOf:data)
        }
        try out.close()
        guard size==m.size,hash.finalize().map({String(format:"%02x",$0)}).joined()==m.digest else {throw UpdateError.corrupt}
        if m.kind=="reflex" {_=try Reflex(tmp)}
        if m.kind=="chat",m.digest != Self.foundation.digest {
            _=try path(Self.foundation)
        }
        let dst=dir.appendingPathComponent(m.file)
        if FileManager.default.fileExists(atPath:dst.path) {checked.remove(m.digest);_=try path(m)}
        else {try FileManager.default.moveItem(at:tmp,to:dst)}
        checked.insert(m.digest)
        r.prior[m.kind]=r.active[m.kind];r.active[m.kind]=m;r.ceiling[m.kind]=m.version
        return try commit(r)
    }
    func classify(_ text:String) throws -> Guess {
        try Task.checkCancellation()
        InferenceControl.shared.classified()
        if nn==nil,let m=try read().active["reflex"] {nn=try Reflex(path(m))}
        guard let nn else {throw UpdateError.format}
        return nn.predict(text)
    }
    func importQ8(_ url:URL)throws->Registry {
        let state=try read()
        guard state.compatible else{throw Q8Package.Issue.incompatible}
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        try Q8Package.install(url,in:dir)
        badCompact=false
        validatedFormats.insert(8)
        return try read()
    }
    private func chatStamp(_ bits:Int)throws->Stamp {
        let state=try read()
        if let m=state.active["chat"] {return m}
        if bits==8 && state.hasQ8 {return Self.foundation}
        throw BenchError.invalidFile
    }
    private var validatedFormats=Set<Int>()
    func compactFile(_ bits:Int,model:Stamp)throws->URL {
        guard model==Self.foundation, bits==8 || bits==4 else{throw BenchError.invalidFile}
        let digest=bits==8 ? Q8Package.digest:"bcdbd1a9550a790208902a1d5701efee5304d57d455dfcf6efbf02f6b9c673e1"
        let url=dir.appendingPathComponent("dubu-"+digest.prefix(16)+".q"+String(bits))
        if !validatedFormats.contains(bits) {
            let f=try FileHandle(forReadingFrom:url)
            defer{try? f.close()}
            guard try f.seekToEnd()==(bits==8 ? 1372205184:807179520) else{throw BenchError.invalidFile}
            try f.seek(toOffset:0)
            var h=SHA256()
            try WeightChunks.read(f,checking:{try InferenceControl.shared.check()}) {h.update(data:$0)}
            guard h.finalize().map({String(format:"%02x",$0)}).joined()==digest else{throw BenchError.invalidFile}
            validatedFormats.insert(bits)
        }
        return url
    }
    private var norms:Data?
    private var badCompact=false
    private var lastTouch:Double=0
    func preparePrecision(_ bits:Int,model m:Stamp)throws->URL {
        if bits==16{return try path(m,inference:true)}
        if norms==nil {
            guard let url=Bundle.main.url(forResource:"qnorm",withExtension:"bin") else{throw BenchError.invalidFile}
            let data=try Data(contentsOf:url)
            guard data.count==182784, SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()=="c70687b26608f299505fab00891b7f024fa5721ea59545fdeef4c18f14652e1a" else{throw BenchError.invalidFile}
            norms=data
        }
        return try compactFile(bits,model:m)
    }
    // Start only on explicit user intent and never generate or retain any prompt.
    func prepareForTyping() {
        guard !Task.isCancelled,ProcessInfo.processInfo.thermalState == .nominal,
              !ProcessInfo.processInfo.isLowPowerModeEnabled,preferredBits()==8,
              ProcessInfo.processInfo.systemUptime-lastTouch>45 else{return}
        do {
            let warm=validatedFormats.contains(8)
            try ready(8)
            if warm {
                // Read ahead only after idle, once the user has opened a composer.
                let url=try compactFile(8,model:Self.foundation)
                let file=try FileHandle(forReadingFrom:url)
                defer{try? file.close()}
                var hint=radvisory(ra_offset:0,ra_count:32*1024*1024)
                _=fcntl(file.fileDescriptor,F_RDADVISE,&hint)
            }
            lastTouch=ProcessInfo.processInfo.systemUptime
        } catch { /* Cold path below reports errors or verifies the original. */ }
    }
    func preferredBits()->Int {
        guard !badCompact,(try? read().hasQ8)==true else{return 16}
        return 8
    }
    func ready(_ bits:Int)throws {
        try InferenceControl.shared.begin()
        let m=try chatStamp(bits)
        _=try preparePrecision(bits,model:m)
        if bpe==nil,let v=Bundle.main.url(forResource:"vocab",withExtension:"bin"){bpe=try KoreanBPE(v)}
    }
    struct Generation:Sendable {
        let precision:Int
        let first:Double
        let prefill:Double
        let count:Int
        let text:String
        let tokens:Int
        let startHeat:Int
        let endHeat:Int
        let seconds:Double
    }
    func talk(_ text:String,stream:@Sendable (String) -> Void) throws -> String {
        try generate(text,reply:false,bits:preferredBits(),stream:stream).text
    }
    func draft(_ text:String,started:@Sendable () -> Void) throws -> Generation {
        try generate(text,reply:true,bits:preferredBits()){_ in started()}
    }
    func generate(_ text:String,reply:Bool,bits:Int=16,comparison:Bool=false,stream:@Sendable (String) -> Void) throws -> Generation {
        let start=ProcessInfo.processInfo.systemUptime
        let initial=ProcessInfo.processInfo.thermalState.rawValue
        let control=InferenceControl.shared
        try control.begin()
        let m=try chatStamp(bits)
        var selected=bits
        let url:URL
        do {url=try preparePrecision(selected,model:m)}
        catch {
            guard !comparison,selected==8,m==Self.foundation else{throw error}
            try control.check()
            switch error {
            case BenchError.invalidFile: break
            case let io as CocoaError where io.code == .fileReadNoSuchFile || io.code == .fileReadCorruptFile: break
            default: throw error
            }
            badCompact=true
            guard try read().active["chat"]==Self.foundation else {throw Q8Package.Issue.invalid}
            selected=16
            url=try preparePrecision(16,model:m)
        }
        if bpe==nil,let vocab=Bundle.main.url(forResource:"vocab",withExtension:"bin"){bpe=try KoreanBPE(vocab)}
        try control.check()
        guard let bpe else{throw BenchError.invalidFile}
        let opened:UnsafeMutableRawPointer?
        if selected==16 {opened=ka_open(url.path)}
        else if let norms {opened=norms.withUnsafeBytes{ka_open_quant(url.path,Int32(selected),$0.baseAddress,Int32($0.count))}}
        else {throw BenchError.invalidFile}
        guard let ctx=opened else{throw BenchError.invalidFile}
        defer {ka_close(ctx);if selected==8{lastTouch=ProcessInfo.processInfo.systemUptime}}
        if comparison {ka_comparison(ctx)}
        control.attach(ctx)
        if reply {ka_reply_mode(ctx)}
        var tokens=try bpe.prompt(text,assistantPrefix:reply ? "출력:":""),bytes=[UInt8](),generated=[Int32]()
        let promptCount=tokens.count
        var prefill=0.0,first=0.0
        let limit=reply ? 64:160
        var finished=false
        for _ in 0..<limit {
            try control.check()
            let token=ka_next(ctx,tokens,Int32(tokens.count))
            try control.check(token)
            guard token>=0 else {throw BenchError.failed(token)}
            if prefill==0 {prefill=ProcessInfo.processInfo.systemUptime-start}
            if token>=128000 {finished=(token==128010);break}
            tokens=[token];generated.append(token)
            bytes += bpe.decoded[Int(token)]
            if first==0,let t=String(bytes:bytes,encoding:.utf8),!t.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{first=ProcessInfo.processInfo.systemUptime-start}
            if reply && generated.count==1 {stream("")}
            if !reply,let s=String(bytes:bytes,encoding:.utf8) {stream(s)}
            if generated.count>=24 && generated.suffix(8).elementsEqual(generated.dropLast(8).suffix(8)) && generated.suffix(8).elementsEqual(generated.dropLast(16).suffix(8)){break}
        }
        let answer=String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        if reply && (!finished || answer.isEmpty || String(bytes:bytes,encoding:.utf8)==nil) {throw BenchError.badCase}
        let output=answer.isEmpty ? "답이 떠오르지 않아요. 조금 다르게 물어봐 주세요." : answer+(generated.count==160 ? "…" : "")
        return Generation(precision:selected,first:first,prefill:prefill,count:promptCount,text:output,tokens:generated.count,startHeat:initial,endHeat:ProcessInfo.processInfo.thermalState.rawValue,seconds:ProcessInfo.processInfo.systemUptime-start)
    }
}

struct Guess {
    let base,special:Int
    let confidence,score:Float
}
struct Reflex {
    let weights:[Float]
    init(_ url:URL) throws {
        let b=try Data(contentsOf:url)
        guard b.count==3148778 else {throw UpdateError.format}
        weights=b.withUnsafeBytes{$0.bindMemory(to:Float16.self).map{Float($0)}}
        guard weights.allSatisfy({$0.isFinite && abs($0)<32}) else {throw UpdateError.corrupt}
    }
    func predict(_ text:String)->Guess {
        let q=text.precomposedStringWithCanonicalMapping.lowercased().sub(#"\d{1,2}:\d\d"#,"@").sub(#"\d[\d,]*"#,"#").sub(#"\s+"#,"")
        let chars=Array(("^"+q+"$").unicodeScalars)
        var idx=[Int]()
        for n in 1...min(4,chars.count) {
            for i in 0...(chars.count-n){
                var crc=UInt32.max
                for byte in String(String.UnicodeScalarView(chars[i..<(i+n)])).utf8 {
                    crc ^= UInt32(byte)
                    for _ in 0..<8 {crc=(crc>>1) ^ ((crc&1)==1 ? 0xedb88320:0)}
                }
                idx.append(Int(~crc & 32767)*24)
            }
        }
        func head(_ start:Int,_ k:Int,_ temp:Float)->(Int,Float) {
            var x=[Float](repeating:0,count:24),h=x
            for row in idx {for j in 0..<24{x[j]+=weights[start+row+j]}}
            let w=start+32768*24,b=w+576,u=b+24,v=u+k*24
            for j in 0..<24 {
                var a=weights[b+j]
                for i in 0..<24 {a+=x[i]/sqrt(Float(idx.count))*weights[w+i*24+j]}
                h[j]=tanh(a)
            }
            var z=Array(weights[v..<(v+k)])
            for i in 0..<24 {for j in 0..<k {z[j]+=h[i]*weights[u+i*k+j]}}
            let m=z.max()!
            return (z.firstIndex(of:m)!,1/z.reduce(Float(0)){$0+exp(($1-m)/temp)})
        }
        let a=head(0,5,1),b=head(32768*24+600+125,8,1.4)
        return Guess(base:a.0,special:b.0,confidence:a.1,score:b.1)
    }
}
extension String {
    func sub(_ regex:String,_ replacement:String="")->String {replacingOccurrences(of:regex,with:replacement,options:.regularExpression)}
    var clean:String {trimmingCharacters(in:.whitespacesAndNewlines)}
    func has(_ terms:String...)->Bool {terms.contains{contains($0)}}
    func groups(_ pattern:String)->[String] {
        guard let regex=try? NSRegularExpression(pattern:pattern),let result=regex.firstMatch(in:self,range:NSRange(startIndex...,in:self)) else{return []}
        return (0..<result.numberOfRanges).map{Range(result.range(at:$0),in:self).map{String(self[$0])} ?? ""}
    }
}
