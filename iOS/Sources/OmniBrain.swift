import Foundation

extension Brain {
    func multimodal(_ prompt:String,photo:OmniPhoto?,sound:OmniSound?,
                    update:@Sendable(String)->Void) throws ->String {
        guard photo != nil || sound != nil,!prompt.contains("<|"),!prompt.contains("|>"),prompt.utf8.count<=1600 else{throw OmniIssue.invalid}
        let control=InferenceControl.shared
        try control.begin()
        let state=try read()
        guard let stamp=state.active["omni"],state.active["chat"] != nil else{throw OmniIssue.missing}
        let unit=try path(stamp,inference:true)
        let base=try path(Self.foundation,inference:true)
        if bpe==nil,let vocabulary=Bundle.main.url(forResource:"vocab",withExtension:"bin"){bpe=try KoreanBPE(vocabulary)}
        try control.check()
        guard let bpe,let ctx=ka_open(base.path) else{throw OmniIssue.missing}
        defer{ka_close(ctx)}
        control.attach(ctx)
        var input=try bpe.prompt(prompt)
        var prefix=[Int32]()
        try control.check()
        if let photo {
            guard (32...1024).contains(photo.width),(32...1024).contains(photo.height),photo.rgb.count==photo.width*photo.height*3 else{throw OmniIssue.badImage}
            update("사진 속 모양과 위치를 읽고 있어요.")
            let n=ka_image(ctx,unit.path,photo.rgb,Int32(photo.width),Int32(photo.height),Int32(photo.rgb.count))
            try control.check(n)
            guard n>0,n<=256 else{throw OmniIssue.unsupported}
            prefix.append(128017);prefix.append(contentsOf:repeatElement(Int32(128020),count:Int(n)));prefix.append(128018)
        }
        try control.check()
        if let sound {
            guard (400...480000).contains(sound.samples.count) else{throw OmniIssue.badAudio}
            update("음성 파형을 분석하고 있어요.")
            let n=ka_audio(ctx,unit.path,sound.samples,Int32(sound.samples.count))
            try control.check(n)
            guard n>0,n<=375 else{throw OmniIssue.unsupported}
            prefix.append(128035);prefix.append(contentsOf:repeatElement(Int32(128036),count:Int(n)));prefix.append(128037)
        }
        input.insert(contentsOf:prefix,at:3)
        guard input.count<=928 else{throw OmniIssue.invalid}
        update("카나나가 답을 만들고 있어요.")
        var bytes=[UInt8](),seen=[Int32]()
        let limit=min(192,1024-input.count)
        for _ in 0..<limit {
            try control.check()
            let token=ka_next(ctx,input,Int32(input.count))
            try control.check(token)
            guard token>=0 else{throw BenchError.failed(token)}
            if token>=128000{break}
            input=[token];seen.append(token)
            bytes+=bpe.decoded[Int(token)]
            if let partial=String(bytes:bytes,encoding:.utf8) {update(partial)}
            if seen.count>=30 && seen.suffix(10).elementsEqual(seen.dropLast(10).suffix(10)) &&
                seen.suffix(10).elementsEqual(seen.dropLast(20).suffix(10)) {break}
        }
        let output=String(decoding:bytes,as:UTF8.self).clean
        guard !output.isEmpty else{throw OmniIssue.empty}
        return output+(seen.count==limit ? "…" : "")
    }
}
