import Foundation

/// Byte-level tokenizer for the bundled Kanana vocabulary. Control tokens are inserted only by the template.
struct KoreanBPE {
    let decoded:[[UInt8]]
    let regex: NSRegularExpression
    let byteIDs: [Int32]
    let pairs: [UInt64:(Int,Int32)]
    private static func key(_ a:Int32,_ b:Int32) -> UInt64 { UInt64(a)<<32 | UInt64(b) }
    init(_ url:URL) throws {
        let data=try Data(contentsOf:url)
        guard data.count>1030 else {throw BenchError.badCase}
        var pos=0
        func word() -> Int32 {
            defer {pos+=4}
            return data.withUnsafeBytes { Int32(littleEndian:$0.loadUnaligned(fromByteOffset:pos,as:Int32.self)) }
        }
        let n=Int(word())
        guard (1...2048).contains(n),data.count>=1028+n,(data.count-n-1028)%12==0,
              let pattern=String(data:data.subdata(in:4..<(4+n)),encoding:.utf8) else {throw BenchError.badCase}
        regex=try NSRegularExpression(pattern:pattern)
        pos+=n
        byteIDs=(0..<256).map{ _ in word() }
        var dict=[UInt64:(Int,Int32)]()
        var lookup=[[UInt8]](repeating:[],count:128263)
        for (b,t) in byteIDs.enumerated(){lookup[Int(t)]=[UInt8(b)]}
        dict.reserveCapacity(128000)
        while pos<data.count {
            let a=word(), b=word(), c=word()
            lookup[Int(c)]=lookup[Int(a)]+lookup[Int(b)]
            dict[Self.key(a,b)]=(pos,c)
        }
        decoded=lookup
        pairs=dict
    }
    func prompt(_ body:String, assistantPrefix:String="") throws -> [Int32] {
        var ids=try encode(body)
        ids.insert(contentsOf:[128009,3043,198],at:0)
        ids += [128010,198,128009,105309,198,128032,273,128033,273]
        if !assistantPrefix.isEmpty {ids += try encode(assistantPrefix)}
        guard ids.count<=256 else {throw BenchError.badCase}
        return ids
    }
    private func encode(_ body:String) throws -> [Int32] {
        guard body.utf8.count<=2000 else { throw BenchError.badCase }
        var ids=[Int32]()
        let original=body as NSString
        var consumed=0
        for match in regex.matches(in:body,range:NSRange(location:0,length:original.length)) {
            guard match.range.location==consumed else { throw BenchError.badCase }
            consumed+=match.range.length
            var chunk=original.substring(with:match.range).utf8.map { byteIDs[Int($0)] }
            while chunk.count>1 {
                var priority=Int.max, whereAt=0, fused:Int32=0
                for i in 1..<chunk.count {
                    if let (rank,token)=pairs[Self.key(chunk[i-1],chunk[i])], rank<priority {
                        priority=rank
                        whereAt=i
                        fused=token
                    }
                }
                if priority==Int.max { break }
                chunk[whereAt-1]=fused
                chunk.remove(at:whereAt)
            }
            ids+=chunk
        }
        guard consumed==original.length, ids.count<=256 else { throw BenchError.badCase }
        return ids
    }
}
struct Question: Codable {
    let id,goal,history:String
    let options:[[String]]
    let tokens:[Int32]
    var body: String {
        let menu=options.enumerated().map { index,a in
            "\(index+1).\(a.first ?? "")("+a.dropFirst().joined(separator:",")+")"
        }.joined(separator:" ")
        return "최종 목적: \(goal)\n직전 결과: \(history)\n지금 필요한 다음 행동 번호 하나만.\n"+menu
    }
    static func custom(_ goal:String, _ context:String, _ choices:[String], _ bpe:KoreanBPE) throws -> Question {
        let goal=goal.trimmingCharacters(in:.whitespacesAndNewlines)
        let context=context.isEmpty ? "시작" : context
        guard choices.count==5, !goal.isEmpty, goal.count<=160, context.count<=160,
              ([goal,context]+choices).allSatisfy({ !$0.contains("\n") && !$0.contains("\r") && !$0.contains("<|") })
        else { throw BenchError.badCase }
        let options=try choices.map { text -> [String] in
            let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard (1...96).contains(value.count) else { throw BenchError.badCase }
            if let pos=value.firstIndex(of:"("),pos>value.startIndex,value.hasSuffix(")") {
                let args=value[value.index(after:pos)...].dropLast().split(separator:",").map{$0.trimmingCharacters(in:.whitespaces)}
                return [String(value[..<pos])]+args
            }
            return [value]
        }
        let q=Question(id:"local",goal:goal,history:context,options:options,tokens:[])
        return Question(id:q.id,goal:goal,history:context,options:options,tokens:try bpe.prompt(q.body))
    }
}
