import Foundation
import Vision
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum LocalReader {
    static func file(_ url:URL,type:UTType)throws->String {
        guard url.isFileURL else{throw ImportFailure.unsupported}
        let info=try url.resourceValues(forKeys:[.fileSizeKey,.isSymbolicLinkKey,.isRegularFileKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,let n=info.fileSize,n>0,n<=SharedItem.fileLimit else{throw ImportFailure.tooLarge}
        let handle=try FileHandle(forReadingFrom:url)
        defer{try? handle.close()}
        guard let data=try handle.read(upToCount:SharedItem.fileLimit+1),data.count==n else{throw ImportFailure.tooLarge}
        return try extract(data,type:type)
    }
    static func extract(_ data:Data,type:UTType)throws->String {
        guard !data.isEmpty,data.count<=SharedItem.fileLimit else{throw ImportFailure.tooLarge}
        var text=""
        if type.conforms(to:.pdf) {
            guard let doc=PDFDocument(data:data),!doc.isLocked else {throw ImportFailure.badPDF}
            for i in 0..<min(3,doc.pageCount) {
                if let page=doc.page(at:i)?.string,!page.isEmpty{text+=String(page.prefix(5000))+"\n"}
                if text.utf8.count>=12000{break}
            }
        }else if type.conforms(to:.image){
            let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1900,kCGImageSourceShouldCache:false]
            guard let source=CGImageSourceCreateWithData(data as CFData,nil),let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{throw ImportFailure.unsupported}
            let req=VNRecognizeTextRequest()
            req.recognitionLevel = .accurate;req.recognitionLanguages=["ko-KR","en-US"]
            try VNImageRequestHandler(cgImage:image).perform([req])
            text=(req.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
        }else if type.conforms(to:.plainText) {
            guard data.count<=512*1024 else{throw ImportFailure.tooLarge}
            guard let value=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16) else{throw ImportFailure.unsupported}
            text=value
        }else{throw ImportFailure.unsupported}
        let body=SharedItem.clean(String(text.prefix(5000)))
        guard !body.isEmpty else{throw ImportFailure.blank}
        return body
    }
}
