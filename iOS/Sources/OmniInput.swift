import Foundation
import ImageIO
import CoreGraphics
import AVFoundation

enum OmniIssue:Error,LocalizedError {
    case missing,badImage,badAudio,tooLong,invalid,unsupported,empty
    var errorDescription:String? {
        switch self {
        case .missing:return "옴니 또는 대화 가중치가 없어요. 설정에서 서명된 가중치를 확인하세요."
        case .badImage:return "사진을 읽지 못했어요. 다른 사진을 선택해 주세요."
        case .badAudio:return "음성을 읽지 못했어요. 30초 이내의 녹음이나 오디오 파일을 사용하세요."
        case .tooLong:return "한 번에 음성 30초까지 처리해요. 짧은 구간을 선택해 주세요."
        case .invalid:return "질문과 첨부 내용을 확인해 주세요."
        case .unsupported:return "원본 인코더가 입력을 처리하지 못했어요."
        case .empty:return "답을 만들지 못했어요. 소리나 사진이 분명한지 확인해 주세요."
        }
    }
}

struct OmniPhoto:Sendable {
    let rgb:[UInt8]
    let width:Int
    let height:Int
    static func decode(_ bytes:Data)throws->Self {
        guard bytes.count<=32*1024*1024,
              let source=CGImageSourceCreateWithData(bytes as CFData,nil) else{throw OmniIssue.badImage}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:1024,kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceShouldCache:false]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              cg.width>0,cg.height>0 else{throw OmniIssue.badImage}
        let ratio=Double(cg.width)/Double(cg.height)
        guard ratio>=0.1,ratio<=10 else{throw OmniIssue.badImage}
        let src=Double(cg.width*cg.height)
        let area=min(262144.0,max(102400.0,src))
        let scale=min(sqrt(area/src),1024.0/Double(max(cg.width,cg.height)))
        var w=max(32,Int((Double(cg.width)*scale/32).rounded())*32)
        var h=max(32,Int((Double(cg.height)*scale/32).rounded())*32)
        while w*h>262144 {if w>h {w-=32}else{h-=32}}
        var rgba=[UInt8](repeating:255,count:w*h*4)
        try rgba.withUnsafeMutableBytes{buf in
            guard let c=CGContext(data:buf.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                   space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{throw OmniIssue.badImage}
            c.interpolationQuality = .high
            c.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
        }
        var rgb=[UInt8](repeating:0,count:3*w*h)
        for i in 0..<(w*h) {
            rgb[i*3]=rgba[i*4];rgb[i*3+1]=rgba[i*4+1];rgb[i*3+2]=rgba[i*4+2]
        }
        return .init(rgb:rgb,width:w,height:h)
    }
}

struct OmniSound:Sendable {
    let samples:[Float]
    var duration:Double {Double(samples.count)/16000.0}
    static func read(_ url:URL)throws->Self {
        let access=url.startAccessingSecurityScopedResource()
        defer{if access{url.stopAccessingSecurityScopedResource()}}
        let meta=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard url.isFileURL,meta.isRegularFile==true,meta.isSymbolicLink != true,
            let bytes=meta.fileSize,bytes>0,bytes<=32*1024*1024 else{throw OmniIssue.badAudio}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let input=file.processingFormat,rate=input.sampleRate
        guard rate>=8000,rate<=192000,file.length>0,input.channelCount>0,input.channelCount<=8 else{throw OmniIssue.badAudio}
        guard Double(file.length)/rate<=30.05 else{throw OmniIssue.tooLong}
        guard let dest=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16000,channels:1,interleaved:false),
              let converter=AVAudioConverter(from:input,to:dest),
              let output=AVAudioPCMBuffer(pcmFormat:dest,frameCapacity:480001),
              let temp=AVAudioPCMBuffer(pcmFormat:input,frameCapacity:4096) else{throw OmniIssue.badAudio}
        converter.downmix=true
        var failure:NSError?
        var failed=false
        let result=converter.convert(to:output,error:&failure){wanted,status in
            if file.framePosition>=file.length {status.pointee = .endOfStream;return nil}
            do{try file.read(into:temp,frameCount:min(temp.frameCapacity,wanted))}
            catch{failed=true;status.pointee = .endOfStream;return nil}
            if temp.frameLength==0 {status.pointee = .endOfStream;return nil}
            status.pointee = .haveData
            return temp
        }
        guard result != .error,!failed,failure==nil,output.frameLength>=400,
              let ptr=output.floatChannelData?[0] else{throw OmniIssue.badAudio}
        let samples=Array(UnsafeBufferPointer(start:ptr,count:min(Int(output.frameLength),480000)))
        guard samples.allSatisfy({$0.isFinite && abs($0)<=4}),samples.contains(where:{abs($0)>0.0001}) else{throw OmniIssue.badAudio}
        return Self(samples:samples)
    }
}


enum OmniSample {
    static func make() throws -> (OmniPhoto,OmniSound) {
        var pixels=[UInt8](repeating:255,count:320*320*3)
        for y in 60..<260 {for x in 60..<260 {
            let i=(y*320+x)*3
            pixels[i]=235;pixels[i+1]=5;pixels[i+2]=5
        }}
        let p=OmniPhoto(rgb:pixels,width:320,height:320)
        guard let url=Bundle.main.url(forResource:"omni-sample",withExtension:"wav") else{throw OmniIssue.badAudio}
        let clip=try OmniSound.read(url)
        return (p,clip)
    }
}
