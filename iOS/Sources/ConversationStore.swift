import SwiftUI

struct SavedConversation: Codable, Identifiable {
    var id: UUID
    var modified = Date()
    var lines: [Line]
    var draft: String
    var title: String {
        let value = lines.first(where: { $0.pet == nil })?.text ?? draft
        return value.isEmpty ? "새 대화" : String(value.prefix(45))
    }
}

struct ChatPreview: Identifiable {
    let id: UUID
    let title: String
    let modified: Date
    let count: Int
    let hasDraft: Bool
    var pending:Int=0
}

struct ConversationStore {
    let root: URL
    func file(_ id: UUID) -> URL {root.appendingPathComponent(id.uuidString + ".json")}
    func prepare() throws {
        var dir = root
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags=URLResourceValues()
        flags.isExcludedFromBackup=true
        try dir.setResourceValues(flags)
    }
    func ordered() throws -> [UUID] {
        try prepare()
        let urls=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles])
        return try urls.filter{$0.pathExtension=="json"}.compactMap { url -> (UUID, Date)? in
            guard let id=UUID(uuidString:url.deletingPathExtension().lastPathComponent) else{return nil}
            let attrs=try url.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey])
            guard attrs.isRegularFile==true,attrs.isSymbolicLink != true else{throw PetProblem.storage}
            return (id,attrs.contentModificationDate ?? .distantPast)
        }.sorted{$0.1 > $1.1}.map{$0.0}
    }
    func read(_ id: UUID) throws -> SavedConversation {
        var chat=try JSONDecoder().decode(SavedConversation.self,from:Data(contentsOf:file(id)))
        guard chat.id==id else{throw PetProblem.storage}
        for i in chat.lines.indices {
            if chat.lines[i].unfinished==true {
                chat.lines[i].text="답변이 중단됐어요. 질문을 다시 보내 주세요."
                chat.lines[i].unfinished=nil
            }
            // Never restore arbitrary links, or issue a side effect while decoding.
            chat.lines[i].actions.removeAll { action in
                if case .link(let u)=action {
                    return u.scheme != "https" || u.user != nil || u.password != nil ||
                        !["search.naver.com","m.search.naver.com","map.naver.com","search.shopping.naver.com"].contains(u.host ?? "")
                }
                if case .plan(let plan)=action {return !plan.valid}
                return false
            }
        }
        return chat
    }
    func write(_ chat: SavedConversation) throws {
        try prepare()
        var snapshot=chat
        if Self.sensitive(chat.draft){snapshot.draft=""}
        for i in snapshot.lines.indices where Self.sensitive(snapshot.lines[i].text) {
            snapshot.lines[i]=Line(id:snapshot.lines[i].id,text:"민감한 내용은 기록에서 제외했어요.",pet:snapshot.lines[i].pet)
        }
        let data=try JSONEncoder().encode(snapshot)
        try data.write(to:file(chat.id),options:[.atomic,.completeFileProtection])
    }
    static func sensitive(_ text:String)->Bool {
        !text.isEmpty && (LifeRequest.guarded(text) || SharedItem.sensitive(text))
    }
}

enum DeviceIdentity {
    static func answer(_ query:String,registry:Registry)->String? {
        let s=query.lowercased().sub(#"[\s\-]+"#)
        guard !s.has("번역","초안","리뷰","기억해","단축어만들"),
              s.has("온디바이스","온디바이쓰","ondevice","오프라인","로컬ai","로컬모델","로컬로","아이폰안에서","아이폰에서만","기기내에서","맥없이","맥이필요","서버없이","인터넷없이","서버로보내","클라우드로보내","맥꺼도","맥을꺼도") else{return nil}
        let chat=registry.active["chat"] != nil || registry.hasQ8
        let media=registry.active["omni"] != nil && registry.active["chat"] != nil
        let answer=chat ? "네, 카나나 대화 모델은 이 아이폰에서 직접 실행돼요. 맥이나 외부 AI 서버가 필요 없어요." : "계산과 일정 준비는 이 아이폰에서 해요. 대화하려면 설정에서 대화 가중치를 먼저 확인해 주세요."
        return answer+(media ? " 사진과 음성 분석용 옴니도 설치돼 있어요.":"")+"\n실시간 날씨나 검색은 인터넷이 필요해요. 다른 앱에 내용을 넘길 때는 먼저 확인해 주세요."
    }
}

extension Session {
    func loadConversation() {
        guard qaID==nil,!historyReady else{return}
        do {
            let first=try chatFolder.ordered().first
            if let first {restore(try chatFolder.read(first))}
            historyReady=true
            historyNotice=""
        }catch{
            historyNotice="대화 기록을 읽지 못했어요. 기존 기록을 보호하고 있어요. 잠금 해제 후 대화 기록에서 다시 시도해 주세요."
        }
    }
    private func restore(_ chat:SavedConversation){
        draftWrite?.cancel()
        restoring=true
        defer{restoring=false}
        chatID=chat.id
        lines=chat.lines
        draft=chat.draft
        info=""
    }
    func queueDraft(){
        guard !restoring,historyReady,qaID==nil else{return}
        draftWrite?.cancel()
        draftWrite=Task { [weak self] in
            do{try await Task.sleep(for:.milliseconds(300))}
            catch{return}
            self?.persistConversation()
        }
    }
    @discardableResult func persistConversation()->Bool {
        guard qaID==nil else{return true}
        guard historyReady,!restoring else{return false}
        do {
            try chatFolder.write(SavedConversation(id:chatID,lines:lines,draft:draft))
            historyNotice=ConversationStore.sensitive(draft) ? "민감한 내용은 임시 저장하지 않아요.":""
            return true
        } catch {
            historyNotice="대화를 저장하지 못했어요. 잠금과 저장 공간을 확인하고 다시 시도해 주세요."
            return false
        }
    }
    func listConversations(){
        guard qaID==nil else{return}
        if !historyReady {loadConversation()}
        do {
            let ids=try chatFolder.ordered()
            snapshots=ids.map { id in
                guard let chat=try? chatFolder.read(id) else{return ChatPreview(id:id,title:"읽을 수 없는 기록",modified:.distantPast,count:0,hasDraft:false)}
                return ChatPreview(id:id,title:chat.title,modified:chat.modified,count:chat.lines.count,hasDraft:!chat.draft.isEmpty,pending:chat.lines.filter{$0.assignment?.pending==true}.count)
            }.filter{$0.count>0 || $0.hasDraft || $0.modified == .distantPast}
        }catch{historyNotice="목록을 읽지 못했어요. 잠금을 해제한 후 다시 시도해 주세요."}
    }
    func openConversation(_ id:UUID){
        guard !busy,qaID==nil else{return}
        if id==chatID {showHistory=false;return}
        if historyReady && !persistConversation(){return}
        do{
            let saved=try chatFolder.read(id)
            restore(saved)
            historyReady=true
            if persistConversation(){showHistory=false}
        }catch{historyNotice="이 대화를 열지 못했어요. 파일은 그대로 보관했어요."}
    }
    func newConversation(){
        guard !busy,qaID==nil else{return}
        if historyReady && lines.isEmpty && draft.isEmpty {showHistory=false;return}
        if historyReady && !persistConversation(){return}
        let next=SavedConversation(id:UUID(),lines:[],draft:"")
        do{
            try chatFolder.write(next)
            restore(next)
            historyReady=true
            historyNotice=""
            showHistory=false
        }catch{historyNotice="새 대화를 만들지 못했어요."}
    }
    func removeConversation(_ id:UUID) {
        guard qaID==nil,!busy else{return}
        do{
            try FileManager.default.removeItem(at:chatFolder.file(id))
            if id==chatID {
                restore(SavedConversation(id:UUID(),lines:[],draft:""))
                historyReady=false
                loadConversation()
            }
            listConversations()
            learnPatterns()
        }catch{historyNotice="삭제하지 못했어요. 다시 시도해 주세요."}
    }
}

struct ConversationList:View {
    @ObservedObject var s:Session
    @State private var deleting:ChatPreview?
    var body:some View {
        NavigationStack {
            List {
                Button("새 대화",systemImage:"square.and.pencil"){s.newConversation()}.accessibilityIdentifier("newChat")
                if !s.historyNotice.isEmpty {
                    Text(s.historyNotice)
                    Button("다시 시도"){s.listConversations()}
                }
                ForEach(s.snapshots){ item in
                    Button {s.openConversation(item.id)} label:{
                        HStack{
                            Image(systemName:item.id==s.chatID ? "bubble.left.fill":"bubble.left")
                            VStack(alignment:.leading,spacing:5){
                                if item.pending>0 {Label("이어갈 일 \(item.pending)개",systemImage:"arrow.triangle.2.circlepath").font(.caption.bold())}
                                Text(item.title).foregroundStyle(Color.ink).lineLimit(2)
                                Text(item.modified.formatted(.dateTime.locale(Locale(identifier:"ko_KR")).month().day().hour().minute())+" · 메시지 \(item.count)개"+(item.hasDraft ? " · 작성 중":"")).font(.caption).foregroundStyle(.secondary)
                            }
                        }.privacySensitive()
                    }.swipeActions(allowsFullSwipe:false){ Button("삭제",role:.destructive){deleting=item} }
                }
            }.scrollContentBackground(.hidden).background(Color.paper)
            .navigationTitle("대화 기록").navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("닫기"){s.showHistory=false}}
            .confirmationDialog("이 대화와 연결된 작업을 지울까요? 따로 저장한 기억은 유지돼요.",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),titleVisibility:.visible,presenting:deleting){item in
                Button("대화 삭제",role:.destructive){s.removeConversation(item.id)}
            }
        }.tint(Color.clay)
    }
}
