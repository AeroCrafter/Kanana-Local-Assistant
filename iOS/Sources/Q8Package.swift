// SPDX-License-Identifier: MIT
import Foundation
import CryptoKit

/// Only the exact release archive or its raw weight is accepted. Never extract
/// arbitrary paths from a ZIP. Replacements stay on the same volume.
enum Q8Package {
    static let archiveSize=1_372_406_597
    static let weightSize=1_372_205_184
    static let digest="56e00de08464a4ee5ab9dea4f1885fde0df0e122c72b65bf23d2733bfe478ce4"
    static let archiveDigest="0ad36e6370d162f579050e51ec97bd818c66e140f49f9c4da75d99422c4267aa"
    static let file="dubu-"+digest.prefix(16)+".q8"
    static let remote=URL(string:"https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/releases/download/v1.0.30/Kanana-DubuAI-Q8.zip")!

    enum Issue:LocalizedError {
        case invalid, space, network, incompatible
        var errorDescription:String? {
            switch self {
            case .invalid:return "파일 검증에 실패했어요. GitHub의 빌드 30용 ZIP 또는 압축을 푼 .q8 파일을 선택하세요."
            case .space:return "저장 공간을 확보한 뒤 다시 시도하세요. 다운로드와 설치에 약 3GB가 필요해요."
            case .network:return "다운로드를 완료하지 못했어요. 연결을 확인하거나 직접 받은 파일을 열어 주세요."
            case .incompatible:return "다른 대화 가중치가 활성화되어 있어요. 기존 모델은 유지했습니다."
            }
        }
    }
    static func space(at folder:URL,download:Bool)throws {
        if let n=try folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           n<Int64(weightSize+(download ? archiveSize:0)){throw Issue.space}
    }
    static func discardStaleParts(in folder:URL) {
        let fm=FileManager.default
        guard let entries=try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else{return}
        for entry in entries where entry.pathExtension=="part" && entry.lastPathComponent.hasPrefix("q8-install-") {
            let id=entry.deletingPathExtension().lastPathComponent.dropFirst("q8-install-".count)
            guard UUID(uuidString:String(id)) != nil,
                  let meta=try? entry.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                  meta.isRegularFile==true,meta.isSymbolicLink != true else{continue}
            try? fm.removeItem(at:entry)
        }
    }
    static func install(_ input:URL,in folder:URL)throws {
        let fm=FileManager.default
        let meta=try input.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard input.isFileURL,meta.isRegularFile==true,meta.isSymbolicLink != true,
              let size=meta.fileSize,size==archiveSize || size==weightSize else{throw Issue.invalid}
        let source=try FileHandle(forReadingFrom:input)
        defer{try? source.close()}
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        try space(at:folder,download:false)
        let target=folder.appendingPathComponent(file)
        let temp=folder.appendingPathComponent("q8-install-"+UUID().uuidString+".part")
        defer{try? fm.removeItem(at:temp)}
        try Data().write(to:temp,options:[.completeFileProtection,.withoutOverwriting])
        let writer=try FileHandle(forWritingTo:temp)
        defer{try? writer.close()}
        // This pinned ZIP has one uncompressed weight starting at byte 49.
        let begin=size==archiveSize ? 49 : 0
        var offset=0,whole=SHA256(),payload=SHA256()
        while offset<size {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let bytes=try source.read(upToCount:min(4*1024*1024,size-offset)),!bytes.isEmpty else{throw Issue.invalid}
                if size==archiveSize {whole.update(data:bytes)}
                let start=max(begin,offset),end=min(begin+weightSize,offset+bytes.count)
                if end>start {
                    let chunk=bytes[(start-offset)..<(end-offset)]
                    payload.update(data:chunk)
                    try writer.write(contentsOf:chunk)
                }
                offset+=bytes.count
            }
        }
        guard try writer.offset()==weightSize,try source.seekToEnd()==size,
              payload.finalize().map({String(format:"%02x",$0)}).joined()==digest,
              size==weightSize || whole.finalize().map({String(format:"%02x",$0)}).joined()==archiveDigest else{throw Issue.invalid}
        try writer.close()
        try Task.checkCancellation()
        if fm.fileExists(atPath:target.path) { _=try fm.replaceItemAt(target,withItemAt:temp) }
        else {try fm.moveItem(at:temp,to:target)}
    }
}
