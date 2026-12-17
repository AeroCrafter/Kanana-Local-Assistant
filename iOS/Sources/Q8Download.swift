// SPDX-License-Identifier: MIT
import Foundation

/// Task and delegate callbacks share a short lock. The file is moved before
/// the URLSession callback returns, then verified off the UI thread.
final class WeightTransfer:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    private let progress:@Sendable (Int)->Void
    private let lock=NSLock()
    private var request:URLSessionDownloadTask?
    private var continuation:CheckedContinuation<URL,Error>?
    private var cancelled=false
    init(progress:@escaping @Sendable (Int)->Void){self.progress=progress}

    func receive(_ url:URL)async throws->URL {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource=7200
        config.timeoutIntervalForRequest=60
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        let client=URLSession(configuration:config,delegate:self,delegateQueue:nil)
        defer{client.invalidateAndCancel()}
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                let next=client.downloadTask(with:url)
                let start=lock.withLock {
                    guard !cancelled,request==nil else{return false}
                    request=next
                    continuation=result
                    return true
                }
                if start {next.resume()} else {result.resume(throwing:CancellationError())}
            }
        } onCancel: {
            let current=self.lock.withLock {
                self.cancelled=true
                return self.request
            }
            current?.cancel()
        }
    }

    private func finish(_ result:Result<URL,Error>){
        let waiting=lock.withLock {
            let current=continuation
            continuation=nil
            request=nil
            return current
        }
        waiting?.resume(with:result)
    }

    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL){
        do {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode==200,
                  downloadTask.countOfBytesReceived==Q8Package.archiveSize else {throw Q8Package.Issue.network}
            let stored=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".zip")
            try FileManager.default.moveItem(at:location,to:stored)
            finish(.success(stored))
        }catch {finish(.failure(error))}
    }

    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        if let error {finish(.failure(error))}
    }

    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64){
        if totalBytesWritten>Q8Package.archiveSize || totalBytesExpectedToWrite>Q8Package.archiveSize {
            downloadTask.cancel()
            return
        }
        let now=Int(totalBytesWritten)*100/Q8Package.archiveSize
        if now != Int(totalBytesWritten-bytesWritten)*100/Q8Package.archiveSize {progress(now)}
    }
}

extension Session {
    func getQ8(){
        guard !busy, transfer==nil else{return}
        guard registry.compatible else{info=Q8Package.Issue.incompatible.localizedDescription;return}
        busy=true
        info="GitHub에서 8비트 모델 받는 중…"
        transfer=Task {
            defer {busy=false;transfer=nil}
            do {
                try Q8Package.space(at:FileManager.default.temporaryDirectory,download:true)
                let listener=WeightTransfer { [weak self] value in
                    Task { @MainActor in
                        guard let self,self.transfer != nil else{return}
                        self.info="8비트 모델 다운로드 · \(value)%"
                    }
                }
                let url=try await listener.receive(Q8Package.remote)
                defer{try? FileManager.default.removeItem(at:url)}
                try Task.checkCancellation()
                info="파일 무결성 확인 중…"
                registry=try await Brain.shared.importQ8(url)
                status=registry.label
                info="8비트 설치 완료 · 답장 다듬기를 열어 보세요."
            } catch {
                info=Task.isCancelled ? "다운로드를 취소했어요." : ((error as? Q8Package.Issue)?.localizedDescription ?? Q8Package.Issue.network.localizedDescription)
            }
        }
    }
}
